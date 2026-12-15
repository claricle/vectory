# frozen_string_literal: true

require "spec_helper"

[Vectory::Emf, Vectory::Eps, Vectory::Ps].each do |klass|
  RSpec.describe klass, "#to_pdf" do
    let(:image) { described_class.from_content("source") }
    let(:svg) { Vectory::Svg.from_content('<svg width="20" height="30"/>') }

    it "returns the PDF rendered from its SVG conversion" do
      allow(image).to receive(:to_svg).and_return(svg)

      result = image.to_pdf

      expect(result).to be_a(Vectory::Pdf)
      expect(result.content).to start_with("%PDF-")
      expect(result.content).to eq(svg.to_pdf.content)
    end

    it "propagates SVG conversion failures" do
      error = Vectory::ConversionError.new("conversion failed")
      allow(image).to receive(:to_svg).and_raise(error)

      expect { image.to_pdf }.to(raise_error { |raised| expect(raised).to equal(error) })
    end
  end
end
