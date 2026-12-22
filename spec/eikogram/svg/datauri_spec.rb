require "spec_helper"

RSpec.describe Eikogram::Svg::Datauri do
  describe "::from_vector" do
    describe "svg" do
      let(:input) { "spec/examples/svg2emf/img.svg" }
      let(:vector) { Eikogram::Svg::Svg.from_path(input) }

      it "returns datauri content" do
        expect(described_class.from_vector(vector).content)
          .to eq File.read("#{input}.datauri")
      end
    end
  end

  describe "#to_vector" do
    context "incorrect data" do
      let(:not_a_datauri) { "123abc" }

      it "raises conversion error" do
        expect { described_class.new(not_a_datauri).to_vector }
          .to raise_error(Eikogram::Svg::ConversionError)
      end
    end

    context "svg" do
      let(:input)     { "spec/examples/svg2emf/img.svg.datauri" }
      let(:reference) { "spec/examples/svg2emf/img.svg" }

      it "returns svg content" do
        expect(described_class.from_path(input).to_vector.content)
          .to be_xml_equivalent_to File.read(reference)
      end

      it "returns Svg class" do
        expect(described_class.from_path(input).to_vector)
          .to be_a(Eikogram::Svg::Svg)
      end
    end
  end

  describe "#mime" do
    context "incorrect data" do
      let(:not_a_datauri) { "123abc" }

      it "raises conversion error" do
        expect { described_class.new(not_a_datauri).mime }
          .to raise_error(Eikogram::Svg::ConversionError)
      end
    end

    context "svg" do
      let(:input) { "spec/examples/svg2emf/img.svg.datauri" }

      it "returns svg" do
        expect(described_class.from_path(input).mime).to eq "image/svg+xml"
      end
    end
  end

  describe "dimensions (#height / #width)" do
    context "incorrect data" do
      let(:not_a_datauri) { "123abc" }

      it "raises conversion error" do
        expect { described_class.new(not_a_datauri).height }
          .to raise_error(Eikogram::Svg::ConversionError)

        expect { described_class.new(not_a_datauri).width }
          .to raise_error(Eikogram::Svg::ConversionError)
      end
    end

    context "svg" do
      let(:input) { "spec/examples/svg2emf/img.svg.datauri" }

      it "returns height and width" do
        expect(described_class.from_path(input).height).to eq 100
        expect(described_class.from_path(input).width).to eq 100
      end
    end
  end

  describe "round-trip integrity" do
    context "svg" do
      let(:input_path) { "spec/examples/svg2emf/img.svg" }

      it "preserves SVG content through Data URI round-trip" do
        original = Eikogram::Svg::Svg.from_path(input_path)
        datauri1 = described_class.from_vector(original)
        restored = datauri1.to_vector
        datauri2 = described_class.from_vector(restored)

        expect(datauri2.content).to eq datauri1.content
      end
    end
  end
end
