# frozen_string_literal: true

require "json"

module Vectory
  # A detached, deeply immutable snapshot of one conversion attempt.
  class Diagnostics
    FIELDS = %i[input_path input_format output_format output_path status
                error_class error_message exit_status warnings duration].freeze
    WARNING_FIELDS = %i[requested_family selected_family style weight stretch scalars].freeze

    attr_reader(*FIELDS)

    def initialize(**attributes)
      FIELDS.each do |field|
        instance_variable_set("@#{field}", snapshot(attributes.fetch(field)))
      end
      freeze
    end

    def to_h
      FIELDS.to_h { |field| [field, public_send(field)] }
    end

    def to_json(*args)
      to_h.to_json(*args)
    end

    # The block performs one conversion (including writing, if desired) and
    # returns its image. output_path is the intended destination, also on error.
    # Only Vectory errors are captured; programming and filesystem errors escape.
    def self.build(input_path:, output_format:, output_path:)
      started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      input_format = nil
      result = nil
      error = nil
      begin
        input_format = FileMagic.detect(input_path)
        result = yield
      rescue Vectory::Error => e
        error = e
      end
      duration = Process.clock_gettime(Process::CLOCK_MONOTONIC) - started

      new(input_path: input_path.to_s, input_format: input_format&.to_s,
          output_format: output_format.to_s, output_path: output_path&.to_s,
          **outcome(result, error), duration: duration)
    end

    def self.outcome(result, error)
      { status: error ? "error" : "ok", error_class: error&.class&.name,
        error_message: error&.message, exit_status: exit_status_for(error),
        warnings: warnings_for(result) }
    end

    def self.exit_status_for(error)
      case error
      when nil then 0
      when ConversionError then 4
      when SystemCallError then 5
      else 1
      end
    end

    def self.warnings_for(result)
      return [] unless result.respond_to?(:warnings)

      result.warnings.map do |warning|
        WARNING_FIELDS.to_h { |field| [field, warning.public_send(field)] }
      end
    end
    private_class_method :outcome, :exit_status_for, :warnings_for

    private

    def snapshot(value)
      case value
      when Hash
        value.to_h { |key, item| [snapshot(key), snapshot(item)] }.freeze
      when Array
        value.map { |item| snapshot(item) }.freeze
      when String
        value.dup.freeze
      else
        value.freeze
      end
    end
  end
end
