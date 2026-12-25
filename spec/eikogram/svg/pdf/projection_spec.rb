# frozen_string_literal: true

require "spec_helper"
require "eikogram/pdf"

# An SVG projects to a PDF that is byte-stable across renders and reads back
# as a valid one-page document whose content stream paints paths.
RSpec.describe Eikogram::Svg::Pdf::Renderer do # rubocop:disable RSpec/SpecFilePathFormat
  let(:renderer) { described_class }
  let(:inline) do
    <<~SVG
      <svg xmlns="http://www.w3.org/2000/svg" width="200" height="100" viewBox="0 0 200 100">
        <rect x="10" y="10" width="80" height="40" fill="#336699"/>
        <path d="M10 90 L100 60 L190 90 Z" fill="none" stroke="#000" stroke-width="2"/>
      </svg>
    SVG
  end
  let(:curves) do
    <<~SVG
      <svg xmlns="http://www.w3.org/2000/svg" width="128" height="64" viewBox="0 0 128 64">
        <g opacity="0.5" transform="translate(10 10) scale(0.5)">
          <circle cx="40" cy="40" r="30" fill="#fa0" stroke="red" stroke-dasharray="3 1.5"/>
        </g>
        <polyline points="10,50 30,40 50,55 70,35" fill="none" stroke="green"/>
      </svg>
    SVG
  end
  let(:sources) do
    {
      "inline" => [inline, [0, 0, 150, 75]],
      "curves" => [curves, [0, 0, 96, 48]],
    }
  end

  def walk(page)
    processor = Class.new(Eikogram::Pdf::Content::Processor) do
      attr_reader :painted

      def paint_path(**)
        @painted = (@painted || 0) + 1
      end
    end.new(resources: page.resources, document: page.document)
    # The renderer emits `/GS1 gs` (group opacity) and `/Group1 Do` (the
    # group form); eikogram-pdf >= 0.8.15 records ExtGStateUnavailable /
    # XObjectUnavailable for a `gs`/`Do` the processor cannot resolve, so
    # the walk hands it the page's resources and the owning document.
    processor.process(page.decoded_content, page: page)
    processor
  end

  it "renders identical bytes on repeat renders" do
    sources.each do |name, (svg, _)|
      first = renderer.render(svg).content.b
      expect(renderer.render(svg).content.b).to eq(first), "#{name} is not deterministic"
    end
  end

  it "reads back valid, with one page, matching size and a clean path-painting walk" do
    sources.each do |name, (svg, media_box)|
      bytes = renderer.render(svg).content

      expect(Eikogram::Pdf::Lens.validate(bytes).valid).to be(true), "#{name} invalid"

      document = Eikogram::Pdf.parse(bytes)
      expect(document.pages.count).to eq(1)
      expect(document.pages[0].media_box).to eq(media_box) if media_box

      processor = walk(document.pages[0])
      expect(processor.warnings).to be_empty, "#{name} has unsupported operators"
      expect(processor.painted.to_i).to be >= 1, "#{name} paints no path"
    end
  end
end
