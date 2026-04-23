require "atlas_rails/version"
require "atlas_rails/configuration"
require "atlas_rails/hashing"
require "atlas_rails/batch_queue"
require "atlas_rails/tracing"
require "atlas_rails/transport"
require "atlas_rails/lease_manager"
require "atlas_rails/client"
require "atlas_rails/rack_middleware"
require "atlas_rails/http_client_instrumentation"
require "atlas_rails/active_job_instrumentation"
require "atlas_rails/sidekiq_instrumentation"
require "atlas_rails/action_controller_instrumentation"
require "atlas_rails/notifications_instrumentation"

module AtlasRails
  class << self
    def init(**overrides)
      configuration = Configuration.from_env(ENV, overrides)
      yield(configuration) if block_given?
      self.configuration = configuration
      configuration
    end

    def configure(**overrides, &block)
      init(**overrides, &block)
    end

    def configuration
      @configuration ||= Configuration.from_env
    end

    def configuration=(configuration)
      @configuration = configuration
      @client = nil
    end

    def client
      @client ||= Client.new(**configuration.to_client_options)
    end

    def configured?
      configuration.enabled && configuration.configured?
    end

    def active_span_context
      client.active_span_context
    end

    def capture_exception(error, **record)
      client.capture_exception(error, **record)
    end

    def capture_log(body_text:, **record)
      client.capture_log(body_text:, **record)
    end

    def capture_metric(metric_name:, **record)
      client.capture_metric(metric_name:, **record)
    end

    def capture_span(operation_name:, **record)
      client.capture_span(operation_name:, **record)
    end

    def create_span_id
      Tracing.create_span_id
    end

    def create_trace_id
      Tracing.create_trace_id
    end

    def format_traceparent(context)
      Tracing.format_traceparent(context)
    end

    def parse_traceparent(traceparent)
      Tracing.parse_traceparent(traceparent)
    end

    def flush
      client.flush
    end

    def shutdown
      client.shutdown
    end

    def start_span(operation_name:, **options)
      client.start_span(operation_name:, **options)
    end

    def with_span(operation_name:, **options, &block)
      client.with_span(operation_name:, **options, &block)
    end

    def reset!
      @client = nil
      @configuration = nil
      NotificationsInstrumentation.reset! if defined?(NotificationsInstrumentation)
    end
  end
end

begin
  require "atlas_rails/railtie"
rescue LoadError
end
