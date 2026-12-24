# frozen_string_literal: true

require "digest"
require "leptris"
require "eikogram-pdf"
require "stringio"
require_relative "loss_report"
require_relative "geometry"
require_relative "paint"
require_relative "compositing"
require_relative "text"

module Eikogram
  module Svg
    class Pdf < Vector
      # Deterministic SVG vector rendering onto a single PDF page.
      class Renderer
        POINTS_PER_UNIT = {
          "" => 0.75, "px" => 0.75, "pt" => 1.0, "pc" => 12.0,
          "in" => 72.0, "cm" => 72.0 / 2.54, "mm" => 72.0 / 25.4,
          "q" => 72.0 / 101.6
        }.freeze
        # The elements draw handles; LossReport declares every other one.
        DRAWN = (%w[g text] + Geometry::SHAPES.to_a).freeze
        NUMBER = /[+-]?(?:\d+(?:\.\d*)?|\.\d+)(?:[eE][+-]?\d+)?/
        LENGTH = /\A(#{NUMBER})([a-z]*)\z/i

        # Largest real a conforming reader must accept (ISO 32000-1, C.2).
        # eikogram-pdf writes plain decimals but does not reject larger reals.
        MAXIMUM_REAL = 3.403e38

        # A page canvas that rejects operands outside the PDF real range.
        class Canvas < Eikogram::Pdf::Content::Canvas
          attr_reader :page_bounds, :matrix

          def initialize(stream, document:, page_bounds:, matrix: Eikogram::Pdf::Content::TransformationMatrix.new)
            super(stream, document: document)
            @page_bounds = page_bounds
            @matrix = matrix
          end

          def emit_op(op_class, *operands)
            check_range(operands)
            super
          end

          def concat(*values)
            @matrix = @matrix.multiply(Eikogram::Pdf::Content::TransformationMatrix.new(*values))
            super
          end

          def save_graphics_state(&block)
            original = @matrix
            super
          ensure
            @matrix = original
          end

          def compositing_state(**fields)
            # Object dictionaries bypass emit_op, so check their reals here.
            check_range(fields.values)
            emit_op(Eikogram::Pdf::Content::Operator::ApplyExtGState, create_ext_g_state(**fields))
          end

          # A form must cover the visible page in its own user coordinates,
          # including negative origins and transformed groups outside the viewport.
          def visible_bounds
            determinant = matrix_determinant
            return if determinant.zero?

            xs, ys = page_corners.map { |x, y| inverse_point(x, y, determinant) }.transpose
            bounds = [xs.min, ys.min, xs.max, ys.max]
            check_range(bounds) # becomes the form /BBox, which bypasses emit_op
            bounds
          end

          # Empty geometry must discard even the enclosing q/Q and transform.
          def draw_element
            offset = stream.stream.bytesize
            drawn = false
            save_graphics_state { drawn = yield }
            stream.stream = stream.stream.byteslice(0, offset) unless drawn
            drawn
          end

          private

          def check_range(values)
            values.each do |value|
              case value
              when Float
                next if value.abs <= MAXIMUM_REAL

                raise ParsingError, "SVG geometry produced a number outside the PDF range"
              when Array then check_range(value)
              when Hash then check_range(value.values)
              end
            end
          end

          def matrix_determinant
            (@matrix.a * @matrix.d) - (@matrix.b * @matrix.c)
          end

          def page_corners
            xs = @page_bounds.values_at(0, 2).map { |x| x - @matrix.e }
            ys = @page_bounds.values_at(1, 3).map { |y| y - @matrix.f }
            xs.product(ys)
          end

          def inverse_point(pos_x, pos_y, determinant)
            [((@matrix.d * pos_x) - (@matrix.c * pos_y)) / determinant,
             ((@matrix.a * pos_y) - (@matrix.b * pos_x)) / determinant]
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

        def self.render(content, fonts: {})
          new(content, fonts: fonts).render
        end

        def initialize(content, fonts: {})
          @content = content
          @fonts = fonts
        end

        def render
          width, height = page_size
          document = Eikogram::Pdf::Document.new
          canvas = page_canvas(document, width, height)
          canvas.concat(1, 0, 0, -1, 0, height)
          draw_svg(canvas, width, height) if svg_namespace?(svg_root)
          pdf = Pdf.from_content(write(document))
          pdf.losses = losses
          pdf
        end

        private

        def losses
          return LossReport.new unless svg_namespace?(svg_root)

          LossReport.scan(svg_root, ->(element) { svg_namespace?(element) })
        end

        def page_canvas(document, width, height)
          bounds = [0, 0, width, height]
          page = document.pages.add(media_box: bounds)
          canvas = Canvas.new(page.canvas.stream, document: document, page_bounds: bounds)
          page.value[:Resources] = canvas.stream.value[:Resources] = {}
          canvas
        end

        def draw_svg(canvas, width, height)
          viewport = viewport_matrix(width, height)
          canvas.concat(*viewport) unless viewport == Viewport::IDENTITY
          @user_size = user_size(width, height)
          @compositing = Compositing.new(svg_root, @user_size)
          @text = Text.new(@fonts, @user_size, @compositing)
          draw_root(canvas)
        end

        def draw_root(canvas)
          root = svg_root
          paint = Paint.new(root)
          state = @compositing.properties(root)
          if root["transform"] || state.values["clip-path"] != "none" || state.alpha("opacity") != 1
            canvas.draw_element do
              Geometry.transform(canvas, root["transform"])
              @compositing.draw(canvas, root) { |target| draw_children(root, target, paint) }
            end
          else
            draw_children(root, canvas, paint)
          end
        end

        def draw_children(element, canvas, paint)
          drawn = false
          element.element_children.each { |child| drawn = draw(child, canvas, paint) || drawn }
          drawn
        end

        def draw(element, canvas, inherited)
          return unless DRAWN.include?(element.name)
          return unless svg_namespace?(element)

          canvas.draw_element do
            Geometry.transform(canvas, element["transform"])
            paint = Paint.new(element, inherited)
            @compositing.draw(canvas, element) do |target|
              case element.name
              when "g"
                draw_children(element, target, paint)
              when "text"
                @text.draw(element, target, paint)
              else
                draw_shape(element, target, paint)
              end
            end
          end
        end

        def draw_shape(element, canvas, paint)
          @compositing.paint(canvas, element)
          state = paint.prepare(canvas, diagonal: Geometry.diagonal(@user_size), fill: element.name != "line")
          geometry = Geometry.new(canvas, @user_size)
          return unless geometry.draw(element)

          fill, stroke = state
          if fill && stroke && @compositing.properties(element).alpha("stroke-opacity") < 1
            # B is a knockout group (ISO 32000-1, 11.7.4.4): a translucent
            # stroke would replace the fill beneath it. SVG paints the stroke
            # over the fill, so fill and stroke the path separately.
            paint.finish(canvas, fill, nil)
            geometry.draw(element)
            paint.finish(canvas, nil, stroke)
          else
            paint.finish(canvas, fill, stroke)
          end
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
          document.fonts.subset_fonts!
          update_truetype_lengths(document)
          Eikogram::Pdf::Writer.write(document, output)
          output.string
        end

        # Remove once pdfrb updates Length1 for FontFile2 when subsetting.
        def update_truetype_lengths(document)
          document.pages.pages_root.value.dig(:Resources, :Font)&.each_value do |ref|
            stream = truetype_stream(document, ref)
            next unless stream

            stream.value[:Length1] = stream.decoded_stream.bytesize
          end
        end

        def truetype_stream(document, ref)
          font = document.resolve(ref)
          descriptor = document.resolve(font.value[:FontDescriptor])
          file = descriptor.value[:FontFile2]
          document.resolve(file) if file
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
end
