# frozen_string_literal: true

require "spec_helper"
require "pdfrb"
require "svgpng"

require "vectory/pdf/renderer"

RSpec.describe Vectory::Pdf::Text do
  def path
    Gem.find_files("rdoc/generator/template/darkfish/fonts/SourceCodePro-Regular.ttf").first
  end

  let(:face) { Svgpng::FontFace.new(bytes: File.binread(path), source_id: "fixture") }
  let(:body) { '<text x="5" y="20">Café?</text>' }
  let(:svg) { Vectory::Svg.from_content(%(<svg viewBox="0 0 200 100" font-family="Code">#{body}</svg>)) }
  let(:bytes) { svg.to_pdf(fonts: fonts).content }
  let(:document) { Pdfrb.parse(bytes) }

  def fonts
    { "Code" => [face] }
  end

  def page
    document.pages[0]
  end

  def content
    page.decoded_content
  end

  it "embeds a smaller TrueType program with a six-letter subset tag" do
    font = document.resolve(page.value[:Resources][:Font].values.first)
    descriptor = document.resolve(font.value[:FontDescriptor])
    program = document.resolve(descriptor.value[:FontFile2]).decoded_stream

    expect(descriptor.value[:FontName].to_s).to match(/\A[A-Z]{6}\+/)
    expect(program.bytesize).to be_between(1, face.bytes.bytesize - 1)
  end

  it "round trips the text through pdfrb" do
    expect(Pdfrb::Task::ExtractText.call(document)).to eq(["Café?"])
  end

  context "with indirect format 4 glyph mappings as in Arial and Georgia" do
    let(:body) { "<text>Café ©</text>" }
    let(:face) do
      # Expose only Source Code Pro's first Unicode subtable (format 4).
      # Its format 12 subtable otherwise takes precedence in pdfrb.
      data = File.binread(path)
      table = Pdfrb::Font::TrueType::File.new(data).cmap_table
      data[data.index(table) + 2, 2] = [1].pack("n")
      Svgpng::FontFace.new(bytes: data, source_id: "format-four")
    end

    it "subsets and extracts Latin-1 text" do
      font = document.resolve(page.value[:Resources][:Font].values.first)
      descriptor = document.resolve(font.value[:FontDescriptor])
      program = document.resolve(descriptor.value[:FontFile2]).decoded_stream

      expect(Pdfrb::Task::ExtractText.call(document)).to eq(["Café ©"])
      expect(program.bytesize).to be_between(1, face.bytes.bytesize - 1)
    end

    context "with WinAnsi punctuation and a nonbreaking space" do
      let(:body) { "<text>€–a\u00A0bü</text>" }

      it "preserves the original Unicode characters" do
        expect(Pdfrb::Task::ExtractText.call(document)).to eq(["€–a\u00A0bü"])
      end
    end
  end

  ['fill="none"', 'fill="url(#gradient)"', 'fill="none" stroke="red"'].each do |paint|
    context "with unpainted text using #{paint}" do
      let(:body) { %(<text #{paint} y="20">abc</text>) }

      it "leaves no unused font program anywhere in the PDF" do
        expect(bytes).not_to include("/FontFile2", "/FontFile3", "/FontDescriptor")
      end
    end
  end

  context "with a separate font used only for an invisible span" do
    let(:body) do
      '<text font-size="10"><tspan fill="none">AB</tspan><tspan font-family="Lato">X</tspan></text>'
    end

    def fonts
      lato = Gem.find_files("rdoc/generator/template/darkfish/fonts/Lato-Regular.ttf").first
      super.merge("Lato" => [Svgpng::FontFace.new(bytes: File.binread(lato), source_id: "lato")])
    end

    it "keeps the advance and embeds only the painted face" do
      expect(content).to include("1 0 0 -1 12 0 cm")
      expect(bytes.scan("/FontFile2").size).to eq(1)
    end
  end

  context "with SVG coordinate lists" do
    let(:body) { '<rect width="5" height="5"/><text x="10 20 30" y="50,60,70">abc</text>' }

    it "starts the chunk at the first coordinates and preserves the figure" do
      expect(content).to include("0 0 5 5 re", "1 0 0 -1 10 50 cm")
      expect(Pdfrb::Task::ExtractText.call(document)).to eq(["abc"])
    end
  end

  { "1.2em" => 12, "larger" => 12, "smaller" => 8.333333333333334, "medium" => 16 }.each do |size, expected|
    context "with font-size #{size}" do
      let(:body) { %(<g font-size="10"><text font-size="#{size}">abc</text></g>) }

      it "resolves the size in SVG user units" do
        expect(content).to include("/F1 #{expected} Tf")
      end
    end
  end

  it "produces identical bytes across renders" do
    expect(svg.to_pdf(fonts: fonts).content).to eq(bytes)
  end

  it "raises for missing fonts" do
    expect { svg.to_pdf }.to raise_error(Vectory::FontError, /Code/)
  end

  it "does not substitute an unrelated family" do
    expect { svg.to_pdf(fonts: { "Other" => [face] }) }.to raise_error(Vectory::FontError)
  end

  context "with an uncovered character" do
    let(:body) { "<text>A雪</text>" }

    it "reports the missing codepoint" do
      expect { bytes }.to raise_error(Vectory::FontError, /U\+96EA/)
    end
  end

  context "with mixed text and spans" do
    let(:body) do
      <<~SVG
        <g font-size="10" fill="red" font-family="Missing, 'code'">
          <text x="50%" y="20" text-anchor="middle">AB<tspan style="font-size: 200%; fill: blue">C</tspan>D</text>
        </g>
      SVG
    end

    it "centres the entire chunk and restores the parent style after the span" do
      expect(content).to include("1 0 0 rg\n1 0 0 -1 85 20 cm", "0 0 1 rg\n1 0 0 -1 97 20 cm",
                                 "1 0 0 rg\n1 0 0 -1 109 20 cm", "/F1 20 Tf", "/F1 10 Tf")
      expect(Pdfrb::Task::ExtractText.call(document)).to eq(["ABCD"])
    end
  end

  context "with positioned spans" do
    let(:body) do
      '<text font-size="10" y="30">A<tspan x="50" y="40" text-anchor="end">BC</tspan>' \
        '<tspan fill="none">D</tspan></text>'
    end

    it "counts unpainted advances when anchoring the new baseline" do
      expect(content).to include("1 0 0 -1 32 40 cm")
      expect(content).not_to include("(D) Tj")
    end
  end

  context "with an opacity group" do
    let(:body) { '<g opacity=".5"><text>Label</text></g>' }

    it "makes the embedded font available inside the form" do
      form = document.resolve(page.value[:Resources][:XObject].values.first)
      font = document.resolve(form.value[:Resources][:Font][:F1])
      expect(font.value[:Subtype]).to eq(:TrueType)
    end
  end
end
