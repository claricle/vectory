require "thor"
require "eikogram/svg"
require_relative "png_options"

module Eikogram
  module Svg
    class CLI < Thor
      STATUS_SUCCESS = 0
      STATUS_UNKNOWN_ERROR = 1
      STATUS_UNSUPPORTED_INPUT_FORMAT_ERROR = 2
      STATUS_UNSUPPORTED_OUTPUT_FORMAT_ERROR = 3
      STATUS_CONVERSION_ERROR = 4
      STATUS_SYSTEM_CALL_ERROR = 5
      STATUS_SAME_FORMAT_ERROR = 7

      # Printed by --help, so every status the CLI can exit with is explained.
      STATUS_MEANINGS = {
        STATUS_SUCCESS => "success",
        STATUS_UNKNOWN_ERROR => "usage error (unknown option, wrong number of " \
                                "arguments), or an unclassified failure",
        STATUS_UNSUPPORTED_INPUT_FORMAT_ERROR => "the input format is not supported, " \
                                                 "or cannot be detected",
        STATUS_UNSUPPORTED_OUTPUT_FORMAT_ERROR => "the output format is not supported",
        STATUS_CONVERSION_ERROR => "the input could not be converted, including " \
                                   "PNG-only options with a non-PNG output format, " \
                                   "or a published file failed conformance",
        STATUS_SYSTEM_CALL_ERROR => "the input or a font file cannot be read, the " \
                                    "output cannot be written, or the platform has " \
                                    "no PNG renderer",
        STATUS_SAME_FORMAT_ERROR => "the input and output formats are the same",
      }.freeze

      MAP_ERROR_TO_STATUS = {
        Eikogram::Svg::ConversionError => STATUS_CONVERSION_ERROR,
        Eikogram::Svg::ParsingError => STATUS_CONVERSION_ERROR,
        Eikogram::Svg::SystemCallError => STATUS_SYSTEM_CALL_ERROR,
      }.freeze

      VERSION_ARGUMENTS = %w[-v --version].freeze
      HELP_FLAGS = %w[-h --help].freeze
      HELP_ARGUMENTS = [*HELP_FLAGS, "help"].freeze

      DESCRIPTION = "Perform pairwise vector image conversions for common " \
                    "vector image formats (EPS, PS, EMF, SVG) and PNG/PDF output".freeze

      module SupportedInputFormats
        EPS = :eps
        PS  = :ps
        SVG = :svg
        EMF = :emf

        # Module#constants has no guaranteed order, and these values are printed
        # in error messages.
        ORDER = [EPS, PS, EMF, SVG].freeze

        def self.all
          ORDER
        end
      end

      module SupportedOutputFormats
        EPS = "eps".freeze
        PS  = "ps".freeze
        SVG = "svg".freeze
        EMF = "emf".freeze
        PNG = "png".freeze
        PDF = "pdf".freeze

        ORDER = [EPS, PS, EMF, SVG, PNG, PDF].freeze

        def self.all
          ORDER
        end
      end

      # Every conversion the CLI performs, as "input format => output formats".
      # PNG and PDF are output-only and no format converts to itself, so both the input
      # and the output format of a pair are always different. The specs check
      # this table against the conversion methods of the format classes.
      SUPPORTED_CONVERSIONS = {
        SupportedInputFormats::EPS => %w[ps emf svg png pdf].freeze,
        SupportedInputFormats::PS => %w[eps emf svg png pdf].freeze,
        SupportedInputFormats::EMF => %w[eps ps svg png pdf].freeze,
        SupportedInputFormats::SVG => %w[eps ps emf png pdf].freeze,
      }.freeze

      def self.exit_on_failure?
        false
      end

      # Answers --version, --help and a missing argument before Thor dispatches,
      # so that they print the whole conversion table and exit successfully.
      def self.start(arguments = ARGV)
        return print_version if version_requested?(arguments)
        return print_help if help_requested?(arguments)
        return missing_input_error if arguments.empty?

        status = super
        return status if status.is_a?(Integer)

        # Thor already printed its own ERROR line and the command usage.
        warn("Run 'eikogram-svg --help' for the supported conversions.")

        STATUS_UNKNOWN_ERROR
      end

      class << self
        def version_requested?(arguments)
          VERSION_ARGUMENTS.include?(arguments.first)
        end

        def help_requested?(arguments)
          return true if HELP_ARGUMENTS.include?(arguments.first)

          # "eikogram-svg convert help" names an input file, not the help command.
          %w[convert publish].include?(arguments.first) && HELP_FLAGS.include?(arguments[1])
        end

        def print_version
          $stdout.puts("eikogram-svg #{Eikogram::Svg::VERSION}")

          STATUS_SUCCESS
        end

        def print_help
          $stdout.puts(usage_text)
          print_options(Thor::Base.shell.new, convert_options)
          print_options(Thor::Base.shell.new, all_commands.fetch("publish").options.values)
          $stdout.puts(statuses_text)

          STATUS_SUCCESS
        end

        # The conversion options, in Thor's own listing, so that help
        # cannot drift from the declared options.
        def convert_options
          all_commands.fetch("convert").options.values
        end

        # A missing argument is a usage error, so the help is the remedy.
        def missing_input_error
          Eikogram::Svg.ui.error("No input file given.")

          print_help

          STATUS_UNKNOWN_ERROR
        end

        def usage_text
          [
            "eikogram-svg #{Eikogram::Svg::VERSION}: #{DESCRIPTION}",
            "",
            "Usage:",
            "  eikogram-svg [-o OUTPUT_FILE_NAME] -f FORMAT INPUT_FILE_NAME",
            "  eikogram-svg publish INPUT --targets html,print --out DIR [--json]",
            "  eikogram-svg --version",
            "  eikogram-svg --help",
            "",
            "Supported conversions (input file: output formats):",
            *conversion_lines,
            "",
            "PDF is output-only: it is never an input file.",
            "PNG is output-only: it is never an input file. The input format is",
            "detected from the file content, not from its name. Converting to the",
            "input's own format is an error.",
            "",
          ].join("\n")
        end

        def conversion_lines
          SUPPORTED_CONVERSIONS.map do |input, outputs|
            format("  %<input>-4s %<outputs>s", input: "#{input}:", outputs: outputs.join(", "))
          end
        end

        def statuses_text
          meanings = STATUS_MEANINGS.map do |status, meaning|
            format("  %<status>-2d %<meaning>s", status: status, meaning: meaning)
          end

          ["", "Exit statuses:", *meanings].join("\n")
        end
      end

      desc "convert INPUT_FILE_NAME", DESCRIPTION
      option :format,
             aliases: :f,
             required: true,
             desc: "the desired output format (one of: " \
                   "#{SupportedOutputFormats.all.join(', ')})"
      option :output,
             aliases: :o,
             desc: "file path to the desired output file (with the file " \
                   "extension); defaults to the input file name with the output " \
                   "extension, written to the current directory"
      option :font, type: :string, repeatable: true,
                    desc: "explicit PNG or PDF font face FAMILY=PATH (repeatable)"
      option :fallback_font, type: :string, repeatable: true,
                             desc: "ordered PNG fallback face FAMILY=PATH (repeatable)"
      option :width, type: :string, desc: "PNG width in pixels"
      option :height, type: :string, desc: "PNG height in pixels"
      option :scale, type: :string, desc: "PNG scale factor"
      option :background, type: :string,
                          desc: "PNG background: transparent, #RRGGBB or #RRGGBBAA"
      def convert(file)
        return unsupported_format_error(options[:format]) unless supported_format?(options[:format])

        refused = refused_conversion(file)
        return refused if refused

        PngOptions.validate_format!(options)

        convert_to_format(source_object(file), options)
      rescue ::SystemCallError, IOError => e
        # A file that cannot be read before the conversion; an output path that
        # cannot be written is reported where it is written.
        input_file_error(e, file)
      rescue Eikogram::Svg::ParsingError, *engine_error_classes => e
        # A file that a parser or a conversion engine cannot read is reported
        # with the file name, never as a stack trace.
        conversion_error(e, file, options[:format])
      rescue Eikogram::Svg::Error => e
        handle_eikogram_svg_error(e)
      end
      default_task :convert

      desc "publish INPUT", "Publish a figure and print its receipt"
      option :targets, type: :string, required: true,
                       desc: "comma-separated publish targets: html,print"
      option :out, type: :string, required: true, desc: "output directory"
      option :json, type: :boolean, default: false,
                    desc: "print the receipt as compact JSON"
      def publish(input)
        targets = options[:targets].split(",", -1).map { |target| target.strip.to_sym }
        receipt = Eikogram::Svg::Publish.call(input, targets: targets, out_dir: options[:out])
        $stdout.puts(options[:json] ? JSON.generate(receipt) : JSON.pretty_generate(receipt))

        failed = receipt.fetch("outputs").any? do |output|
          output.fetch("conformance").fetch("status") == "fail"
        end
        failed ? STATUS_CONVERSION_ERROR : STATUS_SUCCESS
      rescue Eikogram::Svg::Error => e
        handle_eikogram_svg_error(e)
      rescue ArgumentError => e
        Eikogram::Svg.ui.error(e.message)
        STATUS_UNKNOWN_ERROR
      rescue ::SystemCallError, IOError => e
        Eikogram::Svg.ui.error(e.message)
        STATUS_SYSTEM_CALL_ERROR
      end

      private

      def supported_format?(format)
        SupportedOutputFormats.all.include?(format)
      end

      def unsupported_format_error(format)
        Eikogram::Svg.ui.error(
          "Unsupported output format '#{format}'. " \
          "Please choose one of: #{quoted(SupportedOutputFormats.all)}.",
        )

        STATUS_UNSUPPORTED_OUTPUT_FORMAT_ERROR
      end

      # The exit status of a conversion this CLI refuses to perform, or nil.
      def refused_conversion(file)
        format = input_format(file)

        return output_only_format_error(file) if output_only?(format)
        return same_format_error(file, format) if same_format?(format, options[:format])

        unsupported_input_format_error(file) unless supported_input_format?(format)
      end

      # The input format is detected from the file content, once per conversion.
      def input_format(file)
        @input_format ||= FileMagic.detect(file)
      end

      def output_only?(format)
        format.to_s == SupportedOutputFormats::PNG
      end

      def output_only_format_error(file)
        Eikogram::Svg.ui.error(
          "PNG is an output-only format: '#{file}' cannot be an input file. " \
          "Please provide a file of one of the following formats: " \
          "#{quoted(SupportedInputFormats.all)}.",
        )

        STATUS_UNSUPPORTED_INPUT_FORMAT_ERROR
      end

      def same_format?(input_format, output_format)
        input_format.to_s == output_format
      end

      def same_format_error(file, input_format)
        outputs = SUPPORTED_CONVERSIONS.fetch(input_format)

        Eikogram::Svg.ui.error(
          "Could not convert '#{file}' to the same format '#{input_format}'. " \
          "Please choose one of the other output formats: #{quoted(outputs)}.",
        )

        STATUS_SAME_FORMAT_ERROR
      end

      def supported_input_format?(format)
        SupportedInputFormats.all.include?(format)
      end

      def unsupported_input_format_error(file)
        Eikogram::Svg.ui.error(
          "Could not detect a supported input format in '#{file}'. " \
          "Please provide a file of one of the following formats: " \
          "#{quoted(SupportedInputFormats.all)}.",
        )

        STATUS_UNSUPPORTED_INPUT_FORMAT_ERROR
      end

      def quoted(formats)
        formats.map { |v| "'#{v}'" }.join(", ")
      end

      def source_object(file)
        Eikogram::Svg.const_get(input_format(file).capitalize).from_path(file)
      end

      def convert_to_format(object, options)
        path = options[:output] || current_dir_path(object.initial_path,
                                                    options[:format])
        result = to_format(object, options[:format])
        result.write(path)
        print_png_warnings(result.warnings) if options[:format] == "png"
        Eikogram::Svg.ui.info("Output file was written to #{path}")

        STATUS_SUCCESS
      rescue Eikogram::Svg::Error => e
        handle_eikogram_svg_error(e)
      rescue ::SystemCallError, IOError => e
        output_file_error(e, path)
      end

      def handle_eikogram_svg_error(exception)
        Eikogram::Svg.ui.error(exception.message)

        match = MAP_ERROR_TO_STATUS.find { |type, _status| exception.is_a?(type) }

        # An unclassified library error is still a reportable failure, never a
        # stack trace.
        match ? match.last : STATUS_UNKNOWN_ERROR
      end

      def input_file_error(exception, file)
        Eikogram::Svg.ui.error(
          "Cannot read the input file '#{file}': #{sentence(exception.message)} " \
          "Please check that the file exists and is readable.",
        )

        STATUS_SYSTEM_CALL_ERROR
      end

      def output_file_error(exception, path)
        Eikogram::Svg.ui.error(
          "Cannot write the output file '#{path}': #{sentence(exception.message)} " \
          "Please check that the directory exists and is writable.",
        )

        STATUS_SYSTEM_CALL_ERROR
      end

      def conversion_error(exception, file, format)
        Eikogram::Svg.ui.error(
          "Could not convert '#{file}' to #{format}: #{sentence(exception.message)} " \
          "Please check that the file is a valid vector image.",
        )

        STATUS_CONVERSION_ERROR
      end

      def sentence(message)
        message.end_with?(".") ? message : "#{message}."
      end

      # postsvg and emfsvg take seconds to load, so the engines are required
      # here, on the failure path, instead of when the CLI starts. postsvg raises
      # the Postscript errors it aliases; Eikogram::Postsvg::Error is that alias
      # both in the transition eikogram-postsvg release (which still names the
      # old postscript gem) and once it consumes eikogram-postscript, whose
      # Eikogram::Postscript::Error is also matched when defined.
      # emfsvg's parser raises the Emf gem's error classes, which are not
      # Eikogram::Emfsvg::Error subclasses.
      def engine_error_classes
        require "eikogram-emf"
        require "eikogram-emfsvg"
        require "eikogram-postsvg"

        errors = [Eikogram::Emf::Error, Eikogram::Emfsvg::Error, Eikogram::Postsvg::Error]
        errors << Eikogram::Postscript::Error if defined?(Eikogram::Postscript::Error)
        errors
      end

      def current_dir_path(input_path, output_format)
        File.join(Dir.pwd, "#{File.basename(input_path, '.*')}.#{output_format}")
      end

      def print_png_warnings(warnings)
        seen = {}
        warnings.each do |warning|
          key = [warning.requested_family, warning.selected_family,
                 warning.style, warning.weight, warning.stretch, warning.scalars]
          next if seen[key]

          seen[key] = true
          warn("Font substitution: #{warning.requested_family} -> " \
               "#{warning.selected_family}; style=#{warning.style}; " \
               "weight=#{warning.weight}; stretch=#{warning.stretch}; " \
               "scalars=#{warning.scalars.map { |scalar| format('U+%04X', scalar) }.join(',')}")
        end
      end

      def to_format(object, format)
        return object.to_pdf(fonts: PngOptions.new(options).pdf_fonts) if format == "pdf"

        method_name = "to_#{format}"
        return object.public_send(method_name, **PngOptions.new(options).keywords) if format == "png"

        object.public_send(method_name)
      end
    end
  end
end
