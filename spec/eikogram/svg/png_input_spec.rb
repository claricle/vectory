# frozen_string_literal: true

require "spec_helper"
require "base64"

RSpec.describe Eikogram::Svg::Png do
  let(:path) { "spec/examples/png/rice_image1.png" }
  let(:bytes) { File.binread(path) }
  let(:png) { described_class.from_content(bytes) }

  it "loads binary PNG content from a path" do
    image = described_class.from_path(path)

    expect(image.content).to eq(bytes)
    expect(image.content.encoding).to eq(Encoding::BINARY)
    expect(image.initial_path).to eq(path)
    expect([image.width, image.height]).to eq([400, 400])
  end

  it "embeds the original bytes in one image at the original dimensions" do
    svg = png.to_svg
    root = Leptris::XML.parse(svg.content).root
    images = root.xpath("svg:image", "svg" => Eikogram::Svg::Svg::SVG_NS)

    expect(svg).to be_a(Eikogram::Svg::Svg)
    expect([root["width"], root["height"]]).to eq(%w[400 400])
    expect(root["viewBox"]).to eq("0 0 400 400")
    expect(images.size).to eq(1)
    expect([images.first["width"], images.first["height"]]).to eq(%w[400 400])
    uri = images.first["xlink:href"]
    expect(uri).to start_with("data:image/png;base64,")
    expect(Base64.strict_decode64(uri.split(",", 2).last)).to eq(bytes)
  end

  it "produces deterministic SVG from paths and content across repeated conversions" do
    expected = png.to_svg.content

    expect(png.to_svg.content).to eq(expected)
    expect(described_class.from_content(bytes).to_svg.content).to eq(expected)
    expect(described_class.from_path(path).to_svg.content).to eq(expected)
  end

  it "converts to EMF through the embedded SVG" do
    emf = instance_double(Eikogram::Svg::Emf)
    svg = png.to_svg
    allow(png).to receive(:to_svg).and_return(svg)
    allow(svg).to receive(:to_emf).and_return(emf)
    expect(svg).to receive(:to_emf)

    expect(png.to_emf).to equal(emf)
  end

  { "garbage" => "garbage", "empty content" => "" }.each do |label, input|
    context "with #{label}" do
      let(:bytes) { input }

      it "raises a PNG parsing error when converting to SVG" do
        expect { png.to_svg }
          .to raise_error(Eikogram::Svg::ParsingError, "Could not read PNG dimensions")
      end

      it "raises a PNG parsing error when converting to EMF" do
        expect { png.to_emf }
          .to raise_error(Eikogram::Svg::ParsingError, "Could not read PNG dimensions")
      end
    end
  end
end
