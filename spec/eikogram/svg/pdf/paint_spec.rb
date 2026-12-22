# frozen_string_literal: true

require "spec_helper"
require "eikogram-pdf"
require "eikogram/svg/pdf/renderer"

RSpec.describe Eikogram::Svg::Pdf::Paint do
  def stream(body, attributes = "")
    pdf = Eikogram::Svg::Pdf::Renderer.render(%(<svg viewBox="0 0 200 100" #{attributes}>#{body}</svg>))
    Eikogram::Pdf.parse(pdf.content).pages[0].decoded_content
  end

  def rect(attributes = "")
    %(<rect width="10" height="10" #{attributes}/>)
  end

  %w[input output].each do |variant|
    it "renders the #{variant} fixture with unsupported paint servers" do
      file = File.expand_path("../../../fixtures/svg-style-attrs-#{variant}.svg", __dir__)
      pdf = Eikogram::Svg::Svg.from_content(File.read(file)).to_pdf
      output = Eikogram::Pdf.parse(pdf.content).pages[0].decoded_content
      expect(output).to include("10 10 50 50 re\nn\n", "20 20 30 30 re\nn\n")
    end
  end

  it "uses the fallback color of an unresolved paint server" do
    expect(stream(rect('fill="url(#g) red"'))).to include("1 0 0 rg\n0 0 10 10 re\nf\n")
  end

  it "resolves inherited paint server fallbacks for fill and stroke" do
    output = stream(rect, %q{style="fill:url('#g') currentColor;stroke:url(#p) rgb(0,0,255)" color="red"})
    expect(output).to include("1 0 0 rg\n", "0 0 1 RG\n", "B\n")
  end

  it "keeps the stroke when the paint server fallback is none" do
    output = stream(rect('fill="url(#g) none" stroke="blue"'))
    expect(output).to include("0 0 1 RG\n", "S\n")
  end

  it "defaults to black fill and no stroke" do
    expect(stream(rect)).to include("0 0 0 rg\n0 0 10 10 re\nf\n")
    expect(stream(rect)).not_to include("RG", "S\n")
  end

  it "inherits root and nested group presentation attributes and inline styles" do
    output = stream(%(<g stroke="blue" style="fill: red; stroke-width: 3"><g fill="inherit">#{rect('style="fill: inherit"')}</g></g>), 'fill="green"')
    expect(output).to include("1 0 0 rg\n", "0 0 1 RG\n", "3 w\n", "B\n")
  end

  it "lets inline style override presentation attributes and honors important declarations" do
    expect(stream(rect('fill="blue" style="fill: red !important; fill: green"')))
      .to include("1 0 0 rg\n0 0 10 10 re\nf\n")
  end

  it "restores paint for siblings" do
    output = stream(%(<g fill="red">#{rect}</g>#{rect}))
    expect(output.scan(/^[\d. ]+ rg$/)).to eq(["1 0 0 rg", "0 0 0 rg"])
  end

  it "sets all graphics state before starting the PDF path" do
    output = stream('<path d="M10 10L20 20" stroke="red" stroke-dasharray="2 1"/>')
    expect(output).to include(<<~OPERATORS)
      q
      0 0 0 rg
      1 0 0 RG
      1 w
      0 J
      0 j
      4 M
      [2 1] 0 d
      10 10 m
      20 20 l
      B
      Q
    OPERATORS
  end

  it "emits nothing for a shape without drawable geometry" do
    empty = '<rect width="0" height="10" stroke="red" transform="scale(2)"/>'
    expect(stream(empty + rect)).to eq(stream(rect))
  end

  it "treats unparseable colours as none and continues painting siblings" do
    body = rect('fill="unknown" stroke="red"') + rect('fill="rgb(bad,0,0)"') + rect
    expect(stream(body)).to eq(stream(rect('fill="none" stroke="red"') + rect('fill="none"') + rect))
  end

  it "uses evenodd for fill and combined fill/stroke" do
    expect(stream(rect('fill-rule="evenodd"'))).to include("f*\n")
    expect(stream(rect('fill-rule="evenodd" stroke="red"'))).to include("B*\n")
  end

  it "supports fill none, stroke none and invisible paths without leaking paths" do
    expect(stream(rect('fill="none" stroke="red"'))).to include("S\n")
    expect(stream(rect('fill="none" stroke="none"') + rect)).to include("re\nn\nQ\nq\n")
  end

  it "does not fill line elements or stroke zero-width outlines" do
    expect(stream('<line x2="10" y2="10" stroke="none"/>')).to include("n\n")
    expect(stream(rect('stroke="red" stroke-width="0"'))).to include("f\n")
    expect(stream(rect('stroke="red" stroke-width="0"'))).not_to include("B\n")
  end

  it "uses the initial stroke width when a negative width is ignored" do
    expect(stream(rect('stroke="red" stroke-width="-1"')))
      .to include("1 0 0 RG\n", "1 w\n", "B\n")
  end

  ['stroke-width="-1"', 'style="stroke-width: -2px"', 'style="stroke-width: -3%"'].each do |attributes|
    it "inherits the stroke width when #{attributes} is ignored" do
      output = stream(%(<g stroke-width="4"><g #{attributes}>#{rect('stroke="red"')}</g></g>))
      expect(output).to include("1 0 0 RG\n", "4 w\n", "B\n")
    end
  end

  it "keeps a presentation stroke width when the inline width is negative" do
    expect(stream(rect('stroke="red" stroke-width="3" style="stroke-width: -1"')))
      .to include("3 w\n", "B\n")
  end

  it "allows inline style to replace an unsupported presentation stroke width" do
    expect(stream(rect('stroke="red" stroke-width="2em" style="stroke-width: 3"')))
      .to include("3 w\n", "B\n")
  end

  ["stroke-width: 3; stroke-width: -1 !important",
   "stroke-width: -1 !important; stroke-width: 3"].each do |style|
    it "ignores a negative important width in #{style}" do
      expect(stream(rect(%(stroke="red" style="#{style}"))))
        .to include("3 w\n", "B\n")
    end
  end

  {
    "rgba(255,0,0,0.5)" => "1 0 0", "#f008" => "1 0 0", "#ff000080" => "1 0 0",
    "RED" => "1 0 0", "#f00" => "1 0 0", "#00FF00" => "0 1 0",
    "rgb(255, 0, 0)" => "1 0 0", "rgb(100%,0%,0%)" => "1 0 0",
    "rgb(300,-10,0)" => "1 0 0", "aliceblue" => "0.9411764705882353 0.9725490196078431 1",
    "darkslategrey" => "0.1843137254901961 0.30980392156862746 0.30980392156862746"
  }.each do |color, rgb|
    it "converts #{color} to RGB" do
      expect(stream(rect(%(fill="#{color}")))).to include("#{rgb} rg\n")
    end
  end

  it "resolves inherited currentColor" do
    expect(stream(rect('fill="currentColor"'), 'style="color: #00f"'))
      .to include("0 0 1 rg\n")
  end

  it "emits inherited stroke width, caps, joins, miter and dashes" do
    output = stream(%(<g style="fill:none;stroke:black;stroke-width:2;stroke-linecap:round;stroke-linejoin:bevel;stroke-miterlimit:8;stroke-dasharray:3,2,1;stroke-dashoffset:2">#{rect}</g>))
    expect(output).to include("2 w\n", "1 J\n", "2 j\n", "8 M\n", "[3 2 1 3 2 1] 2 d\n", "S\n")
  end

  it "supports square caps and round joins" do
    expect(stream(rect('stroke="black" stroke-linecap="square" stroke-linejoin="round"')))
      .to include("2 J\n", "1 j\n")
  end

  it "resets dash arrays for none or all-zero arrays" do
    %w[none 0,0].each do |dash|
      expect(stream(%(<g stroke="black" stroke-dasharray="4 2">#{rect(%(stroke-dasharray="#{dash}"))}</g>)))
        .to include("[] 0 d\n")
    end
  end

  it "treats a transparent fill as no fill and keeps the stroke" do
    output = stream(rect('fill="transparent" stroke="red"'))
    expect(output).to include("1 0 0 RG\n1 w\n")
    expect(output).to end_with("0 0 10 10 re\nS\nQ\n")
    expect(output).not_to match(/ rg$/)
  end

  it "resolves percentage stroke widths and dashes against the viewport diagonal" do
    output = stream(rect('stroke="red" stroke-width="1%" stroke-dasharray="2% 1%"'))
    expect(output).to match(/^1\.58113883\d* w$/)
    expect(output).to match(/^\[3\.16227766\d* 1\.58113883\d*\] 0 d$/)
  end

  ["1e308 1e308", "1e39"].each do |dash|
    it "rejects dash arrays that overflow PDF reals: #{dash}" do
      expect { stream(%(<line x2="10" stroke="red" stroke-dasharray="#{dash}"/>)) }
        .to raise_error(Eikogram::Svg::ParsingError)
    end
  end

  it "keeps painted and transformed output byte-deterministic" do
    svg = '<svg viewBox="0 0 100 100"><g fill="#abc" transform="rotate(30)"><path stroke="red" stroke-dasharray="2 3" d="M1 2Q3 4 5 6A10 20 30 1 0 30 40z"/></g></svg>'
    first = Eikogram::Svg::Pdf::Renderer.render(svg).content
    allow(Time).to receive(:now).and_return(Time.utc(2030, 1, 1))
    expect(Eikogram::Svg::Pdf::Renderer.render(svg).content).to eq(first)
  end
end
