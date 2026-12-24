# frozen_string_literal: true

require "digest"
require "json"
require "open3"
require "eikogram/svg"
require_relative "../../../bench/transform"

module Eikogram
  module Svg
    # The one-command benchmark runner behind `rake bench CORPUS=dir`.
    #
    # It checks every corpus file against a pinned SHA-256 manifest
    # (`sha256sum` format: "<hex>  <path relative to the corpus>"), converts
    # each file once through the normal conversion API, and returns a summary
    # in the existing eikogram-bench-summary/1 format (bench/summary.schema.json),
    # one case per file. A file that cannot be converted fails the run: the
    # format has no way to record a failed case, so no report is written.
    #
    # Each case is one cold sample (iterations 1, no warmup), measured against
    # the loosest limit of each metric among the pinned cases in
    # bench/budgets.yml, so the lookup does not depend on case names.
    class Bench
      SCHEMA = CheckBudgets::SCHEMA
      REPO = "eikogram/eikogram-svg-ruby"
      DEFAULT_MANIFEST = "corpus.sha256"
      DEFAULT_REPORT = "bench/report.json"
      # Input format => the output format the benchmark converts it to. This
      # gem converts SVG only (to PNG and PDF); the EMF, EPS and PS layer
      # lives in claricle.
      TARGETS = { svg: "pdf" }.freeze
      TEXT_EXTENSIONS = %w[.svg .ps .eps].freeze

      # The normal conversion API, once per file: returns the output content.
      DEFAULT_CONVERTER = Ractor.make_shareable(lambda do |path, input_format, target|
        Eikogram::Svg.const_get(input_format.to_s.capitalize).from_path(path).public_send("to_#{target}").content
      end)

      class ManifestMismatch < Eikogram::Svg::Error; end

      class ConversionFailed < Eikogram::Svg::Error; end

      # converter: a callable (path, input_format, target) -> output content;
      # the default is the real conversion API.
      def initialize(corpus:, manifest: nil, jobs: 1, converter: DEFAULT_CONVERTER)
        @converter = converter
        @corpus = File.expand_path(corpus)
        @manifest = File.expand_path(manifest || File.join(@corpus, DEFAULT_MANIFEST))
        @jobs = [Integer(jobs), 1].max
      end

      # Verify, run and return the summary (a Hash); refuses on any mismatch
      # before a single conversion runs, and raises ConversionFailed, naming
      # every file, when any conversion fails.
      def run
        rows = measure_all(verified_entries)
        failures = rows.select { |row| row.key?("error") }
        unless failures.empty?
          raise ConversionFailed,
                "#{failures.size} of #{rows.size} conversions failed:\n  " \
                "#{failures.map { |row| "#{row['path']}: #{row['error']}" }.join("\n  ")}"
        end

        summary(rows)
      end

      def write(path = DEFAULT_REPORT)
        result = run
        File.write(path, "#{JSON.pretty_generate(result)}\n")
        result
      end

      def self.summary_table(report)
        rows = report.fetch("cases").map { |row| table_row(row) }
        counts = report.fetch("cases").map { |row| row.fetch("status") }.tally
        rows << "#{counts.fetch('pass', 0)} pass, #{counts.fetch('over_budget', 0)} over budget"
        rows.join("\n")
      end

      def self.table_row(row)
        format("%-44<id>s %10<ms>.3f ms %10<allocations>d objects  %<status>s",
               id: row["id"], ms: row.dig("wall_ms", "median"),
               allocations: row["allocations"], status: row["status"])
      end

      private

      def verified_entries
        raise ManifestMismatch, "Manifest not found: #{@manifest}" unless File.file?(@manifest)

        entries = parse_manifest
        raise ManifestMismatch, "Manifest lists no files: #{@manifest}" if entries.empty?

        problems = entries.filter_map { |entry| mismatch(entry) }
        unless problems.empty?
          raise ManifestMismatch,
                "Corpus #{@corpus} does not match #{@manifest}:\n  #{problems.join("\n  ")}"
        end

        entries
      end

      def parse_manifest
        lines = File.readlines(@manifest, chomp: true).reject { |line| line.strip.empty? || line.start_with?("#") }
        lines.map { |line| parse_line(line) }.sort_by { |entry| entry["path"] }
      end

      def parse_line(line)
        sha, path = line.match(/\A([0-9a-f]{64}) [ *](.+)\z/)&.captures
        raise ManifestMismatch, "Malformed manifest line: #{line.inspect}" unless sha

        { "path" => path, "sha256" => sha }
      end

      def mismatch(entry)
        full = full_path(entry["path"])
        return "#{entry['path']}: missing" unless File.file?(full)

        actual = digest(full)
        "#{entry['path']}: expected #{entry['sha256']}, got #{actual}" unless actual == entry["sha256"]
      end

      # Text fixtures are hashed with LF endings, so a CRLF checkout
      # (autocrlf) does not break the pin (as in bench/transform.rb).
      def digest(full)
        data = File.binread(full)
        data = data.gsub("\r\n", "\n") if TEXT_EXTENSIONS.include?(File.extname(full))
        Digest::SHA256.hexdigest(data)
      end

      def full_path(relative)
        File.expand_path(relative, @corpus)
      end

      def measure_all(entries)
        queue = Queue.new
        entries.each_with_index { |entry, index| queue << [entry, index] }
        results = Array.new(entries.size)
        Array.new(@jobs) { Thread.new { drain(queue, results) } }.each(&:join)
        results
      end

      def drain(queue, results)
        loop do
          entry, index = queue.pop(true)
          results[index] = measure(entry)
        end
      rescue ThreadError
        nil
      end

      # Detection and conversion share one rescue, so a failing file becomes a
      # failure row instead of escaping its worker thread.
      def measure(entry)
        full = full_path(entry["path"])
        input_format = FileMagic.detect(full)
        target = TARGETS[input_format] or raise Eikogram::Svg::Error, "unsupported input format"

        sample(entry, full, input_format, target)
      rescue StandardError, LoadError => e
        { "path" => entry["path"], "error" => error_text(e) }
      end

      def sample(entry, full, input_format, target)
        allocated = GC.stat(:total_allocated_objects)
        start = clock
        @converter.call(full, input_format, target)
        elapsed = (clock - start) * 1000

        build_case(entry, elapsed, GC.stat(:total_allocated_objects) - allocated)
      end

      def build_case(entry, elapsed_ms, allocations)
        limits = budget
        row = { "allocations" => allocations, "budget" => limits.sort.to_h, "id" => "corpus/#{entry['path']}",
                "input" => { "path" => entry["path"], "sha256" => entry["sha256"] }, "iterations" => 1,
                "peak_rss_bytes" => TransformBench.peak_rss_bytes,
                "wall_ms" => { "median" => elapsed_ms.round(6), "p95" => elapsed_ms.round(6) } }
        row["status"] = CheckBudgets.violations(row, limits).empty? ? "pass" : "over_budget"
        row.sort.to_h
      end

      def budget
        CheckBudgets::LIMITS.values.flat_map(&:to_a).group_by(&:first).transform_values { |pairs| pairs.map(&:last).max }
      end

      def summary(rows)
        { "cases" => rows.sort_by { |row| row["id"] },
          "commit" => commit,
          "environment" => { "arch" => RbConfig::CONFIG["host_cpu"], "cpu" => TransformBench.cpu || "unknown",
                             "os" => RbConfig::CONFIG["host_os"], "ruby" => RUBY_VERSION },
          "repo" => REPO,
          "schema" => SCHEMA }
      end

      def commit
        sha, status = Open3.capture2("git", "rev-parse", "HEAD", chdir: File.expand_path("../../..", __dir__))
        raise Eikogram::Svg::Error, "Cannot determine commit" unless status.success?

        sha.strip
      end

      def error_text(error)
        "#{error.class}: #{error.message.lines.first.to_s.strip}"
      end

      def clock
        Process.clock_gettime(Process::CLOCK_MONOTONIC)
      end
    end
  end
end
