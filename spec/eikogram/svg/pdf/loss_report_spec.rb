# frozen_string_literal: true

require "spec_helper"
require "eikogram-pdf"
require "eikogram/svg/pdf/renderer"

RSpec.describe Eikogram::Svg::Pdf::LossReport do
  def render(body)
    svg = %(<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100">#{body}</svg>)
    Eikogram::Svg::Pdf::Renderer.render(svg)
  end

  it "lists a filter and a mask with their ids and still renders the rest" do
    pdf = render(<<~BODY)
      <defs>
        <filter id="blur"><feGaussianBlur stdDeviation="2"/></filter>
        <mask id="fade"><rect width="50" height="50" fill="white"/></mask>
      </defs>
      <rect id="box" width="40" height="40" fill="red"/>
    BODY

    expect(pdf.content).to start_with("%PDF")
    expect(pdf.losses.map { |loss| [loss.construct, loss.id] })
      .to include(["<filter>", "blur"], ["<mask>", "fade"])
    expect(pdf.losses.each.all?(&:reason)).to be(true)
  end

  it "records the elements that use unsupported attributes and paint servers" do
    pdf = render(<<~BODY)
      <linearGradient id="grad"/>
      <rect id="a" width="10" height="10" filter="url(#blur)" fill="url(#grad) red"/>
      <rect id="b" width="10" height="10" style="mask: url(#fade); marker-end: url(#m)"/>
      <rect id="c" width="10" height="10" filter="none"/>
    BODY

    found = pdf.losses.map { |loss| [loss.construct, loss.id] }
    expect(found).to include(["<linearGradient>", "grad"], ["filter", "a"], ["fill", "a"],
                             ["mask", "b"], ["marker-end", "b"])
    expect(pdf.losses.ids).not_to include("c")
  end

  it "declares every element the renderer skips, not only the listed effects" do
    pdf = render(<<~BODY)
      <defs><rect id="shape" width="10" height="10"/></defs>
      <use id="u" href="#shape"/>
      <symbol id="s"><rect width="5" height="5"/></symbol>
      <svg id="inner" width="10" height="10"><rect width="5" height="5"/></svg>
      <a id="link"><rect width="5" height="5"/></a>
      <switch id="sw"><rect width="5" height="5"/></switch>
      <foreignObject id="fo"/>
      <other:thing xmlns:other="urn:other" id="alien"/>
    BODY

    expect(pdf.losses.map { |loss| [loss.construct, loss.id] }).to contain_exactly(
      ["<use>", "u"], ["<symbol>", "s"], ["<svg>", "inner"], ["<a>", "link"],
      ["<switch>", "sw"], ["<foreignObject>", "fo"], ["<thing>", "alien"]
    )
  end

  it "reports a use-only SVG as lossy instead of blank and silent" do
    pdf = render(%(<defs><rect id="shape" width="10" height="10"/></defs><use href="#shape"/>))

    expect(pdf.losses.map(&:construct)).to eq(["<use>"])
  end

  it "does not report non-rendering elements or what the renderer draws" do
    pdf = render(<<~BODY)
      <title>t</title><desc>d</desc><metadata/>
      <defs><clipPath id="c"><rect width="5" height="5"/></clipPath></defs>
      <g><rect width="5" height="5"/><text x="1" y="1"></text></g>
    BODY

    expect(pdf.losses).to be_empty
  end

  it "reads inline styles like the renderer, including leading CSS comments" do
    pdf = render(%(<rect id="c" width="5" height="5" style="/* x */ filter:url(#f); /* y */ mask:url(#m)"/>))

    expect(pdf.losses.map { |loss| [loss.construct, loss.id] })
      .to contain_exactly(%w[filter c], %w[mask c])
  end

  it "declares a <style> sheet, whose rules the renderer does not apply" do
    pdf = render(%(<style id="sheet">.a{fill:red}</style><rect class="a" width="10" height="10"/>))

    expect(pdf.losses.map { |loss| [loss.construct, loss.id] }).to eq([["<style>", "sheet"]])
  end

  it "declares unsupported paint and effects on <tspan>, nested ones included" do
    pdf = render(<<~BODY)
      <text y="20"><tspan id="ts" fill="url(#g)"><tspan id="deep" filter="url(#f)" mask="url(#m)"/></tspan></text>
    BODY

    expect(pdf.losses.map { |loss| [loss.construct, loss.id] })
      .to contain_exactly(%w[fill ts], %w[filter deep], %w[mask deep])
  end

  it "declares non-tspan children of <text>, which are not drawn" do
    pdf = render(%(<text id="tx"><a id="aa"/><textPath id="tp"/><tspan/></text>))

    expect(pdf.losses.map { |loss| [loss.construct, loss.id] })
      .to contain_exactly(["<a>", "aa"], ["<textPath>", "tp"])
  end

  it "reports no losses for supported constructs only" do
    pdf = render(<<~BODY)
      <rect id="a" width="40" height="40" fill="red" stroke="blue" opacity="0.5"/>
      <g transform="translate(5 5)"><circle id="b" r="10" cx="20" cy="20"/></g>
    BODY

    expect(pdf.losses).to be_empty
  end

  it "reports no losses for a non-SVG-namespace root" do
    pdf = Eikogram::Svg::Pdf::Renderer.render(
      %(<svg xmlns="urn:other" width="10" height="10"><filter id="f"/></svg>),
    )

    expect(pdf.losses).to be_empty
  end
end
