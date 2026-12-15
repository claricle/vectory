# frozen_string_literal: true

require "spec_helper"
require_relative "../../bench/transform"

RSpec.describe CheckBudgets do
  let(:summary) { JSON.parse(File.read("bench/summary.example.json")) }
  let(:row) { summary.fetch("cases").first }
  let(:limits) { described_class::LIMITS.fetch(row.fetch("id")) }

  # Exercise the keywords used by this schema without adding a gem dependency.
  def validate(value, schema)
    return expect(value).to eq(schema["const"]) if schema.key?("const")
    return expect(schema["enum"]).to include(value) if schema.key?("enum")

    validate_type(value, schema.fetch("type"))
    validate_constraints(value, schema)
  end

  def validate_constraints(value, schema)
    case value
    when Hash then validate_object(value, schema)
    when Array then validate_array(value, schema)
    when String then validate_string(value, schema)
    when Numeric then expect(value).to be >= schema.fetch("minimum")
    end
  end

  def validate_array(value, schema)
    expect(value.size).to be >= schema.fetch("minItems")
    value.each { |item| validate(item, schema.fetch("items")) }
  end

  def validate_object(value, schema)
    keys = value.keys
    expect(keys).to include(*schema.fetch("required"))
    expect(keys).to eq(keys.sort)
    properties = schema.fetch("properties")
    value.each { |key, item| validate(item, properties.fetch(key)) }
  end

  def validate_string(value, schema)
    expect(value.size).to be >= schema.fetch("minLength", 0)
    expect(value).to match(Regexp.new(schema["pattern"])) if schema.key?("pattern")
  end

  def validate_type(value, type)
    types = { "object" => Hash, "array" => Array, "string" => String,
              "integer" => Integer, "number" => Numeric }
    expect(value).to be_a(types.fetch(type))
  end

  def run_checker(override)
    Dir.mktmpdir do |dir|
      path = File.join(dir, "summary.json")
      File.write(path, JSON.generate(summary))
      Open3.capture2e({ "PERF_BUDGET_OVERRIDE" => override },
                      RbConfig.ruby, "bench/check_budgets.rb", path)
    end
  end

  it "validates the generated example and fresh worker results against the schema" do
    schema = JSON.parse(File.read("bench/summary.schema.json"))
    output, status = Open3.capture2(RbConfig.ruby, "bench/transform.rb")
    expect(status).to be_success
    [summary, JSON.parse(output)].each do |report|
      validate(report, schema)
      expect(report.fetch("cases").map { |item| item.fetch("id") }).to eq(described_class::LIMITS.keys.sort)
    end
  end

  it "allows equality at every limit" do
    row["wall_ms"]["median"] = limits.fetch("median_ms")
    row["allocations"] = limits.fetch("allocations")
    row["peak_rss_bytes"] = limits.fetch("peak_rss_bytes")
    expect(described_class.violations(row, limits)).to be_empty
  end

  it "reports all violations even when the saved status says pass" do
    row["wall_ms"]["median"] = limits.fetch("median_ms") + 1
    row["allocations"] = limits.fetch("allocations") + 1
    row["peak_rss_bytes"] = limits.fetch("peak_rss_bytes") + 1
    output, status = run_checker("false")
    expect(status).not_to be_success
    expect(output).to include("svg-parse median_ms", "svg-parse allocations",
                              "svg-parse peak_rss_bytes")
  end

  it "keeps violations visible when the label permits them" do
    row["allocations"] = limits.fetch("allocations") + 1
    output, status = run_checker("true")
    expect(status).to be_success
    expect(output).to include("svg-parse allocations", "perf-budget-override")
  end

  it "rejects missing cases even with the override" do
    summary.fetch("cases").pop
    expect(run_checker("true").last).not_to be_success
  end

  it "measures the pinned LF bytes after a CRLF checkout of text fixtures" do
    allow(File).to receive(:binread).and_call_original
    %w[svg-parse transform/ps transform/eps].each do |id|
      path = File.expand_path(TransformBench::CORPUS.fetch(id).fetch("path"))
      original = File.binread(path).gsub("\r\n", "\n")
      allow(File).to receive(:binread).with(path).and_return(original.gsub("\n", "\r\n"))
      expect(TransformBench.input_bytes(id)).to eq(original)
    end
  end

  it "rejects a changed fixture before measuring it" do
    allow(File).to receive(:binread).and_call_original
    allow(File).to receive(:binread).with(File.expand_path(row.dig("input", "path"))).and_return("changed")
    expect { TransformBench.worker(row.fetch("id")) }.to raise_error(/SHA256 mismatch/)
  end
end
