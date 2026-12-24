# frozen_string_literal: true

require "spec_helper"
require "eikogram-pdf"
require "digest"
require "svgpng"

RSpec.describe Eikogram::Svg::Pdf::Renderer do
  let(:svg) { '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 200 100"/>' }
  let(:pdf) { described_class.render(svg) }
  let(:document) { Eikogram::Pdf.parse(pdf.content) }

  it "embeds a subset of the supplied font" do
    path = Gem.find_files("rdoc/generator/template/darkfish/fonts/SourceCodePro-Regular.ttf").first
    face = Svgpng::FontFace.new(bytes: File.binread(path), source_id: path)
    input = '<svg viewBox="0 0 100 50"><text font-family="Code" y="20">ABC</text></svg>'
    result = described_class.render(input, fonts: { "Code" => [face] })
    parsed = Eikogram::Pdf.parse(result.content)
    font = parsed.resolve(parsed.pages[0].value[:Resources][:Font].values.first)

    expect(font.value[:BaseFont].to_s).to match(/\A[A-Z]{6}\+/)
  end

  describe "PDF real range" do
    it "rejects a coordinate beyond the largest PDF real" do
      input = '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 10 10"><rect width="1e39" height="1"/></svg>'

      expect { described_class.render(input) }.to raise_error(Eikogram::Svg::ParsingError, /outside the PDF range/)
    end

    it "rejects a form BBox beyond the largest PDF real" do
      input = '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 10 10">' \
              '<g opacity="0.5" transform="scale(1e-39)"><rect width="1" height="1"/></g></svg>'

      expect { described_class.render(input) }.to raise_error(Eikogram::Svg::ParsingError, /outside the PDF range/)
    end

    it "rejects an ExtGState real beyond the largest PDF real" do
      document = Eikogram::Pdf::Document.new
      page = document.pages.add(media_box: [0, 0, 10, 10])
      canvas = described_class::Canvas.new(page.canvas.stream, document: document, page_bounds: [0, 0, 10, 10])

      expect { canvas.compositing_state(ca: 1e39) }
        .to raise_error(Eikogram::Svg::ParsingError, /outside the PDF range/)
    end

    it "writes small reals as plain decimals" do
      input = '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 10 10">' \
              '<rect width="0.00001" height="1"/></svg>'
      content = Eikogram::Pdf.parse(described_class.render(input).content).pages[0].decoded_content

      expect(content).not_to match(/\de[+-]?\d/i)
      expect(content).to include("0.00001")
    end
  end

  it "creates one page sized in points from the viewBox" do
    expect(document.pages.count).to eq(1)
    expect(document.pages[0].media_box).to eq([0, 0, 200, 100])
  end

  it "flips the y axis with one canvas concat" do
    expect(document.pages[0].decoded_content).to eq("1 0 0 -1 0 100 cm\n")
  end

  context "with a foreign root named svg" do
    let(:svg) do
      <<~SVG
        <svg xmlns="urn:x" viewBox="0 0 100 100">
          <rect xmlns="http://www.w3.org/2000/svg" width="5" height="5"/>
        </svg>
      SVG
    end

    it "leaves the page empty" do
      expect(document.pages[0].decoded_content).to eq("1 0 0 -1 0 100 cm\n")
    end
  end

  context "with mixed XML namespaces" do
    let(:svg) do
      <<~SVG
        <svg xmlns="http://www.w3.org/2000/svg" xmlns:x="urn:x" viewBox="0 0 100 100">
          #{body}
        </svg>
      SVG
    end

    ['<x:rect width="5" height="5"/>',
     '<rect xmlns="urn:x" width="5" height="5"/>',
     '<x:g><rect width="5" height="5"/></x:g>',
     '<rect xmlns="" width="5" height="5"/>'].each do |shape|
      context "with #{shape}" do
        let(:body) { shape }

        it "ignores the non-SVG subtree" do
          expect(document.pages[0].decoded_content).to eq("1 0 0 -1 0 100 cm\n")
        end
      end
    end

    context "with a prefix bound to SVG" do
      let(:body) { '<s:rect xmlns:s="http://www.w3.org/2000/svg" width="5" height="5"/>' }

      it "draws the SVG shape" do
        expect(document.pages[0].decoded_content).to include("0 0 5 5 re\n")
      end
    end
  end

  it "returns identical bytes across different render times" do
    allow(Time).to receive(:now).and_return(Time.utc(2020, 1, 1))
    first = described_class.render(svg).content
    allow(Time).to receive(:now).and_return(Time.utc(2030, 1, 1))

    expect(described_class.render(svg).content).to eq(first)
  end

  it "omits creation and modification dates" do
    expect(pdf.content).not_to include("/CreationDate", "/ModDate")
  end

  it "uses the SVG content hash for both file identifiers" do
    identifier = Digest::SHA256.digest(svg)[0, 16]

    expect(document.trailer[:ID]).to eq([identifier, identifier])
  end

  it "changes the identifier when the SVG content changes" do
    other = described_class.render(svg.sub("200", "300"))

    expect(Eikogram::Pdf.parse(other.content).trailer[:ID])
      .not_to eq(document.trailer[:ID])
  end

  it "exposes the PDF conversion through an SVG vector" do
    result = Eikogram::Svg::Svg.from_content(svg).to_pdf

    expect(result).to be_a(Eikogram::Svg::Pdf)
    expect(result).to be_a(Eikogram::Svg::Vector)
    expect(result.mime).to eq("application/pdf")
    expect(result.class.default_extension).to eq("pdf")
    expect(Eikogram::Pdf.parse(result.content).pages.count).to eq(1)
  end

  it "writes PDF bytes through the existing image API" do
    Dir.mktmpdir do |dir|
      path = File.join(dir, "figure.pdf")
      pdf.write(path)

      expect(File.binread(path)).to eq(pdf.content)
    end
  end

  {
    "in" => ["2", "1"],
    "cm" => ["5.08", "2.54"],
    "mm" => ["50.8", "25.4"],
    "q" => ["203.2", "101.6"],
    "pt" => ["144", "72"],
    "pc" => ["12", "6"],
    "px" => ["192", "96"],
    "" => ["192", "96"],
  }.each do |unit, (width, height)|
    context "with #{unit.empty? ? 'unitless' : unit} viewport dimensions" do
      let(:svg) do
        %(<svg viewBox="0 0 200 100" width="#{width}#{unit}" height="#{height}#{unit}"/>)
      end

      it "converts viewport lengths to points" do
        expect(document.pages[0].media_box).to eq([0, 0, 144, 72])
      end
    end
  end

  context "without a viewBox" do
    let(:svg) { '<svg width="200pt" height="100pt"/>' }

    it "uses the explicit dimensions" do
      expect(document.pages[0].media_box).to eq([0, 0, 200, 100])
    end
  end

  context "with SVG decimal and exponent notation" do
    let(:svg) { '<svg viewBox="+0 -1.5 2e2 100." width="2.e2pt" height=".5e2pt"/>' }

    it "accepts SVG numbers in lengths and the viewBox" do
      expect(document.pages[0].media_box).to eq([0, 0, 200, 50])
    end
  end

  context "with only one explicit dimension" do
    let(:svg) { '<svg viewBox="10,20,200,100" width="2in"/>' }

    it "falls back to viewBox units for the missing dimension" do
      expect(document.pages[0].media_box).to eq([0, 0, 144, 100])
    end
  end

  [
    "<svg/>",
    '<svg viewBox="0 0 0 100"/>',
    '<svg viewBox="0 0 200 -100"/>',
    '<svg viewBox="0 0 200"/>',
    '<svg viewBox="0 0 invalid 100"/>',
    '<svg viewBox="0 0 1e999 100"/>',
    '<svg width="0" height="100"/>',
    '<svg width="-200" height="100"/>',
    '<svg width="1e999pt" height="100"/>',
    '<svg width="invalid" height="100"/>',
    '<svg width="100%" height="100%"/>',
    '<html><svg viewBox="0 0 200 100"/></html>',
    "not XML",
  ].each do |input|
    it "rejects an unresolvable page size or SVG root: #{input}" do
      expect { described_class.render(input) }
        .to raise_error(Eikogram::Svg::ParsingError)
    end
  end
end
