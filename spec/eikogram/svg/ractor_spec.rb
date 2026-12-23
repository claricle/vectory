# frozen_string_literal: true

require "spec_helper"

# rubocop:disable-next RSpec/DescribeClass
RSpec.describe "Eikogram::Svg context Ractor safety" do
  it "gives each Ractor its own context (configuration + UI logger)" do
    timeout = ractor_result(Ractor.new { Eikogram::Svg.context.configuration.timeout })
    logger_class = ractor_result(Ractor.new { Eikogram::Svg.ui.class.name })
    main_id = Eikogram::Svg.context.object_id
    ractor_id = ractor_result(Ractor.new { Eikogram::Svg.context.object_id })

    expect(timeout).to eq(Eikogram::Svg::Configuration::DEFAULT_TIMEOUT)
    expect(logger_class).to eq("Logger")
    expect(ractor_id).not_to eq(main_id)
  end

  it "keeps Configuration.instance on the current context" do
    Eikogram::Svg::Configuration.reset!

    expect(Eikogram::Svg::Configuration.instance).to be(Eikogram::Svg.context.configuration)
  end

  it "builds an explicit context with defaults" do
    context = Eikogram::Svg::Context.new

    expect(context.configuration.timeout).to eq(Eikogram::Svg::Configuration::DEFAULT_TIMEOUT)
    expect(context.ui).to be_a(Logger)
  end
end
