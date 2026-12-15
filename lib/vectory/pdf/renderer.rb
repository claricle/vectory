# frozen_string_literal: true

require "digest"
require "leptris"
require "pdfrb"
require "stringio"
require_relative "geometry"
require_relative "paint"

module Vectory
  class Pdf < Vector
    # Deterministic SVG vector rendering onto a single PDF page.
    class Renderer
      POINTS_PER_UNIT = {
        "" => 0.75, "px" => 0.75, "pt" => 1.0, "pc" => 12.0,
        "in" => 72.0, "cm" => 72.0 / 2.54, "mm" => 72.0 / 25.4,
        "q" => 72.0 / 101.6
      }.freeze
      NUMBER = /[+-]?(?:\d+(?:\.\d*)?|\.\d+)(?:[eE][+-]?\d+)?/
      LENGTH = /\A(#{NUMBER})([a-z]*)\z/i

      # PDF real numbers have no exponent form (ISO 32000-2, 7.3.3), but
      # Float#to_s writes 1.0e-05 and 1.0e+20. Write every real as a plain
      # decimal with the same shortest round-trip digits.
      class DecimalSerializer < Pdfrb::Serializer
        # Largest real a conforming reader must accept (ISO 32000-1, C.2).
        MAXIMUM = 3.403e38

        private

        def serialize_real(value)
          unless value.abs <= MAXIMUM
            raise ParsingError, "SVG geometry produced a number outside the PDF range"
          end
          return value.to_i.to_s if value == value.truncate

          text = value.to_s
          text.include?("e") ? expand(*text.split("e")) : text
        end

        # Non-integral floats only use exponents below 1e-4, so the decimal
        # point always lands before the mantissa digits.
        def expand(mantissa, exponent)
          sign = mantissa.start_with?("-") ? "-" : ""
          zeros = "0" * -(exponent.to_i + 1)
          "#{sign}0.#{zeros}#{mantissa.delete('-.')}".sub(/0+\z/, "")
        end
      end

      # A page canvas whose operands use DecimalSerializer.
      class Canvas < Pdfrb::Content::Canvas
        def initialize(...)
          super
          @serializer = DecimalSerializer.new
        end

        # Empty geometry must discard even the enclosing q/Q and transform.
        def draw_element
          offset = stream.stream.bytesize
          drawn = false
          save_graphics_state { drawn = yield }
          stream.stream = stream.stream.byteslice(0, offset) unless drawn
        end
      end

      # Maps SVG user units onto the page in PDF points: CSS pixels become
      # points without a viewBox; otherwise the viewBox is fitted to the
      # page as preserveAspectRatio describes (SVG 2, 8.2).
      class Viewport
        IDENTITY = [1, 0, 0, 1, 0, 0].freeze
        PIXEL = Renderer::POINTS_PER_UNIT.fetch("px")
        ALIGN = { "Min" => 0, "Mid" => 0.5, "Max" => 1 }.freeze
        ASPECT = /\A\s*(?:defer\s+)?(?:none|x(Min|Mid|Max)Y(Min|Mid|Max))(?:\s+(meet|slice))?\s*\z/

        def initialize(viewbox, aspect, size)
          @viewbox = viewbox
          @aspect = ASPECT.match(aspect.to_s) || ASPECT.match("xMidYMid")
          @size = size
        end

        def matrix
          return [PIXEL, 0, 0, PIXEL, 0, 0] unless @viewbox

          origin = @viewbox.first(2)
          scales, offsets = fit(@viewbox.last(2))
          [scales[0], 0, 0, scales[1],
           *offsets.zip(origin, scales).map { |offset, start, scale| offset - (start * scale) }]
        end

        private

        def fit(extent)
          scales = @size.zip(extent).map { |page, view| page / view }
          return [scales, [0, 0]] if @aspect[0].strip.end_with?("none")

          scale = @aspect[3] == "slice" ? scales.max : scales.min
          [[scale, scale], align(extent, scale)]
        end

        def align(extent, scale)
          @size.zip(extent, @aspect.captures.first(2)).map do |page, view, position|
            ALIGN.fetch(position) * (page - (view * scale))
          end
        end
      end

      def self.render(content)
        new(content).render
      end

      def initialize(content)
        @content = content
      end

      def render
        width, height = page_size
        document = Pdfrb::Document.new
        page = document.pages.add(media_box: [0, 0, width, height])
        canvas = Canvas.new(page.canvas.stream, document: document)
        canvas.concat(1, 0, 0, -1, 0, height)
        draw_svg(canvas, width, height) if svg_namespace?(svg_root)
        Pdf.from_content(write(document))
      end

      private

      def draw_svg(canvas, width, height)
        viewport = viewport_matrix(width, height)
        canvas.concat(*viewport) unless viewport == Viewport::IDENTITY
        @user_size = user_size(width, height)
        draw_root(canvas)
      end

      def draw_root(canvas)
        root = svg_root
        paint = Paint.new(root)
        if root["transform"]
          canvas.save_graphics_state do
            Geometry.transform(canvas, root["transform"])
            draw_children(root, canvas, paint)
          end
        else
          draw_children(root, canvas, paint)
        end
      end

      def draw_children(element, canvas, paint)
        element.element_children.each { |child| draw(child, canvas, paint) }
      end

      def draw(element, canvas, inherited)
        return unless element.name == "g" || Geometry::SHAPES.include?(element.name)
        return unless svg_namespace?(element)

        canvas.draw_element do
          Geometry.transform(canvas, element["transform"])
          paint = Paint.new(element, inherited)
          if element.name == "g"
            draw_children(element, canvas, paint)
          else
            draw_shape(element, canvas, paint)
          end
        end
      end

      def draw_shape(element, canvas, paint)
        state = paint.prepare(canvas, diagonal: Geometry.diagonal(@user_size), fill: element.name != "line")
        return unless Geometry.new(canvas, @user_size).draw(element)

        paint.finish(canvas, *state)
        true
      end

      # The viewport in user units, which percentage lengths refer to: the
      # viewBox size, or the page size in CSS pixels without a viewBox.
      def user_size(width, height)
        viewbox(svg_root["viewBox"])&.last(2) ||
          [width, height].map { |points| points / Viewport::PIXEL }
      end

      def write(document)
        # Use 128 bits of the SVG hash for both PDF file identifiers. A fresh
        # document has no Info dates; do not introduce clock-dependent metadata.
        identifier = Digest::SHA256.digest(@content)[0, 16]
        document.trailer[:ID] = [identifier, identifier]
        output = StringIO.new("".b)
        document.write(io: output)
        output.string
      end

      def viewport_matrix(width, height)
        root = svg_root
        Viewport.new(viewbox(root["viewBox"]), root["preserveAspectRatio"], [width, height]).matrix
      end

      def page_size
        root = svg_root
        dimensions = viewbox(root["viewBox"])&.last(2)
        %w[width height].each_with_index.map do |name, index|
          # Missing viewport lengths fall back to viewBox units as PDF points.
          value = root[name] ? length_in_points(root[name]) : dimensions&.[](index)
          unless positive_length?(value)
            raise ParsingError, "SVG #{name} must resolve to a positive length"
          end

          value
        end
      end

      def positive_length?(value)
        value&.finite? && value.positive?
      end

      def svg_namespace?(element)
        # Accept unqualified elements only in documents with an unqualified root.
        namespace = element.namespace&.href
        namespace == Svg::SVG_NS || (namespace.nil? && svg_root.namespace.nil?)
      end

      def svg_root
        return @root if @root

        SvgInputPolicy.validate!(@content)
        root = Leptris::XML.parse(@content).root
        return @root = root if root&.name == "svg"

        raise ParsingError, "PDF rendering requires an SVG root"
      rescue Leptris::XML::ParseError
        raise ParsingError, "Could not parse SVG for PDF rendering"
      end

      def viewbox(value)
        return unless value

        parts = value.strip.split(/[\s,]+/).map do |part|
          raise ArgumentError unless /\A#{NUMBER}\z/o.match?(part)

          part.to_f
        end
        raise ArgumentError unless valid_viewbox?(parts)

        parts
      rescue ArgumentError
        raise ParsingError, "SVG viewBox must contain four finite numbers with positive dimensions"
      end

      def valid_viewbox?(parts)
        parts.size == 4 && parts.all?(&:finite?) &&
          parts.last(2).all?(&:positive?)
      end

      def length_in_points(value)
        match = LENGTH.match(value.strip)
        factor = match && POINTS_PER_UNIT[match[2].downcase]
        unless factor
          raise ParsingError, "Unsupported SVG length: #{value.inspect}"
        end

        match[1].to_f * factor
      end
    end
  end
end
