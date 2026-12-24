# frozen_string_literal: true

require "spec_helper"

# The goldens were rendered before the renderer moved to the stock
# Eikogram::Pdf::Writer and Serializer (no custom decimal serializer). The
# bytes must stay identical, so the swap changed no PDF output. The inputs
# are the repo's renderable SVG fixtures plus one shape/alpha/dash SVG kept
# inline: spec/**/*.svg is counted by rs_model_golden_spec.rb.
RSpec.describe Eikogram::Svg::Pdf::Renderer do
  let(:fixtures) { File.expand_path("../../../fixtures", __dir__) }
  let(:shapes) do
    <<~SVG
      <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 200 120" width="100mm" height="60mm">
        <rect x="10" y="10" width="80.5" height="40.25" rx="3" fill="#336699" fill-opacity="0.35" stroke="red" stroke-width="0.0000125"/>
        <g opacity="0.5" transform="translate(100 10) rotate(15) scale(0.5)">
          <circle cx="40" cy="40" r="30" fill="rgb(10%, 20%, 30%)"/>
          <ellipse cx="90" cy="40" rx="25" ry="10" fill="none" stroke="black" stroke-dasharray="3 1.5" stroke-linecap="round"/>
        </g>
        <path d="M10 100 C 40 60, 80 140, 120 100 S 180 60, 190 100 Z" fill="#fa0" stroke="#000" stroke-width="2" stroke-linejoin="round"/>
        <polyline points="10,70 30,60 50,75 70,55" fill="none" stroke="green" stroke-opacity="0.2"/>
      </svg>
    SVG
  end
  let(:cases) do
    {
      "shapes-and-alpha.pdf" => shapes,
      "svg-style-attrs-input.pdf" => File.read(File.join(fixtures, "svg-style-attrs-input.svg")),
      "svg-style-attrs-output.pdf" => File.read(File.join(fixtures, "svg-style-attrs-output.svg")),
      "svg_transform_pipeline_inputs_svg-host.pdf" =>
        File.read(File.join(fixtures, "svg_transform/pipeline_inputs/svg-host.svg")),
      "svg_transform_pipeline_outputs_graft_then_svg_cleanup.pdf" =>
        File.read(File.join(fixtures, "svg_transform/pipeline_outputs/graft_then_svg_cleanup.svg")),
    }
  end

  it "renders every fixture to the recorded golden bytes" do
    cases.each do |name, source|
      expected = File.binread(File.join(fixtures, "golden", name))

      expect(described_class.render(source).content.b).to eq(expected), "#{name} differs from its golden"
    end
  end
end
