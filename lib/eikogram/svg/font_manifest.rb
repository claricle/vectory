# frozen_string_literal: true

require "yaml"

module Eikogram
  module Svg
    class FontManifestError < Error; end

    # One set of fonts that a multi-step conversion (EMF -> SVG -> PNG, batch)
    # carries along, so every step renders text with the same faces.
    #
    #   fonts:
    #     Example Sans:
    #       - fonts/ExampleSans-Regular.ttf
    #       - fonts/ExampleSans-Bold.ttf
    #   fallback_fonts:
    #     - fonts/ExampleSymbols.ttf
    #
    # Paths in a YAML file are relative to that file. Every font file must
    # exist when the manifest is built.
    class FontManifest
      # family name => ordered array of face paths
      attr_reader :families
      # ordered array of fallback face paths
      attr_reader :fallbacks

      def self.load(path)
        path = File.expand_path(path)
        unless File.file?(path)
          raise FontManifestError, "Font manifest not found: #{path}"
        end

        data = begin
          YAML.safe_load_file(path, aliases: true)
        rescue Psych::SyntaxError => e
          raise FontManifestError, "Font manifest #{path} is not valid YAML: #{e.message}"
        rescue Psych::Exception => e
          # Valid YAML that safe_load refuses, e.g. a key YAML reads as a
          # Date or Symbol.
          raise FontManifestError, "Font manifest #{path} cannot be read: #{e.message}"
        end
        from_hash(data, base_dir: File.dirname(path))
      end

      def self.from_hash(data, base_dir: Dir.pwd)
        data = {} if data.nil?
        unless data.is_a?(Hash)
          raise FontManifestError, "Font manifest must be a mapping with fonts: and fallback_fonts:"
        end

        data = data.transform_keys(&:to_s)
        new(families: data["fonts"] || {}, fallbacks: data["fallback_fonts"] || [],
            base_dir: base_dir)
      end

      # Resolve the to_png font arguments: either an explicit fonts:/
      # fallback_fonts: pair or one manifest, never both.
      def self.resolve(fonts:, fallback_fonts:, font_manifest:)
        return [fonts || {}, fallback_fonts || []] unless font_manifest

        if fonts || fallback_fonts
          raise ArgumentError, "give font_manifest: or fonts:/fallback_fonts:, not both"
        end

        [font_manifest.fonts, font_manifest.fallback_fonts]
      end

      def initialize(families: {}, fallbacks: [], base_dir: Dir.pwd)
        unless families.is_a?(Hash)
          raise FontManifestError, "fonts: must map family names to font files"
        end

        @families = families.to_h { |family, faces| resolve_family(family, faces, base_dir) }
        @fallbacks = Array(fallbacks).map { |face| resolve_path(face, base_dir) }
      end

      # family => [Svgpng::FontFace], for the renderer's fonts: argument.
      def fonts
        @fonts ||= families.transform_values { |paths| paths.map { |path| face(path) } }
      end

      # ordered [Svgpng::FontFace], for the renderer's fallback_fonts: argument.
      def fallback_fonts
        @fallback_fonts ||= fallbacks.map { |path| face(path) }
      end

      private

      def resolve_family(family, faces, base_dir)
        family = family.to_s
        raise FontManifestError, "fonts: has a blank font family name" if family.strip.empty?

        faces = Array(faces)
        raise FontManifestError, "Font family #{family} has no font files" if faces.empty?

        [family, faces.map { |face| resolve_path(face, base_dir) }]
      end

      def resolve_path(path, base_dir)
        full = File.expand_path(path.to_s, base_dir)
        raise FontManifestError, "Font file not found: #{full}" unless File.file?(full)

        full
      end

      # Same error mapping as the fonts: path: a renderer error (an empty or
      # unreadable face) becomes an Eikogram::Svg::Error subclass.
      def face(path)
        PngRenderer.with_errors do
          Svgpng::FontFace.new(bytes: File.binread(path), source_id: path)
        end
      end
    end
  end
end
