# frozen_string_literal: true

require "yeptris"
require "nokogiri"

module SvgTransformHelpers
  def transform_fixture(path)
    File.read(File.join(__dir__, "../fixtures/svg_transform", path))
  end

  def transform_manifest
    Yeptris::Psych.safe_load(transform_fixture("pipeline_profiles.yml"), permitted_classes: [])
  end

  def manifest_pipeline(contract)
    steps = contract.fetch("steps").map { |name| manifest_step(name, contract) }
    Eikogram::Svg::SvgTransformPipeline.new(steps)
  end

  def manifest_step(name, contract)
    options = contract.fetch("options")
    case name
    when "graft_into"
      Eikogram::Svg::SvgTransform.graft_into(host_content: transform_fixture(contract.fetch("host")))
    when "disambiguate"
      Eikogram::Svg::SvgTransform.disambiguate(index: options.fetch("index"),
                                               duplicate_ids: options.fetch("duplicate_ids"))
    when "suffix_classes"
      Eikogram::Svg::SvgTransform.suffix_classes(index: options.fetch("index"))
    when "bind_namespaces"
      Eikogram::Svg::SvgTransform.bind_namespaces(**options.fetch("namespaces").transform_keys(&:to_sym))
    end
  end

  def consumer_namespaces
    {
      bind: { "link" => "http://www.w3.org/1999/xlink" },
      unbind: %w[xlink unused],
      remap: { "http://www.w3.org/1999/xlink" => "link" },
    }
  end

  def consumer_cleanup(index, collisions)
    Eikogram::Svg::SvgTransform.disambiguate(index: index, duplicate_ids: collisions) >>
      Eikogram::Svg::SvgTransform.suffix_classes(index: index) >>
      Eikogram::Svg::SvgTransform.bind_namespaces(**consumer_namespaces)
  end

  # The consumer owns its DOM and evolving collision map. Each public transform
  # crosses the serialized boundary; nested SVGs stay in their outer SVG unit.
  def consumer_flow(original, source: original)
    mapped = Eikogram::Svg::SvgMapping.new(source).to_xml
    graft = Eikogram::Svg::SvgTransformPipeline.new([
                                                      Eikogram::Svg::SvgTransform.graft_into(host_content: original),
                                                    ])
    document = Nokogiri::XML(graft.call(mapped), &:strict)
    collisions = { "paint" => 1, "metadata" => ["caller-owned"] }
    records = document.xpath("//*[local-name()='svg' and not(ancestor::*[local-name()='svg'])]")
      .map.with_index do |svg, index|
        consumer_record(svg, index, collisions)
      end
    { mapped: mapped, output: document.to_xml, records: records, collisions: collisions, graft: graft }
  end

  def consumer_record(svg, index, collisions)
    pipeline = consumer_cleanup(index, collisions)
    before = Marshal.load(Marshal.dump(collisions))
    input = svg.to_xml
    output = pipeline.call(input)
    after = Marshal.load(Marshal.dump(collisions))
    replacement = Nokogiri::XML(output, &:strict).root
    svg.replace(replacement)
    merge_consumer_ids(replacement, collisions)
    { pipeline: pipeline, before: before, after: after, input: input, output: output }
  end

  def merge_consumer_ids(replacement, collisions)
    replacement.xpath(". | .//*").each do |element|
      id = element["id"]
      collisions[id] = collisions.fetch(id, 0) + 1 if id
    end
  end
end

RSpec.configure do |config|
  config.include SvgTransformHelpers
end
