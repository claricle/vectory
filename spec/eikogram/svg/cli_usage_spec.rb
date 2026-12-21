# frozen_string_literal: true

require "spec_helper"
require "eikogram/svg/cli"
require "stringio"

RSpec.describe Eikogram::Svg::CLI do
  describe ".start" do
    before { Eikogram::Svg.ui.level = :fatal }

    def capture_stdout
      previous = $stdout
      $stdout = StringIO.new
      yield
      $stdout.string
    ensure
      $stdout = previous
    end

    def capture_stderr
      previous = $stderr
      $stderr = StringIO.new
      yield
      $stderr.string
    ensure
      $stderr = previous
    end

    %w[--version -v].each do |argument|
      it "prints the gem version for '#{argument}' and succeeds" do
        status = nil
        output = capture_stdout { status = described_class.start([argument]) }

        expect(output).to eq("eikogram-svg #{Eikogram::Svg::VERSION}\n")
        expect(status).to be described_class::STATUS_SUCCESS
      end
    end

    [["--help"], ["-h"], ["help"], ["help", "convert"], ["convert", "--help"]].each do |arguments|
      it "prints usage for '#{arguments.join(' ')}' and succeeds" do
        status = nil
        output = capture_stdout { status = described_class.start(arguments) }

        expect(status).to be described_class::STATUS_SUCCESS
        expect(output).to include("Usage:")
        expect(output).to include("Supported conversions (input file: output formats):")
        expect(output).to include("PNG is output-only")
      end
    end

    it "lists every supported conversion pair in the usage" do
      output = capture_stdout { described_class.start(["--help"]) }

      described_class::SUPPORTED_CONVERSIONS.each do |input, outputs|
        line = output.lines.find { |candidate| candidate.start_with?("  #{input}:") }

        expect(line).not_to be_nil
        outputs.each { |format| expect(line).to include(format) }
      end
    end

    it "documents the declared options in the usage" do
      output = capture_stdout { described_class.start(["--help"]) }

      %w[--format --output --font --fallback-font --width --height --scale --background]
        .each { |option| expect(output).to include(option) }
    end

    it "explains every exit status it can return" do
      statuses = described_class.constants.grep(/\ASTATUS_/) - [:STATUS_MEANINGS]
      expect(described_class::STATUS_MEANINGS.keys)
        .to match_array(statuses.map { |name| described_class.const_get(name) })

      output = capture_stdout { described_class.start(["--help"]) }
      described_class::STATUS_MEANINGS.each_value do |meaning|
        expect(output).to include(meaning)
      end
    end

    it "reports a missing input file and prints the usage" do
      expect(Eikogram::Svg.ui).to receive(:error).with("No input file given.")

      status = nil
      output = capture_stdout { status = described_class.start([]) }

      expect(status).to be described_class::STATUS_UNKNOWN_ERROR
      expect(output).to include("Usage:")
    end

    it "points at the usage when the arguments do not fit the command" do
      status = nil
      stderr = capture_stderr do
        status = described_class.start(
          ["-f", "svg", "spec/examples/svg2emf/img.svg", "spec/examples/svg2eps/img.svg"],
        )
      end

      expect(status).to be described_class::STATUS_UNKNOWN_ERROR
      expect(stderr).to include("eikogram-svg --help")
    end

    it "converts a file named 'help' instead of printing the usage" do
      with_tmp_dir do |dir|
        input = File.join(dir, "help")
        File.binwrite(input, File.binread("spec/examples/svg2emf/img.svg"))

        status = described_class.start(["convert", input, "-f", "eps", "-o", File.join(dir, "o.eps")])

        expect(status).to be described_class::STATUS_SUCCESS
        expect(File).to exist(File.join(dir, "o.eps"))
      end
    end
  end
end
