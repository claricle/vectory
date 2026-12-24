# frozen_string_literal: true

module Eikogram
  module Svg
    class Pdf < Vector
      autoload :Renderer, "eikogram/svg/pdf/renderer"

      autoload :LossReport, "eikogram/svg/pdf/loss_report"

      attr_writer :losses

      # The SVG constructs this PDF does not carry, see LossReport.
      def losses
        @losses ||= LossReport.new
      end

      def self.default_extension
        "pdf"
      end

      def self.mimetype
        "application/pdf"
      end
    end
  end
end
