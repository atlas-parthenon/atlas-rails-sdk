require "atlas_rails/version"
require "atlas_rails/configuration"
require "atlas_rails/batch_queue"
require "atlas_rails/backtrace_parser"
require "atlas_rails/exception_normalizer"
require "atlas_rails/transport"
require "atlas_rails/client"
require "atlas_rails/rack_middleware"
require "atlas_rails/active_job_instrumentation"
require "atlas_rails/browser_rum_helper"

module AtlasRails
  class << self
    def configure
      yield(configuration) if block_given?
      @client = Client.new(configuration)
      configuration
    end

    def configuration
      @configuration ||= Configuration.from_env(ENV, rails_env: rails_env)
    end

    def configuration=(configuration)
      @configuration = configuration
      @client = nil
    end

    def client
      @client ||= Client.new(configuration)
    end

    def configured?
      configuration.exception_monitoring_enabled? && configuration.configured?
    end

    def capture_exception(error, attributes: {}, event_id: nil)
      client.capture_exception(error, attributes: attributes, event_id: event_id)
    end

    def flush
      client.flush
    end

    def shutdown
      client.shutdown
    end

    def suppress_instrumentation
      previous = Thread.current[:atlas_rails_suppressed]
      Thread.current[:atlas_rails_suppressed] = true
      yield
    ensure
      Thread.current[:atlas_rails_suppressed] = previous
    end

    def instrumentation_suppressed?
      Thread.current[:atlas_rails_suppressed] == true
    end

    def reset!
      @client = nil
      @configuration = nil
    end

    private

    def rails_env
      return nil unless defined?(Rails) && Rails.respond_to?(:env)

      Rails.env.to_s
    end
  end
end

begin
  require "atlas_rails/railtie"
rescue LoadError
end
