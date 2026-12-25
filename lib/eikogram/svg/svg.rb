# frozen_string_literal: true

require "leptris"

module Eikogram
  module Svg
    class Svg < Vector
      SVG_NS = "http://www.w3.org/2000/svg"

      def self.default_extension
        "svg"
      end

      def self.mimetype
        "image/svg+xml"
      end

      def self.from_node(node)
        if node.elements&.first&.name == "svg"
          return from_content(node.children.to_xml)
        end

        uri = node["src"]
        return Eikogram::Svg::Datauri.new(uri).to_vector if %r{^data:}.match?(uri)

        from_path(uri)
      end

      def initialize(content = nil, initial_path = nil)
        super

        self.content = content
      end

      def to_png(fonts: nil, fallback_fonts: nil, font_manifest: nil, profile: {})
        fonts, fallback_fonts = FontManifest.resolve(
          fonts: fonts, fallback_fonts: fallback_fonts, font_manifest: font_manifest,
        )
        PngRenderer.render(content, profile: profile, fonts: fonts,
                                    fallback_fonts: fallback_fonts)
      end

      def to_pdf(fonts: {})
        Pdf::Renderer.render(content, fonts: fonts)
      end

      def height
        dim_from_attr("height") || dim_from_viewbox(3) || super
      end

      def width
        dim_from_attr("width") || dim_from_viewbox(2) || super
      end

      private

      def svg_root
        doc = Leptris::XML.parse(content)
        doc.at_xpath("//svg:svg", "svg" => SVG_NS) || doc.at_xpath("//svg")
      end

      def dim_from_attr(name)
        value = svg_root&.[](name)
        value&.to_f&.round
      end

      def dim_from_viewbox(index)
        vb = svg_root&.[]("viewBox")
        return nil unless vb

        parts = vb.split
        return nil unless parts.length == 4

        parts[index].to_f.round
      end

      def content=(content)
        SvgInputPolicy.validate!(content)
        # non-root node inserts the xml tag which breaks markup when placed in
        # another xml document
        document = parse_root(content)
        unless document
          raise ParsingError, "Could not parse '#{content&.slice(0, 30)}'"
        end

        @content = document.to_xml
      end

      # Recent Leptris versions recover malformed XML by default; a document
      # the parser had to repair is not a readable SVG (the same guard as
      # SvgClassSuffixer#parse). Returns nil when the content is not readable.
      def parse_root(content)
        doc = Leptris::XML.parse(content)
        return nil if doc.respond_to?(:errors) && !doc.errors.empty?

        doc.root
      rescue Leptris::XML::ParseError
        nil
      end
    end
  end
end
