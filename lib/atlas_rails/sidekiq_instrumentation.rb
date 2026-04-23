module AtlasRails
  module SidekiqInstrumentation
    TRACEPARENT_KEY = "atlas_traceparent"
    ACTIVE_JOB_WRAPPER_CLASS = "ActiveJob::QueueAdapters::SidekiqAdapter::JobWrapper"

    module_function

    def install!
      return unless defined?(::Sidekiq)
      return if @installed

      @installed = true

      ::Sidekiq.configure_client do |config|
        config.client_middleware do |chain|
          chain.add(ClientMiddleware)
        end
      end

      ::Sidekiq.configure_server do |config|
        config.client_middleware do |chain|
          chain.add(ClientMiddleware)
        end

        config.server_middleware do |chain|
          chain.add(ServerMiddleware)
        end
      end
    end

    def reset!
      @installed = false
    end

    def with_enqueue_span(job, queue)
      attach_traceparent(job)
      return yield unless AtlasRails.configured?
      return yield if wrapped_active_job?(job)

      AtlasRails.with_span(
        event_attrs: enqueue_event_attrs(job, queue),
        operation_name: enqueue_operation_name(job),
        span_kind: "producer"
      ) do
        yield
      end
    end

    def with_perform_span(worker, job, queue)
      return yield unless AtlasRails.configured?
      return yield if wrapped_active_job?(job)

      event_attrs = perform_event_attrs(worker, job, queue)
      operation_name = perform_operation_name(worker, job)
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

    def attach_traceparent(job)
      return unless job.is_a?(Hash)
      return if present_string?(traceparent(job))

      context = AtlasRails.active_span_context
      return unless context

      job[TRACEPARENT_KEY] = AtlasRails.format_traceparent(context)
    end

    def traceparent(job)
      return nil unless job.is_a?(Hash)

      value = job[TRACEPARENT_KEY] || job[TRACEPARENT_KEY.to_sym]
      present_string?(value) ? value : nil
    end

    def wrapped_active_job?(job)
      return false unless job.is_a?(Hash)

      class_name = job["class"] || job[:class]
      wrapped = job["wrapped"] || job[:wrapped]

      class_name == ACTIVE_JOB_WRAPPER_CLASS || present_string?(wrapped)
    end

    def enqueue_event_attrs(job, queue)
      job_event_attrs(job).merge(
        adapter: "sidekiq",
        queue_name: queue_name(job, queue),
        scheduled_at: scheduled_at_string(job)
      ).compact
    end

    def perform_event_attrs(worker, job, queue)
      job_event_attrs(job).merge(
        adapter: "sidekiq",
        queue_name: queue_name(job, queue),
        worker_class: worker_class_name(job, worker)
      ).compact
    end

    def enqueue_operation_name(job)
      class_name = worker_class_name(job, nil)
      present_string?(class_name) ? "#{class_name}#enqueue" : "Sidekiq#enqueue"
    end

    def perform_operation_name(worker, job)
      class_name = worker_class_name(job, worker)
      present_string?(class_name) ? "#{class_name}#perform" : "Sidekiq#perform"
    end

    def worker_class_name(job, worker)
      return job["wrapped"] if job.is_a?(Hash) && present_string?(job["wrapped"])
      return job["class"] if job.is_a?(Hash) && present_string?(job["class"])
      return worker.class.name if worker && present_string?(worker.class.name)

      nil
    end

    def job_event_attrs(job)
      return {} unless job.is_a?(Hash)

      {
        jid: string_value(job, "jid"),
        retry: boolean_value(job, "retry"),
        sidekiq_job_class: worker_class_name(job, nil)
      }.compact
    end

    def queue_name(job, fallback)
      return fallback if present_string?(fallback)
      return nil unless job.is_a?(Hash)

      string_value(job, "queue")
    end

    def scheduled_at_string(job)
      return nil unless job.is_a?(Hash)

      scheduled_at = job["at"] || job[:at]
      return nil unless scheduled_at

      if scheduled_at.is_a?(Numeric)
        Time.at(scheduled_at).utc.iso8601(3)
      elsif scheduled_at.respond_to?(:utc)
        scheduled_at.utc.iso8601(3)
      else
        scheduled_at.to_s
      end
    end

    def string_value(hash, key)
      value = hash[key] || hash[key.to_sym]
      present_string?(value) ? value : nil
    end

    def boolean_value(hash, key)
      value = hash[key] || hash[key.to_sym]
      value == true || value == false ? value : nil
    end

    def present_string?(value)
      value.is_a?(String) && !value.strip.empty?
    end

    class ClientMiddleware
      def call(_worker_class, job, queue, _redis_pool)
        AtlasRails::SidekiqInstrumentation.with_enqueue_span(job, queue) do
          yield
        end
      end
    end

    class ServerMiddleware
      def call(worker, job, queue)
        AtlasRails::SidekiqInstrumentation.with_perform_span(worker, job, queue) do
          yield
        end
      end
    end
  end
end
