# frozen_string_literal: true

require "spec_helper"
require "leptris"
require "yeptris/psych"

# The Context architecture (CONTEXT-ARCHITECTURE.md): every piece of
# module/class-level state is either GLOBAL READ-ONLY (built once,
# deep-frozen, shareable with every Ractor) or CONTEXT (per Ractor, in
# Eikogram::Svg.context). These specs prove both halves from inside a worker
# Ractor. A Ractor.new block cannot capture the enclosing example, so every
# class inside it is fully qualified.
#
# Native lane: Fiddle is Ractor-unsafe, so the native engine opens in the
# main Ractor only. A worker Ractor has no native library — `auto` dispatches
# it to the Ruby lane, and `native` (or a native-only profile) raises the
# named error.
# rubocop:disable-next RSpec/DescribeClass
RSpec.describe "Eikogram::Svg context Ractor safety" do
  around do |example|
    with_fresh_runtime { example.run }
  end

  let(:svg) { '<svg xmlns="http://www.w3.org/2000/svg" id="shape"><g/></svg>' }
  let(:ruby_reference) { Leptris::XML.parse(svg).root.to_xml }

  def built_library
    Eikogram::Svg::Native.library_path
  end

  def missing_library
    File.join("", "nonexistent-eikogram-svg-spec", "libclaricle_ffi.so")
  end

  def graft_contract
    transform_manifest.fetch("graft")
  end

  def cleanup_contract
    transform_manifest.fetch("svg_cleanup")
  end

  # The GLOBAL READ-ONLY tables a worker Ractor reads on the public paths.
  def read_only_tables
    [
      Eikogram::Svg::Native::REPO_ROOT,
      Eikogram::Svg::Native::SEARCH_DIRS,
      Eikogram::Svg::RuntimeSteps.const_get(:STEPS, false),
      Eikogram::Svg::FileMagic::PS_MAGIC,
      Eikogram::Svg::FileMagic::EMF_MAGIC,
      Eikogram::Svg::Pdf::Geometry::AXES,
      Eikogram::Svg::Pdf::Geometry::EllipseCurve::QUARTERS,
      Eikogram::Svg::Pdf::Geometry::Transform::ARITIES,
      Eikogram::Svg::Publish::TARGETS,
      Eikogram::Svg::SvgIdDisambiguator::IRI_TAG_PROPERTIES_MAP,
    ]
  end

  # Ruby < 3.4 raises Ractor::UnsafeError on a worker-Ractor autoload: touch
  # every constant a worker block names in the main Ractor first.
  # rubocop:disable-next RSpec/BeforeAfterAll -- the warm-up must run once, in the main Ractor, before any example spawns workers
  before(:all) do
    Eikogram::Svg::Runtime.engine
    Eikogram::Svg::Runtime.roundtrip('<svg xmlns="http://www.w3.org/2000/svg"><g/></svg>')
    Eikogram::Svg::RuntimeSteps
    Eikogram::Svg::FileMagic::PS_MAGIC
    Eikogram::Svg::Pdf::Renderer
    Eikogram::Svg::Pdf::Geometry::AXES
    Eikogram::Svg::Publish::TARGETS
    Eikogram::Svg::SvgIdDisambiguator::IRI_TAG_PROPERTIES_MAP
    Eikogram::Svg::SvgTransformPipeline::PROFILES
    Eikogram::Svg::Svg.new('<svg xmlns="http://www.w3.org/2000/svg" width="10" height="20"/>')
    Eikogram::Svg::Datauri
  end

  it "gives each Ractor its own context (configuration + UI logger)" do
    timeout = ractor_result(Ractor.new { Eikogram::Svg.context.configuration.timeout })
    logger_class = ractor_result(Ractor.new { Eikogram::Svg.ui.class.name })
    main_id = Eikogram::Svg.context.object_id
    ractor_id = ractor_result(Ractor.new { Eikogram::Svg.context.object_id })

    expect(timeout).to eq(Eikogram::Svg::Configuration::DEFAULT_TIMEOUT)
    expect(logger_class).to eq("Logger")
    expect(ractor_id).not_to eq(main_id)
  end

  it "keeps Configuration.instance on the current context" do
    Eikogram::Svg::Configuration.reset!

    expect(Eikogram::Svg::Configuration.instance).to be(Eikogram::Svg.context.configuration)
  end

  it "builds an explicit context with defaults" do
    context = Eikogram::Svg::Context.new

    expect(context.configuration.timeout).to eq(Eikogram::Svg::Configuration::DEFAULT_TIMEOUT)
    expect(context.ui).to be_a(Logger)
  end

  describe "GLOBAL READ-ONLY state" do
    it "keeps every public table frozen and shareable" do
      read_only_tables.each do |table|
        expect(table).to be_frozen, "#{table.inspect[0, 40]} is not frozen"
        expect(Ractor.shareable?(table)).to be(true), "#{table.inspect[0, 40]} is not shareable"
      end
    end

    it "gives a worker Ractor the same step builders, magic bytes and tables" do
      values = ractor_result(Ractor.new do
        [
          Eikogram::Svg::RuntimeSteps.const_get(:STEPS, false).keys,
          Eikogram::Svg::FileMagic::EMF_MAGIC.bytesize,
          Eikogram::Svg::Pdf::Geometry::Transform::ARITIES.fetch("rotate"),
          Eikogram::Svg::SvgIdDisambiguator::IRI_TAG_PROPERTIES_MAP.fetch("marker"),
          Eikogram::Svg::Publish::TARGETS.keys,
          Eikogram::Svg::Native::SEARCH_DIRS.length,
        ]
      end)

      expect(values).to eq([%w[graft_into disambiguate suffix_classes bind_namespaces], 4, [1, 3],
                            %w[marker marker-end marker-mid marker-start], %i[html print], 3])
    end
  end

  describe "CONTEXT memo" do
    it "answers once per Ractor and forgets on request" do
      calls = 0
      builder = -> {
        calls += 1
        "built"
      }

      first = Eikogram::Svg.context.memoize(:spec_memo, &builder)
      again = Eikogram::Svg.context.memoize(:spec_memo, &builder)
      worker = ractor_result(Ractor.new { Eikogram::Svg.context.memoize(:spec_memo) { "worker" } })

      expect(again).to be(first)
      expect(calls).to eq(1)
      expect(worker).to eq("worker")
    ensure
      Eikogram::Svg.context.forget_memo(:spec_memo)
    end

    it "remembers a nil answer as asked" do
      calls = 0
      ask = -> {
        calls += 1
        nil
      }
      2.times { Eikogram::Svg.context.memoize(:spec_nil, &ask) }
      Eikogram::Svg.context.forget_memo(:spec_nil)
      Eikogram::Svg.context.memoize(:spec_nil, &ask)

      expect(calls).to eq(2)
    ensure
      Eikogram::Svg.context.forget_memo(:spec_nil)
    end
  end

  describe "the native engine (main Ractor only)" do
    it "gives a worker Ractor no native library, whatever the main Ractor found" do
      with_native_library(built_library) if built_library
      main_engine = Eikogram::Svg::Runtime.engine

      worker = ractor_result(Ractor.new do
        [
          Eikogram::Svg::Native.available?,
          Eikogram::Svg::Native.library,
          Eikogram::Svg::Runtime.native?,
          Eikogram::Svg::Runtime.engine,
          Eikogram::Svg::Runtime.mode,
        ]
      end)

      expect(main_engine).to eq(built_library ? :native : :ruby)
      expect(worker).to eq([false, nil, false, :ruby, "auto"])
    end

    it "keeps the main Ractor's opened library in the main Ractor's context until reset" do
      skip "the native library is not built (see runtime_native_ledger_spec)" unless built_library

      with_native_library(built_library)
      library = Eikogram::Svg::Native.library

      expect(library).to be_a(Eikogram::Svg::Native::Library)
      expect(Eikogram::Svg::Native.library).to be(library)
      expect(ractor_result(Ractor.new { Eikogram::Svg::Native.library })).to be_nil
      expect(Eikogram::Svg::Native.library).to be(library)

      Eikogram::Svg::Runtime.reset!
      expect(Eikogram::Svg::Native.library).not_to be(library)
    end

    it "refuses a native-only profile in a worker with the named error and the reason" do
      message = ractor_result(Ractor.new(svg) do |content|
        Eikogram::Svg::Runtime.roundtrip(content, profile: :emfsvg_svg_builder)
        "answered"
      rescue Eikogram::Svg::Runtime::EngineUnavailableError => e
        e.message
      end)

      expect(message).to include("EIKOGRAM_SVG_RUNTIME demands the native engine")
      expect(message).to match(/worker Ractor.*Fiddle/)
    end

    it "refuses a native mode demanded from a worker with the named error and the reason" do
      with_runtime_mode("native")

      message = ractor_result(Ractor.new(svg) do |content|
        Eikogram::Svg::Runtime.roundtrip(content)
        "answered"
      rescue Eikogram::Svg::Runtime::EngineUnavailableError => e
        e.message
      end)

      expect(message).to include("EIKOGRAM_SVG_RUNTIME demands the native engine")
      expect(message).to match(/worker Ractor.*Fiddle/)
    end

    it "names the missing library (not the Ractor) in the main Ractor" do
      with_native_library(missing_library)
      with_runtime_mode("native")

      expect { Eikogram::Svg::Runtime.roundtrip(svg) }
        .to raise_error(Eikogram::Svg::Runtime::EngineUnavailableError, /EIKOGRAM_SVG_NATIVE_LIB/)
    end
  end

  describe "a whole operation inside a worker Ractor" do
    it "answers from the Ruby lane: decode + serialize" do
      output = ractor_result(Ractor.new(svg) do |content|
        Eikogram::Svg::Runtime.roundtrip(content)
      end)

      expect(output).to be_xml_equivalent_to(ruby_reference)
    end

    it "runs the graft profile through the canonical step spec" do
      input = transform_fixture(graft_contract.fetch("input"))
      steps = canonical_steps(graft_contract)
      expect(steps.length).to eq(1)

      output = ractor_result(Ractor.new(input, steps) do |content, step_spec|
        Eikogram::Svg::Runtime.pipeline(content, steps: step_spec)
      end)
      expected = transform_fixture(graft_contract.fetch("output"))

      expect(output).to be_xml_equivalent_to(expected)
    end

    it "decodes the SVG model and lists duplicate ids" do
      values = ractor_result(Ractor.new(svg) do |content|
        vector = Eikogram::Svg::Svg.new(content)
        [vector.content, Eikogram::Svg::SvgIdDisambiguator.duplicate_ids([content, content]).keys]
      end)

      expect(values.first).to be_xml_equivalent_to(ruby_reference)
      expect(values.last).to eq(["shape"])
    end

    it "documents the one third-party boundary: crass keeps the CSS suffix step main-only" do
      # Crass::Parser::BLOCK_END_TOKENS is an unfrozen Hash in the crass gem,
      # so `suffix_classes` (the CSS class suffixer) raises
      # Ractor::IsolationError in a worker Ractor. Every other step is
      # shareable; this pins the contract until the crass table is fixed
      # (see eikogram/eikogram-svg-ruby#198).
      input = transform_fixture("pipeline_inputs/selected.svg")
      steps = canonical_steps(cleanup_contract)
      outcome = ractor_result(Ractor.new(input, steps) do |content, step_spec|
        Eikogram::Svg::Runtime.pipeline(content, steps: step_spec)
        "ran"
      rescue Ractor::IsolationError => e
        e.message
      end)

      expect(outcome).to include("Crass::Parser::BLOCK_END_TOKENS")
    end
  end
end
