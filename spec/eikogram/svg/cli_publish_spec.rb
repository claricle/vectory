# frozen_string_literal: true

require "spec_helper"
require "eikogram/svg/cli"
require "open3"
require "rbconfig"
require "stringio"

RSpec.describe Eikogram::Svg::CLI do
  let(:directory) { Dir.mktmpdir("cli-publish") }
  let(:input) { File.join(directory, "figure.svg") }
  let(:out_dir) { File.join(directory, "out") }
  let(:arguments) { ["publish", input, "--targets", "html,print", "--out", out_dir] }

  before do
    File.write(input, '<svg xmlns="http://www.w3.org/2000/svg" width="20" height="10" viewBox="0 0 20 10"><rect width="20" height="10"/></svg>')
    allow(Eikogram::Svg.ui).to receive(:error)
  end

  after { FileUtils.remove_entry(directory) }

  def run_publish(args)
    previous = $stdout
    $stdout = StringIO.new
    status = described_class.start(args)
    [status, $stdout.string]
  ensure
    $stdout = previous
  end

  it "publishes both targets and prints the complete formatted receipt" do
    status, output = run_publish(arguments)
    receipt = JSON.parse(File.read(File.join(out_dir, "receipt.json")))

    expect(status).to eq(0)
    expect(output).to eq("#{JSON.pretty_generate(receipt)}\n")
    expect(receipt.fetch("outputs").map { |file| file.fetch("format") }).to eq(%w[svg eps png])
    expect(receipt.dig("outputs", 1, "conformance", "status")).to eq("unchecked")
    receipt.fetch("outputs").each { |file| expect(File).to exist(file.fetch("path")) }
  end

  it "passes selected targets and output directory to Publish and prints compact JSON" do
    receipt = { "input" => input, "outputs" => [] }
    allow(Eikogram::Svg::Publish).to receive(:call).with(input, targets: [:html], out_dir: out_dir).and_return(receipt)
    expect(Eikogram::Svg::Publish).to receive(:call).with(input, targets: [:html], out_dir: out_dir)

    status, output = run_publish(["publish", input, "--targets", "html", "--out", out_dir, "--json"])

    expect(status).to eq(0)
    expect(output).to eq("#{JSON.generate(receipt)}\n")
  end

  %w[svg png].each do |format|
    it "returns non-zero and retains the receipt when #{format} fails among other outputs" do
      receipt = { "outputs" => [
        { "format" => "eps", "conformance" => { "status" => "unchecked" } },
        { "format" => format, "conformance" => { "status" => "fail" } },
        { "format" => "svg", "conformance" => { "status" => "pass" } },
      ] }
      allow(Eikogram::Svg::Publish).to receive(:call).and_return(receipt)

      status, output = run_publish(arguments + ["--json"])

      expect(status).to eq(described_class::STATUS_CONVERSION_ERROR)
      expect(JSON.parse(output)).to eq(receipt)
    end
  end

  it "exits non-zero through the executable on a real conformance failure" do
    File.write(input, '<svg xmlns="urn:wrong" viewBox="0 0 10 10"/>')
    stdout, _stderr, status = Open3.capture3(
      RbConfig.ruby, "-Ilib", "exe/eikogram-svg", "publish", input,
      "--targets", "html", "--out", out_dir, "--json"
    )

    expect(status.exitstatus).to eq(described_class::STATUS_CONVERSION_ERROR)
    expect(JSON.parse(stdout).dig("outputs", 0, "conformance", "status")).to eq("fail")
    expect(JSON.parse(stdout)).to eq(JSON.parse(File.read(File.join(out_dir, "receipt.json"))))
  end

  ["unknown", "html,"].each do |targets|
    it "rejects invalid targets #{targets.inspect}" do
      expect(Eikogram::Svg.ui).to receive(:error).with(/Unknown publish target/)
      status, output = run_publish(["publish", input, "--targets", targets, "--out", out_dir])

      expect(status).not_to eq(0)
      expect(output).to eq("")
      expect(File).not_to exist(out_dir)
    end
  end

  [[], ["--targets", "html"], ["--out", "out"]].each do |options|
    it "rejects missing required options #{options.inspect} before publishing" do
      expect(Eikogram::Svg::Publish).not_to receive(:call)
      expect { expect(run_publish(["publish", input, *options]).first).not_to eq(0) }.to output.to_stderr
    end
  end

  it "reports a missing input without printing a receipt" do
    File.delete(input)
    expect(Eikogram::Svg.ui).to receive(:error)

    status, output = run_publish(arguments)

    expect(status).not_to eq(0)
    expect(output).to eq("")
  end

  it "reports conversion errors without printing a receipt" do
    allow(Eikogram::Svg::Publish).to receive(:call).and_raise(Eikogram::Svg::FontError, "missing font")
    expect(Eikogram::Svg.ui).to receive(:error).with("missing font")

    expect(run_publish(arguments)).to eq([described_class::STATUS_CONVERSION_ERROR, ""])
  end

  it "documents publishing and its options in help" do
    status, output = run_publish(["publish", "--help"])

    expect(status).to eq(0)
    expect(output).to include("eikogram-svg publish INPUT", "--targets", "--out", "--json")
  end
end
