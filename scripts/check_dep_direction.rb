#!/usr/bin/env ruby
# frozen_string_literal: true

# Dependency-direction guard for the vectory-rs workspace
# (claricle/claricle#125, claricle/vectory#143).
#
# The owner's model-driven law:
#   * a super-model imports nothing format-specific;
#   * a format model imports only its own super-model (for the projection
#     traits) and its engine - never another format model, never a
#     transformer;
#   * the hub imports all; nothing depends on the hub;
#   * a transformer may depend only on the super-model it projects to/from.
#
# The graph is read mechanically from `cargo metadata`; every workspace crate
# must be classified in RULES below, so adding a crate forces an explicit
# architecture decision instead of a silent edge.
#
# Usage (from the vectory root):
#   ruby scripts/check_dep_direction.rb                  # check the real graph
#   ruby scripts/check_dep_direction.rb --self-test      # negative tests
#   ruby scripts/check_dep_direction.rb --metadata-file FILE
#                                                        # check a captured JSON

require "json"
require "open3"

module DepDirection
  ROLE_SUMMARIES = {
    "super-model" => "a super-model; it imports nothing format-specific",
    "format-model" => "a format model; it may import only its own super-model (never another format model, transformer, hub, or binding)",
    "hub" => "the hub; it may import any workspace crate (nothing depends on the hub)",
    "transformer" => "a transformer; it may depend only on the super-model it projects to/from",
    "binding" => "a binding; it may depend only on the crates it surfaces",
    "suite" => "an acceptance suite; it may depend only on the crates it binds",
  }.freeze

  RULES = {
    "eikogram" => {
      role: "super-model",
      note: "the Eikogram Drawing Model (EKM), the format-free vector drawing super-model; owns the projection traits and LossReport",
    },
    "claricle-svg" => {
      role: "format-model",
      super_model: "eikogram",
      note: "the SVG format model: byte-faithful decode + serialize, the vector-manipulation engine, and the eikogram projection",
    },
    "claricle" => {
      role: "hub",
      note: "the hub: the single conversion entry point over the format models and super-models",
    },
    "emf-to-eikogram" => {
      role: "transformer",
      note: "the EMF-model -> EKM transformer (stays here until the EMF pair moves into claricle/emf); emf-core is an external pinned git dependency, not a workspace crate",
      allowed: %w[eikogram],
    },
    "eikogram-to-emf" => {
      role: "transformer",
      note: "the EKM -> EMF-model transformer (stays here until the EMF pair moves into claricle/emf); emf-core is an external pinned git dependency, not a workspace crate",
      allowed: %w[eikogram],
    },
    "emf88-parity" => {
      role: "suite",
      note: "the claricle/emf#88 byte-parity acceptance harness; binds the EMF transformer and the claricle-svg eikogram projection to compare final bytes against the Ruby renderer",
      allowed: %w[emf-to-eikogram claricle-svg],
    },
    "emf90-parity" => {
      role: "suite",
      note: "the claricle/emf#90 round-trip acceptance harness; binds the EMF transformers and the claricle-svg eikogram projection to compare final bytes against the Ruby pipeline",
      allowed: %w[emf-to-eikogram claricle-svg eikogram-to-emf],
    },
    "vectory-ffi" => {
      role: "binding",
      note: "the C ABI over the claricle-svg SVG model for the Ruby gem's native engine (lane 3); kept until the claricle-ffi collapse, C ABI symbols intact",
      allowed: %w[claricle-svg],
    },
    "eikogram-ffi" => {
      role: "binding",
      note: "the C ABI over the EMF -> EKM -> claricle-svg conversion for the Ruby gem's native render engine (claricle/emf#91); kept until the claricle-ffi collapse; emf-core is an external pinned git dependency, not a workspace crate",
      allowed: %w[emf-to-eikogram claricle-svg],
    },
  }.freeze

  module_function

  # Returns the violation messages for the given workspace graph. `members` is a
  # list of crate names; `edges` is a list of [source, target, dep_kind] triples.
  def check(rules:, members:, edges:)
    violations = members.reject { |name| rules.key?(name) }.sort.map do |name|
      <<~MESSAGE
        UNCLASSIFIED CRATE: #{name}
          declare its role (super-model/format-model/hub/transformer/binding/suite) in RULES - adding a crate is an architecture decision
      MESSAGE
    end
    edges.sort.each do |source, target, kind|
      rule = rules[source]
      violations.concat(edge_violation(rule, source, target, kind)) if rule
    end
    violations
  end

  # The target crates a rule permits: the hub imports everything, the
  # super-model imports nothing, a format model imports only its own
  # super-model, and the remaining roles list their allowed crates.
  def allowed_targets(rule)
    case rule[:role]
    when "hub" then :all
    when "super-model" then []
    when "format-model" then Array(rule[:super_model])
    else Array(rule[:allowed])
    end
  end

  def edge_violation_message(rule, source, target, kind)
    allowed = allowed_targets(rule)
    return if allowed == :all
    return if allowed.include?(target)

    summary = ROLE_SUMMARIES.fetch(rule[:role])
    detail = allowed.empty? ? summary : "#{summary}: #{allowed.join(', ')}"
    <<~MESSAGE
      ILLEGAL EDGE: #{source} --(#{kind})--> #{target}
        #{source} is #{detail}
    MESSAGE
  end

  def edge_violation(rule, source, target, kind)
    message = edge_violation_message(rule, source, target, kind)
    message ? [message] : []
  end

  # Builds [members, edges] from a `cargo metadata --format-version 1` document.
  # Only intra-workspace edges (path dependencies resolved to workspace members,
  # any dependency kind) are kept.
  def graph_from_metadata(metadata)
    members = workspace_members(metadata)
    edges = members.values.flat_map { |package| package_edges(members, package) }
    [members.keys, edges]
  end

  def workspace_members(metadata)
    packages = metadata.fetch("packages")
    metadata.fetch("workspace_members").to_h do |id|
      package = packages.find { |candidate| candidate.fetch("id") == id }
      raise KeyError, "workspace member #{id} not found among packages" unless package

      [package.fetch("name"), package]
    end
  end

  def package_edges(members, package)
    package.fetch("dependencies").filter_map do |dep|
      next unless members.key?(dep.fetch("name")) && dep["path"]

      [package.fetch("name"), dep.fetch("name"), dep["kind"] || "normal"]
    end
  end

  def cargo_metadata(workspace_root)
    # Capture stdout and stderr separately: cargo writes progress lines (e.g.
    # "Blocking waiting for file lock", "Updating crates.io index") to stderr.
    output, errors, status = Open3.capture3("cargo", "metadata", "--format-version", "1", chdir: workspace_root)
    abort("cargo metadata failed in #{workspace_root}:\n#{errors}#{output}") unless status.success?
    JSON.parse(output)
  end

  # Prints the verdict and returns the violations (empty list means the graph
  # is legal); the caller decides the exit status.
  def report(rules:, metadata:, label:)
    members, edges = graph_from_metadata(metadata)
    violations = check(rules: rules, members: members, edges: edges)
    if violations.empty?
      puts "dependency direction: #{members.length} crate(s), #{edges.length} workspace edge(s) checked - OK (#{label})"
    else
      puts "dependency direction: #{violations.length} violation(s) - FAILED (#{label})"
      violations.each { |violation| print violation }
    end
    violations
  end

  # Synthetic graphs exercising every rule arm of {check}; an empty
  # `expected` list asserts zero violations (the legal shape).
  def self_test_cases(rules)
    emf_model_rules = rules.merge("claricle-emf" => { role: "format-model", super_model: "eikogram" })
    [
      { description: "the current graph shape is legal",
        members: %w[eikogram claricle-svg claricle],
        edges: [%w[claricle-svg eikogram normal], %w[claricle claricle-svg normal], %w[claricle eikogram normal]],
        expected: [] },
      { description: "a format model may import its own super-model",
        members: %w[eikogram claricle-svg], edges: [%w[claricle-svg eikogram normal]],
        expected: [] },
      { description: "a format model may not import another format model",
        rules: emf_model_rules,
        members: %w[eikogram claricle-svg claricle-emf],
        edges: [%w[claricle-svg claricle-emf normal]],
        expected: [/ILLEGAL EDGE: claricle-svg --\(normal\)--> claricle-emf/] },
      { description: "a format model may not import a transformer",
        members: %w[eikogram claricle-svg emf-to-eikogram],
        edges: [%w[claricle-svg emf-to-eikogram normal]],
        expected: [/ILLEGAL EDGE: claricle-svg --\(normal\)--> emf-to-eikogram/] },
      { description: "the super-model imports nothing format-specific",
        members: %w[eikogram claricle-svg], edges: [%w[eikogram claricle-svg normal]],
        expected: [/ILLEGAL EDGE: eikogram --\(normal\)--> claricle-svg/] },
      { description: "the hub imports all",
        members: %w[eikogram claricle-svg claricle emf-to-eikogram],
        edges: [%w[claricle eikogram normal], %w[claricle claricle-svg normal], %w[claricle emf-to-eikogram normal]],
        expected: [] },
      { description: "nothing depends on the hub",
        members: %w[eikogram claricle-svg claricle],
        edges: [%w[claricle-svg claricle normal]],
        expected: [/ILLEGAL EDGE: claricle-svg --\(normal\)--> claricle/] },
      { description: "an unclassified crate fails the check",
        members: %w[eikogram claricle-svg svg-engine], edges: [],
        expected: [/UNCLASSIFIED CRATE: svg-engine/] },
    ].map { |case_data| case_data.merge(rules: case_data.fetch(:rules, rules)) }
  end

  def self_test_case_passes?(violations, expected)
    missing = expected.reject { |pattern| violations.any? { |candidate| candidate.match?(pattern) } }
    unexpected = expected.empty? ? violations : []
    missing.empty? && unexpected.empty?
  end

  def self_test_failure(case_data, violations)
    puts "self-test FAIL: #{case_data.fetch(:description)}"
    puts "  expected: #{case_data.fetch(:expected).map(&:inspect).join(' / ')}"
    puts "  got: #{violations.map(&:inspect).join("\n       ")}"
  end

  # Runs the synthetic cases and returns the number of failures (zero means all
  # cases pass); the caller decides the exit status.
  def self_test(rules:)
    failures = 0
    self_test_cases(rules).each do |case_data|
      violations = check(rules: case_data.fetch(:rules), members: case_data.fetch(:members),
                         edges: case_data.fetch(:edges))
      if self_test_case_passes?(violations, case_data.fetch(:expected))
        puts "self-test PASS: #{case_data.fetch(:description)}"
      else
        failures += 1
        self_test_failure(case_data, violations)
      end
    end
    puts failures.zero? ? "self-test: all cases pass" : "self-test: #{failures} case(s) failed"
    failures
  end
end

if __FILE__ == $PROGRAM_NAME
  workspace_root = File.expand_path("../vectory-rs", __dir__)
  case ARGV[0]
  when nil
    violations = DepDirection.report(rules: DepDirection::RULES, metadata: DepDirection.cargo_metadata(workspace_root),
                                     label: "cargo metadata")
    exit(violations.empty? ? 0 : 1)
  when "--self-test"
    exit(DepDirection.self_test(rules: DepDirection::RULES).zero? ? 0 : 1)
  when "--metadata-file"
    abort("usage: #{__FILE__} --metadata-file FILE") unless ARGV[1]
    violations = DepDirection.report(rules: DepDirection::RULES, metadata: JSON.parse(File.read(ARGV[1])),
                                     label: "metadata file #{ARGV[1]}")
    exit(violations.empty? ? 0 : 1)
  else
    abort("usage: #{__FILE__} [--self-test | --metadata-file FILE]")
  end
end
