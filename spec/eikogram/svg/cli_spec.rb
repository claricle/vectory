require "spec_helper"
require "eikogram/svg/cli"

RSpec.describe Eikogram::Svg::CLI do
  before do
    # Eikogram::Svg.ui.level = :debug
    Eikogram::Svg.ui.level = ENV["EIKOGRAM_SVG_LOG"] || :fatal
  end

  describe "#convert" do
    shared_examples "converter" do |format|
      it "creates file of a chosen format" do
        matcher = case format
                  when "eps", "ps" then "be_eps"
                  when "svg" then "be_svg"
                  when "emf" then "be_emf"
                  end

        with_tmp_dir do |dir|
          output = File.join(dir, "output.#{format}")
          status = described_class.start(["-f", format, "-o", output, input])
          expect(status).to be Eikogram::Svg::CLI::STATUS_SUCCESS
          expect(File.binread(output))
            .to public_send(matcher, File.binread(reference))
        end
      end
    end

    # A binary format cannot travel through a text-mode IO: on Windows a
    # text-mode read stops at the first Ctrl-Z (0x1A) byte and translates
    # every CRLF, so what comes back is not what was written. The written file
    # is therefore compared against the conversion itself, byte for byte, on
    # every platform.
    shared_examples "byte-exact output" do |format|
      it "writes the conversion's own bytes to disk" do
        input_format = File.extname(input)[1..].capitalize

        with_tmp_dir do |dir|
          output = File.join(dir, "output.#{format}")
          status = described_class.start(["-f", format, "-o", output, input])

          expect(status).to be Eikogram::Svg::CLI::STATUS_SUCCESS
          expect(File.binread(output)).to eq(
            Eikogram::Svg.const_get(input_format).from_path(input)
              .public_send("to_#{format}").content,
          )
        end
      end
    end

    # The eps fixture's PS text resolves to Palatino-Roman; the ps fixture's
    # Level 2 fallback branch is not taken, so it produces no text.
    let(:pdf_fonts) { { "eps" => "Palatino-Roman" } }

    {
      "svg" => "spec/examples/svg2emf/img.svg",
      "emf" => "spec/examples/emfsvg/img.emf",
      "eps" => "spec/examples/eps2svg/img.eps",
      "ps" => "spec/examples/ps2svg/img.ps",
    }.each do |format, input|
      it "writes PDF bytes from a #{format} fixture" do
        with_tmp_dir do |dir|
          output = File.join(dir, "output.pdf")
          args = ["-f", "pdf", "-o", output]
          if (family = pdf_fonts[format])
            font = Gem.find_files("rdoc/generator/template/darkfish/fonts/SourceCodePro-Regular.ttf").first
            args.push("--font", "#{family}=#{font}")
          end
          status = described_class.start([*args, input])

          expect(status).to be described_class::STATUS_SUCCESS
          expect(File.binread(output)).to start_with("%PDF-")
        end
      end
    end

    it "reports a font error for PS text without a supplied PDF font" do
      with_tmp_dir do |dir|
        input = File.join(dir, "text.ps")
        ps = "%!PS-Adobe-3.0\n%%BoundingBox: 0 0 100 100\n" \
             "/Helvetica findfont 12 scalefont setfont\n" \
             "10 50 moveto (Hello) show\nshowpage\n"
        File.write(input, ps)
        output = File.join(dir, "output.pdf")
        expect(Eikogram::Svg.ui).to receive(:error).with(/No supplied font for "Helvetica"/)
        status = described_class.start(["-f", "pdf", "-o", output, input])

        expect(status).to be described_class::STATUS_CONVERSION_ERROR
        expect(File).not_to exist(output)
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
          args = ["-f", "pdf", "-o", output, "--#{option}", "1", "spec/examples/svg2emf/img.svg"]
          expect(described_class.start(args)).to be described_class::STATUS_CONVERSION_ERROR
          expect(File).not_to exist(output)
        end
      end
    end

    it "advertises PDF output in help" do
      expect { described_class.start(["--help"]) }
        .to output(include("PDF is output-only", "png, pdf")).to_stdout
    end

    context "eps to ps" do
      let(:input)     { "spec/examples/eps2ps/img.eps" }
      let(:reference) { "spec/examples/eps2ps/ref.ps" }

      it_behaves_like "converter", "ps"
    end

    context "eps to svg" do
      let(:input)     { "spec/examples/eps2svg/img.eps" }
      let(:reference) { "spec/examples/eps2svg/ref.svg" }

      it_behaves_like "converter", "svg"
    end

    context "eps to emf" do
      let(:input)     { "spec/examples/eps2emf/img.eps" }
      let(:reference) { "spec/examples/eps2emf/ref.emf" }

      it_behaves_like "converter", "emf"
      it_behaves_like "byte-exact output", "emf"
    end

    context "ps to eps" do
      let(:input)     { "spec/examples/ps2eps/img.ps" }
      let(:reference) { "spec/examples/ps2eps/ref.eps" }

      it_behaves_like "converter", "eps"

      it "writes EPS content matching the reference" do
        with_tmp_dir do |dir|
          output = File.join(dir, "output.eps")
          status = described_class.start(["-f", "eps", "-o", output, input])

          expect(status).to be Eikogram::Svg::CLI::STATUS_SUCCESS
          expect(File.binread(output))
            .to be_equivalent_eps_to File.read(reference)
        end
      end
    end

    context "ps to emf" do
      let(:input)     { "spec/examples/ps2emf/img.ps" }
      let(:reference) { "spec/examples/ps2emf/ref.emf" }

      it_behaves_like "converter", "emf"
      it_behaves_like "byte-exact output", "emf"

      # This pair is the canary for a text-mode IO on either side of the
      # write: its EMR_HEADER carries rclBounds.left = 26, that is 0x1A, at
      # offset 8, so a text-mode read of the written file answers the first
      # eight bytes of it and nothing else.
      it "keeps a Ctrl-Z byte inside the EMF header" do
        expect(Eikogram::Svg::Ps.from_path(input).to_emf.content.index("\x1A".b))
          .to be < 88
      end
    end

    context "ps to svg" do
      let(:input)     { "spec/examples/ps2svg/img.ps" }
      let(:reference) { "spec/examples/ps2svg/ref.svg" }

      it_behaves_like "converter", "svg"
    end

    context "svg to emf" do
      let(:input)     { "spec/examples/svg2emf/img.svg" }
      let(:reference) { "spec/examples/svg2emf/ref.emf" }

      it_behaves_like "converter", "emf"
      it_behaves_like "byte-exact output", "emf"
    end

    context "svg to eps" do
      let(:input)     { "spec/examples/svg2eps/img.svg" }
      let(:reference) { "spec/examples/svg2eps/ref.eps" }

      it_behaves_like "converter", "eps"
    end

    context "svg to ps" do
      let(:input)     { "spec/examples/svg2ps/img.svg" }
      let(:reference) { "spec/examples/svg2ps/ref.ps" }

      it_behaves_like "converter", "ps"
    end

    context "emf to svg" do
      let(:input)     { "spec/examples/emfsvg/img.emf" }
      let(:reference) { "spec/examples/emfsvg/ref.svg" }

      it_behaves_like "converter", "svg"
    end

    context "emf to eps" do
      let(:input)     { "spec/examples/emf2eps/img.emf" }
      let(:reference) { "spec/examples/emf2eps/ref.eps" }

      it_behaves_like "converter", "eps"
    end

    context "emf to ps" do
      let(:input)     { "spec/examples/emf2ps/img.emf" }
      let(:reference) { "spec/examples/emf2ps/ref.ps" }

      it_behaves_like "converter", "ps"
    end

    context "jpg to svg" do
      let(:input)  { "spec/examples/img.jpg" }
      let(:format) { "svg" }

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

    context "emf to emf (same type)" do
      let(:input)  { "spec/examples/emfsvg/img.emf" }
      let(:format) { "emf" }

      it "returns same-format error naming the file and the other formats" do
        with_tmp_dir do
          expect(Eikogram::Svg.ui).to receive(:error)
            .with("Could not convert '#{input}' to the same format " \
                  "'#{format}'. Please choose one of the other output " \
                  "formats: 'eps', 'ps', 'svg', 'png', 'pdf'.")

          status = described_class.start(["-f", format, input])

          expect(status).to be Eikogram::Svg::CLI::STATUS_SAME_FORMAT_ERROR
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
          status = described_class.start(["-f", "eps", "-o", File.join(dir, "o.eps"), input])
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
            .with(start_with("Could not convert '#{input}' to eps: "))

          status = described_class.start(["-f", "eps", "-o", File.join(dir, "o.eps"), input])

          expect(status).to be Eikogram::Svg::CLI::STATUS_CONVERSION_ERROR
        end
      end

      it "reports a corrupt EMF as a conversion error naming the file" do
        with_tmp_dir do |dir|
          input = File.join(dir, "corrupt.emf")
          File.binwrite(input, "#{Eikogram::Svg::FileMagic::EMF_MAGIC}corrupt")
          expect(Eikogram::Svg.ui).to receive(:error)
            .with(include("'#{input}'").and(include("valid vector image")))

          status = described_class.start(["-f", "svg", "-o", File.join(dir, "o.svg"), input])

          expect(status).to be Eikogram::Svg::CLI::STATUS_CONVERSION_ERROR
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
          status = described_class.start(["-f", "eps", "-o", File.join(dir, "o.eps"), input])
          expect(status).to be Eikogram::Svg::CLI::STATUS_SYSTEM_CALL_ERROR
        end
      end
    end

    context "output directory does not exist" do
      it "returns system-call error naming the path and the remedy" do
        with_tmp_dir do |dir|
          output = File.join(dir, "missing", "o.eps")
          expect(Eikogram::Svg.ui).to receive(:error)
            .with(start_with("Cannot write the output file '#{output}': ")
            .and(end_with("Please check that the directory exists and is writable.")))
          status = described_class.start(["-f", "eps", "-o", output, "spec/examples/svg2emf/img.svg"])
          expect(status).to be Eikogram::Svg::CLI::STATUS_SYSTEM_CALL_ERROR
        end
      end
    end

    context "no output option (it's not required)" do
      let(:input)  { Eikogram::Svg.root_path.join("spec/examples/eps2emf/img.eps") }
      let(:format) { "emf" }

      it "uses input filename with a new extension and writes to current dir" do
        in_tmp_dir do |dir|
          status = described_class.start(["-f", format, input])

          expect(Pathname.new(File.join(dir, "img.emf"))).to exist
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
