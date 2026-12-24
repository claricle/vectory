# frozen_string_literal: true

require "spec_helper"
require "pathname"

# This spec checks a documentation page, not a class, so the naming cops that
# tie a spec to a class and a method do not apply.
# rubocop:disable-next RSpec/SpecFilePathFormat, RSpec/DescribeMethod
RSpec.describe Eikogram::Svg, "pipeline guide (docs/guides/pipeline.adoc)" do
  let(:docs) { Pathname.new(File.expand_path("../../../docs", __dir__)) }
  let(:guide) { docs.join("guides/pipeline.adoc") }

  # The published URL of a page is its path without the extension and with a
  # trailing slash, so a relative link resolves against that directory.
  def resolve(page_url_dir, target)
    Pathname.new("/#{page_url_dir}").join(target).cleanpath.to_s.delete_prefix("/")
  end

  def page_exists?(path)
    docs.join("#{path}.adoc").file? || docs.join(path, "index.adoc").file?
  end

  def internal_links(path)
    path.read.scan(/link:(?!https?:)([^\[\s]+)\[/).flatten
  end

  it "has links" do
    expect(internal_links(guide)).not_to be_empty
  end

  it "links to pages that exist when resolved from /guides/pipeline/" do
    broken = internal_links(guide).reject do |target|
      page_exists?(resolve("guides/pipeline", target))
    end

    expect(broken).to eq([])
  end

  it "is linked from the guides index" do
    expect(docs.join("guides/index.adoc").read).to include("link:pipeline/[")
  end

  it "creates the output directory before writing in both examples" do
    text = guide.read

    expect(text).to include("mkdir -p out")
    expect(text).to include('FileUtils.mkdir_p("out")')
  end
end
