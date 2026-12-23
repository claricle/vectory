# frozen_string_literal: true

module Eikogram
  module Svg
    # Converts command-line PNG options into the renderer's public values.
    class PngOptions
      PNG_ONLY = %w[fallback_font font_manifest width height scale background].freeze

      def self.validate_format!(options)
        validate_manifest_exclusive!(options)
        return if options[:format] == "png"
        if PNG_ONLY.any? { |name| options.key?(name) }
          raise ConversionError, "Fallback fonts and render-profile options require PNG output"
        end
        if options.key?("font") && options[:format] != "pdf"
          raise ConversionError, "Explicit fonts require PNG output or PDF output"
        end
      end

      def self.validate_manifest_exclusive!(options)
        return unless options.key?("font_manifest")
        return unless options.key?("font") || options.key?("fallback_font")

        raise ConversionError, "--font-manifest cannot be combined with --font or --fallback-font"
      end

      def initialize(options)
        @options = options
      end

      def keywords
        PngRenderer.with_errors do
          { profile: profile, fonts: fonts, fallback_fonts: fallback_fonts }
        end
      end

      def pdf_fonts
        return {} unless @options[:font]

        PngRenderer.with_errors { fonts }
      end

      private

      def profile
        %w[width height scale background].each_with_object({}) do |name, values|
          next unless @options.key?(name)

          values[name.to_sym] = profile_value(name, @options[name])
        end
      end

      def profile_value(name, value)
        case name
        when "width", "height" then Integer(value, 10)
        else value
        end
      rescue ArgumentError, TypeError
        raise RenderProfileError, "Invalid PNG #{name}: #{value}"
      end

      def manifest
        return unless @options[:font_manifest]

        @manifest ||= begin
          FontManifest.load(@options[:font_manifest])
        rescue FontManifestError => e
          raise FontError, e.message
        end
      end

      def fonts
        return manifest.fonts if manifest

        Array(@options[:font]).each_with_object({}) do |assignment, families|
          family, face = font_face(assignment)
          (families[family] ||= []) << face
        end
      end

      def fallback_fonts
        return manifest.fallback_fonts if manifest

        Array(@options[:fallback_font]).map do |assignment|
          _family, face = font_face(assignment)
          face
        end
      end

      def font_face(assignment)
        family, path = assignment.split("=", 2)
        if family.nil? || family.strip.empty? || path.nil? || path.empty?
          raise FontError, "Font option must be FAMILY=PATH"
        end

        [family, Svgpng::FontFace.new(bytes: File.binread(path), source_id: path, family: family)]
      rescue ::SystemCallError, IOError => e
        raise Eikogram::Svg::SystemCallError, "Cannot read font: #{e.message}"
      end
    end
  end
end
