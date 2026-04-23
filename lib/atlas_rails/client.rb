require "time"
require "thread"

module AtlasRails
  class Client
    MAX_SEQUENCE_CONFLICT_RETRIES = 5

    class ManagedSpan
      attr_reader :context, :operation_name, :parent_span_id, :span_id, :trace_id

      def initialize(client:, activate:, context:, operation_name:, parent_span_id:, start_options:, started_at:)
        @activate = activate
        @client = client
        @context = context
        @operation_name = operation_name
        @parent_span_id = parent_span_id
        @span_id = context.span_id
        @trace_id = context.trace_id
        @start_options = start_options
        @started_at = started_at
        @pending_state = nil
        @finished = false
      end

      def finish(**options)
        return if @finished

        @finished = true
        end_state = @client.send(:merge_span_state, @pending_state, options)
        ended_at = @client.send(:to_time, end_state[:observed_at]) || Time.now.utc

        @client.capture_span(
          body_text: end_state[:body_text] || @start_options[:body_text],
          db_operation: end_state[:db_operation] || @start_options[:db_operation],
          db_system: end_state[:db_system] || @start_options[:db_system],
          duration_ns: end_state[:duration_ns] || @client.send(:duration_ns_between, @started_at, ended_at),
          event_attrs: @client.send(:merge_attrs, @start_options[:event_attrs], end_state[:event_attrs]),
          exception_message: end_state[:exception_message],
          exception_type: end_state[:exception_type],
          http_method: end_state[:http_method] || @start_options[:http_method],
          http_route: end_state[:http_route] || @start_options[:http_route],
          http_status_code: end_state[:http_status_code] || @start_options[:http_status_code],
          observed_at: ended_at,
          occurred_at: @start_options[:occurred_at] || @started_at,
          operation_name: end_state[:operation_name] || @operation_name,
          parent_span_id: @parent_span_id,
          resource_attrs: @client.send(:merge_attrs, @start_options[:resource_attrs], end_state[:resource_attrs]),
          scope_attrs: @client.send(:merge_attrs, @start_options[:scope_attrs], end_state[:scope_attrs]),
          span_id: @span_id,
          span_kind: end_state[:span_kind] || @start_options[:span_kind],
          status_code: end_state[:status_code],
          status_message: end_state[:status_message],
          trace_id: @trace_id
        )
      end

      def record_exception(error, **record)
        return if @finished

        normalized_error = @client.send(:to_error, error)
        @pending_state = @client.send(
          :merge_span_state,
          @pending_state,
          {
            body_text: record[:body_text],
            db_operation: record[:db_operation],
            db_system: record[:db_system],
            event_attrs: record[:event_attrs],
            exception_message: record[:exception_message] || normalized_error.message,
            exception_type: record[:exception_type] || normalized_error.class.name,
            http_method: record[:http_method],
            operation_name: record[:operation_name],
            http_route: record[:http_route],
            http_status_code: record[:http_status_code],
            resource_attrs: record[:resource_attrs],
            scope_attrs: record[:scope_attrs],
            status_code: record[:status_code] || "error",
            status_message: record[:status_message] || normalized_error.message
          }
        )
      end

      def run(&block)
        @activate.call(&block)
      end

      def to_traceparent
        Tracing.format_traceparent(@context)
      end
    end

    def initialize(**options)
      raise ArgumentError, "AtlasRails::Client requires an installation_id" unless present_string?(options[:installation_id])
      raise ArgumentError, "AtlasRails::Client requires an installation_secret" unless present_string?(options[:installation_secret])
      raise ArgumentError, "AtlasRails::Client requires a service_name" unless present_string?(options[:service_name])

      @installation_id = options[:installation_id]
      @transport = Transport.new(
        base_url: options[:base_url],
        headers: options[:headers] || {},
        http_adapter: options[:http_adapter],
        timeout_ms: options[:timeout_ms]
      )
      @lease_manager = LeaseManager.new(
        @transport,
        flush_interval_ms: options[:flush_interval_ms],
        installation_id: options[:installation_id],
        installation_secret: options[:installation_secret],
        max_batch_bytes: options[:max_batch_bytes],
        max_batch_events: options[:max_batch_events]
      )
      @queue = BatchQueue.new
      @defaults = {
        commitSha: options[:commit_sha],
        deploymentEnvironment: options[:deployment_environment],
        releaseVersion: options[:release_version],
        repo: options[:repo],
        resourceAttrs: merge_attrs(Configuration::DEFAULT_RESOURCE_ATTRS, options[:resource_attrs]) || {},
        scopeAttrs: options[:scope_attrs] || {},
        serviceInstanceId: options[:service_instance_id],
        serviceName: options[:service_name],
        serviceNamespace: options[:service_namespace],
        serviceVersion: options[:service_version]
      }.freeze
      @flush_condition = ConditionVariable.new
      @flush_in_progress = false
      @last_batch_hash = nil
      @next_sequence = 1
      @scheduled_flush_thread = nil
      @state_mutex = Mutex.new
    end

    def capture_log(body_text:, **record)
      correlated = resolve_correlated_event(
        operation_name: record[:operation_name],
        span_id: record[:span_id],
        trace_id: record[:trace_id]
      )

      enqueue(
        {
          **@defaults,
          bodyText: body_text,
          dbOperation: record[:db_operation],
          dbSystem: record[:db_system],
          eventAttrs: record[:event_attrs] || {},
          httpMethod: record[:http_method],
          httpRoute: record[:http_route],
          httpStatusCode: record[:http_status_code],
          observedAt: to_iso8601(record[:observed_at]),
          occurredAt: to_iso8601(record[:occurred_at]) || Time.now.utc.iso8601(3),
          operationName: correlated[:operation_name],
          parentSpanId: record[:parent_span_id],
          resourceAttrs: merge_attrs(@defaults[:resourceAttrs], record[:resource_attrs]) || {},
          scopeAttrs: merge_attrs(@defaults[:scopeAttrs], record[:scope_attrs]) || {},
          severityNumber: record[:severity_number],
          severityText: record[:severity_text],
          signalType: "log_record",
          spanId: correlated[:span_id],
          statusCode: record[:status_code],
          statusMessage: record[:status_message],
          traceId: correlated[:trace_id]
        }.compact
      )

      schedule_flush
      nil
    end

    def capture_exception(error, **record)
      normalized_error = to_error(error)
      correlated = resolve_correlated_event(
        operation_name: record[:operation_name],
        span_id: record[:span_id],
        trace_id: record[:trace_id]
      )

      enqueue(
        {
          **@defaults,
          bodyText: record[:body_text] || normalized_error.message,
          dbOperation: record[:db_operation],
          dbSystem: record[:db_system],
          eventAttrs: record[:event_attrs] || {},
          exceptionMessage: record[:exception_message] || normalized_error.message,
          exceptionType: record[:exception_type] || normalized_error.class.name,
          httpMethod: record[:http_method],
          httpRoute: record[:http_route],
          httpStatusCode: record[:http_status_code],
          observedAt: to_iso8601(record[:observed_at]),
          occurredAt: to_iso8601(record[:occurred_at]) || Time.now.utc.iso8601(3),
          operationName: correlated[:operation_name],
          parentSpanId: record[:parent_span_id],
          resourceAttrs: merge_attrs(@defaults[:resourceAttrs], record[:resource_attrs]) || {},
          scopeAttrs: merge_attrs(@defaults[:scopeAttrs], record[:scope_attrs]) || {},
          severityNumber: record[:severity_number] || 17,
          severityText: record[:severity_text] || "error",
          signalType: "log_record",
          spanId: correlated[:span_id],
          statusCode: record[:status_code],
          statusMessage: record[:status_message],
          traceId: correlated[:trace_id]
        }.compact
      )

      schedule_flush(immediate: true)
      nil
    end

    def capture_metric(metric_name:, **record)
      correlated = resolve_correlated_event(
        operation_name: record[:operation_name],
        span_id: record[:span_id],
        trace_id: record[:trace_id]
      )

      enqueue(
        {
          **@defaults,
          eventAttrs: {},
          metricName: metric_name,
          metricTemporality: record[:metric_temporality],
          metricUnit: record[:metric_unit],
          observedAt: to_iso8601(record[:observed_at]),
          occurredAt: to_iso8601(record[:occurred_at]) || Time.now.utc.iso8601(3),
          operationName: correlated[:operation_name],
          pointAttrs: record[:point_attrs] || {},
          resourceAttrs: merge_attrs(@defaults[:resourceAttrs], record[:resource_attrs]) || {},
          scopeAttrs: merge_attrs(@defaults[:scopeAttrs], record[:scope_attrs]) || {},
          signalType: "metric_point",
          spanId: correlated[:span_id],
          traceId: correlated[:trace_id],
          valueCount: record[:value_count],
          valueDouble: record[:value_double],
          valueInt: record[:value_int],
          valueSum: record[:value_sum]
        }.compact
      )

      schedule_flush
      nil
    end

    def capture_span(operation_name:, **record)
      resolved = resolve_span_identifiers(
        parent_context: record[:parent_context],
        parent_span_id: record[:parent_span_id],
        span_id: record[:span_id],
        trace_flags: record[:trace_flags],
        trace_id: record[:trace_id],
        traceparent: record[:traceparent]
      )

      enqueue(
        {
          **@defaults,
          bodyText: record[:body_text],
          dbOperation: record[:db_operation],
          dbSystem: record[:db_system],
          durationNs: record[:duration_ns],
          eventAttrs: record[:event_attrs] || {},
          exceptionMessage: record[:exception_message],
          exceptionType: record[:exception_type],
          httpMethod: record[:http_method],
          httpRoute: record[:http_route],
          httpStatusCode: record[:http_status_code],
          observedAt: to_iso8601(record[:observed_at]),
          occurredAt: to_iso8601(record[:occurred_at]) || Time.now.utc.iso8601(3),
          operationName: operation_name,
          parentSpanId: resolved[:parent_span_id],
          resourceAttrs: merge_attrs(@defaults[:resourceAttrs], record[:resource_attrs]) || {},
          scopeAttrs: merge_attrs(@defaults[:scopeAttrs], record[:scope_attrs]) || {},
          signalType: "trace_span",
          spanId: resolved[:span_id],
          spanKind: record[:span_kind],
          statusCode: record[:status_code],
          statusMessage: record[:status_message],
          traceId: resolved[:trace_id]
        }.compact
      )

      schedule_flush
      nil
    end

    def start_span(operation_name:, **options)
      started_at = to_time(options[:occurred_at]) || Time.now.utc
      resolved = resolve_span_identifiers(
        parent_context: options[:parent_context],
        parent_span_id: options[:parent_span_id],
        span_id: options[:span_id],
        trace_flags: options[:trace_flags],
        trace_id: options[:trace_id],
        traceparent: options[:traceparent]
      )
      active_context = ActiveSpanContext.new(
        operation_name: operation_name,
        trace_flags: resolved[:trace_flags],
        trace_id: resolved[:trace_id],
        span_id: resolved[:span_id]
      )

      ManagedSpan.new(
        activate: ->(&block) { Tracing.with_active_span_context(active_context, &block) },
        client: self,
        context: SpanContext.new(
          trace_flags: resolved[:trace_flags],
          trace_id: resolved[:trace_id],
          span_id: resolved[:span_id]
        ),
        operation_name: operation_name,
        parent_span_id: resolved[:parent_span_id],
        start_options: options,
        started_at: started_at
      )
    end

    def with_span(operation_name:, **options)
      raise ArgumentError, "with_span requires a block" unless block_given?

      span = start_span(operation_name: operation_name, **options)

      begin
        result = span.run { yield }
        span.finish(status_code: "ok")
        result
      rescue Exception => error
        span.record_exception(error)
        span.finish(status_code: "error", status_message: error.message)
        raise
      end
    end

    def active_span_context
      active = Tracing.active_span_context
      return nil unless active

      SpanContext.new(
        trace_flags: active.trace_flags,
        trace_id: active.trace_id,
        span_id: active.span_id
      )
    end

    def flush
      cancel_scheduled_flush

      @state_mutex.synchronize do
        while @flush_in_progress
          @flush_condition.wait(@state_mutex)
        end

        @flush_in_progress = true
      end

      do_flush
    ensure
      @state_mutex.synchronize do
        @flush_in_progress = false
        @flush_condition.broadcast
      end
    end

    def shutdown
      cancel_scheduled_flush
      flush
    end

    private

    def enqueue(event)
      @state_mutex.synchronize do
        @queue.enqueue(event)
      end
    end

    def queue_size
      @state_mutex.synchronize { @queue.size }
    end

    def schedule_flush(immediate: false)
      pending_policy = @lease_manager.get_pending_policy
      immediate ||= queue_size >= pending_policy[:max_events]
      delay_seconds = immediate ? 0 : pending_policy[:flush_interval_ms] / 1_000.0

      @state_mutex.synchronize do
        if @scheduled_flush_thread&.alive?
          return unless immediate

          @scheduled_flush_thread.kill
          @scheduled_flush_thread = nil
        end

        @scheduled_flush_thread = Thread.new do
          sleep(delay_seconds) if delay_seconds.positive?
          @state_mutex.synchronize do
            @scheduled_flush_thread = nil
          end
          flush
        rescue StandardError => error
          @state_mutex.synchronize do
            @scheduled_flush_thread = nil
          end
          warn("[atlas_rails] scheduled flush failed: #{error.message}")
        end
      end
    end

    def cancel_scheduled_flush
      @state_mutex.synchronize do
        return unless @scheduled_flush_thread&.alive?

        @scheduled_flush_thread.kill
        @scheduled_flush_thread = nil
      end
    end

    def do_flush
      while queue_size.positive?
        response = nil
        batch_hash = nil
        batch_events = []
        attempts = 0

        loop do
          lease = @lease_manager.get_lease(attempts.positive?)

          @state_mutex.synchronize do
            if @next_sequence == 1 && lease[:highestContiguousSequence].to_i.positive?
              @next_sequence = lease[:highestContiguousSequence].to_i + 1
              @last_batch_hash = lease[:lastBatchHash]
            end

            batch_events = @queue.peek_batch(symbolize_batch_policy(lease[:batch]))
          end

          return if batch_events.empty?

          sent_at = Time.now.utc.iso8601(3)
          batch_base = {
            compression: lease[:batch][:compression],
            events: batch_events,
            installationId: @installation_id,
            prevBatchHash: @last_batch_hash,
            sentAt: sent_at,
            sequence: @next_sequence
          }.compact
          batch_hash = Hashing.create_ingest_batch_hash(batch_base)

          begin
            response = @transport.send_batch(
              lease[:ingestUrl],
              batch_base.merge(
                batchHash: batch_hash,
                leaseToken: lease[:leaseToken]
              )
            )
            break
          rescue StandardError => error
            raise unless sequence_conflict?(error) && attempts < MAX_SEQUENCE_CONFLICT_RETRIES

            attempts += 1
            @state_mutex.synchronize do
              @next_sequence = 1
              @last_batch_hash = nil
            end
            @lease_manager.clear_lease
          end
        end

        @state_mutex.synchronize do
          @queue.commit_batch(batch_events.length)
          @last_batch_hash = batch_hash
          @next_sequence = response[:highestContiguousSequence].to_i + 1
        end
      end
    end

    def symbolize_batch_policy(policy)
      {
        compression: policy[:compression],
        flush_interval_ms: policy[:flushIntervalMs],
        max_bytes: policy[:maxBytes],
        max_events: policy[:maxEvents]
      }
    end

    def resolve_correlated_event(operation_name:, span_id:, trace_id:)
      active = Tracing.active_span_context
      has_explicit_context = span_id.is_a?(String) || trace_id.is_a?(String)

      {
        operation_name: operation_name || active&.operation_name,
        span_id: span_id || (!has_explicit_context ? active&.span_id : nil),
        trace_id: trace_id || (!has_explicit_context ? active&.trace_id : nil)
      }
    end

    def resolve_span_identifiers(parent_context:, parent_span_id:, span_id:, trace_flags:, trace_id:, traceparent:)
      active = Tracing.active_span_context
      remote_parent = Tracing.parse_traceparent(traceparent)
      explicit_trace_id = trace_id || parent_context&.trace_id || remote_parent&.trace_id
      explicit_parent_span_id = parent_span_id || parent_context&.span_id || remote_parent&.span_id
      explicit_trace_flags = trace_flags || parent_context&.trace_flags || remote_parent&.trace_flags
      has_explicit_context =
        trace_id.is_a?(String) ||
        parent_span_id.is_a?(String) ||
        span_id.is_a?(String) ||
        !parent_context.nil? ||
        traceparent.is_a?(String)

      resolved_trace_id =
        explicit_trace_id ||
        (!has_explicit_context ? active&.trace_id : nil) ||
        Tracing.create_trace_id
      resolved_parent_span_id =
        explicit_parent_span_id ||
        (!has_explicit_context ? active&.span_id : nil)

      if resolved_parent_span_id && !resolved_trace_id
        raise ArgumentError, "Atlas spans with a parent_span_id must also resolve a trace_id"
      end

      {
        parent_span_id: resolved_parent_span_id,
        span_id: span_id || Tracing.create_span_id,
        trace_flags:
          explicit_trace_flags ||
          (!has_explicit_context ? active&.trace_flags : nil) ||
          "01",
        trace_id: resolved_trace_id
      }
    end

    def merge_span_state(left, right)
      {
        **(left || {}),
        **(right || {}),
        event_attrs: merge_attrs(left&.dig(:event_attrs), right&.dig(:event_attrs)),
        resource_attrs: merge_attrs(left&.dig(:resource_attrs), right&.dig(:resource_attrs)),
        scope_attrs: merge_attrs(left&.dig(:scope_attrs), right&.dig(:scope_attrs))
      }
    end

    def merge_attrs(defaults, incoming)
      return nil unless defaults || incoming

      (defaults || {}).merge(incoming || {})
    end

    def to_iso8601(value)
      return nil if value.nil?

      to_time(value)&.utc&.iso8601(3)
    end

    def to_time(value)
      return nil if value.nil?
      return value if value.is_a?(Time)

      Time.parse(value.to_s)
    end

    def duration_ns_between(started_at, ended_at)
      [(ended_at - started_at) * 1_000_000_000, 0].max.to_i
    end

    def to_error(error)
      return error if error.is_a?(Exception)
      return StandardError.new(error) if error.is_a?(String)

      StandardError.new("Unknown Atlas SDK exception")
    end

    def sequence_conflict?(error)
      error.message.include?("Sequence already exists with a different batch hash")
    end

    def present_string?(value)
      value.is_a?(String) && !value.strip.empty?
    end
  end
end
