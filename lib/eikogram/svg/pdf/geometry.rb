# frozen_string_literal: true

require "strscan"

module Eikogram
  module Svg
    class Pdf < Vector
      # SVG geometry expressed entirely as PDF path operators.
      class Geometry
        SHAPES = %w[rect circle ellipse line polyline polygon path].freeze
        NUMBER = /[+-]?(?:\d+(?:\.\d*)?|\.\d+)(?:[eE][+-]?\d+)?/
        KAPPA = 4 * (Math.sqrt(2) - 1) / 3
        AXES = Ractor.make_shareable([[1, 0], [0, 1], [-1, 0], [0, -1]])
        UNITS = { "" => 1, "px" => 1, "pt" => 4.0 / 3, "pc" => 16,
                  "in" => 96, "cm" => 96 / 2.54, "mm" => 96 / 25.4,
                  "q" => 96 / 101.6 }.freeze

        # Attributes whose percentages resolve against the viewport width (0)
        # or height (1); any other length uses the normalized diagonal.
        AXIS = { "x" => 0, "cx" => 0, "x1" => 0, "x2" => 0, "width" => 0, "rx" => 0,
                 "y" => 1, "cy" => 1, "y1" => 1, "y2" => 1, "height" => 1, "ry" => 1 }.freeze

        # A percentage needs +reference+, the viewport extent it is relative to.
        def self.length(value, reference = nil)
          match = /\A(#{NUMBER})([a-z]*|%)\z/io.match(value.to_s.strip)
          factor = match && unit_factor(match[2].downcase, reference)
          number = match && match[1].to_f
          unless factor && number.finite?
            raise ParsingError, "Unsupported SVG length: #{value.inspect}"
          end

          number * factor
        end

        def self.transform(canvas, value)
          Transform.new(canvas).apply(value) if value
        end

        # Exact axis vectors keep quarter turns and arc joins on their axes.
        def self.unit_vector(radians)
          quarter = Math::PI / 2
          turns = (radians / quarter).round
          return AXES[turns % 4] if radians == turns * quarter

          [Math.cos(radians), Math.sin(radians)]
        end

        def self.unit_factor(unit, reference)
          return UNITS[unit] unless unit == "%"

          reference && (reference / 100.0)
        end

        # SVG 2, 8.9: sqrt((width^2 + height^2) / 2).
        def self.diagonal(size)
          Math.sqrt(size.sum { |extent| extent**2 } / 2.0)
        end

        # +viewport+ is the [width, height] that percentages resolve against.
        def initialize(canvas, viewport)
          @canvas = canvas
          @viewport = viewport
        end

        def draw(element)
          case element.name
          when "rect" then rectangle(element)
          when "circle", "ellipse" then ellipse(element)
          when "line"
            @canvas.move_to(*coordinates(element, "x1", "y1"))
            @canvas.line_to(*coordinates(element, "x2", "y2"))
          when "polyline", "polygon" then polygon(element)
          when "path" then Path.new(@canvas).draw(element["d"].to_s)
          end
        end

        private

        def coordinates(element, *names)
          names.map { |name| Geometry.length(element[name] || "0", reference(name)) }
        end

        def reference(name)
          index = AXIS[name]
          index ? @viewport[index] : Geometry.diagonal(@viewport)
        end

        def rectangle(element)
          origin = coordinates(element, "x", "y")
          size = coordinates(element, "width", "height")
          return false unless size.all?(&:positive?)

          radii = rectangle_radii(element, size)
          if radii.any?(&:zero?)
            @canvas.rectangle(*origin, *size)
          else
            rounded_rectangle(origin, size, radii)
          end
        end

        def rectangle_radii(element, size)
          rx, ry = %w[rx ry].map { |name| rectangle_radius(element, name) }
          # Copy the resolved length before clamping: percentages on the other
          # axis must not reinterpret a missing or auto radius.
          rx ||= ry || 0
          ry ||= rx
          [rx, ry].zip(size).map do |radius, limit|
            radius.clamp(0, limit / 2)
          end
        end

        def rectangle_radius(element, name)
          value = element[name]&.strip
          return if value.nil? || value == "auto"

          radius = Geometry.length(value, reference(name))
          radius unless radius.negative?
        end

        def rounded_rectangle(origin, size, radii)
          corners = rectangle_centers(origin, size, radii)
          @canvas.move_to(origin[0] + radii[0], origin[1])
          corners.each_with_index do |center, index|
            EllipseCurve.new(@canvas, center, radii).quarter((index + 3) % 4, :line_to)
          end
          @canvas.close_path
        end

        def rectangle_centers(origin, size, radii)
          left, top = origin.zip(radii).map { |value, radius| value + radius }
          right, bottom = origin.zip(size, radii).map { |value, extent, radius| value + extent - radius }
          [[right, top], [right, bottom], [left, bottom], [left, top]]
        end

        def ellipse(element)
          center = coordinates(element, "cx", "cy")
          names = element.name == "circle" ? %w[r r] : %w[rx ry]
          radii = coordinates(element, *names)
          return false unless radii.all?(&:positive?)

          curve = EllipseCurve.new(@canvas, center, radii)
          4.times { |index| curve.quarter(index, index.zero? ? :move_to : nil) }
          @canvas.close_path
        end

        def polygon(element)
          values = Numbers.new(element["points"].to_s).all
          raise ParsingError, "SVG points require coordinate pairs" if values.size.odd?
          return false if values.empty?

          @canvas.polyline(values.each_slice(2).to_a, close: element.name == "polygon")
        end

        # Unit-circle cubics avoid trigonometric noise at quarter-turn endpoints.
        class EllipseCurve
          QUARTERS = Ractor.make_shareable(
            [
              [[1, 0], [1, KAPPA], [KAPPA, 1], [0, 1]],
              [[0, 1], [-KAPPA, 1], [-1, KAPPA], [-1, 0]],
              [[-1, 0], [-1, -KAPPA], [-KAPPA, -1], [0, -1]],
              [[0, -1], [KAPPA, -1], [1, -KAPPA], [1, 0]],
            ],
          )

          def initialize(canvas, center, radii)
            @canvas = canvas
            @center = center
            @radii = radii
          end

          def quarter(index, operator)
            points = QUARTERS[index].map { |point| map_point(point) }
            start = points.shift
            @canvas.public_send(operator, *start) if operator
            @canvas.curve_to(*points.flatten)
          end

          private

          def map_point(point)
            point.zip(@center, @radii).map { |value, center, radius| center + (value * radius) }
          end
        end

        # Scan numbers lazily so arc flags can consume a single character even
        # when SVG omits separators between flags and the endpoint.
        class Numbers
          def initialize(value)
            @scanner = StringScanner.new(value)
          end

          def scan(pattern)
            @scanner.skip(/[\s,]*/)
            @scanner.scan(pattern)
          end

          def done?
            @scanner.skip(/[\s,]*/)
            @scanner.eos?
          end

          def number(flag: false)
            token = scan(flag ? /[01]/ : NUMBER)
            value = token&.to_f
            raise ParsingError, "Invalid SVG numeric data" unless value&.finite?

            value
          end

          def all
            values = []
            values << number until done?
            values
          end
        end

        class Path
          ARITY = { "M" => 2, "L" => 2, "H" => 1, "V" => 1, "C" => 6,
                    "S" => 4, "Q" => 4, "T" => 2, "A" => 7, "Z" => 0 }.freeze

          COMMANDS = { "M" => :move, "L" => :straight, "H" => :horizontal,
                       "V" => :vertical, "C" => :cubic, "S" => :cubic,
                       "Q" => :quadratic, "T" => :quadratic,
                       "A" => :arc, "Z" => :close }.freeze

          def initialize(canvas)
            @canvas = canvas
            @point = [0, 0]
            @start = [0, 0]
          end

          def draw(data)
            tokens = Numbers.new(data)
            command = nil
            until tokens.done?
              command = tokens.scan(/[MLHVCSQTAZmlhvcsqtaz]/) || command
              validate_command(command)
              segment(command, tokens)
              command = implicit_command(command)
            end
            @previous
          end

          private

          def segment(command, tokens)
            @relative = command == command.downcase
            execute(command.upcase, arguments(tokens, command.upcase))
            @previous = command.upcase
          end

          def validate_command(command)
            unless command && (@previous || command.upcase == "M")
              raise ParsingError, "SVG path must begin with moveto and contain valid commands"
            end
          end

          def arguments(tokens, command)
            Array.new(ARITY.fetch(command)) do |index|
              tokens.number(flag: command == "A" && (3..4).cover?(index))
            end
          end

          def implicit_command(command)
            case command
            when "M" then "L"
            when "m" then "l"
            when "Z", "z" then nil
            else command
            end
          end

          def absolute(pair)
            pair.each_with_index.map { |value, index| value + (@relative ? @point[index] : 0) }
          end

          def reflection(control, commands)
            return @point unless commands.include?(@previous)

            @point.zip(control).map { |point, previous| (2 * point) - previous }
          end

          def execute(command, values)
            send(COMMANDS.fetch(command), values, command)
          end

          def move(values, _command)
            @point = absolute(values)
            @start = @point
            @canvas.move_to(*@point)
          end

          def straight(values, _command)
            line(absolute(values))
          end

          def horizontal(values, _command)
            line([absolute([values[0], 0])[0], @point[1]])
          end

          def vertical(values, _command)
            line([@point[0], absolute([0, values[0]])[1]])
          end

          def close(_values, _command)
            @canvas.close_path
            @point = @start
          end

          def line(point)
            @canvas.line_to(*point)
            @point = point
          end

          def cubic(values, command)
            points = values.each_slice(2).map { |pair| absolute(pair) }
            points.unshift(reflection(@cubic, %w[C S])) if command == "S"
            @canvas.curve_to(*points.flatten)
            @cubic = points[1]
            @point = points[2]
          end

          def quadratic(values, command)
            points = values.each_slice(2).map { |pair| absolute(pair) }
            points.unshift(reflection(@quadratic, %w[Q T])) if command == "T"
            control, endpoint = points
            first = quadratic_control(@point, control)
            last = quadratic_control(endpoint, control)
            @canvas.curve_to(*first, *last, *endpoint)
            @quadratic = control
            @point = endpoint
          end

          def quadratic_control(point, control)
            point.zip(control).map { |start, finish| start + ((finish - start) * 2.0 / 3) }
          end

          def arc(values, _command)
            endpoint = absolute(values.last(2))
            Arc.new(@canvas, @point, endpoint, values.first(5)).draw
            @point = endpoint
          end
        end

        # Endpoint-to-center conversion follows SVG implementation notes B.2.
        # Split at quarter turns; each segment uses tangent-matched cubic controls.
        class Arc
          def initialize(canvas, start, finish, parameters)
            @canvas = canvas
            @start = start
            @finish = finish
            rx, ry, rotation, @large, @sweep = parameters
            @rx = rx.abs
            @ry = ry.abs
            @cos, @sin = Geometry.unit_vector(rotation * (Math::PI / 180))
          end

          def draw
            return if @start == @finish
            return @canvas.line_to(*@finish) if @rx.zero? || @ry.zero?

            parameters = center_parameters
            unless parameters.flatten.all?(&:finite?)
              raise ParsingError, "SVG arc parameters are out of range"
            end

            draw_segments(*parameters)
          end

          private

          def draw_segments(center, angle, span)
            count = (span.abs / (Math::PI / 2)).ceil
            step = span / count
            count.times do |index|
              segment(center, angle + (index * step), step, index == count - 1)
            end
          end

          def center_parameters
            point = transformed_start
            correct_radii(point)
            unit = [point[0] / @rx, point[1] / @ry]
            center = local_center(unit)
            angle, span = angles(unit, center)
            [global_center(center), angle, span]
          end

          def angles(unit, center)
            angle = vector_angle(unit, center)
            ending = vector_angle(unit.map(&:-@), center)
            span = (ending - angle) % (2 * Math::PI)
            span -= 2 * Math::PI if @sweep.zero?
            [angle, span]
          end

          def transformed_start
            dx, dy = @start.zip(@finish).map { |start, finish| (start - finish) / 2.0 }
            [(@cos * dx) + (@sin * dy), (-@sin * dx) + (@cos * dy)]
          end

          def correct_radii(point)
            scale = Math.hypot(point[0] / @rx, point[1] / @ry)
            return unless scale > 1

            @rx *= scale
            @ry *= scale
          end

          def local_center(unit)
            distance = unit.sum { |value| value**2 }
            factor = Math.sqrt([0, (1 - distance) / distance].max)
            factor = -factor if @large == @sweep
            [factor * unit[1], -factor * unit[0]]
          end

          def vector_angle(point, center)
            Math.atan2(point[1] - center[1], point[0] - center[0])
          end

          def global_center(center)
            map_point(center[0] * @rx, center[1] * @ry).zip(@start, @finish).map do |offset, start, finish|
              offset + ((start + finish) / 2.0)
            end
          end

          def map_point(pos_x, pos_y)
            [(@cos * pos_x) - (@sin * pos_y), (@sin * pos_x) + (@cos * pos_y)]
          end

          def ellipse_point(center, angle, tangent = 0)
            cos, sin = Geometry.unit_vector(angle)
            x = @rx * (cos - (tangent * sin))
            y = @ry * (sin + (tangent * cos))
            map_point(x, y).zip(center).map { |value, offset| value + offset }
          end

          def segment(center, angle, step, last)
            tangent = 4.0 / 3 * Math.tan(step / 4)
            first = ellipse_point(center, angle, tangent)
            second = ellipse_point(center, angle + step, -tangent)
            endpoint = last ? @finish : ellipse_point(center, angle + step)
            @canvas.curve_to(*first, *second, *endpoint)
          end
        end

        class Transform
          ARITIES = Ractor.make_shareable(
            { "matrix" => [6], "translate" => [1, 2], "scale" => [1, 2],
              "rotate" => [1, 3], "skewX" => [1], "skewY" => [1] },
          )

          OPERATIONS = { "matrix" => :matrix, "translate" => :translate,
                         "scale" => :scale, "rotate" => :rotate,
                         "skewX" => :skew_x, "skewY" => :skew_y }.freeze

          def initialize(canvas)
            @canvas = canvas
          end

          def apply(value)
            scanner = StringScanner.new(value)
            until scanner.eos?
              scanner.skip(/[\s,]*/)
              break if scanner.eos?

              name, numbers = read_transform(scanner)
              send(OPERATIONS.fetch(name), numbers)
            end
          end

          private

          def read_transform(scanner)
            name = scanner.scan(/[a-zA-Z]+/)
            scanner.skip(/\s*/)
            args = scanner.scan(/\([^()]*\)/)
            raise ParsingError, "Invalid SVG transform" unless args && ARITIES.key?(name)

            numbers = Numbers.new(args[1...-1]).all
            unless ARITIES[name].include?(numbers.size)
              raise ParsingError, "Invalid SVG #{name} transform arguments"
            end

            [name, numbers]
          end

          def matrix(values)
            @canvas.concat(*values)
          end

          def translate(values)
            @canvas.concat(1, 0, 0, 1, values[0], values[1] || 0)
          end

          def scale(values)
            @canvas.concat(values[0], 0, 0, values[1] || values[0], 0, 0)
          end

          def skew_x(values)
            @canvas.concat(1, 0, tangent(values[0]), 1, 0, 0)
          end

          def skew_y(values)
            @canvas.concat(1, tangent(values[0]), 0, 1, 0, 0)
          end

          def tangent(angle)
            Math.tan(angle * Math::PI / 180)
          end

          def rotate(values)
            angle, cx, cy = values
            @canvas.concat(1, 0, 0, 1, cx, cy) if cx
            cos, sin = Geometry.unit_vector((angle % 360) * (Math::PI / 180))
            @canvas.concat(cos, sin, -sin, cos, 0, 0)
            @canvas.concat(1, 0, 0, 1, -cx, -cy) if cx
          end
        end
      end
    end
  end
end
