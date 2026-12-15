# frozen_string_literal: true

require "digest"
require "leptris"
require "pdfrb"
require "stringio"

module Vectory
  class Pdf < Vector
    # Page skeleton only: SVG child elements are not painted yet.
    class Renderer
      POINTS_PER_UNIT = {
        "" => 0.75, "px" => 0.75, "pt" => 1.0, "pc" => 12.0,
        "in" => 72.0, "cm" => 72.0 / 2.54, "mm" => 72.0 / 25.4,
        "q" => 72.0 / 101.6
      }.freeze
      NUMBER = /[+-]?(?:\d+(?:\.\d*)?|\.\d+)(?:[eE][+-]?\d+)?/
      LENGTH = /\A(#{NUMBER})([a-z]*)\z/i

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
        page.canvas.concat(1, 0, 0, -1, 0, height)
        Pdf.from_content(write(document))
      end

      private

      def write(document)
        # Use 128 bits of the SVG hash for both PDF file identifiers. A fresh
        # document has no Info dates; do not introduce clock-dependent metadata.
        identifier = Digest::SHA256.digest(@content)[0, 16]
        document.trailer[:ID] = [identifier, identifier]
        output = StringIO.new("".b)
        document.write(io: output)
        output.string
      end

      def page_size
        root = svg_root
        viewbox = viewbox_dimensions(root["viewBox"])
        %w[width height].each_with_index.map do |name, index|
          # Missing viewport lengths fall back to viewBox units as PDF points.
          value = root[name] ? length_in_points(root[name]) : viewbox&.[](index)
          unless positive_length?(value)
            raise ParsingError, "SVG #{name} must resolve to a positive length"
          end

          value
        end
      end

      def positive_length?(value)
        value&.finite? && value.positive?
      end

      def svg_root
        SvgInputPolicy.validate!(@content)
        root = Leptris::XML.parse(@content).root
        return root if root&.name == "svg"

        raise ParsingError, "PDF rendering requires an SVG root"
      rescue Leptris::XML::ParseError
        raise ParsingError, "Could not parse SVG for PDF rendering"
      end

      def viewbox_dimensions(value)
        return unless value

        parts = value.strip.split(/[\s,]+/).map do |part|
          raise ArgumentError unless /\A#{NUMBER}\z/o.match?(part)

          part.to_f
        end
        raise ArgumentError unless valid_viewbox?(parts)

        parts.last(2)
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
