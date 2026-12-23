# frozen_string_literal: true

# External dependencies
require "logger"

# The eikogram-svg gem: the former vectory gem, renamed (the vectory name is
# retired). The Ruby hub and CLI is the claricle gem
# (https://github.com/claricle/claricle), where conversion routing lives.

# Define base error class and additional error classes
# (used in class bodies like cli.rb, so can't be autoloaded)
module Eikogram
  module Svg
    class Error < StandardError; end

    class SystemCallError < Error; end

    class NotImplementedError < Error; end

    class NotWrittenToDiskError < Error; end

    class ParsingError < Error; end

    require_relative "svg/errors"
    require_relative "svg/version"

    # Lazy load: all other internal Eikogram::Svg dependencies via autoload
    # Core utilities
    autoload :Utils, "eikogram/svg/utils"

    # The dual-engine runtime (lane 3): the native SVG model and the switch
    autoload :Native, "eikogram/svg/native"
    autoload :Runtime, "eikogram/svg/runtime"
    autoload :RuntimeSteps, "eikogram/svg/runtime_steps"

    # Format classes
    autoload :Configuration, "eikogram/svg/configuration"
    autoload :Image, "eikogram/svg/image"
    autoload :ImageResize, "eikogram/svg/image_resize"
    autoload :Datauri, "eikogram/svg/datauri"
    autoload :Vector, "eikogram/svg/vector"
    autoload :Png, "eikogram/svg/png"
    autoload :Pdf, "eikogram/svg/pdf"
    autoload :FontManifest, "eikogram/svg/font_manifest"
    autoload :PngRenderer, "eikogram/svg/png_renderer"
    autoload :SvgInputPolicy, "eikogram/svg/svg_input_policy"
    autoload :Svg, "eikogram/svg/svg"
    autoload :SvgMapping, "eikogram/svg/svg_mapping"
    autoload :SvgDocument, "eikogram/svg/svg_document"
    autoload :SvgIdDisambiguator, "eikogram/svg/svg_id_disambiguator"
    autoload :SvgClassSuffixer, "eikogram/svg/svg_class_suffixer"
    autoload :SvgNamespaceBinding, "eikogram/svg/svg_namespace_binding"
    autoload :SvgSubtreeGraft, "eikogram/svg/svg_subtree_graft"
    autoload :SvgTransform, "eikogram/svg/svg_transform"
    autoload :SvgTransformPipeline, "eikogram/svg/svg_transform_pipeline"
    autoload :FileMagic, "eikogram/svg/file_magic"
    autoload :Publish, "eikogram/svg/publish"

    # Define additional module methods
    # The logger lives in Ractor-local storage (Ractor.current[], Ruby 3.4+;
    # Thread.current[] is the pre-3.4 fallback): a class-level @ui raises
    # Ractor::IsolationError in a worker Ractor.
    def self.ui
      store = Ractor.current.respond_to?(:[]) ? Ractor.current : Thread.current
      store[:eikogram_svg_ui] ||= Logger.new($stdout).tap do |logger|
        logger.level = ENV["EIKOGRAM_SVG_LOG"] || Logger::WARN
        logger.formatter = proc { |_severity, _datetime, _progname, msg|
          "#{msg}\n"
        }
      end
    end

    def self.root_path
      Pathname.new(File.expand_path("../..", __dir__))
    end

    def self.convert(image, format)
      image.convert(format)
    end

    def self.image_resize(img, path, maxheight, maxwidth)
      Eikogram::Svg::ImageResize.new.call(img, path, maxheight, maxwidth)
    end
  end
end
