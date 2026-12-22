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

  def paths
    %w[emfsvg/img.emf eps2svg/img.eps ps2svg/img.ps svg/action_schemaexpg1.svg]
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

  after { FileUtils.remove_entry(report_dir) }

  describe "rake bench CORPUS=dir" do
    # The real conversion engines may be unavailable on a host (a missing
    # native library); the report must still be valid, with the failure
    # recorded per file.
    it "writes a versioned report with one row per manifest file and prints the table" do
      expect { bench_sample }.to output(/Report written to/).to_stdout

      expect(report.keys).to eq(%w[corpus files schema summary versions])
      expect(report["schema"]).to eq("eikogram-bench-report/1")
      expect(report["versions"]).to include("eikogram_svg" => Eikogram::Svg::VERSION, "ruby" => RUBY_VERSION)
      expect(report["files"].map { |file| file["path"] }).to eq(paths)
      expect(report["files"].map { |file| file["status"] }).to all(satisfy { |status| %w[ok error].include?(status) })
    end

    it "accepts JOBS" do
      expect { bench_sample("JOBS" => "2") }.to output(/Report written to/).to_stdout

      expect(report["files"].map { |file| file["path"] }).to eq(paths)
    end

    it "refuses on a manifest mismatch and writes no report" do
      bad = File.join(report_dir, "bad.sha256")
      File.write(bad, File.read(manifest).sub(/\A\h{64}/, "0" * 64))

      expect { bench_sample("MANIFEST" => bad) }
        .to raise_error(SystemExit).and output(%r{bench refused.*emfsvg/img\.emf: expected 0{64}}m).to_stderr
      expect(File.exist?(report_path)).to be(false)
    end
  end

  describe "#run" do
    let(:result) { described_class.new(corpus: corpus, manifest: manifest, converter: fake_converter).run }

    it "reports one timed ok row per file, ordered by path, with no diagnostics or losses" do
      expect(result["files"].map { |file| file["path"] }).to eq(paths)
      expect(result["files"]).to all(include("status" => "ok", "sha256" => match(/\A\h{64}\z/),
                                             "wall_ms" => be >= 0, "output_bytes" => be_positive))
      expect(result.to_s).not_to match(/diagnostics|losses/)
    end

    it "summarises the run" do
      expect(result["summary"]).to include("files" => 4, "ok" => 4, "failed" => 0)
    end

    it "converts SVG to EPS and the others to SVG" do
      targets = result["files"].to_h { |file| [file["path"], file["target"]] }

      expect(targets).to include("emfsvg/img.emf" => "svg", "svg/action_schemaexpg1.svg" => "eps")
    end

    it "keeps the order with several jobs" do
      parallel = described_class.new(corpus: corpus, manifest: manifest, jobs: 3, converter: fake_converter).run

      expect(parallel["files"].map { |file| file["path"] }).to eq(paths)
    end

    it "records a failing conversion as an error row and counts it" do
      failing = ->(*) { raise "boom" }
      failed = described_class.new(corpus: corpus, manifest: manifest, converter: failing).run

      expect(failed["files"].first).to include("status" => "error", "error" => "RuntimeError: boom")
      expect(failed["summary"]).to include("ok" => 0, "failed" => 4)
    end

    it "prints a summary table" do
      table = described_class.summary_table(result)

      expect(table).to match(%r{emfsvg/img\.emf\s+emf\s+-> svg\s+ok})
      expect(table).to end_with(" total").and include("4 ok, 0 failed")
    end

    it "refuses when a manifest file is missing from the corpus" do
      missing = File.join(report_dir, "missing.sha256")
      File.write(missing, "#{'a' * 64}  nope/none.svg\n")

      expect { described_class.new(corpus: corpus, manifest: missing).run }
        .to raise_error(described_class::ManifestMismatch, %r{nope/none\.svg: missing})
    end
  end
end
