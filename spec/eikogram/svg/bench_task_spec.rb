# frozen_string_literal: true

require "spec_helper"
require "rake"
require "tmpdir"
require "eikogram/svg/bench"

RSpec.describe Eikogram::Svg::Bench do
  let(:corpus) { File.expand_path("../../examples", __dir__) }
  let(:manifest) { File.expand_path("../../../bench/sample-corpus.sha256", __dir__) }
  let(:report_dir) { Dir.mktmpdir }
  let(:report_path) { File.join(report_dir, "report.json") }

  def fake_converter
    ->(_path, _format, target) { "converted to #{target}" }
  end

  def report
    JSON.parse(File.read(report_path))
  end

  def ids
    %w[corpus/svg/action_schemaexpg1.svg corpus/svg/hotspot.svg]
  end

  # Drives `rake bench CORPUS=... MANIFEST=...` through rakelib/bench.rake.
  def run_task(env)
    saved = ENV.to_h
    env.each { |key, value| ENV[key] = value }
    Rake.application = Rake::Application.new
    load File.expand_path("../../../rakelib/bench.rake", __dir__)
    Rake.application["bench"].invoke
  ensure
    ENV.replace(saved)
    Rake.application = nil
  end

  def bench_sample(extra = {})
    run_task({ "CORPUS" => corpus, "MANIFEST" => manifest, "REPORT" => report_path }.merge(extra))
  end

  # The keywords bench/summary.schema.json uses, checked without a new gem.
  # rubocop:disable Metrics/AbcSize, Metrics/CyclomaticComplexity, Metrics/PerceivedComplexity
  def schema_errors(value, schema, path = "$")
    return ["#{path}: expected #{schema['const'].inspect}"] if schema.key?("const") && value != schema["const"]
    return ["#{path}: #{value.inspect} not in enum"] if schema.key?("enum") && !schema["enum"].include?(value)

    case value
    when Hash then object_errors(value, schema, path)
    when Array then array_errors(value, schema, path)
    else scalar_errors(value, schema, path)
    end
  end

  def object_errors(value, schema, path)
    props = schema.fetch("properties", {})
    errors = (schema.fetch("required", []) - value.keys).map { |key| "#{path}: missing #{key}" }
    errors += (value.keys - props.keys).map { |key| "#{path}: unexpected #{key}" } if schema["additionalProperties"] == false
    errors + value.flat_map { |key, item| props.key?(key) ? schema_errors(item, props[key], "#{path}.#{key}") : [] }
  end

  def array_errors(value, schema, path)
    errors = value.size < schema.fetch("minItems", 0) ? ["#{path}: too few items"] : []
    errors + value.each_with_index.flat_map { |item, i| schema_errors(item, schema.fetch("items"), "#{path}[#{i}]") }
  end

  def scalar_errors(value, schema, path)
    errors = []
    errors << "#{path}: not a string" if schema["type"] == "string" && !value.is_a?(String)
    errors << "#{path}: not an integer" if schema["type"] == "integer" && !value.is_a?(Integer)
    errors << "#{path}: no match" if schema["pattern"] && !value.to_s.match?(schema["pattern"])
    errors << "#{path}: below minimum" if schema["minimum"] && value.is_a?(Numeric) && value < schema["minimum"]
    errors
  end
  # rubocop:enable Metrics/AbcSize, Metrics/CyclomaticComplexity, Metrics/PerceivedComplexity

  after { FileUtils.remove_entry(report_dir) }

  describe "rake bench CORPUS=dir" do
    before { stub_const("#{described_class}::DEFAULT_CONVERTER", fake_converter) }

    it "writes a report that validates against bench/summary.schema.json" do
      expect { bench_sample }.to output(/pass/).to_stdout

      schema = JSON.parse(File.read(File.expand_path("../../../bench/summary.schema.json", __dir__)))
      expect(schema_errors(report, schema)).to eq([])
    end

    it "reports one case per manifest file, ordered by id, with the pinned inputs" do
      expect { bench_sample }.to output.to_stdout

      expect(report["cases"].map { |row| row["id"] }).to eq(ids)
      expect(report["cases"].map { |row| row.dig("input", "path") }).to eq(ids.map { |id| id.delete_prefix("corpus/") })
      expect(report["cases"]).to all(include("iterations" => 1, "status" => satisfy { |s| %w[pass over_budget].include?(s) }))
    end

    it "prints the summary table and where the report went" do
      expect { bench_sample }.to output(%r{corpus/svg/hotspot\.svg.*ms.*objects.*\n\d+ pass, \d+ over budget}).to_stdout
    end

    it "accepts JOBS" do
      expect { bench_sample("JOBS" => "2") }.to output.to_stdout

      expect(report["cases"].map { |row| row["id"] }).to eq(ids)
    end

    it "refuses on a manifest mismatch and writes no report" do
      bad = File.join(report_dir, "bad.sha256")
      File.write(bad, File.read(manifest).sub(/\A\h{64}/, "0" * 64))

      expect { bench_sample("MANIFEST" => bad) }
        .to raise_error(SystemExit).and output(%r{bench refused.*svg/action_schemaexpg1\.svg: expected 0{64}}m).to_stderr
      expect(File.exist?(report_path)).to be(false)
    end

    it "fails the run, naming the files, when a conversion fails, and writes no report" do
      stub_const("#{described_class}::DEFAULT_CONVERTER", ->(*) { raise "boom" })

      expect { bench_sample }.to raise_error(SystemExit).and output(%r{bench failed.*svg/hotspot\.svg: RuntimeError: boom}m).to_stderr
      expect(File.exist?(report_path)).to be(false)
    end
  end

  describe "#run" do
    let(:result) { described_class.new(corpus: corpus, manifest: manifest, converter: fake_converter).run }

    it "uses the eikogram-bench-summary/1 format for this repository" do
      expect(result).to include("schema" => "eikogram-bench-summary/1", "repo" => "eikogram/eikogram-svg-ruby")
      expect(result["commit"]).to match(/\A\h{40}\z/)
    end

    it "marks a case over budget when it exceeds the pinned limits" do
      allow(TransformBench).to receive(:peak_rss_bytes).and_return(2**40)

      expect(result["cases"].map { |row| row["status"] }).to all(eq("over_budget"))
    end

    it "calls the normal conversion API by default" do
      pdf = double(content: "%PDF") # rubocop:disable RSpec/VerifiedDoubles
      svg = double(to_pdf: pdf) # rubocop:disable RSpec/VerifiedDoubles
      stub_const("Eikogram::Svg::Svg", double(from_path: svg)) # rubocop:disable RSpec/VerifiedDoubles

      expect(described_class::DEFAULT_CONVERTER.call("x.svg", :svg, "pdf")).to eq("%PDF")
    end

    it "fails the run, not the worker thread, when detection raises" do
      allow(Eikogram::Svg::FileMagic).to receive(:detect).and_call_original
      allow(Eikogram::Svg::FileMagic).to receive(:detect).with(%r{svg/hotspot\.svg\z}).and_raise(Errno::EACCES)

      expect { described_class.new(corpus: corpus, manifest: manifest, jobs: 2, converter: fake_converter).run }
        .to raise_error(described_class::ConversionFailed, %r{\A1 of 2 conversions failed:\n  svg/hotspot\.svg: Errno::EACCES})
    end

    it "fails the run for an input format it cannot convert" do
      allow(Eikogram::Svg::FileMagic).to receive(:detect).and_return(:eps)

      expect { result }.to raise_error(described_class::ConversionFailed, /2 of 2.*unsupported input format/m)
    end

    it "takes its budget from the loosest pinned limits, whatever the case names" do
      allow(CheckBudgets::LIMITS).to receive(:values).and_return(
        [{ "median_ms" => 1, "allocations" => 9, "peak_rss_bytes" => 7 },
         { "median_ms" => 5, "allocations" => 3, "peak_rss_bytes" => 8 }],
      )

      expect(result["cases"].first["budget"]).to eq("allocations" => 9, "median_ms" => 5, "peak_rss_bytes" => 8)
    end

    it "refuses when a manifest file is missing from the corpus" do
      missing = File.join(report_dir, "missing.sha256")
      File.write(missing, "#{'a' * 64}  nope/none.svg\n")

      expect { described_class.new(corpus: corpus, manifest: missing).run }
        .to raise_error(described_class::ManifestMismatch, %r{nope/none\.svg: missing})
    end
  end
end
