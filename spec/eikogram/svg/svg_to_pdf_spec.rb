# frozen_string_literal: true

require "spec_helper"

RSpec.describe Eikogram::Svg::Svg, "#to_pdf" do
  let(:svg) { described_class.from_content('<svg width="20" height="30"/>') }

  it "returns the PDF rendered from the SVG content" do
    result = svg.to_pdf

    expect(result).to be_a(Eikogram::Svg::Pdf)
    expect(result.content).to start_with("%PDF-")
  end
end
