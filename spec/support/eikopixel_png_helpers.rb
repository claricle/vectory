# frozen_string_literal: true

module EikopixelPngHelpers
  # Diagnostics quote raw chunk bytes, which are not valid UTF-8, so the
  # report is scrubbed before the failure message renders it.
  def eikopixel_png_diagnostics(analysis)
    scrub = lambda do |value|
      case value
      when String then value.scrub("?")
      when Array then value.map { |item| scrub.call(item) }
      when Hash then value.transform_values { |item| scrub.call(item) }
      else value
      end
    end
    "PNG validation failed: #{JSON.generate(scrub.call(analysis.to_h))}"
  end
end
