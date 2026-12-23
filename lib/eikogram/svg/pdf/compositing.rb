# frozen_string_literal: true

require "crass"
require_relative "geometry"

module Eikogram
  module Svg
    class Pdf < Vector
      # Internal SVG compositing support. Resources belong to the canvas that
      # invokes them, including canvases nested inside transparency groups.
      class Compositing
        DEFAULTS = { "opacity" => "1", "fill-opacity" => "1",
                     "stroke-opacity" => "1", "clip-path" => "none",
                     "clip-rule" => "nonzero" }.freeze
        INHERITED = %w[fill-opacity stroke-opacity clip-rule].freeze

        class Properties
          attr_reader :values

          def initialize(element, parent = nil)
            inherited = parent ? parent.values : DEFAULTS
            @values = DEFAULTS.merge(inherited.slice(*INHERITED))
            declarations(element).each do |name, value|
              @values[name] = case value.strip
                              when "inherit" then inherited[name]
                              when "initial" then DEFAULTS[name]
                              when "unset" then @values[name]
                              else value.strip
                              end
            end
          end

          def alpha(name)
            match = /\A(#{Geometry::NUMBER})(%)?\z/o.match(@values.fetch(name))
            return 1.0 unless match && match[1].to_f.finite?

            (match[1].to_f / (match[2] ? 100 : 1)).clamp(0, 1)
          end

          private

          def declarations(element)
            values = DEFAULTS.keys.to_h { |name| [name, element[name]] }.compact
            values.merge(inline_style(element["style"].to_s))
          end

          def inline_style(style)
            values = {}
            important = {}
            style_properties(style).each do |property|
              name = property[:name].downcase
              next if important[name] && !property[:important]

              values[name] = property[:value]
              important[name] = property[:important]
            end
            values
          end

          def style_properties(style)
            Crass.parse_properties(style).select do |property|
              property[:node] == :property && DEFAULTS.key?(property[:name].downcase)
            end
          end
        end

        # Eikogram::Pdf::Content::Canvas#polyline, for the stand-in canvases that
        # Geometry#draw writes <polyline> and <polygon> through.
        module Polyline
          def polyline(points, close: false)
            return self if points.empty?

            move_to(*points.first)
            points.drop(1).each { |pos_x, pos_y| line_to(pos_x, pos_y) }
            close_path if close
            self
          end
        end

        # Transform clip coordinates before emitting the PDF path. A cm, q or Q
        # between path segments is not a valid PDF path-construction sequence.
        class ClipGeometry
          include Polyline

          def initialize(canvas)
            @canvas = canvas
            @matrix = Eikogram::Pdf::Content::TransformationMatrix.new
          end

          def concat(*values)
            @matrix = @matrix.multiply(Eikogram::Pdf::Content::TransformationMatrix.new(*values))
          end

          def move_to(pos_x, pos_y)
            @canvas.move_to(*point(pos_x, pos_y))
          end

          def line_to(pos_x, pos_y)
            @canvas.line_to(*point(pos_x, pos_y))
          end

          def curve_to(*values)
            @canvas.curve_to(*values.each_slice(2).flat_map { |pos_x, pos_y| point(pos_x, pos_y) })
          end

          def close_path
            @canvas.close_path
          end

          def rectangle(pos_x, pos_y, width, height)
            return @canvas.rectangle(pos_x, pos_y, width, height) if @matrix.identity?

            move_to(pos_x, pos_y)
            line_to(pos_x + width, pos_y)
            line_to(pos_x + width, pos_y + height)
            line_to(pos_x, pos_y + height)
            close_path
          end

          private

          def point(pos_x, pos_y)
            a, b, c, d, e, f = @matrix.to_a
            [(a * pos_x) + (c * pos_y) + e, (b * pos_x) + (d * pos_y) + f]
          end
        end

        # Geometric bounds exclude stroke and clipping. Cubic extrema, rather
        # than control points, define the objectBoundingBox coordinate system.
        class Bounds
          include Polyline

          def initialize
            @points = []
          end

          def move_to(*point)
            @start = point
            line_to(*point)
          end

          def line_to(*point)
            @current = point
            @points << point
          end

          def close_path
            @current = @start
          end

          def rectangle(pos_x, pos_y, width, height)
            move_to(pos_x, pos_y)
            line_to(pos_x + width, pos_y + height)
            close_path
          end

          def curve_to(*values)
            axes = [@current, *values.each_slice(2).to_a].transpose
            extrema = axes.map { |axis| cubic_bounds(axis) }
            @points.concat(extrema.transpose)
            @current = values.last(2)
          end

          def box
            return if @points.empty?

            xs, ys = @points.transpose
            [xs.min, ys.min, xs.max, ys.max]
          end

          private

          def cubic_bounds(values)
            first, control1, control2, last = values
            differences = [control1 - first, control2 - control1, last - control2]
            times = roots(*differences).select { |time| time.positive? && time < 1 }
            [first, last, *times.map { |time| cubic(values, time) }].minmax
          end

          def roots(first, middle, last)
            quad = first - (2 * middle) + last
            linear = 2 * (middle - first)
            return linear.zero? ? [] : [-first / linear] if quad.zero?

            quadratic_roots(quad, linear, first)
          end

          def quadratic_roots(quad, linear, constant)
            discriminant = (linear * linear) - (4 * quad * constant)
            return [] if discriminant.negative?

            root = Math.sqrt(discriminant)
            [(-linear + root) / (2 * quad), (-linear - root) / (2 * quad)]
          end

          def cubic(values, time)
            # De Casteljau evaluation avoids expanding the cubic coefficients.
            until values.size == 1
              values = values.each_cons(2).map { |left, right| (left * (1 - time)) + (right * time) }
            end
            values.first
          end
        end

        def initialize(root, viewport)
          @root = root
          @viewport = viewport
          @properties = {}
          @clips = {}
          index(root)
        end

        def properties(element)
          @properties[element] ||= Properties.new(element, parent_properties(element))
        end

        def paint(canvas, element)
          state = properties(element)
          fill = state.alpha("fill-opacity")
          stroke = state.alpha("stroke-opacity")
          canvas.compositing_state(ca: fill, CA: stroke) unless fill == 1 && stroke == 1
        end

        def draw(canvas, element)
          mask = clip(canvas, element)
          alpha = properties(element).alpha("opacity")
          return yield canvas if alpha == 1 && !mask

          form = form_canvas(canvas)
          return false unless form
          return false unless yield form

          fields = { ca: alpha, CA: alpha }
          fields[:SMask] = { S: :Alpha, G: mask.stream.ref } if mask
          canvas.compositing_state(**fields)
          invoke(canvas, form)
          true
        end

        private

        def parent_properties(element)
          parent = element.parent
          properties(parent) if parent.respond_to?(:element?) && parent.element?
        end

        def index(element)
          if svg?(element) && element.name == "clipPath" && element["id"]
            @clips[element["id"]] ||= element
          end
          element.element_children.each { |child| index(child) }
        end

        def svg?(element)
          namespace = element.namespace&.href
          namespace == Svg::SVG_NS || (namespace.nil? && @root.namespace.nil?)
        end

        def clip(canvas, element)
          value = properties(element).values["clip-path"]
          match = /\Aurl\(\s*['"]?#([^\s'"()]+)['"]?\s*\)\z/.match(value)
          definition = match && @clips[match[1]]
          return unless definition

          context = clip_context(definition, element)
          return empty_clip(canvas) unless context

          apply_clip(canvas, definition, context)
        end

        # An empty clip region clips everything away (CSS Masking 1, 6.1). W n
        # with no current path is undefined in PDF, so clip to a zero-area path.
        def empty_clip(canvas)
          canvas.rectangle(0, 0, 0, 0)
          canvas.clip
          nil
        end

        def clip_context(definition, element)
          return { viewport: @viewport, matrix: nil } unless definition["clipPathUnits"] == "objectBoundingBox"

          bounds = Bounds.new
          measure(element, [], bounds)
          box = bounds.box
          return unless box

          left, top, right, bottom = box
          return unless right > left && bottom > top

          { viewport: [1, 1], matrix: [right - left, 0, 0, bottom - top, left, top] }
        end

        def measure(element, transforms, bounds)
          return unless svg?(element)

          if Geometry::SHAPES.include?(element.name)
            measure_shape(element, transforms, bounds)
          elsif %w[g svg].include?(element.name)
            element.element_children.each do |child|
              measure(child, [*transforms, child["transform"]], bounds)
            end
          end
        end

        def measure_shape(element, transforms, bounds)
          geometry = ClipGeometry.new(bounds)
          transforms.each { |transform| Geometry.transform(geometry, transform) }
          Geometry.new(geometry, @viewport).draw(element)
        end

        def apply_clip(canvas, definition, context)
          children = clip_children(definition)
          if children.size <= 1
            clip_shapes(canvas, definition, children, context)
            nil
          else
            clip_union(canvas, definition, children, context)
          end
        end

        def clip_children(definition)
          definition.element_children.select do |child|
            svg?(child) && Geometry::SHAPES.include?(child.name)
          end
        end

        def clip_shapes(canvas, definition, children, context)
          drawn = children.map { |child| clip_shape(canvas, definition, child, context) }
          canvas.rectangle(0, 0, 0, 0) unless drawn.any?
          rule = properties(children.first || definition).values["clip-rule"]
          rule == "evenodd" ? canvas.clip_even_odd : canvas.clip
        end

        def clip_shape(canvas, definition, child, context)
          geometry = ClipGeometry.new(canvas)
          geometry.concat(*context[:matrix]) if context[:matrix]
          Geometry.transform(geometry, definition["transform"])
          Geometry.transform(geometry, child["transform"])
          Geometry.new(geometry, context[:viewport]).draw(child)
        end

        # SVG unions clip children even when their winding rules differ. A mask
        # of independently clipped opaque white fills preserves that union;
        # combining their paths under one W* would cut holes in overlaps.
        def clip_union(canvas, definition, children, context)
          mask = form_canvas(canvas)
          return unless mask

          children.each do |child|
            mask.save_graphics_state do
              clip_shapes(mask, definition, [child], context)
              mask.fill_color([:gray, 1])
              left, top, right, bottom = mask.stream.value[:BBox]
              mask.rectangle(left, top, right - left, bottom - top)
              mask.fill
            end
          end
          mask
        end

        def form_canvas(canvas)
          bounds = canvas.visible_bounds
          return unless bounds

          stream = canvas.document.add(
            { Type: :XObject, Subtype: :Form, FormType: 1, BBox: bounds,
              Resources: {}, Group: { S: :Transparency, CS: :DeviceRGB, I: true, K: false } },
            type: Eikogram::Pdf::Model::Cos::Stream,
          )
          Renderer::Canvas.new(stream, document: canvas.document,
                                       page_bounds: canvas.page_bounds, matrix: canvas.matrix)
        end

        def invoke(canvas, form)
          resources = canvas.stream.value[:Resources] ||= {}
          objects = resources[:XObject] ||= {}
          name = :"Group#{objects.size + 1}"
          objects[name] = form.stream.ref
          canvas.invoke_xobject(name)
        end
      end
    end
  end
end
