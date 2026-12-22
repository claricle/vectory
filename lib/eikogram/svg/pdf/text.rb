# frozen_string_literal: true

module Eikogram
  module Svg
    class Pdf < Vector
      # An absolute position starts a new SVG text chunk. Anchor the whole
      # chunk, even when its spans have different fonts, sizes or colours.
      class Text
        # pdfrb 0.8.13 cannot resolve indirect format 4 cmap segments (as in
        # Arial and Georgia): it reads an idRangeOffset address it never
        # stored (NoMethodError) and drops the glyph it would find (no
        # return). pdfrb's own widths and subsetting use the same lookup.
        # Remove once Eikogram::Svg requires a pdfrb with the fixed lookup.
        module CmapFormatFour
          private

          def lookup_format_four(unicode)
            index = @f4 && @f4[:end_codes].index { |code| unicode <= code }
            return 0 unless index && unicode >= @f4[:start_codes][index]

            glyph = segment_glyph(index, unicode)
            glyph ? (glyph + @f4[:id_deltas][index]) & 0xFFFF : 0
          end

          # nil when an indirect segment maps the code to .notdef.
          def segment_glyph(index, unicode)
            return unicode if @f4[:id_range_offsets][index].zero?

            glyph = u16(indirect_glyph_address(index, unicode))
            glyph unless glyph.zero?
          end

          # The glyph array directly follows the idRangeOffset array.
          def indirect_glyph_address(index, unicode)
            range_address = @f4[:glyph_ids_off] - (2 * (@f4[:seg_count] - index))
            range_address + @f4[:id_range_offsets][index] + (2 * (unicode - @f4[:start_codes][index]))
          end
        end
        private_constant :CmapFormatFour
        Eikogram::Pdf::Font::TrueType::Cmap.prepend(CmapFormatFour)

        DEFAULT_SIZE = 16
        ABSOLUTE_SIZES = {
          "xx-small" => 9, "x-small" => 10, "small" => 13, "medium" => DEFAULT_SIZE,
          "large" => 18, "x-large" => 24, "xx-large" => 32, "xxx-large" => 48,
          "initial" => DEFAULT_SIZE
        }.freeze

        Style = Data.define(:family, :size, :anchor) do
          def self.for(element)
            parent = element.parent
            inherited = parent&.element? ? self.for(parent) : new("", DEFAULT_SIZE, "start")
            inherited.apply(element)
          end

          def apply(element)
            attributes = declarations(element)
            self.class.new(attributes["font-family"] || family,
                           font_size(attributes["font-size"]),
                           attributes["text-anchor"] || anchor)
          end

          private

          def font_size(value)
            return size unless value

            value = value.strip.downcase
            case value
            when "larger" then size * 1.2
            when "smaller" then size / 1.2
            when /\A(#{Geometry::NUMBER})em\z/o then Regexp.last_match(1).to_f * size
            else ABSOLUTE_SIZES.fetch(value) { Geometry.length(value, size) }
            end
          end

          def declarations(element)
            attributes = %w[font-family font-size text-anchor].to_h { |key| [key, element[key]] }
            Crass.parse_properties(element["style"].to_s).each do |property|
              next unless property[:node] == :property

              attributes[property[:name]] = property[:value]
            end
            attributes.delete_if { |_, value| %w[inherit unset].include?(value) }
          end
        end

        Run = Data.define(:element, :paint, :style, :string, :face, :width)
        ANCHORS = { "middle" => 0.5, "end" => 1 }.freeze

        def initialize(fonts, viewport, compositing)
          @fonts = fonts.transform_keys { |key| key.to_s.downcase }
          @viewport = viewport
          @compositing = compositing
          @font_files = {}
          @resources = {}
        end

        def draw(element, canvas, paint)
          @canvas = canvas
          @x = @y = 0
          @runs = []
          @drawn = false
          @strings = collapse(element).each
          collect(element, paint, Style.for(element))
          flush
          @drawn
        end

        private

        def collect(element, paint, style)
          position(element)
          element.children.each do |node|
            if node.text? || node.cdata?
              append(@strings.next, element, paint, style)
            elsif span?(node)
              collect(node, Paint.new(node, paint), style.apply(node))
            end
          end
        end

        def span?(node)
          return false unless node.element? && node.name == "tspan"

          namespace = node.namespace&.href
          namespace == Svg::SVG_NS || (namespace.nil? && node.document.root.namespace.nil?)
        end

        def position(element)
          return unless element["x"] || element["y"]

          flush
          @x = first_coordinate(element["x"], @viewport[0]) if element["x"]
          @y = first_coordinate(element["y"], @viewport[1]) if element["y"]
        end

        # Position the chunk as a whole when the SVG supplies per-glyph lists.
        def first_coordinate(list, extent)
          Geometry.length(list.strip.split(/[\s,]+/, 2).first, extent)
        end

        def text_content(element)
          element.children.flat_map do |node|
            if node.text? || node.cdata?
              [node.text]
            elsif span?(node)
              text_content(node)
            else
              []
            end
          end
        end

        # Normalize the whole text before positioning chunks. Keep each retained
        # space in its source node so it uses that node's position and font size.
        def collapse(element)
          space = true
          strings = text_content(element).map do |text|
            string = text.gsub(/[ \t\r\n]+/, " ")
            string.delete_prefix!(" ") if space
            space = string.end_with?(" ") unless string.empty?
            string
          end
          strings.reverse.find { |string| !string.empty? }&.delete_suffix!(" ")
          strings
        end

        def append(string, element, paint, style)
          return if string.empty? || !style.size.positive?

          faces = candidates(style.family)
          string.each_char.chunk { |char| face_for(char, faces, style.family) }.each do |face, chars|
            add_run(element, paint, style, chars.join, face)
          end
        end

        def candidates(family)
          family.split(",").flat_map do |name|
            @fonts.fetch(name.strip.sub(/\A(["'])(.*)\1\z/, '\2').downcase, [])
          end
        end

        def face_for(char, faces, family)
          encoding = Eikogram::Pdf::Font::Encoding
          if encoding.reverse_table_for(:WinAnsiEncoding).key?(char.ord)
            face = faces.find { |candidate| font_file(candidate).cmap.glyph_id_for(char.ord).positive? }
            return face if face
          end

          raise FontError, format("No supplied font for %<family>s covers U+%<cp>04X",
                                  family: family.inspect, cp: char.ord)
        end

        def font_file(face)
          @font_files[face] ||= begin
            raise FontError unless complete_font_tables?(face.bytes)

            Eikogram::Pdf::Font::TrueType::File.new(face.bytes)
          end
        rescue StandardError
          # pdfrb exposes malformed font directories as Ruby parser errors.
          raise FontError, "Font face is unreadable: #{face.source_id}"
        end

        # pdfrb loads tables lazily and can silently treat a short cmap as
        # missing glyph coverage. Check every declared table before lookup,
        # measurement or embedding gets a chance to read incomplete bytes.
        def complete_font_tables?(bytes)
          count = table_count(bytes)
          return false unless count&.positive?

          directory_end = 12 + (16 * count)
          return false if directory_end > bytes.bytesize

          count.times.all? { |index| table_in_bounds?(bytes, index, directory_end) }
        end

        def table_count(bytes)
          bytes.unpack1("@4n") if bytes.bytesize >= 12
        end

        def table_in_bounds?(bytes, index, directory_end)
          offset, length = bytes.unpack("@#{12 + (16 * index) + 8}NN")
          offset >= directory_end && offset + length <= bytes.bytesize
        end

        def add_run(element, paint, style, string, face)
          width = advance(font_file(face), string, style.size)
          @runs << Run.new(element, paint, style, string, face, width)
        end

        # Unpainted spans still affect anchoring. Measure without registering
        # a PDF font, rounding each advance to the same units as PDF /Widths.
        def advance(file, string, size)
          scale = 1000.0 / file.head.units_per_em
          width = string.each_codepoint.sum do |cp|
            glyph = file.cmap.glyph_id_for(cp)
            (file.hmtx.advance_width(glyph) * scale).round
          end
          width * size / 1000.0
        end

        def flush
          return if @runs.empty?

          @x -= @runs.sum(&:width) * ANCHORS.fetch(@runs.first.style.anchor, 0)
          @runs.each do |run|
            @drawn = draw_run(run) || @drawn
            @x += run.width
          end
          @runs.clear
        end

        def font_refs
          @canvas.document.pages.pages_root.value.fetch(:Resources).fetch(:Font)
        end

        # The page and form have local resources which shadow the page tree.
        def attach_font(face)
          font = @resources[face] ||= @canvas.document.fonts.add(StringIO.new(face.bytes))
          resources = @canvas.stream.value[:Resources]
          (resources[:Font] ||= {})[font] = font_refs.fetch(font)
          font
        end

        def draw_run(run)
          @canvas.draw_element do
            fill, = run.paint.prepare(@canvas, diagonal: Geometry.diagonal(@viewport), fill: true)
            next false unless fill

            @compositing.paint(@canvas, run.element)
            font = attach_font(run.face)
            # Cancel the page's Y flip for the glyphs while preserving the SVG baseline.
            @canvas.concat(1, 0, 0, -1, @x, @y)
            @canvas.text(run.string, at: [0, 0], font: font, size: run.style.size)
            true
          end
        end
      end
    end
  end
end
