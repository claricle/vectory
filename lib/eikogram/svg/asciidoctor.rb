# frozen_string_literal: true

require "eikogram/svg"

# Opt in with require "eikogram/svg/asciidoctor" after loading Asciidoctor.
if defined?(Asciidoctor)
  require "asciidoctor/extensions"

  module Eikogram
    module Svg
      module Asciidoctor
        class ConformanceError < Eikogram::Svg::Error; end

        # Keep published assets beside each source, in a directory per source
        # filename and publish target, so receipts cannot overwrite one another.
        class Treeprocessor < ::Asciidoctor::Extensions::Treeprocessor
          include ::Asciidoctor::Logging

          BACKENDS = { "html5" => :html, "pdf" => :print, "docx" => :print }.freeze
          FORMATS = %w[.emf .ps .eps .svg].freeze

          def process(document)
            target = BACKENDS[document.backend]
            return document unless target

            policy = document.attr("eikogram-svg-conformance", "warn")
            unless %w[warn error].include?(policy)
              raise ArgumentError, "eikogram-svg-conformance must be warn or error"
            end

            document.find_by(context: :image, traverse_documents: true).each do |block|
              input = local_input(block)
              publish(block, input, target, policy) if input
            end
            document
          end

          private

          def local_input(block)
            original = block.attr("target")
            return if ::Asciidoctor::Helpers.uriish?(original)
            return unless FORMATS.include?(File.extname(original).downcase)

            imagesdir = block.document.attr("imagesdir")
            return if imagesdir && ::Asciidoctor::Helpers.uriish?(imagesdir)

            input = block.normalize_system_path(original, imagesdir)
            input if File.file?(input)
          end

          def publish(block, input, target, policy)
            relative_dir = File.join("eikogram-svg", File.basename(input), target.to_s)
            out_dir = File.join(File.dirname(input), relative_dir)
            receipt = Publish.call(input, out_dir: out_dir, targets: [target])
            block.set_attr("eikogram-svg-receipt", File.join(out_dir, "receipt.json"))
            check_conformance(receipt, policy, block.attr("target"))
            rewrite_target(block, receipt, target, relative_dir)
          end

          def rewrite_target(block, receipt, target, relative_dir)
            format = target == :html ? "svg" : "png"
            output = receipt.fetch("outputs").find { |file| file.fetch("format") == format }
            path = File.join(File.dirname(block.attr("target")), relative_dir, File.basename(output.fetch("path")))
            block.set_attr("target", path.delete_prefix("./"))
          end

          def check_conformance(receipt, policy, original)
            failed = receipt.fetch("outputs").select { |file| file.dig("conformance", "status") == "fail" }
            return if failed.empty?

            message = "Eikogram::Svg conformance failed for #{original}: #{failed.map { |file| file.fetch('path') }.join(', ')}"
            raise ConformanceError, message if policy == "error"

            logger.warn(message)
          end
        end
      end
    end
  end

  Asciidoctor::Extensions.register :"eikogram-svg" do
    treeprocessor Eikogram::Svg::Asciidoctor::Treeprocessor
  end
end
