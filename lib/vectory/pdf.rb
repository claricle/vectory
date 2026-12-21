# frozen_string_literal: true

module Vectory
  class Pdf < Vector
    autoload :Renderer, "vectory/pdf/renderer"

    autoload :LossReport, "vectory/pdf/loss_report"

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
