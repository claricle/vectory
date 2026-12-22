# frozen_string_literal: true

# Regenerate the example with bundle exec ruby bench/transform.rb > bench/summary.example.json
require "digest"
require "open3"
require_relative "check_budgets"

module TransformBench
  CORPUS = YAML.safe_load_file(File.join(__dir__, "corpus.yml"))
  ITERATIONS = 21

  module_function

  def operation(id, data)
    case id
    when "svg-parse"
      -> { Eikogram::Svg::SvgDocument.new(data) }
    when "svg-serialize"
      document = Eikogram::Svg::SvgDocument.new(data)
      -> { document.content }
    else
      klass = { "transform/emf" => :Emf, "transform/eps" => :Eps, "transform/ps" => :Ps }
      source = Eikogram::Svg.const_get(klass.fetch(id))
      -> { source.from_content(data).to_svg.content }
    end
  end

  def peak_rss_bytes
    return darwin_peak_rss if RUBY_PLATFORM.include?("darwin")
    return windows_peak_rss if Gem.win_platform?

    Integer(File.read("/proc/self/status")[/^VmHWM:\s+(\d+) kB$/, 1]) * 1024
  end

  def windows_peak_rss
    require "fiddle"
    kernel = Fiddle.dlopen("kernel32.dll")
    # Pseudo-handle -1 is the current process. PeakWorkingSetSize follows two DWORDs.
    size = 8 + (8 * Fiddle::SIZEOF_SIZE_T)
    counters = Fiddle::Pointer.malloc(size, Fiddle::RUBY_FREE)
    query = Fiddle::Function.new(kernel["K32GetProcessMemoryInfo"],
                                 [Fiddle::TYPE_INTPTR_T, Fiddle::TYPE_VOIDP, Fiddle::TYPE_INT], Fiddle::TYPE_INT)
    raise "GetProcessMemoryInfo failed" if query.call(-1, counters, size).zero?

    counters[8, Fiddle::SIZEOF_SIZE_T].unpack1("J")
  end

  def darwin_peak_rss
    # Darwin rusage starts with two timevals, then ru_maxrss in bytes.
    require "fiddle"
    usage = Fiddle::Pointer.malloc(18 * Fiddle::SIZEOF_LONG, Fiddle::RUBY_FREE)
    getrusage = Fiddle::Function.new(Fiddle::Handle::DEFAULT["getrusage"],
                                     [Fiddle::TYPE_INT, Fiddle::TYPE_VOIDP], Fiddle::TYPE_INT)
    raise "getrusage failed" unless getrusage.call(0, usage).zero?

    usage[4 * Fiddle::SIZEOF_LONG, Fiddle::SIZEOF_LONG].unpack1("l!")
  end

  def sample(work)
    before = GC.stat(:total_allocated_objects)
    start = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    work.call
    elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - start
    [elapsed * 1000, GC.stat(:total_allocated_objects) - before]
  end

  def measure(work)
    work.call # Load lazy dependencies before sampling.
    GC.start
    times, allocations = Array.new(ITERATIONS) { sample(work) }.transpose
    { "allocations" => allocations.sort[ITERATIONS / 2],
      "peak_rss_bytes" => peak_rss_bytes,
      "wall_ms" => wall_ms(times) }
  end

  def wall_ms(times)
    times.sort!
    { "median" => times[ITERATIONS / 2].round(6),
      "p95" => times[(ITERATIONS * 0.95).ceil - 1].round(6) }
  end

  def input_bytes(id)
    input = CORPUS.fetch(id)
    path = input.fetch("path")
    data = File.binread(File.expand_path("../#{path}", __dir__))
    # Undo Git's CRLF checkout conversion only for the pinned text fixtures.
    data = data.gsub("\r\n", "\n") if path.end_with?(".svg", ".ps", ".eps")
    raise "SHA256 mismatch for #{id}" unless Digest::SHA256.hexdigest(data) == input.fetch("sha256")

    data
  end

  def worker(id)
    require "eikogram/svg"
    measure(operation(id, input_bytes(id)))
  end

  def worker_result(id)
    lib = File.expand_path("../lib", __dir__)
    output, status = Open3.capture2(RbConfig.ruby, "-I", lib, __FILE__, id)
    raise "Worker failed for #{id}" unless status.success?

    JSON.parse(output)
  end

  def run_case(id)
    limits = CheckBudgets::LIMITS.fetch(id)
    row = worker_result(id).merge("id" => id, "input" => CORPUS.fetch(id).sort.to_h,
                                  "iterations" => ITERATIONS, "budget" => limits.sort.to_h)
    row["status"] = CheckBudgets.violations(row, limits).empty? ? "pass" : "over_budget"
    row.sort.to_h
  end

  def cpu
    return ENV.fetch("PROCESSOR_IDENTIFIER", nil) if Gem.win_platform?

    if RUBY_PLATFORM.include?("darwin")
      info, = Open3.capture3("/usr/sbin/system_profiler", "SPHardwareDataType")
      info[/(?:Chip|Processor Name): (.+)/, 1]
    else
      File.read("/proc/cpuinfo")[/^(?:model name|Hardware)\s*:\s*(.+)/, 1]
    end
  end

  def summary
    sha, status = Open3.capture2("git", "rev-parse", "HEAD")
    raise "Cannot determine commit" unless status.success?

    { cases: CORPUS.keys.sort.map { |id| run_case(id) },
      commit: sha.strip,
      environment: { arch: RbConfig::CONFIG["host_cpu"], cpu: cpu || "unknown",
                     os: RbConfig::CONFIG["host_os"], ruby: RUBY_VERSION },
      repo: "eikogram/eikogram-svg-ruby", schema: CheckBudgets::SCHEMA }
  end
end

if $PROGRAM_NAME == __FILE__
  result = ARGV.empty? ? TransformBench.summary : TransformBench.worker(ARGV.first)
  puts JSON.pretty_generate(result)
end
