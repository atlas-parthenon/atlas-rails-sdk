module AtlasRails
  module ActiveJobInstrumentation
    module_function

    def install!(base)
      return if base.instance_variable_defined?(:@atlas_rails_active_job_instrumented)

      base.instance_variable_set(:@atlas_rails_active_job_instrumented, true)
      base.around_perform do |job, block|
        AtlasRails::ActiveJobInstrumentation.with_exception_capture(job) do
          block.call
        end
      end
    end

    def with_exception_capture(job)
      return yield unless capture_enabled?

      begin
        yield
      rescue Exception => error
        capture_job_exception(error, job)
        raise
      end
    end

    def capture_job_exception(error, job)
      AtlasRails.capture_exception(error, attributes: job_attributes(job), event_id: exception_event_id(job))
      AtlasRails.flush
    rescue StandardError
      nil
    end

    def job_attributes(job)
      name = class_name(job)
      queue = string_value(job, :queue_name)
      executions = numeric_value(job, :executions)
      priority = numeric_value(job, :priority)
      job_id = string_value(job, :job_id)

      exception_attributes(job).merge({
        "job.class" => name,
        "job.id" => job_id,
        "job.queue" => queue,
        "job.executions" => executions,
        "job.priority" => priority,
        "transaction" => name,
        "handled" => false,
        "mechanism" => {
          "type" => "active_job",
          "handled" => false
        },
        "job" => {
          "class" => name,
          "id" => job_id,
          "queue" => queue,
          "executions" => executions,
          "priority" => priority
        }.compact
      }.compact)
    end

    def exception_attributes(job)
      return {} unless job.respond_to?(:atlas_exception_attributes)

      value = job.public_send(:atlas_exception_attributes)
      value.is_a?(Hash) ? value : {}
    rescue StandardError
      {}
    end

    def exception_event_id(job)
      return nil unless job.respond_to?(:atlas_exception_event_id)

      value = job.public_send(:atlas_exception_event_id)
      present_string?(value) ? value : nil
    rescue StandardError
      nil
    end

    def capture_enabled?
      AtlasRails.configured? && !AtlasRails.instrumentation_suppressed?
    end

    def class_name(job)
      value = job.class.name
      present_string?(value) ? value : nil
    end

    def numeric_value(object, method_name)
      return nil unless object.respond_to?(method_name)

      value = object.public_send(method_name)
      value if value.is_a?(Numeric)
    end

    def string_value(object, method_name)
      return nil unless object.respond_to?(method_name)

      value = object.public_send(method_name)
      present_string?(value) ? value : nil
    end

    def present_string?(value)
      value.is_a?(String) && !value.strip.empty?
    end
  end
end
