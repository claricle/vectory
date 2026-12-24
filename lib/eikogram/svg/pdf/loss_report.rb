# frozen_string_literal: true

require "crass"

module Eikogram
  module Svg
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
          "style" => "stylesheet rules are not applied; only inline style and attributes are",
        }.freeze

        UNSUPPORTED_PROPERTIES = {
          "filter" => "filter effects are not drawn",
          "mask" => "masks are not applied",
          "marker" => "markers are not drawn",
          "marker-start" => "markers are not drawn",
          "marker-mid" => "markers are not drawn",
          "marker-end" => "markers are not drawn",
        }.freeze

        # Elements the renderer walks into without drawing them.
        CONTAINERS = %w[g defs].freeze
        # Elements that never draw anything, or whose effect the renderer
        # applies elsewhere (clipPath), so skipping them loses nothing.
        SILENT = %w[defs title desc metadata clipPath].freeze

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

        # Walks the same elements the renderer walks: the root, <g> and <defs>
        # are containers; shapes and <text> are drawn; every other element is
        # skipped by the renderer and so is declared here.
        def scan(root, svg_namespace)
          scan_properties(root)
          scan_children(root, svg_namespace)
        end

        private

        def scan_children(element, svg_namespace)
          element.element_children.each do |child|
            if svg_namespace.call(child)
              scan_properties(child)
              record_skipped(child)
              scan_nested(child, svg_namespace)
            else
              record_foreign(child)
            end
          end
        end

        def scan_nested(element, svg_namespace)
          if CONTAINERS.include?(element.name)
            scan_children(element, svg_namespace)
          elsif element.name == "text"
            scan_spans(element, svg_namespace)
          end
        end

        # Text only draws its own characters and <tspan> descendants.
        def scan_spans(element, svg_namespace)
          element.element_children.each do |child|
            next record_foreign(child) unless svg_namespace.call(child)

            scan_properties(child)
            next scan_spans(child, svg_namespace) if child.name == "tspan"

            record("<#{child.name}>", child["id"], "#{child.name} inside <text> is not rendered")
          end
        end

        def record_foreign(element)
          record("<#{element.name}>", element["id"], "element is not in the SVG namespace")
        end

        def record_skipped(element)
          return if Renderer::DRAWN.include?(element.name) || SILENT.include?(element.name)

          reason = UNSUPPORTED_ELEMENTS[element.name] || "#{element.name} elements are not rendered"
          record("<#{element.name}>", element["id"], reason)
        end

        def scan_properties(element)
          id = element["id"]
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
          # Parse like Paint does, so comments and quoting read the same way.
          Crass.parse_properties(style.to_s).filter_map do |property|
            name = property[:name]&.downcase
            [name, property[:value]] if property[:node] == :property && WATCHED.include?(name)
          end.to_h
        end
      end
    end
  end
end
