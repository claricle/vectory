# frozen_string_literal: true

require "spec_helper"
require "eikogram-pdf"
require "svgpng"

RSpec.describe Eikogram::Svg::Pdf::Renderer do # rubocop:disable RSpec/SpecFilePathFormat
  let(:face) do
    path = Gem.find_files("rdoc/generator/template/darkfish/fonts/SourceCodePro-Regular.ttf").first
    Svgpng::FontFace.new(bytes: File.binread(path), source_id: "fixture")
  end
  let(:subset_sizes) { 1...face.bytes.bytesize }
  let(:losses) do
    {
      "svg/action_schemaexpg1.svg" => %w[<style> <image> <a> <a> <a>],
      "svg/action_schemaexpg2.svg" => %w[<style> <image> <a> <a> <a>],
      "svg/hotspot.svg" => %w[<a>],
    }
  end

  def convert(path)
    Eikogram::Svg::Svg.from_path(path).to_pdf(fonts: { "Helvetica" => [face] })
  end

  # Walk the whole document so fonts in transparency groups count too.
  def embedded_fonts(document)
    document.each_indirect_object.select do |object|
      object.value.is_a?(Hash) && object.value[:Type] == :Font
    end
  end

  def check_subset(document, descriptor)
    program = document.resolve(descriptor[:FontFile2]).decoded_stream
    expect(descriptor[:FontName].to_s).to match(/\A[A-Z]{6}\+/)
    expect(subset_sizes).to cover(program.bytesize)
  end

  it "identifies the EPS file with an SVG extension" do
    expect(Eikogram::Svg::FileMagic.detect("spec/examples/eps_but_svg_extension.svg")).to eq(:eps)
  end

  rejected = {
    "bsi-1.svg" => 'Unsupported SVG length: "full-page-width"',
    "odf.svg" => %q(Could not parse '<svg xmlns="http://www.w3.org/'),
  }

  describe "rejected input" do
    rejected.each do |name, message|
      it "raises Eikogram::Svg::ParsingError for #{name} with #{message}" do
        expect { convert(File.join("spec/examples", name)) }
          .to raise_error(Eikogram::Svg::ParsingError, message)
      end
    end
  end

  (Dir.glob("**/*.svg", base: "spec/examples") - rejected.keys - ["eps_but_svg_extension.svg"]).each do |name|
    it "renders a deterministic, valid PDF with declared losses for #{name}" do
      path = File.join("spec/examples", name)
      pdf = convert(path)
      expect(convert(path).content.b).to eq(pdf.content.b)
      expect(pdf.losses.map(&:construct)).to match_array(losses.fetch(name, []))
      expect(Eikogram::Pdf::Lens.validate(pdf.content).valid).to be(true)

      document = Eikogram::Pdf.parse(pdf.content)
      expect(document.pages.count).to eq(1)
      fonts = embedded_fonts(document)
      expect(fonts).not_to be_empty if name == "ps2svg/ref.svg"
      fonts.each do |font|
        descriptor = document.resolve(font.value[:FontDescriptor])
        check_subset(document, descriptor.value)
      end
    end
  end
end
