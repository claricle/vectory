# frozen_string_literal: true

require "spec_helper"

# rubocop:disable-next RSpec/DescribeClass
RSpec.describe "Eikogram::Svg Ractor safety" do
  it "reads the configuration and the UI logger in a non-main Ractor" do
    timeout = Ractor.new { Eikogram::Svg::Configuration.instance.timeout }.value
    logger_class = Ractor.new { Eikogram::Svg.ui.class.name }.value

    expect(timeout).to eq(Eikogram::Svg::Configuration::DEFAULT_TIMEOUT)
    expect(logger_class).to eq("Logger")
  end

  it "keeps the configuration singleton per Ractor" do
    configuration = Eikogram::Svg::Configuration
    configuration.reset!
    main_id = configuration.instance.object_id
    ractor_id = Ractor.new { Eikogram::Svg::Configuration.instance.object_id }.value

    expect(ractor_id).not_to eq(main_id)
  end
end
