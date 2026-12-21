# frozen_string_literal: true

require "spec_helper"
require "asciidoctor"
require "eikogram/svg/asciidoctor"
require "open3"

RSpec.describe Eikogram::Svg::Asciidoctor do
  let(:directory) { Dir.mktmpdir("eikogram-svg-asciidoctor") }
  let(:fixture) { File.expand_path("../../fixtures/asciidoctor/figure.adoc", __dir__) }
  let(:svg) do
    Eikogram::Svg::Svg.new(<<~SVG)
      <svg xmlns="http://www.w3.org/2000/svg" width="80" height="30" viewBox="0 0 80 30">
        <rect width="20" height="10"/>
      </svg>
    SVG
  end

  after { FileUtils.remove_entry(directory) }

  def load_document(source, **options)
    Asciidoctor.load(source, safe: :unsafe, base_dir: directory, **options)
  end

  def receipt(block)
    JSON.parse(File.read(block.attr("eikogram-svg-receipt")))
  end

  it "converts the EMF fixture to HTML referencing a checked SVG and a receipt" do
    FileUtils.cp(fixture, File.join(directory, "figure.adoc"))
    svg.to_emf.write(File.join(directory, "figure.emf"))

    logger = Asciidoctor::MemoryLogger.new
    document = Asciidoctor.convert_file(File.join(directory, "figure.adoc"), safe: :unsafe, logger: logger)
    block = document.find_by(context: :image).first
    html = File.read(File.join(directory, "figure.html"))
    output = receipt(block).fetch("outputs").first

    expect(html).to include("src=\"#{block.attr('target')}\"")
    expect(File.expand_path(block.attr("target"), directory)).to eq(output.fetch("path"))
    expect(output.fetch("format")).to eq("svg")
    verdict = SvgConform.validate_file(output.fetch("path"), profile: :base)
    expect(output.fetch("conformance")).to include(
      "status" => verdict.valid? ? "pass" : "fail", "profile" => "base", "validator_version" => SvgConform::VERSION,
    )
    expect(File).to exist(output.fetch("path"))
    expect(block.attr("alt")).to eq("Vector figure")
    expect(block.attr("width")).to eq("120")
    expect(block.title).to eq("A vector figure")
  end

  it "publishes image blocks inside AsciiDoc table cells" do
    svg.write(File.join(directory, "figure.svg"))
    document = load_document("|===\na|image::figure.svg[]\n|===")
    block = document.find_by(context: :image, traverse_documents: true).first
    target = "eikogram-svg/figure.svg/html/figure.svg"

    expect(block.attr("target")).to eq(target)
    expect(document.convert).to include(%(src="#{target}"))
    expect(File).to exist(File.join(directory, target))
    expect(receipt(block).dig("outputs", 0, "conformance", "status")).to eq("pass")
  end

  %w[emf ps eps svg].each do |format|
    it "publishes a #{format.upcase} target relative to imagesdir" do
      FileUtils.mkdir_p(File.join(directory, "images"))
      image = format == "svg" ? svg : svg.public_send("to_#{format}")
      image.write(File.join(directory, "images", "figure.#{format.upcase}"))
      document = load_document("image::figure.#{format.upcase}[]", logger: Asciidoctor::MemoryLogger.new,
                                                                   attributes: { "imagesdir" => "images" })
      block = document.find_by(context: :image).first

      output = receipt(block).fetch("outputs").first
      verdict = SvgConform.validate_file(output.fetch("path"), profile: :base)
      expect(output.dig("conformance", "status")).to eq(verdict.valid? ? "pass" : "fail")
      expect(document.convert).to include("src=\"images/#{block.attr('target')}\"")
      expect(File).to exist(File.join(directory, "images", block.attr("target")))
    end
  end

  %w[pdf docx].each do |backend|
    it "publishes print assets and selects PNG for #{backend}" do
      svg.write(File.join(directory, "figure.svg"))
      document = load_document("image::figure.svg[]", extensions: false,
                                                      attributes: { "eikogram-svg-conformance" => "error" })
      allow(document).to receive(:backend).and_return(backend)
      described_class::Treeprocessor.new.process(document)
      block = document.find_by(context: :image).first

      expect(block.attr("target")).to end_with(".png")
      expect(receipt(block).fetch("outputs").map { |output| output.fetch("format") }).to eq(%w[eps png])
      expect(receipt(block).dig("outputs", 1, "conformance", "status")).to eq("pass")
    end
  end

  it "keeps receipts separate for figures with the same basename" do
    %w[first second].each do |name|
      FileUtils.mkdir_p(File.join(directory, name))
      svg.write(File.join(directory, name, "figure.svg"))
    end
    document = load_document("image::first/figure.svg[]\n\nimage::second/figure.svg[]")
    blocks = document.find_by(context: :image)

    expect(blocks.map { |block| block.attr("eikogram-svg-receipt") }.uniq.size).to eq(2)
    expect(blocks.map { |block| receipt(block).fetch("input") }).to eq(
      %w[first second].map { |name| File.join(directory, name, "figure.svg") },
    )
  end

  it "leaves other image formats and inline images alone" do
    expect(Eikogram::Svg::Publish).not_to receive(:call)
    document = load_document("image::figure.png[]\n\nimage:figure.emf[]")

    expect(document.convert).to include('src="figure.png"', 'src="figure.emf"')
  end

  %w[https://example.org/logo.svg missing.emf].each do |target|
    it "preserves the image link for #{target} without publishing it" do
      expect(Eikogram::Svg::Publish).not_to receive(:call)
      document = load_document("image::#{target}[]")
      block = document.find_by(context: :image).first

      expect(block.attr("eikogram-svg-receipt")).to be_nil
      expect(document.convert).to include(%(src="#{target}"))
    end
  end

  it "preserves relative image links under a remote imagesdir" do
    expect(Eikogram::Svg::Publish).not_to receive(:call)
    document = load_document("image::logo.svg[]", attributes: { "imagesdir" => "https://example.org/images" })

    expect(document.convert).to include('src="https://example.org/images/logo.svg"')
  end

  it "leaves unsupported backends alone" do
    document = load_document("image::figure.emf[]", extensions: false)
    allow(document).to receive(:backend).and_return("docbook5")
    expect(Eikogram::Svg::Publish).not_to receive(:call)

    described_class::Treeprocessor.new.process(document)
    expect(document.find_by(context: :image).first.attr("target")).to eq("figure.emf")
  end

  context "when conformance fails" do
    before { File.write(File.join(directory, "figure.svg"), '<svg xmlns="urn:wrong" viewBox="0 0 10 10"/>') }

    it "warns by default and retains the failed receipt" do
      logger = Asciidoctor::MemoryLogger.new
      document = load_document("image::figure.svg[]", logger: logger)
      block = document.find_by(context: :image).first

      expect(receipt(block).dig("outputs", 0, "conformance", "status")).to eq("fail")
      expect(logger.messages).to include(include(severity: :WARN, message: include("conformance", "figure.svg")))
      expect(document.convert).to include(block.attr("target"))
    end

    it "raises under the error policy" do
      expect do
        load_document("image::figure.svg[]", attributes: { "eikogram-svg-conformance" => "error" })
      end.to raise_error(Eikogram::Svg::Asciidoctor::ConformanceError, /conformance.*figure.svg/)
    end
  end

  it "rejects an unknown conformance policy" do
    expect do
      load_document("image::figure.svg[]", attributes: { "eikogram-svg-conformance" => "ignore" })
    end.to raise_error(ArgumentError, /eikogram-svg-conformance.*warn.*error/)
  end

  it "propagates conversion errors under the default warn policy" do
    svg.write(File.join(directory, "figure.svg"))
    allow(Eikogram::Svg::Publish).to receive(:call).and_raise(Eikogram::Svg::FontError, "missing font")

    expect { load_document("image::figure.svg[]") }.to raise_error(Eikogram::Svg::FontError, /missing font/)
  end

  it "does not load Asciidoctor when required without it" do
    script = 'require "eikogram/svg/asciidoctor"; abort "loaded Asciidoctor" if defined?(::Asciidoctor)'
    output, status = Open3.capture2e(RbConfig.ruby, "-Ilib", "-e", script)

    expect(status.success?).to be(true), output
  end
end
