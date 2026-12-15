# frozen_string_literal: true

require "spec_helper"
require "svgpng"

RSpec.describe Vectory::Diagnostics do
  let(:directory) { Dir.mktmpdir }
  let(:input_path) { File.join(directory, "input.dat") }
  let(:output_path) { File.join(directory, "output.png") }

  before do
    File.write(input_path, '<svg xmlns="http://www.w3.org/2000/svg" width="2" height="3"/>')
  end

  after { FileUtils.remove_entry(directory) }

  def build(&block)
    described_class.build(input_path: input_path, output_format: :png,
                          output_path: output_path, &block)
  end

  it "records one successful conversion with content-detected format and elapsed seconds" do
    allow(Process).to receive(:clock_gettime).with(Process::CLOCK_MONOTONIC)
      .and_return(10.0, 10.25)
    calls = 0
    record = build do
      calls += 1
      Vectory::Svg.from_path(input_path).to_png(fonts: {}, fallback_fonts: []).write(output_path)
    end

    expect(calls).to eq(1)
    expect(File.binread(output_path)).to start_with("\x89PNG\r\n\x1a\n".b)
    expect(record.to_h).to eq(
      input_path: input_path, input_format: "svg", output_format: "png",
      output_path: output_path, status: "ok", error_class: nil,
      error_message: nil, exit_status: 0, warnings: [], duration: 0.25
    )
  end

  {
    Vectory::ConversionError => 4,
    Vectory::FontError => 4,
    Vectory::SystemCallError => 5,
    Vectory::RendererLoadError => 5,
    Vectory::Error => 1,
  }.each do |error_class, exit_status|
    it "records #{error_class} with exit status #{exit_status}" do
      record = build { raise error_class, "conversion failed" }

      expect(record.to_h).to include(
        input_path: input_path, input_format: "svg", output_format: "png",
        output_path: output_path, status: "error", error_class: error_class.name,
        error_message: "conversion failed", exit_status: exit_status, warnings: []
      )
      expect(record.duration).to be >= 0
    end
  end

  it "does not swallow errors outside Vectory" do
    expect { build { raise ArgumentError, "bad call" } }
      .to raise_error(ArgumentError, "bad call")
  end

  it "captures detection errors without invoking the conversion" do
    allow(Vectory::FileMagic).to receive(:detect).and_raise(Vectory::ParsingError, "bad input")
    record = build { raise "must not run" }

    expect(record.input_format).to be_nil
    expect(record.status).to eq("error")
    expect(record.error_class).to eq("Vectory::ParsingError")
  end

  it "maps PNG font substitutions to hashes with stable JSON key order" do
    fields = { requested_family: "Missing", selected_family: "Fallback",
               style: "normal", weight: 400, stretch: "normal", scalars: [0x41, 0x6F22] }
    warning = Svgpng::FontSubstitutionWarning.new(**fields)
    record = build { Vectory::Png.new("png bytes", warnings: [warning]) }
    keys = %w[input_path input_format output_format output_path status
              error_class error_message exit_status warnings duration]

    expect(record.warnings).to eq([fields])
    expect(record.to_h.keys.map(&:to_s)).to eq(keys)
    json = JSON.parse(record.to_json)
    expect(json.keys).to eq(keys)
    expect(json["warnings"]).to eq([fields.transform_keys(&:to_s)])
    expect(json["warnings"].first.keys).to eq(%w[requested_family selected_family style weight stretch scalars])
    expect(JSON.generate(record)).to eq(record.to_json)
  end

  it "copies and deeply freezes caller-owned data and cannot be changed through serialization" do
    attributes = build { Vectory::Image.new }.to_h
    family = +"Missing"
    warnings = [{ requested_family: family, scalars: [65] }]
    attributes[:warnings] = warnings
    path = attributes[:input_path].dup
    attributes[:input_path] = path
    record = described_class.new(**attributes)
    family.replace("Changed")
    warnings.first[:scalars] << 66
    path.replace("changed.svg")

    expect(record.input_path).to eq(input_path)
    expect(record.warnings).to eq([{ requested_family: "Missing", scalars: [65] }])
    expect(record).to be_frozen
    expect { record.input_path.replace("changed") }.to raise_error(FrozenError)
    expect { record.warnings << {} }.to raise_error(FrozenError)
    expect { record.to_h[:warnings].first[:scalars] << 67 }.to raise_error(FrozenError)
    expect { record.warnings.first[:requested_family].replace("changed") }.to raise_error(FrozenError)
    expect { record.warnings.first[:extra] = true }.to raise_error(FrozenError)
    record.to_h[:status] = "error"
    expect(record.status).to eq("ok")
  end
end
