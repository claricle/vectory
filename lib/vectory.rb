# frozen_string_literal: true

# External dependencies
require "logger"

# Deprecated: renamed -> Claricle (claricle gem). The vectory gem is frozen and
# the vectory name is retired; the Ruby hub and CLI is the claricle gem
# (https://github.com/claricle/claricle), where conversion routing lives. The
# Vectory API remains unchanged for existing users.

# Define base error class and additional error classes
# (used in class bodies like cli.rb, so can't be autoloaded)
module Vectory
  class Error < StandardError; end

  class SystemCallError < Error; end

  class NotImplementedError < Error; end

  class NotWrittenToDiskError < Error; end

  class ParsingError < Error; end

  require_relative "vectory/errors"
  require_relative "vectory/version"

  # Lazy load: all other internal Vectory dependencies via autoload
  # Core utilities
  autoload :Utils, "vectory/utils"

  # The dual-engine runtime (lane 3): the native SVG model and the switch
  autoload :Native, "vectory/native"
  autoload :Runtime, "vectory/runtime"
  autoload :RuntimeSteps, "vectory/runtime_steps"

  # Format classes
  autoload :Configuration, "vectory/configuration"
  autoload :Image, "vectory/image"
  autoload :ImageResize, "vectory/image_resize"
  autoload :Datauri, "vectory/datauri"
  autoload :Vector, "vectory/vector"
  autoload :Eps, "vectory/eps"
  autoload :Ps, "vectory/ps"
  autoload :Emf, "vectory/emf"
  autoload :Png, "vectory/png"
  autoload :Pdf, "vectory/pdf"
  autoload :PngRenderer, "vectory/png_renderer"
  autoload :SvgInputPolicy, "vectory/svg_input_policy"
  autoload :Svg, "vectory/svg"
  autoload :SvgMapping, "vectory/svg_mapping"
  autoload :SvgDocument, "vectory/svg_document"
  autoload :SvgIdDisambiguator, "vectory/svg_id_disambiguator"
  autoload :SvgClassSuffixer, "vectory/svg_class_suffixer"
  autoload :SvgNamespaceBinding, "vectory/svg_namespace_binding"
  autoload :SvgSubtreeGraft, "vectory/svg_subtree_graft"
  autoload :SvgTransform, "vectory/svg_transform"
  autoload :SvgTransformPipeline, "vectory/svg_transform_pipeline"
  autoload :FileMagic, "vectory/file_magic"
  autoload :Publish, "vectory/publish"

  # Define additional module methods
  def self.ui
    @ui ||= Logger.new($stdout).tap do |logger|
      logger.level = ENV["VECTORY_LOG"] || Logger::WARN
      logger.formatter = proc { |_severity, _datetime, _progname, msg|
        "#{msg}\n"
      }
    end
  end

  def self.root_path
    Pathname.new(File.dirname(__dir__))
  end

  def self.convert(image, format)
    image.convert(format)
  end

  def self.image_resize(img, path, maxheight, maxwidth)
    Vectory::ImageResize.new.call(img, path, maxheight, maxwidth)
  end
end
