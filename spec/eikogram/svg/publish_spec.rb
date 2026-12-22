# frozen_string_literal: true

require "spec_helper"
require "svgpng"

RSpec.describe Eikogram::Svg::Publish do
  let(:directory) { Dir.mktmpdir("publish") }
  let(:input) { File.join(directory, "figure.dat") }
  let(:out_dir) { File.join(directory, "out") }
  let(:drawing) { '<rect width="20" height="10" stroke="red"/>' }
  let(:svg) do
    Eikogram::Svg::Svg.new(<<~SVG)
      <svg xmlns="http://www.w3.org/2000/svg" width="80" height="30" viewBox="0 0 80 30">
        #{drawing}
      </svg>
    SVG
  end

  after { FileUtils.remove_entry(directory) }

  def receipt_path
    File.join(out_dir, "receipt.json")
  end

  %i[svg emf eps ps].each do |format|
    it "publishes text-free #{format} by content with the default targets and fonts" do
      source = format == :svg ? svg : svg.public_send("to_#{format}")
      source.write(input)
      receipt = described_class.call(input, out_dir: out_dir)

      expect(JSON.parse(File.read(receipt_path))).to eq(receipt)
      expect(receipt["input"]).to eq(input)
      outputs = receipt.fetch("outputs")
      expect(outputs.map { |file| file["format"] }).to eq(%w[svg eps png])
      outputs.each do |file|
        path = File.join(out_dir, "figure.#{file.fetch('format')}")
        expect(file["path"]).to eq(path)
        expect(Eikogram::Svg::FileMagic.detect(path).to_s).to eq(file["format"])
        expect(file["sha256"]).to eq(Digest::SHA256.file(path).hexdigest)
      end
      expect(outputs.last.fetch("conformance")).to include(
        "profile" => "strict", "validator_version" => Eikopixel::Png::VERSION,
        "status" => "pass", "findings_count" => 0
      )
    end
  end

  it "keeps EPS bytes and explicitly records why they are unchecked" do
    svg.to_eps.write(input)
    allow(Kernel).to receive(:require).and_call_original
    allow(Kernel).to receive(:require).with("svg_conform").and_raise(LoadError)
    described_class.call(input, targets: [:print], out_dir: out_dir)
    eps, png = JSON.parse(File.read(receipt_path)).fetch("outputs")
    expect(png["format"]).to eq("png")
    expect(File.binread(eps["path"])).to eq(File.binread(input))
    expect(eps["conformance"]).to eq(
      "status" => "unchecked", "reason" => "no EPS/PS conformance basis exists (claricle D22)",
    )
    expect(Dir.children(out_dir)).to contain_exactly("figure.eps", "figure.png", "receipt.json")
  end

  it "reports a corrupt PNG from the written file" do
    svg.write(input)
    allow(Eikogram::Svg::PngRenderer).to receive(:render).and_return(Eikogram::Svg::Png.new("broken".b))
    receipt = described_class.call(input, targets: [:print], out_dir: out_dir)
    check = receipt["outputs"].last.fetch("conformance")
    expect(check).to include("status" => "fail", "profile" => "strict")
    expect(check["findings_count"]).to be_positive
  end

  it "accepts a red stroke under base and only loads the HTML validator" do
    svg.write(input)
    allow(Kernel).to receive(:require).and_call_original
    allow(Kernel).to receive(:require).with("eikopixel-png").and_raise(LoadError)
    receipt = described_class.call(input, targets: [:html], out_dir: out_dir)
    expect(receipt["outputs"].size).to eq(1)
    expect(receipt.dig("outputs", 0, "conformance")).to eq(
      "profile" => "base", "validator_version" => SvgConform::VERSION,
      "status" => "pass", "findings_count" => 0
    )
  end

  it "records a failed base check for an invalid SVG namespace" do
    File.write(input, '<svg xmlns="urn:wrong" viewBox="0 0 10 10"/>')
    described_class.call(input, targets: [:html], out_dir: out_dir)
    check = JSON.parse(File.read(receipt_path)).dig("outputs", 0, "conformance")
    expect(check["status"]).to eq("fail")
    expect(check["findings_count"]).to be_positive
  end

  it "removes the previous receipt when re-publishing fails during PNG rendering" do
    svg.write(input)
    described_class.call(input, out_dir: out_dir)
    expect(File.exist?(receipt_path)).to be(true)

    File.write(input, svg.content.sub(drawing, '<text y="20">Hi</text>'))
    expect { described_class.call(input, out_dir: out_dir) }.to raise_error(Eikogram::Svg::FontError)
    expect(File.exist?(receipt_path)).to be(false)
  end

  context "with text" do
    let(:drawing) { '<text font-family="Lato" y="20">Hello</text>' }

    before { svg.write(input) }

    it "passes the supplied faces through to the renderer and checks its PNG" do
      fonts = { "Lato" => [instance_double(Svgpng::FontFace)] }
      fallbacks = [instance_double(Svgpng::FontFace)]
      png = Eikogram::Svg::Svg.new('<svg width="80" height="30"/>').to_png(fonts: {}, fallback_fonts: [])
      result = instance_double(Svgpng::Result, png_bytes: png.content, warnings: [])
      allow(Svgpng).to receive(:render).with(include("Hello"), profile: {}, fonts: equal(fonts),
                                                               fallback_fonts: equal(fallbacks)).and_return(result)

      receipt = described_class.call(input, out_dir: out_dir, fonts: fonts, fallback_fonts: fallbacks)
      expect(receipt["outputs"].last.dig("conformance", "status")).to eq("pass")
    end

    it "propagates a font error without issuing a receipt" do
      expect { described_class.call(input, out_dir: out_dir) }.to raise_error(Eikogram::Svg::FontError)
      expect(File.exist?(receipt_path)).to be(false)
    end
  end

  { html: "svg_conform", print: "eikopixel-png" }.each do |target, name|
    it "names the missing #{name} gem before emitting files" do
      svg.write(input)
      allow(Kernel).to receive(:require).and_call_original
      allow(Kernel).to receive(:require).with(name).and_raise(LoadError)
      expect { described_class.call(input, targets: [target], out_dir: out_dir) }
        .to raise_error(Eikogram::Svg::ConformanceUnavailable, /#{name}/)
      expect(File.exist?(out_dir)).to be(false)
    end
  end
end
