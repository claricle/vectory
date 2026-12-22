# frozen_string_literal: true

# `rake bench CORPUS=dir [MANIFEST=corpus.sha256] [JOBS=n]` runs the corpus
# benchmark: verify the corpus against its SHA-256 manifest, convert every
# file once, write bench/report.json and print a summary table. Without
# CORPUS the Rakefile's budget benchmark (bench/transform.rb) runs as before.

budget_actions = []
if Rake::Task.task_defined?(:bench)
  budget_actions = Rake::Task[:bench].actions.dup
  Rake::Task[:bench].clear_actions
end

namespace :bench do
  desc "Run the corpus benchmark: rake bench:corpus CORPUS=dir [MANIFEST=file] [JOBS=n]"
  task :corpus do
    require "eikogram/svg/bench"

    corpus = ENV.fetch("CORPUS") { abort "CORPUS=dir is required" }
    begin
      bench = Eikogram::Svg::Bench.new(corpus: corpus, manifest: ENV.fetch("MANIFEST", nil),
                                       jobs: ENV.fetch("JOBS", "1"))
      path = ENV.fetch("REPORT", Eikogram::Svg::Bench::DEFAULT_REPORT)
      mkdir_p File.dirname(path)
      report = bench.write(path)
    rescue Eikogram::Svg::Bench::ManifestMismatch => e
      abort "bench refused: #{e.message}"
    rescue Eikogram::Svg::Bench::ConversionFailed => e
      abort "bench failed: #{e.message}"
    end

    puts Eikogram::Svg::Bench.summary_table(report)
    puts "Report written to #{path}"
  end
end

desc "Benchmark SVG operations (CORPUS=dir runs the corpus benchmark instead)"
task :bench do |task, args|
  if ENV["CORPUS"]
    Rake::Task["bench:corpus"].invoke
  else
    budget_actions.each { |action| action.call(task, args) }
  end
end
