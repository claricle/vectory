module Eikogram
  module Svg
    class FileMagic
      # GLOBAL READ-ONLY: the magic bytes every Ractor reads (frozen, so
      # shareable).
      EPS_30_MAGIC = "\x25\x21\x50\x53\x2d\x41\x64\x6f\x62\x65\x2d\x33\x2e\x30" \
                     "\x20\x45\x50\x53\x46\x2d\x33\x2e\x30"
        .force_encoding("BINARY").freeze # "%!PS-Adobe-3.0 EPSF-3.0"

      EPS_31_MAGIC = "\x25\x21\x50\x53\x2d\x41\x64\x6f\x62\x65\x2d\x33\x2e\x31" \
                     "\x20\x45\x50\x53\x46\x2d\x33\x2e\x30"
        .force_encoding("BINARY").freeze # "%!PS-Adobe-3.1 EPSF-3.0"

      PS_MAGIC = "\x25\x21\x50\x53\x2d\x41\x64\x6f\x62\x65\x2d\x33\x2e\x30"
        .force_encoding("BINARY").freeze # "%!PS-Adobe-3.0"

      EMF_MAGIC = "\x01\x00\x00\x00".force_encoding("BINARY").freeze

      PNG_MAGIC = "\x89PNG\r\n\x1a\n".b.freeze

      def self.detect(path)
        new(path).detect
      end

      def initialize(path)
        @path = path
      end

      def detect
        beginning = header

        eps_slice = beginning.byteslice(0, EPS_30_MAGIC.size)
        Eikogram::Svg.ui.debug("File magic is '#{to_bytes(beginning)}' of '#{@path}'.")

        return :eps if [EPS_30_MAGIC, EPS_31_MAGIC].include?(eps_slice)

        ps_slice = beginning.byteslice(0, PS_MAGIC.size)
        return :ps if ps_slice == PS_MAGIC

        return :emf if beginning.start_with?(EMF_MAGIC)

        return :png if beginning.start_with?(PNG_MAGIC)

        :svg if contain_svg_tag?
      end

      private

      # File.read returns nil, not "", for an empty file.
      def header
        File.read(@path, 100, mode: "rb") || "".b
      end

      def to_bytes(str)
        str.unpack("c*").map { |e| "\\x#{e.to_s(16).rjust(2, '0')}" }.join
      end

      # The sniffed bytes are the file's, not the platform's idea of a text
      # file: a text-mode read translates CRLF and, on Windows, stops at the
      # first Ctrl-Z byte, so a binary prefix would not be seen as it lies.
      def contain_svg_tag?
        content = File.read(@path, 4096, mode: "rb").to_s

        :svg if content.include?("<svg")
      end
    end
  end
end
