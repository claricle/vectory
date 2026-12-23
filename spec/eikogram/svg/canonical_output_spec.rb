# frozen_string_literal: true

require "spec_helper"

# Canonical output: the same input converted twice gives the same bytes.
# Every conversion left in this gem runs in-process (no external tools),
# so nothing here needs a skip tag.
# It covers every conversion path, not one class, so it is named for the
# property it pins.
RSpec.describe "Canonical output" do # rubocop:disable RSpec/DescribeClass
  let(:source) do
    <<~SVG
      <svg xmlns="http://www.w3.org/2000/svg" width="40" height="30" viewBox="0 0 40 30">
        <defs>
          <linearGradient id="g" x1="0" y1="0" x2="1" y2="1">
            <stop offset="0" stop-color="#036"/>
            <stop offset="1" stop-color="#9cf"/>
          </linearGradient>
        </defs>
        <rect x="2" y="2" width="36" height="26" rx="4" fill="url(#g)"/>
        <path d="M5 25 L20 5 L35 25 Z" fill="none" stroke="#c30" stroke-width="1.5"/>
        <circle cx="20" cy="17" r="5" fill="#fff" fill-opacity="0.6"/>
      </svg>
    SVG
  end

  def convert_twice
    Array.new(2) { yield(Eikogram::Svg::Svg.from_content(source)) }
  end

  {
    "SVG -> SVG" => lambda(&:content),
    "SVG -> PNG" => ->(svg) { svg.to_png(fonts: {}, fallback_fonts: []).content },
    "SVG -> PDF" => ->(svg) { svg.to_pdf.content },
    "SVG -> data URI" => ->(svg) { svg.to_uri.content },
  }.each do |path, conversion|
    it "gives identical bytes for #{path}" do
      first, second = convert_twice(&conversion)

      expect(first).not_to be_empty
      expect(second.b).to eq(first.b)
    end
  end
end
