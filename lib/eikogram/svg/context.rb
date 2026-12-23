# frozen_string_literal: true

require "logger"

module Eikogram
  module Svg
    # CONTEXT: the per-Ractor state of the SVG runtime (configuration, the
    # UI logger). A context is never shared across Ractors unless it is
    # explicitly made shareable; global read-only content does not live here.
    class Context
      attr_accessor :configuration

      # @param configuration [Eikogram::Svg::Configuration] the configuration
      # @param logger [Logger, nil] the UI logger; built lazily from $stdout
      def initialize(configuration: Configuration.new, logger: nil)
        @configuration = configuration
        @ui = logger
      end

      # The UI logger
      #
      # @return [Logger] the logger
      def ui
        @ui ||= Logger.new($stdout).tap do |logger|
          logger.level = ENV["EIKOGRAM_SVG_LOG"] || Logger::WARN
          logger.formatter = proc { |_severity, _datetime, _progname, msg|
            "#{msg}\n"
          }
        end
      end
    end
  end
end
