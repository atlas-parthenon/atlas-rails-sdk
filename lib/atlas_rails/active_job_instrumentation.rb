module AtlasRails
  module ActiveJobInstrumentation
    TRACEPARENT_KEY = "atlas_traceparent"

    module_function

    def install!(base)
      return if base.instance_variable_defined?(:@atlas_rails_active_job_instrumented)

      base.instance_variable_set(:@atlas_rails_active_job_instrumented, true)
      base.prepend(JobExtensions) unless base < JobExtensions
      base.around_enqueue do |job, block|
        AtlasRails::ActiveJobInstrumentation.with_enqueue_span(job) do
          block.call
        end
      end
      base.around_perform do |job, block|
        AtlasRails::ActiveJobInstrumentation.with_span(job) do
          block.call
        end
      end
    end

    def with_enqueue_span(job)
      return yield unless AtlasRails.configured?

      AtlasRails.with_span(
        event_attrs: enqueue_event_attrs(job),
        operation_name: enqueue_operation_name(job),
        span_kind: "producer"
      ) do
        yield
      end
    end

    def with_span(job)
      return yield unless AtlasRails.configured?

      event_attrs = job_event_attrs(job)
      operation_name = job_operation_name(job)
      span = AtlasRails.client.start_span(
        event_attrs: event_attrs,
        operation_name: operation_name,
        span_kind: "consumer",
        traceparent: traceparent(job)
      )

      span.run do
        begin
          result = yield
          span.finish(event_attrs: event_attrs, status_code: "ok")
          result
        rescue Exception => error
          span.record_exception(error, event_attrs: event_attrs, operation_name: operation_name)
          span.finish(
            event_attrs: event_attrs,
            operation_name: operation_name,
            status_code: "error",
            status_message: error.message
          )
          AtlasRails.capture_exception(
            error,
            event_attrs: event_attrs,
            operation_name: operation_name
          )

          raise
        end
      end
    end

    def traceparent(job)
      value = job.atlas_traceparent if job.respond_to?(:atlas_traceparent)
      present_string?(value) ? value : nil
    end

    def job_event_attrs(job)
      {
        executions: numeric_value(job, :executions),
        job_class: class_name(job),
        job_id: string_value(job, :job_id),
        priority: numeric_value(job, :priority),
        queue_name: string_value(job, :queue_name)
      }.compact
    end

    def enqueue_event_attrs(job)
      job_event_attrs(job).merge(
        adapter: queue_adapter_name(job),
        scheduled_at: scheduled_at_string(job)
      ).compact
    end

    def job_operation_name(job)
      job_class = class_name(job)
      present_string?(job_class) ? "#{job_class}#perform" : "ActiveJob#perform"
    end

    def enqueue_operation_name(job)
      job_class = class_name(job)
      present_string?(job_class) ? "#{job_class}#enqueue" : "ActiveJob#enqueue"
    end

    def class_name(job)
      job.class.name
    end

    def queue_adapter_name(job)
      return nil unless job.class.respond_to?(:queue_adapter)

      adapter = job.class.queue_adapter
      class_name = adapter&.class&.name
      present_string?(class_name) ? class_name : nil
    end

    def scheduled_at_string(job)
      return nil unless job.respond_to?(:scheduled_at)

      scheduled_at = job.scheduled_at
      return nil unless scheduled_at

      scheduled_at.respond_to?(:utc) ? scheduled_at.utc.iso8601(3) : scheduled_at.to_s
    end

    def string_value(object, method_name)
      return nil unless object.respond_to?(method_name)

      value = object.public_send(method_name)
      present_string?(value) ? value : nil
    end

    def numeric_value(object, method_name)
      return nil unless object.respond_to?(method_name)

      value = object.public_send(method_name)
      value.is_a?(Numeric) ? value : nil
    end

    def present_string?(value)
      value.is_a?(String) && !value.strip.empty?
    end

    module JobExtensions
      attr_accessor :atlas_traceparent

      def deserialize(job_data)
        result = super
        traceparent =
          job_data[ActiveJobInstrumentation::TRACEPARENT_KEY] ||
          job_data[ActiveJobInstrumentation::TRACEPARENT_KEY.to_sym]
        self.atlas_traceparent = traceparent if ActiveJobInstrumentation.send(:present_string?, traceparent)
        result
      end

      def serialize
        payload = super
        traceparent = atlas_traceparent

        unless ActiveJobInstrumentation.send(:present_string?, traceparent)
          context = AtlasRails.active_span_context
          traceparent = AtlasRails.format_traceparent(context) if context
        end

        if ActiveJobInstrumentation.send(:present_string?, traceparent)
          payload[ActiveJobInstrumentation::TRACEPARENT_KEY] = traceparent
        end

        payload
      end
    end
  end
end
