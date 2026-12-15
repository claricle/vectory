# frozen_string_literal: true

require "vectory"

# Opt in with require "vectory/asciidoctor" after loading Asciidoctor.
if defined?(Asciidoctor)
  require "asciidoctor/extensions"

  module Vectory
    module Asciidoctor
      class ConformanceError < Vectory::Error; end

      # Keep published assets beside each source, in a directory per source
      # filename and publish target, so receipts cannot overwrite one another.
      class Treeprocessor < ::Asciidoctor::Extensions::Treeprocessor
        include ::Asciidoctor::Logging

        BACKENDS = { "html5" => :html, "pdf" => :print, "docx" => :print }.freeze
        FORMATS = %w[.emf .ps .eps .svg].freeze

        def process(document)
          target = BACKENDS[document.backend]
          return document unless target

          policy = document.attr("vectory-conformance", "warn")
          unless %w[warn error].include?(policy)
            raise ArgumentError, "vectory-conformance must be warn or error"
          end

          document.find_by(context: :image).each do |block|
            publish(block, target, policy) if FORMATS.include?(File.extname(block.attr("target")).downcase)
          end
          document
        end

        private

        def publish(block, target, policy)
          original = block.attr("target")
          input = block.normalize_system_path(original, block.document.attr("imagesdir"))
          relative_dir = File.join("vectory", File.basename(input), target.to_s)
          out_dir = File.join(File.dirname(input), relative_dir)
          receipt = Publish.call(input, out_dir: out_dir, targets: [target])
          block.set_attr("vectory-receipt", File.join(out_dir, "receipt.json"))
          check_conformance(receipt, policy, original)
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

          message = "Vectory conformance failed for #{original}: #{failed.map { |file| file.fetch('path') }.join(', ')}"
          raise ConformanceError, message if policy == "error"

          logger.warn(message)
        end
      end
    end
  end

  Asciidoctor::Extensions.register :vectory do
    treeprocessor Vectory::Asciidoctor::Treeprocessor
  end
end
