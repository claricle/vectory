# frozen_string_literal: true

require "digest"
require "json"
require "eikogram/svg"

module Eikogram
  module Svg
    # The one-command benchmark runner behind `rake bench CORPUS=dir`.
    #
    # It checks every corpus file against a pinned SHA-256 manifest
    # (`sha256sum` format: "<hex>  <path relative to the corpus>"), converts
    # each file once through the normal conversion API, times it, and writes
    # a small versioned report (SCHEMA). The report carries no diagnostics or
    # loss fields; those would arrive as a new schema version.
    class Bench
      SCHEMA = "eikogram-bench-report/1"
      DEFAULT_MANIFEST = "corpus.sha256"
      DEFAULT_REPORT = "bench/report.json"
      # Input format => the output format the benchmark converts it to.
      TARGETS = { eps: "svg", ps: "svg", emf: "svg", svg: "eps" }.freeze
      TEXT_EXTENSIONS = %w[.svg .ps .eps].freeze

      class ManifestMismatch < Eikogram::Svg::Error; end

      # The normal conversion API, once per file: returns the output content.
      DEFAULT_CONVERTER = lambda do |path, input_format, target|
        Eikogram::Svg.const_get(input_format.to_s.capitalize).from_path(path).public_send("to_#{target}").content
      end

      # converter: a callable (path, input_format, target) -> output content;
      # the default is the real conversion API.
      def initialize(corpus:, manifest: nil, jobs: 1, converter: DEFAULT_CONVERTER)
        @converter = converter
        @corpus = File.expand_path(corpus)
        @manifest = File.expand_path(manifest || File.join(@corpus, DEFAULT_MANIFEST))
        @jobs = [Integer(jobs), 1].max
      end

      # Verify, run and return the report (a Hash); refuses on any mismatch
      # before a single conversion runs.
      def run
        entries = verified_entries
        started = clock
        files = measure_all(entries)
        report(files, ((clock - started) * 1000).round(3))
      end

      def write(path = DEFAULT_REPORT)
        result = run
        File.write(path, "#{JSON.pretty_generate(result)}\n")
        result
      end

      def self.summary_table(report)
        rows = report.fetch("files").map { |file| table_row(file) }
        totals = report.fetch("summary")
        rows << format("%<ok>d ok, %<failed>d failed, %<ms>.3f ms total",
                       ok: totals["ok"], failed: totals["failed"], ms: totals["total_wall_ms"])
        rows.join("\n")
      end

      def self.table_row(file)
        format("%-40<path>s %-5<from>s -> %-4<to>s %-7<status>s %10<ms>.3f ms",
               path: file["path"], from: file["input_format"], to: file["target"],
               status: file["status"], ms: file["wall_ms"])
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

      def measure(entry)
        full = full_path(entry["path"])
        input_format = FileMagic.detect(full)
        target = TARGETS[input_format]
        row = { "input_format" => input_format&.to_s, "path" => entry["path"],
                "sha256" => entry["sha256"], "target" => target }
        return row.merge("error" => "unsupported input format", "status" => "error", "wall_ms" => 0.0) unless target

        convert(row, full, input_format, target)
      end

      def convert(row, full, input_format, target)
        start = clock
        output = @converter.call(full, input_format, target)
        row.merge("output_bytes" => output.bytesize, "status" => "ok", "wall_ms" => elapsed_ms(start))
      rescue StandardError, LoadError => e
        row.merge("error" => error_text(e), "status" => "error", "wall_ms" => elapsed_ms(start))
      end

      def error_text(error)
        "#{error.class}: #{error.message.lines.first.to_s.strip}"
      end

      def report(files, total_ms)
        failed = files.count { |file| file["status"] != "ok" }
        { "corpus" => { "dir" => @corpus, "files" => files.size, "manifest" => @manifest },
          "files" => files.map { |file| file.sort.to_h },
          "schema" => SCHEMA,
          "summary" => { "failed" => failed, "files" => files.size,
                         "ok" => files.size - failed, "total_wall_ms" => total_ms },
          "versions" => versions }
      end

      def versions
        tools = { "eikogram_svg" => Eikogram::Svg::VERSION, "ruby" => RUBY_VERSION }
        { "Eikogram::Emfsvg" => "emfsvg", "Eikogram::Postsvg" => "postsvg" }.each do |const, key|
          next unless Object.const_defined?("#{const}::VERSION")

          tools[key] = Object.const_get("#{const}::VERSION")
        end
        tools.sort.to_h
      end

      def clock
        Process.clock_gettime(Process::CLOCK_MONOTONIC)
      end

      def elapsed_ms(start)
        ((clock - start) * 1000).round(3)
      end
    end
  end
end
