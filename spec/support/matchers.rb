# frozen_string_literal: true

# The CLI converter specs run every conversion pair and check the OUTPUT is a
# well-formed document of the requested format. The reference files under
# spec/examples/ are golden masters produced by independent tools (see
# FixtureGenerator), so equality against them is not the oracle here: two
# different producers crop and lay out the same drawing differently. The
# matchers therefore assert structure, not bytes.
RSpec::Matchers.define :be_eps do
  match do |actual|
    actual.start_with?("%!PS-Adobe-3.0") &&
      actual.match?(/^%%BoundingBox:\s+-?\d+\s+-?\d+\s+-?\d+\s+-?\d+$/) &&
      actual.include?("%%EOF") &&
      actual.sub(/\A%!PS-Adobe-3\.0/, "").strip.size > 100
  end
end

RSpec::Matchers.define :be_svg do
  match do |actual|
    require "rexml/document"
    doc = REXML::Document.new(actual)
    root = doc.root
    !root.nil? && root.name == "svg" &&
      (root.elements.size > 0 || root.attributes.size > 0)
  end
end

RSpec::Matchers.define :be_emf do
  match do |actual|
    # EMR_HEADER: iType(4) nSize(4) rclBounds(16) rclFrame(16) dSignature(4)
    actual.bytesize >= 88 &&
      actual.start_with?("\x01\x00\x00\x00".b) &&
      actual.byteslice(40, 4) == "\x20EMF".b
  end
end

RSpec::Matchers.define :be_equivalent_eps_to do |expected|
  match do |actual|
    e = sub_time_and_version(expected)
    a = sub_time_and_version(actual)

    windows_pattern = /mswin|msys|mingw|cygwin|bccwin|wince|emc/
    if RbConfig::CONFIG["host_os"].match?(windows_pattern)
      Eikogram::Svg.ui.debug("Using `TextMatcher`.")

      Eikogram::Svg::TextMatcher.new(allowed_changed_lines: 60,
                                     allowed_changed_words_in_line: 5).match?(e, a)
    else
      Eikogram::Svg.ui.debug("Using a default matcher.")

      values_match?(e, a)
    end
  end

  def sub_time_and_version(str)
    str.sub(/%%CreationDate:(.+)$/, "%%CreationDate:")
      .sub(/%%Creator: cairo(.+)$/, "%%Creator: cairo")
      .sub(/%%Creator: (?:Eikogram::)?Postscript(.+)$/, "%%Creator: Postscript")
      .sub(/%%Title: Translated by (?:Eikogram::)?Postsvg(.+)$/, "%%Title: Translated by Postsvg")
  end

  diffable
end

RSpec::Matchers.define :be_equivalent_svg_to do |expected|
  # attr_reader is needed for `diffable` to work
  attr_reader :expected, :actual

  match do |actual|
    @expected = sub_unimportant(expected)
    @actual = sub_unimportant(actual)

    values_match?(@expected, @actual)
  end

  def sub_unimportant(str)
    str.sub(/sodipodi:docname=(.+)$/, "sodipodi:docname=")
  end

  diffable
end
