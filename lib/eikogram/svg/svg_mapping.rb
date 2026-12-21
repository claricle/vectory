# frozen_string_literal: true

require "leptris"

module Eikogram
  module Svg
    # Processes SVG mapping in XML documents.
    #
    # SvgMapping integrates SVG content into XML documents by:
    # - Extracting SVG from image tags or inline <svg> elements
    # - Processing <target> elements to build link mappings
    # - Applying ID suffixes for uniqueness in multi-document scenarios
    # - Simplifying svgmap structure for final output
    #
    # The document is processed on a leptris tree: pass XML content, or any
    # document object responding to #to_xml (serialized once on entry).
    # #call returns the processed Leptris document; callers working on
    # their own DOM (e.g. Nokogiri) re-serialize and graft the result back.
    #
    # == ID Suffixing
    #
    # SVG IDs are suffixed in two stages to ensure uniqueness:
    #
    # 1. **ID suffix** (optional) - Derived from document/container identity
    #    Provides cross-document uniqueness (e.g., <id>_ISO_17301-1_2016)
    #
    # 2. **Index suffix** - Derived from svgmap position in document
    #    Provides multi-svgmap uniqueness (e.g., <id>_000000000)
    #
    # Final ID: <original_id><id_suffix><index_suffix>
    # Example: fig1_ISO_17301-1_2016_000000000
    #
    # @example Basic usage
    #   xml_string = Eikogram::Svg::SvgMapping.from_path("doc.xml").to_xml
    #
    # @example With ID suffix for multi-document uniqueness
    #   mapping = Eikogram::Svg::SvgMapping.new(doc, "", id_suffix: "_ISO_17301-1_2016")
    #   xml_string = mapping.call.to_xml
    #
    class SvgMapping
      # Namespace helper for XML namespace handling
      class Namespace
        # @param xmldoc [Leptris::XML::Document] The XML document
        def initialize(xmldoc)
          @namespace = xmldoc.root.namespace
        end

        # Converts XPath to use document namespace
        # @param path [String] The XPath expression
        # @return [String] XPath with namespace prefixes
        def ns(path)
          return path if @namespace.nil?

          path.gsub(%r{/([a-zA-z])}, "/xmlns:\\1")
            .gsub(%r{::([a-zA-z])}, "::xmlns:\\1")
            .gsub(%r{\[([a-zA-z][a-z0-9A-Z@/]* ?=)}, "[xmlns:\\1")
            .gsub(%r{\[([a-zA-z][a-z0-9A-Z@/]*\])}, "[xmlns:\\1")
        end
      end

      SVG_NS = "http://www.w3.org/2000/svg".freeze
      private_constant :SVG_NS

      # XPath to remove processing instructions during SVG processing
      PROCESSING_XPATH =
        "processing-instruction()|.//processing-instruction()".freeze
      private_constant :PROCESSING_XPATH

      # Creates an SvgMapping from an XML file path.
      #
      # @param path [String] Path to the XML file
      # @return [Eikogram::Svg::SvgMapping] New mapping instance
      def self.from_path(path)
        new(File.read(path))
      end

      # Creates an SvgMapping from an XML string.
      #
      # @param xml [String] XML content
      # @return [Eikogram::Svg::SvgMapping] New mapping instance
      def self.from_xml(xml)
        new(xml)
      end

      # Initializes a new SvgMapping processor.
      #
      # @param doc [String, #to_xml] XML content, or a document object
      #   (serialized once on entry)
      # @param local_directory [String] Directory for resolving relative file paths
      # @param id_suffix [String, nil] Optional suffix derived from document/container
      #   identity. Applied before the index suffix to provide cross-document
      #   uniqueness. Example: "_ISO_17301-1_2016"
      def initialize(doc, local_directory = "", id_suffix: nil)
        @caller_doc = doc unless doc.is_a?(String)
        xml = doc.respond_to?(:to_xml) ? doc.to_xml : doc
        @doc = Leptris::XML.parse(xml)
        @local_directory = local_directory
        @id_suffix = id_suffix
      end

      # Processes all svgmap elements in the document.
      #
      # @return [Leptris::XML::Document] The processed document
      def call
        @namespace = Namespace.new(@doc)

        @doc.xpath(@namespace.ns("//svgmap")).each_with_index do |svgmap, index|
          process_svgmap(svgmap, index)
        end

        write_back_to_caller_doc

        @doc
      end

      # Processes and returns XML string.
      #
      # @return [String] XML representation of processed document
      def to_xml
        call.to_xml
      end

      private

      # Writes the processed document back into a caller-supplied document
      # object, restoring the pre-0.13 contract: metanorma-standoc's
      # svgmap_cleanup passes its live document and relies on SvgMapping to
      # update it in place (its return value is discarded), so without this
      # write-back svgmap hotspots keep their unremapped hrefs (issue #84).
      #
      # The write-back runs through the caller's own XML library, which is
      # already loaded in the caller's process; no dependency is added.
      # Callers on the 0.13 return-value contract are unaffected: #call
      # still returns the processed Leptris document.
      #
      # @return [void]
      def write_back_to_caller_doc
        return unless @caller_doc

        reparsed = reparse_for_caller_doc
        return unless reparsed

        write_back_root(reparsed)
      end

      # Moves the reparsed document's children under the caller document's
      # root, the same graft metanorma-standoc applies when it adopts the
      # return-value contract.
      #
      # @param reparsed [Object] The processed XML reparsed by the caller's
      #   XML library
      # @return [void]
      def write_back_root(reparsed)
        root = caller_doc_root
        return unless root

        root.children.each(&:remove)
        reparsed.root.children.each { |n| root << n }
      end

      # Returns the caller document's root, if its type exposes one.
      #
      # @return [Object, nil]
      def caller_doc_root
        @caller_doc.respond_to?(:root) ? @caller_doc.root : nil
      end

      # Reparses the processed XML with the caller's own XML library.
      #
      # @return [Object, nil] The reparsed document, or nil if the caller's
      #   document object is of an unrecognized type
      def reparse_for_caller_doc
        if defined?(Moxml::Node) && @caller_doc.is_a?(Moxml::Node)
          Moxml.new.parse(@doc.to_xml)
        elsif defined?(Nokogiri::XML::Node) &&
            @caller_doc.is_a?(Nokogiri::XML::Node)
          Nokogiri::XML(@doc.to_xml)
        end
      end

      # Processes a single svgmap element.
      #
      # @param svgmap [Leptris::XML::Element] The svgmap element to process
      # @param index [Integer] Position of this svgmap in the document (0-indexed)
      def process_svgmap(svgmap, index)
        image = extract_image_tag(svgmap)
        return unless image

        content = generate_content(image, svgmap, index)
        return unless content

        image.replace(content)

        simplify_svgmap(svgmap)
      end

      # Extracts the image element (SVG inline or image with src) from svgmap.
      #
      # @param svgmap [Leptris::XML::Element] The svgmap element
      # @return [Leptris::XML::Element, nil] The image/svg element or nil
      def extract_image_tag(svgmap)
        image = svgmap.at_xpath(@namespace.ns(".//image"))
        return image if image && image["src"] && !image["src"].empty?

        svgmap.at_xpath(".//m:svg", "m" => SVG_NS)
      end

      # Generates processed SVG content for an svgmap.
      #
      # @param image [Leptris::XML::Element] The image/svg element
      # @param svgmap [Leptris::XML::Element] The parent svgmap element
      # @param index [Integer] Index suffix to apply
      # @return [String, nil] Processed SVG content or nil if invalid
      def generate_content(image, svgmap, index)
        document = build_svg_document(image)
        return unless document

        links_map = from_targets_to_links_map(svgmap)
        # Pass nil for id_suffix here; it's already handled in SvgDocument.namespace
        document.namespace(index, links_map, PROCESSING_XPATH, id_suffix: @id_suffix)

        document.content
      end

      # Builds an SvgDocument from an image element.
      #
      # @param image [Leptris::XML::Element] The image element
      # @return [Eikogram::Svg::SvgDocument, nil] The SVG document or nil if invalid
      def build_svg_document(image)
        vector = build_vector(image)
        return unless vector

        SvgDocument.new(vector.content)
      end

      # Builds a Vector from an image element.
      #
      # @param image [Leptris::XML::Element] The image element
      # @return [Eikogram::Svg::Vector, nil] The vector or nil if invalid
      def build_vector(image)
        return Eikogram::Svg::Svg.from_content(image.to_xml) if image.name == "svg"

        return unless image.name == "image"

        src = image["src"]
        return Eikogram::Svg::Datauri.new(src).to_vector if /^data:/.match?(src)

        path = @local_directory.empty? ? src : File.join(@local_directory, src)
        return unless File.exist?(path)

        Eikogram::Svg::Svg.from_path(path)
      end

      # Builds a mapping from target hrefs to their link targets.
      #
      # @param svgmap [Leptris::XML::Element] The svgmap element
      # @return [Hash{String => String}] Mapping of href to target
      def from_targets_to_links_map(svgmap)
        targets = svgmap.xpath(@namespace.ns("./target"))
        targets.each_with_object({}) do |target_tag, m|
          target = link_target(target_tag)
          next unless target

          href = File.expand_path(target_tag["href"])
          m[href] = target

          target_tag.remove
        end
      end

      # Extracts link target from a target element.
      #
      # @param target_tag [Leptris::XML::Element] The target element
      # @return [String, nil] The link target or nil
      def link_target(target_tag)
        xref = target_tag.at_xpath(@namespace.ns("./xref"))
        return "##{xref['target']}" if xref

        link = target_tag.at_xpath(@namespace.ns("./link"))
        return unless link

        link["target"]
      end

      # Simplifies svgmap after processing.
      # Removes svgmap wrapper if no more target elements with eref.
      #
      # @param svgmap [Leptris::XML::Element] The svgmap element
      def simplify_svgmap(svgmap)
        return if svgmap.at_xpath(@namespace.ns("./target/eref"))

        svgmap.replace(svgmap.at_xpath(@namespace.ns("./figure")))
      end
    end
  end
end
