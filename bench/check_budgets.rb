# frozen_string_literal: true

require "json"
require "yaml"

module CheckBudgets
  SCHEMA = "eikogram-bench-summary/1"
  LIMITS = YAML.safe_load_file(File.join(__dir__, "budgets.yml"))

  module_function

  def violations(row, limits)
    id = row.fetch("id")
    metrics = {
      "allocations" => row.fetch("allocations"),
      "median_ms" => row.fetch("wall_ms").fetch("median"),
      "peak_rss_bytes" => row.fetch("peak_rss_bytes"),
    }
    raise "Invalid limits for #{id}" unless limits.keys.sort == metrics.keys

    metrics.filter_map do |key, value|
      limit = limits.fetch(key)
      check_number!(value, key)
      check_number!(limit, key)
      "#{id} #{key}: #{value} > #{limit}" if value > limit
    end
  end

  def check_number!(value, key)
    return if value.is_a?(Numeric) && value.finite? && value >= 0

    raise "Invalid #{key}: #{value.inspect}"
  end

  def check_cases!(cases)
    ids = cases.map { |row| row.fetch("id") }
    raise "Cases do not match budgets" if ids.empty? || ids.sort != LIMITS.keys.sort
  end

  def check(summary)
    raise "Unknown benchmark schema" unless summary.fetch("schema") == SCHEMA

    cases = summary.fetch("cases")
    check_cases!(cases)
    cases.flat_map { |row| violations(row, LIMITS.fetch(row.fetch("id"))) }
  end
end

if $PROGRAM_NAME == __FILE__
  failures = CheckBudgets.check(JSON.parse(File.read(ARGV.fetch(0))))
  unless failures.empty?
    warn failures.join("\n")
    exit 1 unless ENV["PERF_BUDGET_OVERRIDE"] == "true"

    warn "Budget violations accepted by perf-budget-override"
  end
end
