# frozen_string_literal: true

require "crass"
require_relative "geometry"

module Eikogram
  module Svg
    class Pdf < Vector
      # Inherited SVG presentation properties and their PDF paint operators.
      class Paint
        DEFAULTS = {
          "fill" => "black", "stroke" => "none", "color" => "black",
          "fill-rule" => "nonzero", "stroke-width" => "1",
          "stroke-linecap" => "butt", "stroke-linejoin" => "miter",
          "stroke-miterlimit" => "4", "stroke-dasharray" => "none",
          "stroke-dashoffset" => "0"
        }.freeze
        CAPS = { "butt" => 0, "round" => 1, "square" => 2 }.freeze
        JOINS = { "miter" => 0, "round" => 1, "bevel" => 2 }.freeze
        NO_PAINT = %w[none transparent].freeze
        NAMED_COLORS = {
          "aliceblue" => "f0f8ff", "antiquewhite" => "faebd7", "aqua" => "00ffff",
          "aquamarine" => "7fffd4", "azure" => "f0ffff", "beige" => "f5f5dc",
          "bisque" => "ffe4c4", "black" => "000000", "blanchedalmond" => "ffebcd",
          "blue" => "0000ff", "blueviolet" => "8a2be2", "brown" => "a52a2a",
          "burlywood" => "deb887", "cadetblue" => "5f9ea0", "chartreuse" => "7fff00",
          "chocolate" => "d2691e", "coral" => "ff7f50", "cornflowerblue" => "6495ed",
          "cornsilk" => "fff8dc", "crimson" => "dc143c", "cyan" => "00ffff",
          "darkblue" => "00008b", "darkcyan" => "008b8b", "darkgoldenrod" => "b8860b",
          "darkgray" => "a9a9a9", "darkgreen" => "006400", "darkgrey" => "a9a9a9",
          "darkkhaki" => "bdb76b", "darkmagenta" => "8b008b", "darkolivegreen" => "556b2f",
          "darkorange" => "ff8c00", "darkorchid" => "9932cc", "darkred" => "8b0000",
          "darksalmon" => "e9967a", "darkseagreen" => "8fbc8f", "darkslateblue" => "483d8b",
          "darkslategray" => "2f4f4f", "darkslategrey" => "2f4f4f", "darkturquoise" => "00ced1",
          "darkviolet" => "9400d3", "deeppink" => "ff1493", "deepskyblue" => "00bfff",
          "dimgray" => "696969", "dimgrey" => "696969", "dodgerblue" => "1e90ff",
          "firebrick" => "b22222", "floralwhite" => "fffaf0", "forestgreen" => "228b22",
          "fuchsia" => "ff00ff", "gainsboro" => "dcdcdc", "ghostwhite" => "f8f8ff",
          "gold" => "ffd700", "goldenrod" => "daa520", "gray" => "808080",
          "green" => "008000", "greenyellow" => "adff2f", "grey" => "808080",
          "honeydew" => "f0fff0", "hotpink" => "ff69b4", "indianred" => "cd5c5c",
          "indigo" => "4b0082", "ivory" => "fffff0", "khaki" => "f0e68c",
          "lavender" => "e6e6fa", "lavenderblush" => "fff0f5", "lawngreen" => "7cfc00",
          "lemonchiffon" => "fffacd", "lightblue" => "add8e6", "lightcoral" => "f08080",
          "lightcyan" => "e0ffff", "lightgoldenrodyellow" => "fafad2", "lightgray" => "d3d3d3",
          "lightgreen" => "90ee90", "lightgrey" => "d3d3d3", "lightpink" => "ffb6c1",
          "lightsalmon" => "ffa07a", "lightseagreen" => "20b2aa", "lightskyblue" => "87cefa",
          "lightslategray" => "778899", "lightslategrey" => "778899", "lightsteelblue" => "b0c4de",
          "lightyellow" => "ffffe0", "lime" => "00ff00", "limegreen" => "32cd32",
          "linen" => "faf0e6", "magenta" => "ff00ff", "maroon" => "800000",
          "mediumaquamarine" => "66cdaa", "mediumblue" => "0000cd", "mediumorchid" => "ba55d3",
          "mediumpurple" => "9370db", "mediumseagreen" => "3cb371", "mediumslateblue" => "7b68ee",
          "mediumspringgreen" => "00fa9a", "mediumturquoise" => "48d1cc", "mediumvioletred" => "c71585",
          "midnightblue" => "191970", "mintcream" => "f5fffa", "mistyrose" => "ffe4e1",
          "moccasin" => "ffe4b5", "navajowhite" => "ffdead", "navy" => "000080",
          "oldlace" => "fdf5e6", "olive" => "808000", "olivedrab" => "6b8e23",
          "orange" => "ffa500", "orangered" => "ff4500", "orchid" => "da70d6",
          "palegoldenrod" => "eee8aa", "palegreen" => "98fb98", "paleturquoise" => "afeeee",
          "palevioletred" => "db7093", "papayawhip" => "ffefd5", "peachpuff" => "ffdab9",
          "peru" => "cd853f", "pink" => "ffc0cb", "plum" => "dda0dd",
          "powderblue" => "b0e0e6", "purple" => "800080", "rebeccapurple" => "663399",
          "red" => "ff0000", "rosybrown" => "bc8f8f", "royalblue" => "4169e1",
          "saddlebrown" => "8b4513", "salmon" => "fa8072", "sandybrown" => "f4a460",
          "seagreen" => "2e8b57", "seashell" => "fff5ee", "sienna" => "a0522d",
          "silver" => "c0c0c0", "skyblue" => "87ceeb", "slateblue" => "6a5acd",
          "slategray" => "708090", "slategrey" => "708090", "snow" => "fffafa",
          "springgreen" => "00ff7f", "steelblue" => "4682b4", "tan" => "d2b48c",
          "teal" => "008080", "thistle" => "d8bfd8", "tomato" => "ff6347",
          "turquoise" => "40e0d0", "violet" => "ee82ee", "wheat" => "f5deb3",
          "white" => "ffffff", "whitesmoke" => "f5f5f5", "yellow" => "ffff00",
          "yellowgreen" => "9acd32"
        }.freeze

        attr_reader :properties

        def initialize(element, parent = nil)
          inherited = parent ? parent.properties : DEFAULTS
          @properties = inherited.dup
          declarations(element).each do |name, value|
            @properties[name] = resolve_property(name, value, inherited) if value
          end
          # For the color property itself currentColor means inherited color.
          @properties["color"] = inherited["color"] if @properties["color"].casecmp?("currentColor")
        end

        # +diagonal+ is the normalized viewport diagonal that percentage
        # stroke widths and dash lengths resolve against.
        def prepare(canvas, diagonal:, fill:)
          @diagonal = diagonal
          fill_color = fill ? color(@properties["fill"]) : nil
          stroke_color = color(@properties["stroke"])
          stroke_color = nil unless length(@properties["stroke-width"]).positive?
          canvas.fill_color([:rgb, *fill_color]) if fill_color
          if stroke_color
            canvas.stroke_color([:rgb, *stroke_color])
            stroke_settings(canvas)
          end
          [fill_color, stroke_color]
        end

        def finish(canvas, fill, stroke)
          rule = @properties["fill-rule"] == "evenodd" ? :even_odd : :nonzero
          if fill && stroke
            canvas.fill_stroke(rule: rule)
          elsif fill
            canvas.fill(rule: rule)
          elsif stroke
            canvas.stroke
          else
            canvas.end_path
          end
        end

        private

        def length(value)
          Geometry.length(value, @diagonal)
        end

        def declarations(element)
          DEFAULTS.keys.to_h { |name| [name, element[name]] }
            .reject { |name, value| negative_stroke_width?(name, value) }
            .merge(inline_style(element["style"].to_s))
        end

        def negative_stroke_width?(name, value)
          return false unless name == "stroke-width" && value
          return false if %w[inherit unset initial].include?(value.strip)

          # Only the sign matters here; a positive percentage reference lets
          # invalid widths be discarded before the cascade and inheritance.
          Geometry.length(value, 100).negative?
        rescue ParsingError
          # Leave unsupported values to the existing post-cascade validation.
          false
        end

        def resolve_property(name, value, inherited)
          case value.strip
          when "inherit", "unset" then inherited[name]
          when "initial" then DEFAULTS[name]
          else value.strip
          end
        end

        def inline_style(style)
          declarations = {}
          important = {}
          style_properties(style).each do |property|
            name = property[:name].downcase
            next unless DEFAULTS.key?(name)
            next if important[name] && !property[:important]

            declarations[name] = property[:value]
            important[name] = property[:important]
          end
          declarations
        end

        def style_properties(style)
          Crass.parse_properties(style).select do |property|
            property[:node] == :property &&
              !negative_stroke_width?(property[:name].downcase, property[:value])
          end
        end

        # Paint servers are unsupported. Consume the URL as one CSS component
        # so quoted parentheses cannot be mistaken for the start of a fallback.
        def solid_paint(value)
          value = value.downcase
          return value unless value.start_with?("url(")

          components = Crass::Parser.new(value).parse_component_values
          fallback = Crass::Parser.stringify(components.drop(1)).strip
          fallback.empty? ? "none" : fallback
        end

        def color(value)
          value = paint_value(value)
          return if NO_PAINT.include?(value)
          return hex_color(NAMED_COLORS[value]) if NAMED_COLORS.key?(value)

          case value
          when /\A#([\da-f]{3,4}|[\da-f]{6}|[\da-f]{8})\z/
            hex_color(Regexp.last_match(1))
          when /\A(rgb|rgba)\((.*)\)\z/
            rgb_color(Regexp.last_match(2), Regexp.last_match(1) == "rgba")
          end
        end

        def paint_value(value)
          value = solid_paint(value)
          value == "currentcolor" ? @properties["color"].downcase : value
        end

        def hex_color(value)
          value = value.chars.map { |char| char * 2 }.join if value.size <= 4
          value[0, 6].scan(/../).map { |component| component.to_i(16) / 255.0 }
        end

        def rgb_color(value, alpha)
          components = value.strip.split(/\s*,\s*|\s+/)
          return unless components.size == (alpha ? 4 : 3)

          channels = components.map { |component| rgb_component(component) }
          channels.first(3) if channels.all?
        end

        def rgb_component(component)
          match = /\A(#{Geometry::NUMBER})(%)?\z/o.match(component)
          return unless match && match[1].to_f.finite?

          (match[1].to_f / (match[2] ? 100 : 255)).clamp(0, 1)
        end

        def stroke_settings(canvas)
          canvas.line_width = length(@properties["stroke-width"])
          canvas.line_cap = CAPS.fetch(@properties["stroke-linecap"], 0)
          canvas.line_join = JOINS.fetch(@properties["stroke-linejoin"], 0)
          canvas.miter_limit = Geometry.length(@properties["stroke-miterlimit"])
          canvas.dash_pattern = dash_pattern
        end

        def dash_pattern
          pattern = dash_array
          offset = pattern.empty? ? 0 : length(@properties["stroke-dashoffset"]) % pattern.sum
          [pattern, offset]
        end

        def dash_array
          value = @properties["stroke-dasharray"]
          return [] if value == "none"

          pattern = dash_lengths(value)
          return [] if pattern.sum.zero?

          pattern.size.odd? ? pattern * 2 : pattern
        end

        def dash_lengths(value)
          pattern = value.split(/[\s,]+/).map { |part| length(part) }
          raise ParsingError, "SVG dash lengths must be nonnegative" if pattern.any?(&:negative?)
          raise ParsingError, "SVG dash lengths are out of range" unless pattern.sum.finite?

          pattern
        end
      end
    end
  end
end
