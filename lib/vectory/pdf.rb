# frozen_string_literal: true

module Vectory
  class Pdf < Vector
    autoload :Renderer, "vectory/pdf/renderer"

    def self.default_extension
      "pdf"
    end

    def self.mimetype
      "application/pdf"
    end
  end
end
