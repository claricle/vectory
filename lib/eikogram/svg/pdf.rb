# frozen_string_literal: true

module Eikogram
  module Svg
    class Pdf < Vector
      autoload :Renderer, "eikogram/svg/pdf/renderer"

      def self.default_extension
        "pdf"
      end

      def self.mimetype
        "application/pdf"
      end
    end
  end
end
