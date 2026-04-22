require "active_support"
require "active_support/isolated_execution_state"
require "securerandom"

module AtlasRails
  SpanContext = Struct.new(:trace_id, :span_id, :trace_flags, keyword_init: true)
  ActiveSpanContext = Struct.new(
    :operation_name,
    :trace_id,
    :span_id,
    :trace_flags,
    keyword_init: true
  )

  module Tracing
    TRACE_ID_HEX_LENGTH = 32
    SPAN_ID_HEX_LENGTH = 16
    TRACEPARENT_PATTERN =
      /^([0-9a-f]{2})-([0-9a-f]{32})-([0-9a-f]{16})-([0-9a-f]{2})(?:-.*)?$/i

    module_function

    def create_trace_id
      SecureRandom.hex(TRACE_ID_HEX_LENGTH / 2)
    end

    def create_span_id
      SecureRandom.hex(SPAN_ID_HEX_LENGTH / 2)
    end

    def parse_traceparent(traceparent)
      return nil unless traceparent.is_a?(String)

      normalized = traceparent.strip.downcase
      match = TRACEPARENT_PATTERN.match(normalized)
      return nil unless match

      version, trace_id, span_id, trace_flags = match.captures
      return nil if version == "ff"
      return nil unless valid_hex?(trace_id, TRACE_ID_HEX_LENGTH)
      return nil unless valid_hex?(span_id, SPAN_ID_HEX_LENGTH)

      SpanContext.new(trace_id: trace_id, span_id: span_id, trace_flags: trace_flags)
    end

    def format_traceparent(context)
      trace_id = context.trace_id.to_s.downcase
      span_id = context.span_id.to_s.downcase
      trace_flags = normalize_trace_flags(context.trace_flags)

      raise ArgumentError, "trace_id must be a 32-character lowercase hex string" unless valid_hex?(trace_id, TRACE_ID_HEX_LENGTH)
      raise ArgumentError, "span_id must be a 16-character lowercase hex string" unless valid_hex?(span_id, SPAN_ID_HEX_LENGTH)

      "00-#{trace_id}-#{span_id}-#{trace_flags}"
    end

    def active_span_context
      ActiveSupport::IsolatedExecutionState[:atlas_rails_active_span_context]
    end

    def instrumentation_suppressed?
      ActiveSupport::IsolatedExecutionState[:atlas_rails_instrumentation_suppressed] == true
    end

    def with_active_span_context(context)
      previous = active_span_context
      ActiveSupport::IsolatedExecutionState[:atlas_rails_active_span_context] = context
      yield
    ensure
      ActiveSupport::IsolatedExecutionState[:atlas_rails_active_span_context] = previous
    end

    def with_instrumentation_suppressed
      previous = instrumentation_suppressed?
      ActiveSupport::IsolatedExecutionState[:atlas_rails_instrumentation_suppressed] = true
      yield
    ensure
      ActiveSupport::IsolatedExecutionState[:atlas_rails_instrumentation_suppressed] = previous
    end

    def valid_hex?(value, length)
      value.length == length && value.match?(/\A[0-9a-f]+\z/) && !value.match?(/\A0+\z/)
    end

    def normalize_trace_flags(value)
      return "01" if value.nil?

      normalized = value.to_s.downcase
      unless normalized.match?(/\A[0-9a-f]{2}\z/)
        raise ArgumentError, "trace_flags must be a two-character lowercase hex string"
      end

      normalized
    end
  end
end
