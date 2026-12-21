# frozen_string_literal: true

require "image_size"
require "base64"

module Eikogram
  module Svg
    class Png < Image
      def self.default_extension
        "png"
      end

      def self.mimetype
        "image/png"
      end

      attr_reader :warnings

      def initialize(content, initial_path = nil, warnings: [])
        super(content.b, initial_path)
        @warnings = warnings.dup.freeze
      end

      def mime
        self.class.mimetype
      end

      def width
        dimensions.width
      end

      def height
        dimensions.height
      end

      def to_svg
        image_width, image_height = svg_dimensions
        Svg.from_content(<<~SVG)
          <svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" width="#{image_width}" height="#{image_height}" viewBox="0 0 #{image_width} #{image_height}">
            <image width="#{image_width}" height="#{image_height}" xlink:href="data:image/png;base64,#{Base64.strict_encode64(content)}"/>
          </svg>
        SVG
      end

      def to_emf
        to_svg.to_emf
      end

      private

      def svg_dimensions
        info = dimensions
        if %i[png apng].include?(info.format) &&
            info.width.to_i.positive? && info.height.to_i.positive?
          return info.size
        end

        raise ParsingError, "Could not read PNG dimensions"
      rescue ImageSize::FormatError
        raise ParsingError, "Could not read PNG dimensions"
      end

      def dimensions
        @dimensions ||= ImageSize.new(content)
      end
    end
  end
end
