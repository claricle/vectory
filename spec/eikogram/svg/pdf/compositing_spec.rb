# frozen_string_literal: true

require "spec_helper"
require "eikogram-pdf"
require "eikogram/svg/pdf/renderer"

RSpec.describe Eikogram::Svg::Pdf::Compositing do
  def render(body, attributes = "")
    svg = %(<svg viewBox="0 0 100 100" #{attributes}>#{body}</svg>)
    Eikogram::Svg::Pdf::Renderer.render(svg).content
  end

  def document(body, attributes = "")
    Eikogram::Pdf.parse(render(body, attributes))
  end

  def rect(attributes = "")
    %(<rect width="80" height="60" #{attributes}/>)
  end

  def resources(pdf, owner, category)
    dictionary = pdf.resolve(owner[:Resources])
    entries = pdf.resolve(dictionary[category]) || {}
    entries.to_h.transform_values { |value| pdf.resolve(value) }
  end

  def states(pdf, owner = pdf.pages[0])
    resources(pdf, owner, :ExtGState).values.map(&:value)
  end

  def forms(pdf, owner = pdf.pages[0])
    resources(pdf, owner, :XObject).values
  end

  def clip_definition(children = '<rect width="20" height="30"/>', attributes = "")
    %(<defs><clipPath id="clip" #{attributes}>#{children}</clipPath></defs>)
  end

  it "clips a rectangle before painting, within its saved graphics state" do
    pdf = document(clip_definition + rect('clip-path="url(#clip)"') + rect)
    expect(pdf.pages[0].decoded_content).to eq(<<~PDF)
      1 0 0 -1 0 100 cm
      q
      0 0 20 30 re
      W
      n
      0 0 0 rg
      0 0 80 60 re
      f
      Q
      q
      0 0 0 rg
      0 0 80 60 re
      f
      Q
    PDF
  end

  it "clips with polygon and polyline children" do
    polygon = document(clip_definition('<polygon points="0 0 30 0 30 40"/>') + rect('clip-path="url(#clip)"'))
    expect(polygon.pages[0].decoded_content).to include("q\n0 0 m\n30 0 l\n30 40 l\nh\nW\nn\n0 0 0 rg\n")
    polyline = document(clip_definition('<polyline points="0 0 30 0 30 40"/>') + rect('clip-path="url(#clip)"'))
    expect(polyline.pages[0].decoded_content).to include("q\n0 0 m\n30 0 l\n30 40 l\nW\nn\n0 0 0 rg\n")
  end

  it "measures polygon and polyline elements for objectBoundingBox clips" do
    clip = clip_definition('<rect width="0.5" height="1"/>', 'clipPathUnits="objectBoundingBox"')
    %w[polygon polyline].each do |name|
      pdf = document(clip + %(<#{name} clip-path="url(#clip)" points="10 20 50 20 50 80"/>))
      expect(pdf.pages[0].decoded_content).to include("10 20 m\n30 20 l\n30 80 l\n10 80 l\nh\nW\nn\n")
    end
  end

  it "honors inherited clip-rule and a child's inline override" do
    path = '<path d="M0 0H30V30H0Z M10 10H20V20H10Z"/>'
    inherited = document(clip_definition(path, 'clip-rule="evenodd"') + rect('clip-path="url(#clip)"'))
    expect(inherited.pages[0].decoded_content).to include("h\nW*\nn\n")
    override = path.sub("/>", ' style="clip-rule:nonzero"/>')
    pdf = document(clip_definition(override, 'clip-rule="evenodd"') + rect('clip-path="url(#clip)"'))
    expect(pdf.pages[0].decoded_content).to include("h\nW\nn\n")
  end

  it "transforms clip geometry without changing the painted element's coordinates" do
    clip = clip_definition('<rect width="20" height="30" transform="scale(2)"/>', 'transform="translate(5 7)"')
    pdf = document(clip + rect('clip-path="url(#clip)" transform="translate(10 20)"'))
    expect(pdf.pages[0].decoded_content).to include(<<~PDF)
      1 0 0 1 10 20 cm
      5 7 m
      45 7 l
      45 67 l
      5 67 l
      h
      W
      n
      0 0 0 rg
      0 0 80 60 re
    PDF
  end

  it "ignores missing and foreign clip references" do
    foreign = '<defs><clipPath xmlns="urn:foreign" id="clip"><rect width="1" height="1"/></clipPath></defs>'
    expect(document(rect('clip-path="url(#missing)"')).pages[0].decoded_content)
      .to eq(document(rect).pages[0].decoded_content)
    expect(document(foreign + rect('clip-path="url(#clip)"')).pages[0].decoded_content)
      .to eq(document(rect).pages[0].decoded_content)
  end

  it "uses a zero-area clipping path for an empty clipPath" do
    pdf = document(clip_definition("") + rect('clip-path="url(#clip)"'))
    expect(pdf.pages[0].decoded_content).to include("q\n0 0 0 0 re\nW\nn\n0 0 0 rg\n")
  end

  it "clips everything away when no clipPath child draws a path" do
    ["<text>label</text>", '<rect width="0" height="30"/>'].each do |children|
      pdf = document(clip_definition(children) + rect('clip-path="url(#clip)"'))
      expect(pdf.pages[0].decoded_content).to include("q\n0 0 0 0 re\nW\nn\n0 0 0 rg\n")
    end
  end

  it "clips everything away when an objectBoundingBox clip has a zero-area box" do
    clip = clip_definition('<rect width="0.5" height="1"/>', 'clipPathUnits="objectBoundingBox"')
    line = '<line x1="0" y1="50" x2="100" y2="50" stroke="red" stroke-width="20" clip-path="url(#clip)"/>'
    content = document(clip + line).pages[0].decoded_content
    expect(content).to include("q\n0 0 0 0 re\nW\nn\n")
    expect(content.index("W\nn\n")).to be < content.index("0 50 m\n")
  end

  it "maps objectBoundingBox clips to a shape's geometric bounds" do
    clip = clip_definition('<rect width="50%" height="100%"/>', 'clipPathUnits="objectBoundingBox"')
    pdf = document(clip + rect('x="10" y="20" clip-path="url(#clip)" stroke="red" stroke-width="10"'))
    expect(pdf.pages[0].decoded_content).to include("10 20 m\n50 20 l\n50 80 l\n10 80 l\nh\nW\nn\n")
  end

  it "measures transformed group children for objectBoundingBox clips" do
    clip = clip_definition('<rect width="0.5" height="1"/>', 'clipPathUnits="objectBoundingBox"')
    body = %(<g clip-path="url(#clip)">#{rect('transform="translate(10 20) scale(0.5)"')}</g>)
    pdf = document(clip + body)
    expect(pdf.pages[0].decoded_content).to include("10 20 m\n30 20 l\n30 50 l\n10 50 l\nh\nW\nn\n")
  end

  it "uses cubic extrema instead of control points for objectBoundingBox clips" do
    clip = clip_definition('<rect width="1" height="1"/>', 'clipPathUnits="objectBoundingBox"')
    path = '<path clip-path="url(#clip)" d="M0 0C0 100 100 100 100 0Z"/>'
    pdf = document(clip + path)
    expect(pdf.pages[0].decoded_content).to include("0 0 m\n100 0 l\n100 75 l\n0 75 l\nh\nW\nn\n")
  end

  it "sets independent fill and stroke alpha before the path" do
    pdf = document(rect('fill-opacity="0.25" stroke="red" stroke-opacity="0.75"'))
    expect(states(pdf)).to include(include(ca: 0.25, CA: 0.75))
    expect(pdf.pages[0].decoded_content).to match(%r{/GS1 gs\n.*0 0 80 60 re\nf\n0 0 80 60 re\nS\n}m)
  end

  it "paints a translucent stroke over the fill instead of knocking it out" do
    shape = '<rect x="20" y="20" width="60" height="60" fill="blue" stroke="red" stroke-width="20" stroke-opacity="0.5"/>'
    content = document(shape).pages[0].decoded_content
    expect(content).to end_with("20 20 60 60 re\nf\n20 20 60 60 re\nS\nQ\n")
    expect(content).not_to include("\nB\n")
  end

  it "keeps one fill-and-stroke operator when the stroke is opaque" do
    shape = '<rect width="80" height="60" stroke="red" fill-opacity="0.5"/>'
    expect(document(shape).pages[0].decoded_content).to end_with("0 0 80 60 re\nB\nQ\n")
  end

  it "writes small opacity values using valid PDF decimal syntax" do
    bytes = render(rect('fill-opacity="0.00001"'))
    expect(bytes[/\/ca\s+(\S+)/, 1]).to match(/\A0?\.\d+\z/)
    expect(states(Eikogram::Pdf.parse(bytes))).to contain_exactly(include(ca: 0.00001, CA: 1))
  end

  it "inherits paint opacity, honors inline style, and restores siblings" do
    body = %(<g fill-opacity="0.25" stroke-opacity="0.75">#{rect('style="fill-opacity:50% !important; fill-opacity:0.1"')}#{rect('fill-opacity="initial"')}</g>#{rect})
    pdf = document(body)
    expect(states(pdf)).to contain_exactly(include(ca: 0.5, CA: 0.75), include(ca: 1, CA: 0.75))
    expect(pdf.pages[0].decoded_content).to end_with("Q\nq\n0 0 0 rg\n0 0 80 60 re\nf\nQ\n")
  end

  it "clamps opacity and accepts percentage values" do
    pdf = document(rect('fill-opacity="-1" stroke-opacity="150%"'))
    expect(states(pdf)).to contain_exactly(include(ca: 0, CA: 1))
  end

  it "renders overlapping group children into one isolated transparency form" do
    pdf = document(%(<g opacity="0.5">#{rect}#{rect('x="20" fill="red"')}</g>#{rect}))
    form = forms(pdf).fetch(0)
    expect(form[:Subtype]).to eq(:Form)
    expect(form[:BBox]).to eq([0, 0, 100, 100])
    expect(form[:Group]).to include(S: :Transparency, I: true, K: false)
    expect(states(pdf)).to contain_exactly(include(ca: 0.5, CA: 0.5))
    expect(form.decoded_stream.scan(/^f$/).size).to eq(2)
    expect(form.decoded_stream).not_to include(" gs\n")
    expect(pdf.pages[0].decoded_content.scan(/ Do$/).size).to eq(1)
    expect(pdf.pages[0].decoded_content).to end_with("Q\nq\n0 0 0 rg\n0 0 80 60 re\nf\nQ\n")
  end

  it "keeps nested group opacity separate from inherited fill and stroke opacity" do
    pdf = document(%(<g opacity="0.5" fill-opacity="0.25"><g opacity="0.4">#{rect('stroke="red" stroke-opacity="0.75"')}</g></g>))
    outer = forms(pdf).fetch(0)
    inner = forms(pdf, outer).fetch(0)
    expect(states(pdf)).to contain_exactly(include(ca: 0.5))
    expect(states(pdf, outer)).to contain_exactly(include(ca: 0.4))
    expect(states(pdf, inner)).to contain_exactly(include(ca: 0.25, CA: 0.75))
  end

  it "composites a shape's fill and stroke together for element opacity" do
    pdf = document(rect('opacity="0.5" stroke="red" fill-opacity="0.25"'))
    form = forms(pdf).fetch(0)
    expect(states(pdf)).to contain_exactly(include(ca: 0.5, CA: 0.5))
    expect(states(pdf, form)).to contain_exactly(include(ca: 0.25, CA: 1))
    expect(form.decoded_stream).to include("re\nB\n")
  end

  it "covers the visible page in transformed group coordinates" do
    pdf = document(%(<g transform="translate(200 -10) scale(2)" opacity="0.5">#{rect('x="-100"')}</g>))
    expect(forms(pdf).fetch(0)[:BBox]).to eq([-100, 5, -50, 55])
    expect(pdf.pages[0].decoded_content).to include("1 0 0 1 200 -10 cm\n2 0 0 2 0 0 cm\n")
  end

  it "supports root opacity and clipping" do
    pdf = document(clip_definition + rect, 'opacity="0.5" clip-path="url(#clip)"')
    expect(forms(pdf).size).to eq(1)
    expect(states(pdf)).to contain_exactly(include(ca: 0.5))
    expect(pdf.pages[0].decoded_content).to include("W\nn\n/GS1 gs\n")
  end

  it "unions overlapping clip children while preserving each child's clip rule" do
    children = '<rect width="30" height="30"/><path clip-rule="evenodd" d="M10 10H40V40H10Z M20 20H30V30H20Z"/>'
    pdf = document(clip_definition(children) + rect('clip-path="url(#clip)"'))
    state = states(pdf).fetch(0)
    mask = pdf.resolve(state.fetch(:SMask).fetch(:G))
    expect(state[:SMask][:S]).to eq(:Alpha)
    expect(mask[:Group]).to include(S: :Transparency, I: true)
    expect(mask.decoded_stream).to include("W\nn\n", "W*\nn\n")
    expect(mask.decoded_stream.scan(/^f$/).size).to eq(2)
    expect(forms(pdf).fetch(0).decoded_stream).to include("0 0 80 60 re\nf\n")
  end

  it "keeps nested multi-child clips in separate mask scopes" do
    clip = clip_definition('<rect width="40" height="40"/><rect x="20" y="20" width="40" height="40"/>')
    pdf = document(clip + %(<g clip-path="url(#clip)">#{rect('clip-path="url(#clip)"')}</g>))
    outer = forms(pdf).fetch(0)
    inner = forms(pdf, outer).fetch(0)
    expect(states(pdf).fetch(0)).to have_key(:SMask)
    expect(states(pdf, outer).fetch(0)).to have_key(:SMask)
    expect(inner.decoded_stream).to include("0 0 80 60 re\nf\n")
  end

  it "emits no page operators for empty translucent shapes or groups" do
    empty = '<g opacity="0.5"><rect width="0" height="5"/></g>'
    expect(document(empty).pages[0].decoded_content).to eq(document("").pages[0].decoded_content)
  end

  it "keeps clipping and transparency output byte-deterministic" do
    body = clip_definition + %(<g opacity="0.5" clip-path="url(#clip)">#{rect('fill-opacity="0.25"')}</g>)
    first = render(body)
    allow(Time).to receive(:now).and_return(Time.utc(2030, 1, 1))
    expect(render(body)).to eq(first)
  end
end
