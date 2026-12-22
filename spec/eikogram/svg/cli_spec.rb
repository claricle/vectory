require "spec_helper"
require "eikogram/svg/cli"

RSpec.describe Eikogram::Svg::CLI do
  before do
    # Eikogram::Svg.ui.level = :debug
    Eikogram::Svg.ui.level = ENV["EIKOGRAM_SVG_LOG"] || :fatal
  end

  describe "#convert" do
    let(:svg_input) { "spec/examples/svg2emf/img.svg" }

    it "writes PDF bytes from an svg fixture" do
      with_tmp_dir do |dir|
        output = File.join(dir, "output.pdf")
        status = described_class.start(["-f", "pdf", "-o", output, svg_input])

        expect(status).to be described_class::STATUS_SUCCESS
        expect(File.binread(output)).to start_with("%PDF-")
      end
    end

    it "reports malformed PDF font bytes as conversion exit 4 without writing output" do
      with_tmp_dir do |dir|
        input = File.join(dir, "text.svg")
        output = File.join(dir, "output.pdf")
        font = File.join(dir, "junk.ttf")
        File.write(input, '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 200 100" font-family="Code"><text y="20">cli</text></svg>')
        File.binwrite(font, "not a font at all")
        expect(Eikogram::Svg.ui).to receive(:error).with(/Font face is unreadable.*junk\.ttf/)

        status = described_class.start(["-f", "pdf", "-o", output, "--font", "Code=#{font}", input])

        expect(status).to eq(4)
        expect(File).not_to exist(output)
      end
    end

    [2000, 10_000].each do |length|
      it "reports a PDF font truncated to #{length} bytes as exit 4 without writing output" do
        with_tmp_dir do |dir|
          input = File.join(dir, "text.svg")
          output = File.join(dir, "output.pdf")
          font = File.join(dir, "truncated.ttf")
          fixture = Gem.find_files("rdoc/generator/template/darkfish/fonts/SourceCodePro-Regular.ttf").first
          File.write(input, '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 200 100" font-family="Code"><text y="20">Hi</text></svg>')
          File.binwrite(font, File.binread(fixture).byteslice(0, length))
          expect(Eikogram::Svg.ui).to receive(:error).with("Font face is unreadable: #{font}")

          status = described_class.start(["-f", "pdf", "-o", output, "--font", "Code=#{font}", input])

          expect(status).to eq(4)
          expect(File).not_to exist(output)
        end
      end
    end

    %w[fallback-font width height scale background].each do |option|
      it "rejects --#{option} for PDF output" do
        with_tmp_dir do |dir|
          output = File.join(dir, "output.pdf")
          args = ["-f", "pdf", "-o", output, "--#{option}", "1", svg_input]
          expect(described_class.start(args)).to be described_class::STATUS_CONVERSION_ERROR
          expect(File).not_to exist(output)
        end
      end
    end

    it "advertises PDF output in help" do
      expect { described_class.start(["--help"]) }
        .to output(include("PDF is output-only", "png, pdf")).to_stdout
    end

    context "jpg to png" do
      let(:input)  { "spec/examples/img.jpg" }
      let(:format) { "png" }

      it "returns unsupported-input-format error naming the file" do
        with_tmp_dir do |dir|
          expect(Eikogram::Svg.ui).to receive(:error)
            .with(start_with("Could not detect a supported input format in " \
                             "'#{input}'."))

          output = File.join(dir, "output.#{format}")
          status = described_class.start(["-f", format, "-o", output, input])

          expect(status)
            .to be Eikogram::Svg::CLI::STATUS_UNSUPPORTED_INPUT_FORMAT_ERROR
        end
      end
    end

    context "png to png (an output-only format)" do
      let(:input)  { "spec/examples/png/rice_image1.png" }
      let(:format) { "png" }

      it "returns unsupported-input-format error naming the file" do
        with_tmp_dir do |dir|
          expect(Eikogram::Svg.ui).to receive(:error)
            .with(start_with("PNG is an output-only format: '#{input}' " \
                             "cannot be an input file."))

          output = File.join(dir, "output.#{format}")
          status = described_class.start(["-f", format, "-o", output, input])

          expect(status)
            .to be Eikogram::Svg::CLI::STATUS_UNSUPPORTED_INPUT_FORMAT_ERROR
        end
      end
    end

    context "svg to jpg" do
      let(:input)  { "spec/examples/svg2emf/img.svg" }
      let(:format) { "jpg" }

      it "returns unsupported-output-format error" do
        with_tmp_dir do |dir|
          expect(Eikogram::Svg.ui).to receive(:error)
            .with(start_with("Unsupported output format '#{format}'. " \
                             "Please choose one of:"))

          output = File.join(dir, "output.#{format}")
          status = described_class.start(["-f", format, "-o", output, input])

          expect(status)
            .to be Eikogram::Svg::CLI::STATUS_UNSUPPORTED_OUTPUT_FORMAT_ERROR
        end
      end
    end

    context "svg to svg (no longer an output format)" do
      let(:input)  { "spec/examples/svg2emf/img.svg" }
      let(:format) { "svg" }

      it "returns unsupported-output-format error" do
        with_tmp_dir do
          expect(Eikogram::Svg.ui).to receive(:error)
            .with(start_with("Unsupported output format 'svg'. "))

          status = described_class.start(["-f", format, input])

          expect(status)
            .to be Eikogram::Svg::CLI::STATUS_UNSUPPORTED_OUTPUT_FORMAT_ERROR
        end
      end
    end

    context "empty input file" do
      it "returns unsupported-input-format error naming the file" do
        with_tmp_dir do |dir|
          input = File.join(dir, "empty.svg")
          File.binwrite(input, "")
          expect(Eikogram::Svg.ui).to receive(:error)
            .with(start_with("Could not detect a supported input format in " \
                             "'#{input}'."))
          status = described_class.start(["-f", "png", "-o", File.join(dir, "o.png"), input])
          expect(status).to be Eikogram::Svg::CLI::STATUS_UNSUPPORTED_INPUT_FORMAT_ERROR
        end
      end
    end

    context "input a converter cannot read" do
      it "reports a malformed SVG as a conversion error naming the file" do
        with_tmp_dir do |dir|
          input = File.join(dir, "malformed.svg")
          File.binwrite(input, '<svg><rect width="10"')
          expect(Eikogram::Svg.ui).to receive(:error)
            .with(start_with("Could not convert '#{input}' to png: "))

          status = described_class.start(["-f", "png", "-o", File.join(dir, "o.png"), input])

          expect(status).to be Eikogram::Svg::CLI::STATUS_CONVERSION_ERROR
        end
      end

      it "reports an EMF input as an unsupported input format" do
        with_tmp_dir do |dir|
          input = File.join(dir, "figure.emf")
          File.binwrite(input, "#{Eikogram::Svg::FileMagic::EMF_MAGIC}corrupt")
          expect(Eikogram::Svg.ui).to receive(:error)
            .with(start_with("Could not detect a supported input format in '#{input}'."))

          status = described_class.start(["-f", "png", "-o", File.join(dir, "o.png"), input])

          expect(status).to be Eikogram::Svg::CLI::STATUS_UNSUPPORTED_INPUT_FORMAT_ERROR
        end
      end
    end

    context "missing input file" do
      it "returns system-call error naming the file and the remedy" do
        with_tmp_dir do |dir|
          input = File.join(dir, "absent.svg")
          expect(Eikogram::Svg.ui).to receive(:error)
            .with(start_with("Cannot read the input file '#{input}': ")
            .and(end_with("Please check that the file exists and is readable.")))
          status = described_class.start(["-f", "png", "-o", File.join(dir, "o.png"), input])
          expect(status).to be Eikogram::Svg::CLI::STATUS_SYSTEM_CALL_ERROR
        end
      end
    end

    context "output directory does not exist" do
      it "returns system-call error naming the path and the remedy" do
        with_tmp_dir do |dir|
          output = File.join(dir, "missing", "o.png")
          expect(Eikogram::Svg.ui).to receive(:error)
            .with(start_with("Cannot write the output file '#{output}': ")
            .and(end_with("Please check that the directory exists and is writable.")))
          status = described_class.start(["-f", "png", "-o", output, "spec/examples/svg2emf/img.svg"])
          expect(status).to be Eikogram::Svg::CLI::STATUS_SYSTEM_CALL_ERROR
        end
      end
    end

    context "no output option (it's not required)" do
      let(:input)  { Eikogram::Svg.root_path.join("spec/examples/svg2emf/img.svg") }
      let(:format) { "png" }

      it "uses input filename with a new extension and writes to current dir" do
        in_tmp_dir do |dir|
          status = described_class.start(["-f", format, input])

          expect(Pathname.new(File.join(dir, "img.png"))).to exist
          expect(status).to be Eikogram::Svg::CLI::STATUS_SUCCESS
        end
      end
    end
  end

  describe "SUPPORTED_CONVERSIONS" do
    it "lists every conversion the format classes define, and no other" do
      described_class::SUPPORTED_CONVERSIONS.each do |input, outputs|
        klass = Eikogram::Svg.const_get(input.to_s.capitalize)
        methods = described_class::SupportedOutputFormats.all
          .select { |output| klass.public_method_defined?("to_#{output}") }

        expect(outputs.sort).to eq(methods.sort)
      end
    end

    it "uses the supported input and output formats" do
      expect(described_class::SUPPORTED_CONVERSIONS.keys)
        .to eq(described_class::SupportedInputFormats.all)

      expect(described_class::SUPPORTED_CONVERSIONS.values.flatten.uniq.sort)
        .to eq(described_class::SupportedOutputFormats.all.sort)
    end

    it "never converts a format to itself" do
      described_class::SUPPORTED_CONVERSIONS.each do |input, outputs|
        expect(outputs).not_to include(input.to_s)
      end
    end
  end
end
