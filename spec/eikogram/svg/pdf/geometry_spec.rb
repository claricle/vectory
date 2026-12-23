# frozen_string_literal: true

require "spec_helper"
require "eikogram-pdf"
require "eikogram/svg/pdf/renderer"

RSpec.describe Eikogram::Svg::Pdf::Geometry do
  def raw_stream(body)
    pdf = Eikogram::Svg::Pdf::Renderer.render(%(<svg viewBox="0 0 200 100">#{body}</svg>))
    Eikogram::Pdf.parse(pdf.content).pages[0].decoded_content
  end

  # Compare numerical operators at six decimal places, independently of the
  # serializer's choice of precision. PDF number syntax is checked separately.
  def stream(body)
    raw_stream(body).gsub(/[+-]?(?:\d+(?:\.\d*)?|\.\d+)(?:[eE][+-]?\d+)?/) do |number|
      number.to_f.round(6).to_s.delete_suffix(".0")
    end
  end

  def path(data)
    stream(%(<path d="#{data}"/>))
  end

  it "preserves a small rectangle coordinate as a PDF decimal" do
    output = raw_stream('<rect x="0.00001" width="10" height="10"/>')
    expect(output).to include("0.00001 0 10 10 re\n")
  end

  it "preserves large path coordinates as PDF decimals" do
    expect(raw_stream('<path d="M0 0 L1e20 0"/>')).to include("100000000000000000000 0 l\n")
  end

  it "writes a small rotation without exponential notation" do
    output = raw_stream('<rect width="10" height="10" transform="rotate(0.001)"/>')
    expect(output).not_to match(/\d[eE][+-]?\d/)
    expect(output.lines.grep(/ cm$/).last.split[1].to_f).to be_within(1e-12).of(0.000017453292519)
  end

  it "writes near-degenerate arc controls without exponential notation" do
    output = raw_stream('<path d="M0 0 a50,50 0 1,1 0.0001 0"/>')
    expect(output).not_to match(/\d[eE][+-]?\d/)
    expect(output).to include(" 0.0001 0 c\n")
  end

  {
    "relative arc" => '<path d="M0 0 a10 10 0 1110 10"/>',
    "circle near the origin" => '<circle cx="0.00000001" cy="5" r="3"/>',
    "rectangle near the origin" => '<rect x="0.0000001" y="0" width="5" height="5"/>',
  }.each do |shape, body|
    it "emits plain decimal coordinates for a #{shape}" do
      output = raw_stream(body)
      expect(output).not_to match(/\d[eE][+-]?\d/)
      expect(output).to match(/ (?:c|re)$/)
    end
  end

  it "emits a rectangle" do
    expect(stream('<rect x="2" y="3" width="20" height="10"/>'))
      .to include("2 3 20 10 re\n")
  end

  it "emits a circle as four cubic curves" do
    output = stream('<circle cx="20" cy="30" r="10"/>')
    expect(output).to include("30 30 m\n", "30 35.522847 25.522847 40 20 40 c\n")
    expect(output.lines.grep(/ c$/).size).to eq(4)
    expect(output).to include("0 0 0 rg\n30 30 m\n", "h\nf\n")
  end

  it "emits an ellipse with independent radii" do
    output = stream('<ellipse cx="20" cy="30" rx="10" ry="5"/>')
    expect(output).to include("30 30 m\n", "30 32.761424 25.522847 35 20 35 c\n")
    expect(output.lines.grep(/ c$/).size).to eq(4)
  end

  it "emits a line" do
    expect(stream('<line x1="1" y1="2" x2="3" y2="4" stroke="black"/>'))
      .to include("1 2 m\n3 4 l\n")
  end

  it "keeps polylines open and closes polygons" do
    expect(stream('<polyline points="1,2 3,4 5,6"/>'))
      .to include("1 2 m\n3 4 l\n5 6 l\n")
    expect(stream('<polyline points="1,2 3,4 5,6"/>')).not_to include("h\n")
    expect(stream('<polygon points="1,2 3,4 5,6"/>'))
      .to include("1 2 m\n3 4 l\n5 6 l\nh\n")
  end

  it "rounds rectangle corners with clamped, inherited radii" do
    output = stream('<rect width="20" height="10" rx="20"/>')
    expect(output).to include("10 0 m\n", "20 5 l\n")
    expect(output.lines.grep(/ c$/).size).to eq(4)
  end

  { 'rx="10%"' => 20, 'ry="10%"' => 10 }.each do |attributes, radius|
    it "copies the resolved rectangle radius for #{attributes}" do
      output = stream(%(<rect width="100" height="80" #{attributes}/>))
      expect(output).to eq(stream(%(<rect width="100" height="80" rx="#{radius}" ry="#{radius}"/>)))
      expect(output).to include("#{radius} 0 m\n", "100 #{80 - radius} l\n")
    end
  end

  it "resolves independently specified percentage rectangle radii on their own axes" do
    expect(stream('<rect width="100" height="80" rx="10%" ry="10%"/>'))
      .to eq(stream('<rect width="100" height="80" rx="20" ry="10"/>'))
  end

  [
    ['rx="2" ry="auto"', 'rx="2" ry="2"'],
    ['rx="auto" ry="2"', 'rx="2" ry="2"'],
    ['rx="10%" ry="auto"', 'rx="20" ry="20"'],
    ['rx="auto" ry="10%"', 'rx="10" ry="10"'],
    ['rx="auto" ry="auto"', 'rx="0" ry="0"'],
    ['rx="auto"', 'rx="0" ry="0"'],
    ['ry="auto"', 'rx="0" ry="0"'],
  ].each do |attributes, resolved|
    it "resolves auto rectangle radii for #{attributes}" do
      expect(stream(%(<rect width="100" height="80" #{attributes}/>)))
        .to eq(stream(%(<rect width="100" height="80" #{resolved}/>)))
    end
  end

  ['rx="-5" ry="10"', 'rx="5%" ry="-5%"'].each do |attributes|
    it "uses the other rectangle radius for #{attributes}" do
      expect(stream(%(<rect width="40" height="40" #{attributes}/>)))
        .to eq(stream('<rect width="40" height="40" rx="10" ry="10"/>'))
    end
  end

  it "keeps square corners for an explicit zero rectangle radius" do
    expect(stream('<rect width="40" height="40" rx="0" ry="10"/>'))
      .to include("0 0 40 40 re\n")
  end

  it "copies the resolved rectangle radius before clamping each axis" do
    expect(stream('<rect width="10" height="80" rx="10%"/>'))
      .to eq(stream('<rect width="10" height="80" rx="5" ry="20"/>'))
  end

  it "does not paint zero-sized shapes" do
    output = stream('<rect width="0" height="5"/><circle r="0"/><ellipse rx="2" ry="0"/>')
    expect(output.lines.grep(/ (?:re|m|c)$/)).to be_empty
    expect(output.lines.grep(/^f$/)).to be_empty
  end

  it "emits every absolute path command, reflecting cubic and quadratic controls" do
    output = path("M0 0 L3 6 H6 V9 C9 12 12 12 15 9 S21 6 24 9 Q27 12 30 9 T36 9 A3 3 0 0 1 39 12 Z")
    expect(output).to include("0 0 m\n3 6 l\n6 6 l\n6 9 l\n",
                              "9 12 12 12 15 9 c\n18 6 21 6 24 9 c\n",
                              "26 11 28 11 30 9 c\n32 7 34 7 36 9 c\n",
                              "37.656854 9 39 10.343146 39 12 c\nh\n")
  end

  it "emits every relative path command" do
    output = path("m0 0 l3 6 h3 v3 c3 3 6 3 9 0 s6 -3 9 0 q3 3 6 0 t6 0 a3 3 0 0 1 3 3 z")
    expect(output).to eq(path("M0 0 L3 6 H6 V9 C9 12 12 12 15 9 S21 6 24 9 Q27 12 30 9 T36 9 A3 3 0 0 1 39 12 Z"))
  end

  it "handles implicit lines, repeated arguments, compact numbers and closed subpaths" do
    expect(path("M1e1-2.5 20.5.5 30 4z m5 5 2 2"))
      .to include("10 -2.5 m\n20.5 0.5 l\n30 4 l\nh\n15 2.5 m\n17 4.5 l\n")
  end

  it "resets smooth controls after unrelated commands" do
    expect(path("M0 0 Q3 3 6 0 L9 0 T15 0 C18 3 21 3 24 0 L27 0 S30 3 33 0"))
      .to include("9 0 11 0 15 0 c\n", "27 0 30 3 33 0 c\n")
  end

  it "handles zero-radius and coincident-endpoint arcs" do
    expect(path("M1 2 A0 4 0 0 1 5 6 A4 4 0 1 1 5 6 L7 8"))
      .to include("1 2 m\n5 6 l\n7 8 l\n")
  end

  it "corrects undersized arc radii" do
    expect(path("M0 0 A1 1 0 0 1 20 0"))
      .to eq(path("M0 0 A10 10 0 0 1 20 0"))
  end

  it "corrects tiny arc radii without overflowing the squared ratios" do
    output = path("M0 0 A1e-200 1e-200 0 0 1 10 0")
    expect(output).to eq(path("M0 0 A5 5 0 0 1 10 0"))
    expect(output.lines.grep(/ c$/).size).to eq(2)
    expect(output).to include("5 -5 c\n", "10 0 c\n")
  end

  it "preserves the aspect ratio when correcting tiny elliptical arc radii" do
    expect(path("M0 0 A1e-200 2e-200 90 0 1 10 0"))
      .to eq(path("M0 0 A2.5 5 90 0 1 10 0"))
  end

  it "accepts adjacent arc flags and coordinates" do
    expect(path("M0 0 A10 10 0 0110 10"))
      .to eq(path("M0 0 A10 10 0 0 1 10 10"))
  end

  it "selects the large arc and sweep direction" do
    small = path("M10 0 A10 10 0 0 1 0 10")
    large = path("M10 0 A10 10 0 1 0 0 10")
    expect(small.lines.grep(/ c$/).size).to eq(1)
    expect(large.lines.grep(/ c$/).size).to eq(3)
    expect(large).to include("10 -5.522847")
  end

  it "rotates elliptical arcs" do
    expect(path("M0 10 A10 5 90 0 1 -5 0"))
      .to include("-2.761424 10 -5 5.522847 -5 0 c\n")
  end

  it "nests transforms in graphics states and restores them before siblings" do
    output = stream('<g transform="translate(10 20)"><g transform="scale(2)"><path transform="matrix(1 0 0 1 3 4)" d="M0 0L1 1"/></g></g><path d="M5 5L6 6"/>')
    expect(output).to include("q\n1 0 0 1 10 20 cm\nq\n2 0 0 2 0 0 cm\nq\n1 0 0 1 3 4 cm\n")
    expect(output).to include("Q\nQ\nQ\nq\n0 0 0 rg\n5 5 m\n6 6 l\n")
  end

  it "supports transform lists, rotation about a point and skew" do
    output = stream('<path transform="translate(3) rotate(90 10 20) scale(2 3) skewX(45) skewY(45)" d="M0 0L1 1"/>')
    expect(output).to include("1 0 0 1 3 0 cm\n1 0 0 1 10 20 cm\n0 1 -1 0 0 0 cm\n1 0 0 1 -10 -20 cm\n2 0 0 3 0 0 cm\n1 0 1 1 0 0 cm\n1 1 0 1 0 0 cm\n")
  end

  it "applies a root element transform" do
    svg = '<svg viewBox="0 0 100 100" transform="translate(2 3)"><line x2="4" y2="5"/></svg>'
    pdf = Eikogram::Svg::Pdf::Renderer.render(svg)
    expect(Eikogram::Pdf.parse(pdf.content).pages[0].decoded_content)
      .to include("q\n1 0 0 1 2 3 cm\nq\n0 0 m\n4 5 l\n")
  end

  ["rotate(10 20)", "matrix(1 0)", "translate(no)", "wobble(2)"].each do |transform|
    it "rejects malformed transform #{transform}" do
      expect { stream(%(<path transform="#{transform}" d="M0 0L1 1"/>)) }
        .to raise_error(Eikogram::Svg::ParsingError)
    end
  end

  it "uses absolute values for negative arc radii" do
    expect(path("M0 0 A-10 -20 30 1 1 20 20"))
      .to eq(path("M0 0 A10 20 30 1 1 20 20"))
  end

  it "serializes transform operands as PDF numbers without exponent notation" do
    output = raw_stream('<path transform="rotate(90)" d="M0 0L1 1"/>')
    expect(output).not_to match(/\d[eE][+-]?\d/)
  end

  it "emits exact axis rotations for negative angles and extra turns" do
    output = raw_stream('<path transform="rotate(-90) rotate(180) rotate(360) rotate(450)" d="M0 0L1 1"/>')
    expect(output).to include(<<~MATRICES)
      0 -1 1 0 0 0 cm
      -1 0 0 -1 0 0 cm
      1 0 0 1 0 0 cm
      0 1 -1 0 0 0 cm
    MATRICES
  end

  describe "viewport mapping" do
    def page(svg)
      Eikogram::Pdf.parse(Eikogram::Svg::Pdf::Renderer.render(svg).content).pages[0]
    end

    def mapped(svg)
      page(svg).decoded_content.lines.first(2).join
    end

    it "scales CSS pixels to points when there is no viewBox" do
      expect(mapped('<svg width="1in" height="1in"><rect width="1in" height="1in"/></svg>'))
        .to eq("1 0 0 -1 0 72 cm\n0.75 0 0 0.75 0 0 cm\n")
      expect(mapped('<svg width="100" height="100"><rect width="100" height="100"/></svg>'))
        .to eq("1 0 0 -1 0 75 cm\n0.75 0 0 0.75 0 0 cm\n")
    end

    it "scales the viewBox to fill the viewport" do
      expect(mapped('<svg width="200" height="200" viewBox="0 0 10 10"><rect width="10" height="10"/></svg>'))
        .to eq("1 0 0 -1 0 150 cm\n15 0 0 15 0 0 cm\n")
    end

    it "moves the viewBox origin to the page corner" do
      expect(mapped('<svg viewBox="50 50 100 100"><rect x="50" y="50" width="10" height="10"/></svg>'))
        .to eq("1 0 0 -1 0 100 cm\n1 0 0 1 -50 -50 cm\n")
    end

    it "centres a uniformly scaled viewBox by default" do
      expect(mapped('<svg width="40" height="20" viewBox="0 0 10 10"/>'))
        .to eq("1 0 0 -1 0 15 cm\n1.5 0 0 1.5 7.5 0 cm\n")
    end

    it "honours preserveAspectRatio alignment, slice and none" do
      base = 'width="40" height="20" viewBox="0 0 10 10"'
      expect(mapped(%(<svg #{base} preserveAspectRatio="xMaxYMin meet"/>)))
        .to eq("1 0 0 -1 0 15 cm\n1.5 0 0 1.5 15 0 cm\n")
      expect(mapped(%(<svg #{base} preserveAspectRatio="xMinYMid slice"/>)))
        .to eq("1 0 0 -1 0 15 cm\n3 0 0 3 0 -7.5 cm\n")
      expect(mapped(%(<svg #{base} preserveAspectRatio="none"/>)))
        .to eq("1 0 0 -1 0 15 cm\n3 0 0 1.5 0 0 cm\n")
    end
  end

  describe "percentage lengths" do
    it "resolves a full-viewport background rectangle against the viewBox" do
      expect(stream('<rect width="100%" height="100%" fill="white"/>'))
        .to include("1 1 1 rg\n0 0 200 100 re\nf\n")
    end

    it "resolves x and y lengths against the viewport width and height" do
      expect(stream('<rect x="10%" y="50%" width="25%" height="10%"/>'))
        .to include("20 50 50 10 re\n")
      expect(stream('<line x1="0" y1="0" x2="50%" y2="50%" stroke="black"/>'))
        .to include("0 0 m\n100 50 l\n")
    end

    it "resolves other lengths against the normalized viewport diagonal" do
      # sqrt((200^2 + 100^2) / 2) = 158.113883
      expect(stream('<circle cx="50%" cy="50%" r="10%"/>'))
        .to include("115.811388 50 m\n")
    end

    it "uses the CSS pixel viewport when there is no viewBox" do
      svg = '<svg width="200" height="100"><rect width="50%" height="100%"/></svg>'
      expect(Eikogram::Pdf.parse(Eikogram::Svg::Pdf::Renderer.render(svg).content).pages[0].decoded_content)
        .to include("0 0 100 100 re\n")
    end

    it "still rejects percentages in point lists" do
      expect { stream('<polygon points="10% 0 1 1 2 2"/>') }.to raise_error(Eikogram::Svg::ParsingError)
    end
  end

  ["A1e308 1e308 0 0 1 10 0", "A1e-320 1e-320 0 0 1 10 0"].each do |arc|
    it "rejects arc parameters that overflow: #{arc}" do
      expect { path("M0 0 #{arc}") }.to raise_error(Eikogram::Svg::ParsingError)
    end
  end

  it "rejects coordinates beyond the PDF real range" do
    expect { path("M0 0 L1e39 0") }.to raise_error(Eikogram::Svg::ParsingError)
  end

  it "does not draw definitions or unknown containers" do
    expect(stream('<defs><rect width="10" height="10"/></defs>'))
      .to eq("1 0 0 -1 0 100 cm\n")
  end

  ["L1 2", "M0 0 L1", "M0 0 X1 2", "M0 0 A1 1 0 2 0 3 4", "M0 0z 1 2", "M0 0 L1e999 0"].each do |data|
    it "rejects malformed path data #{data}" do
      expect { path(data) }.to raise_error(Eikogram::Svg::ParsingError)
    end
  end
end
