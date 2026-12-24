# frozen_string_literal: true

require "logger"

module Eikogram
  module Svg
    # CONTEXT: the per-Ractor state of the SVG runtime (configuration, the
    # UI logger, the per-Ractor memo caches such as the native-engine
    # probe). A context is never shared across Ractors unless it is
    # explicitly made shareable; global read-only content does not live here.
    class Context
      attr_accessor :configuration

      # @param configuration [Eikogram::Svg::Configuration] the configuration
      # @param logger [Logger, nil] the UI logger; built lazily from $stdout
      def initialize(configuration: Configuration.new, logger: nil)
        @configuration = configuration
        @ui = logger
        @memos = {}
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

      # The +name+ memo of THIS Ractor: the block runs once per Ractor, and
      # a memoized nil counts (the answer is "known none", not "not asked").
      # Derived content that cannot be shareable — an opened native library,
      # a parsed table — is memoized here, never in a class ivar.
      #
      # @param name [Symbol] the memo key
      # @return [Object] the block's value
      def memoize(name)
        @memos[name] = yield unless @memos.key?(name)
        @memos[name]
      end

      # Forget the +name+ memo (specs only).
      def forget_memo(name)
        @memos.delete(name)
        nil
      end
    end
  end
end
