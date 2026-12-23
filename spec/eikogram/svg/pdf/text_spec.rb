# frozen_string_literal: true

require "spec_helper"
require "eikogram-pdf"
require "svgpng"

require "eikogram/svg/pdf/renderer"

RSpec.describe Eikogram::Svg::Pdf::Text do
  def path
    Gem.find_files("rdoc/generator/template/darkfish/fonts/SourceCodePro-Regular.ttf").first
  end

  let(:face) { Svgpng::FontFace.new(bytes: File.binread(path), source_id: "fixture") }
  let(:body) { '<text x="5" y="20">Café?</text>' }
  let(:svg) { Eikogram::Svg::Svg.from_content(%(<svg viewBox="0 0 200 100" font-family="Code">#{body}</svg>)) }
  let(:bytes) { svg.to_pdf(fonts: fonts).content }
  let(:document) { Eikogram::Pdf.parse(bytes) }

  def fonts
    { "Code" => [face] }
  end

  def page
    document.pages[0]
  end

  def content
    page.decoded_content
  end

  it "loads the fixture fonts from a declared development and test dependency" do
    dependency = Bundler.definition.dependencies.find { |gem| gem.name == "rdoc" }

    expect(dependency&.groups).to contain_exactly(:development, :test)
    expect(Gem.loaded_specs.fetch("rdoc").contains_requirable_file?(
             "rdoc/generator/template/darkfish/fonts/SourceCodePro-Regular.ttf",
           )).to be(true)
  end

  it "embeds a smaller TrueType program with a six-letter subset tag" do
    font = document.resolve(page.value[:Resources][:Font].values.first)
    descriptor = document.resolve(font.value[:FontDescriptor])
    program = document.resolve(descriptor.value[:FontFile2]).decoded_stream

    expect(descriptor.value[:FontName].to_s).to match(/\A[A-Z]{6}\+/)
    expect(program.bytesize).to be_between(1, face.bytes.bytesize - 1)
  end

  it "sets Length1 to the decoded size of the embedded TrueType subset" do
    font = document.resolve(page.value[:Resources][:Font].values.first)
    descriptor = document.resolve(font.value[:FontDescriptor])
    stream = document.resolve(descriptor.value[:FontFile2])

    expect(stream.value[:Length1]).to eq(stream.decoded_stream.bytesize)
  end

  it "round trips the text through pdfrb" do
    expect(Eikogram::Pdf::Task::ExtractText.call(document)).to eq(["Café?"])
  end

  context "with indirect format 4 glyph mappings as in Arial and Georgia" do
    let(:body) { "<text>Café ©</text>" }
    let(:face) do
      # Expose only Source Code Pro's first Unicode subtable (format 4).
      # Its format 12 subtable otherwise takes precedence in pdfrb.
      data = File.binread(path)
      table = Eikogram::Pdf::Font::TrueType::File.new(data).cmap_table
      data[data.index(table) + 2, 2] = [1].pack("n")
      Svgpng::FontFace.new(bytes: data, source_id: "format-four")
    end

    it "subsets and extracts Latin-1 text" do
      font = document.resolve(page.value[:Resources][:Font].values.first)
      descriptor = document.resolve(font.value[:FontDescriptor])
      program = document.resolve(descriptor.value[:FontFile2]).decoded_stream

      expect(Eikogram::Pdf::Task::ExtractText.call(document)).to eq(["Café ©"])
      expect(program.bytesize).to be_between(1, face.bytes.bytesize - 1)
    end

    context "with WinAnsi punctuation and a nonbreaking space" do
      let(:body) { "<text>€–a\u00A0bü</text>" }

      it "preserves the original Unicode characters" do
        expect(Eikogram::Pdf::Task::ExtractText.call(document)).to eq(["€–a\u00A0bü"])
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
      expect(Eikogram::Pdf::Task::ExtractText.call(document)).to eq(["abc"])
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
    expect { svg.to_pdf }.to raise_error(Eikogram::Svg::FontError, /Code/)
  end

  context "with malformed TrueType bytes" do
    let(:face) { Svgpng::FontFace.new(bytes: "garbage" * 10, source_id: "invalid-font") }

    it "reports an unreadable font through the library API" do
      expect { svg.to_pdf(fonts: fonts) }
        .to raise_error(Eikogram::Svg::FontError, /Font face is unreadable.*invalid-font/)
    end
  end

  [500, 2000, 10_000, 30_000, 60_000, 100_000].each do |length|
    context "with a TrueType font truncated to #{length} bytes" do
      let(:body) { "<text>Hi</text>" }
      let(:face) do
        Svgpng::FontFace.new(bytes: File.binread(path).byteslice(0, length), source_id: "truncated-font")
      end

      it "reports an unreadable font instead of a parser or glyph coverage error" do
        expect { svg.to_pdf(fonts: fonts) }
          .to raise_error(Eikogram::Svg::FontError, "Font face is unreadable: truncated-font")
      end
    end
  end

  it "does not substitute an unrelated family" do
    expect { svg.to_pdf(fonts: { "Other" => [face] }) }.to raise_error(Eikogram::Svg::FontError)
  end

  context "with an uncovered character" do
    let(:body) { "<text>A雪</text>" }

    it "reports the missing codepoint" do
      expect { bytes }.to raise_error(Eikogram::Svg::FontError, /U\+96EA/)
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
      expect(Eikogram::Pdf::Task::ExtractText.call(document)).to eq(["ABCD"])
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

  context "with indented, absolutely positioned lines" do
    let(:body) do
      <<~SVG
        <text font-size="10">
          <tspan x="10" y="20">Line one</tspan>
          <tspan x="10" y="40">Line two</tspan>
        </text>
      SVG
    end

    it "starts both lines at their supplied x without a leading space" do
      expect(content).to include("1 0 0 -1 10 20 cm", "1 0 0 -1 10 40 cm", "(Line two) Tj")
      expect(content).not_to include("( Line two) Tj")
    end
  end

  context "with whitespace before an absolute x" do
    let(:body) { '<text font-size="10" y="10">A <tspan x="50">B</tspan></text>' }

    it "keeps the space in the previous chunk" do
      expect(content).to include("(A ) Tj", "1 0 0 -1 50 10 cm", "(B) Tj")
    end
  end

  context "with a trailing space in an end-anchored chunk" do
    let(:body) do
      '<text font-size="10" text-anchor="end"><tspan x="50">AB </tspan>' \
        '<tspan x="100">CD</tspan></text>'
    end

    it "includes the space in the first chunk's anchor width" do
      expect(content).to include("1 0 0 -1 32 0 cm", "(AB ) Tj", "1 0 0 -1 88 0 cm", "(CD) Tj")
    end
  end

  context "with whitespace spanning differently sized inline spans" do
    let(:body) do
      '<text font-size="10" text-anchor="end" x="100">  A ' \
        '<tspan font-size="20"> B </tspan>  </text>'
    end

    it "measures the retained space with its original font size and trims the text ends" do
      expect(content).to include("1 0 0 -1 76 0 cm", "(A ) Tj", "1 0 0 -1 88 0 cm", "(B) Tj")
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
