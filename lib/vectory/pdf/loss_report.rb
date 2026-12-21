# frozen_string_literal: true

module Vectory
  class Pdf < Vector
    # The SVG constructs a PDF rendering leaves out. The renderer draws
    # everything else, so each skipped element or attribute is declared here
    # with its element id and a reason instead of being dropped silently.
    class LossReport
      include Enumerable

      Loss = Struct.new(:construct, :id, :reason)

      UNSUPPORTED_ELEMENTS = {
        "filter" => "filter effects are not drawn",
        "mask" => "masks are not applied",
        "pattern" => "pattern paint servers are not drawn",
        "linearGradient" => "gradients are not drawn",
        "radialGradient" => "gradients are not drawn",
        "marker" => "markers are not drawn",
        "image" => "embedded images are not drawn",
      }.freeze

      UNSUPPORTED_PROPERTIES = {
        "filter" => "filter effects are not drawn",
        "mask" => "masks are not applied",
        "marker" => "markers are not drawn",
        "marker-start" => "markers are not drawn",
        "marker-mid" => "markers are not drawn",
        "marker-end" => "markers are not drawn",
      }.freeze

      PAINT_PROPERTIES = %w[fill stroke].freeze
      WATCHED = (UNSUPPORTED_PROPERTIES.keys + PAINT_PROPERTIES).freeze
      PAINT_REASON = "paint servers (gradients, patterns) are not drawn; " \
                     "the fallback color or none is used"

      def self.scan(root, svg_namespace)
        report = new
        report.scan(root, svg_namespace)
        report
      end

      def initialize
        @losses = []
      end

      def each(&block)
        @losses.each(&block)
      end

      def record(construct, id, reason)
        @losses << Loss.new(construct, id, reason).freeze
      end

      def empty?
        @losses.empty?
      end

      def ids
        filter_map(&:id)
      end

      def scan(element, svg_namespace)
        return unless svg_namespace.call(element)

        scan_element(element)
        element.element_children.each { |child| scan(child, svg_namespace) }
      end

      private

      def scan_element(element)
        id = element["id"]
        if (reason = UNSUPPORTED_ELEMENTS[element.name])
          record("<#{element.name}>", id, reason)
        end
        properties(element).each do |name, value|
          scan_property(name, value, id)
        end
      end

      def scan_property(name, value, id)
        if (reason = UNSUPPORTED_PROPERTIES[name])
          record(name, id, reason) unless value.strip.casecmp?("none")
        elsif PAINT_PROPERTIES.include?(name) && value.strip.downcase.start_with?("url(")
          record(name, id, PAINT_REASON)
        end
      end

      # Presentation attributes, overridden by the inline style declarations.
      def properties(element)
        values = WATCHED.to_h { |name| [name, element[name]] }.compact
        values.merge(style_declarations(element["style"]))
      end

      def style_declarations(style)
        style.to_s.split(";").filter_map do |declaration|
          name, value = declaration.split(":", 2)
          [name.strip.downcase, value] if value && WATCHED.include?(name.strip.downcase)
        end.to_h
      end
    end
  end
end
