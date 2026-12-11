# frozen_string_literal: true

require "image_size"
require "base64"

module Vectory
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
      Svg.from_content(<<~SVG)
        <svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" width="#{width}" height="#{height}" viewBox="0 0 #{width} #{height}">
          <image width="#{width}" height="#{height}" xlink:href="data:image/png;base64,#{Base64.strict_encode64(content)}"/>
        </svg>
      SVG
    end

    def to_emf
      to_svg.to_emf
    end

    private

    def dimensions
      @dimensions ||= ImageSize.new(content)
    end
  end
end
