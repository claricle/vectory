require "spec_helper"

RSpec.describe Eikogram::Svg::Svg do
  describe "#mime" do
    let(:input) { "spec/examples/svg2emf/img.svg" }

    it "returns svg" do
      expect(described_class.from_path(input).mime).to eq "image/svg+xml"
    end
  end

  describe "#height" do
    let(:input) { "spec/examples/svg2emf/img.svg" }

    it "returns height" do
      expect(described_class.from_path(input).height).to eq 100
    end
  end

  describe "#width" do
    let(:input) { "spec/examples/svg2emf/img.svg" }

    it "returns width" do
      expect(described_class.from_path(input).width).to eq 100
    end
  end

  describe "::from_node" do
    let(:node) { Nokogiri::XML(File.read(input)).child }
    let(:input) { "spec/examples/svg/inline.xml" }

    it "builds an Svg from the node" do
      expect(described_class.from_node(node)).to be_a(described_class)
    end
  end

  describe "::new" do
    context "incorrect data" do
      let(:command) { described_class.new("incorrect123svg") }

      it "raises parsing error" do
        expect { command }.to raise_error(Eikogram::Svg::ParsingError)
      end
    end
  end
end
