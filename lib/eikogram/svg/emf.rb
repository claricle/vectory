# frozen_string_literal: true

require "eikogram-emf"
require "eikogram-emfsvg"

module Eikogram
  module Svg
    class Emf < Vector
      def self.default_extension
        "emf"
      end

      def self.all_mimetypes
        [mimetype] + alternative_mimetypes
      end

      def self.mimetype
        "image/emf"
      end

      def self.alternative_mimetypes
        ["application/x-msmetafile"]
      end

      def self.from_node(node)
        uri = node["src"]
        return Eikogram::Svg::Datauri.new(uri).to_vector if %r{^data:}.match?(uri)

        from_path(uri)
      end

      def to_png(fonts: nil, fallback_fonts: nil, font_manifest: nil, profile: {})
        to_svg.to_png(profile: profile, fonts: fonts, fallback_fonts: fallback_fonts,
                      font_manifest: font_manifest)
      end

      def to_pdf(fonts: {})
        to_svg.to_pdf(fonts: fonts)
      end

      def to_svg
        Svg.from_content(Eikogram::Emfsvg.from_bytes(content))
      end

      def to_eps
        to_svg.to_eps
      end

      def to_ps
        to_svg.to_ps
      end

      def height
        bounds = parse_header_bounds
        return super unless bounds

        bounds.bottom - bounds.top
      end

      def width
        bounds = parse_header_bounds
        return super unless bounds

        bounds.right - bounds.left
      end

      private

      def parse_header_bounds
        Eikogram::Emf.parse(content).header.bounds
      rescue StandardError
        nil
      end
    end
  end
end
