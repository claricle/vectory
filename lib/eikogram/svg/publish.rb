# frozen_string_literal: true

require "digest/sha2"
require "fileutils"
require "json"

module Eikogram
  module Svg
    # Publish one figure per output directory. A failed check is recorded in
    # the receipt, while conversion errors prevent a receipt from being issued.
    class Publish
      SVG_PROFILE = :base
      PNG_PROFILE = "strict"
      TARGETS = { html: %i[svg], print: %i[eps png] }.freeze
      INPUTS = { emf: Emf, ps: Ps, eps: Eps, svg: Svg }.freeze

      def self.call(input_path, out_dir:, targets: %i[html print], fonts: {}, fallback_fonts: [])
        new(input_path, out_dir, fonts, fallback_fonts).call(targets)
      end

      def initialize(input_path, out_dir, fonts, fallback_fonts)
        @input = input_path.to_s
        @out_dir = out_dir
        @receipt_path = File.join(out_dir, "receipt.json")
        @stem = File.basename(@input, ".*")
        @png_options = { fonts: fonts, fallback_fonts: fallback_fonts, profile: {} }
      end

      def call(targets)
        formats = output_formats(targets)
        type = FileMagic.detect(@input)
        source = INPUTS.fetch(type) { raise InvalidFormatError.new(type, INPUTS.keys) }
        load_validators(formats)
        @image = source.from_path(@input)
        FileUtils.mkdir_p(@out_dir)
        invalidate_receipt
        write_receipt(formats.map { |format| emit(format) })
      end

      private

      def output_formats(targets)
        targets.flat_map do |target|
          TARGETS.fetch(target) { raise ArgumentError, "Unknown publish target: #{target}" }
        end.uniq
      end

      # Invalidate before the first overwrite so a later failure cannot leave
      # old hashes or verdicts attached to new bytes.
      def invalidate_receipt
        raise ArgumentError, "Receipt would overwrite input: #{@input}" if File.identical?(@input, @receipt_path)

        File.delete(@receipt_path)
      rescue Errno::ENOENT
        nil
      end

      def write_receipt(outputs)
        receipt = { "input" => @input, "outputs" => outputs }
        File.write(@receipt_path, JSON.pretty_generate(receipt))
        receipt
      end

      def load_validators(formats)
        load_validator("svg_conform") if formats.include?(:svg)
        load_validator("eikopixel-png") if formats.include?(:png)
      end

      def load_validator(name)
        Kernel.require name
        Kernel.require "eikopixel/png/services/validation_orchestrator" if name == "eikopixel-png"
      rescue LoadError => e
        raise ConformanceUnavailable, "Cannot load #{name} for publishing: #{e.message}"
      end

      def svg
        @svg ||= @image.is_a?(Svg) ? @image : @image.to_svg
      end

      def convert(format)
        case format
        when :svg then svg
        when :eps then @image.is_a?(Eps) ? @image : svg.to_eps
        when :png then svg.to_png(**@png_options)
        end
      end

      def emit(format)
        path = File.join(@out_dir, "#{@stem}.#{format}")
        raise ArgumentError, "Output would overwrite input: #{path}" if File.identical?(@input, path)

        convert(format).write(path)
        { "path" => path, "format" => format.to_s, "sha256" => Digest::SHA256.file(path).hexdigest,
          "conformance" => check(format, path) }
      end

      def check(format, path)
        case format
        when :svg
          result = SvgConform.validate_file(path, profile: SVG_PROFILE)
          verdict(SVG_PROFILE, SvgConform::VERSION, result)
        when :png
          result = Eikopixel::Png::Services::ValidationOrchestrator.validate_file(path, profile: PNG_PROFILE)
          verdict(PNG_PROFILE, Eikopixel::Png::VERSION, result)
        when :eps
          { "status" => "unchecked", "reason" => "no EPS/PS conformance basis exists (claricle D22)" }
        end
      end

      def verdict(profile, version, result)
        { "profile" => profile.to_s, "validator_version" => version,
          "status" => result.valid? ? "pass" : "fail",
          "findings_count" => result.error_count + result.warning_count }
      end
    end
  end
end
