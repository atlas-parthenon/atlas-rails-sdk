require "securerandom"
require "rbconfig"
require "socket"
require "time"

module AtlasRails
  class ExceptionNormalizer
    MAX_MODULES = 100
    MAX_SDK_PACKAGES = 20

    def initialize(configuration, id_generator: SecureRandom.method(:uuid), time_source: -> { Time.now.utc })
      @configuration = configuration
      @id_generator = id_generator
      @time_source = time_source
    end

    def normalize(error, attributes: {}, event_id: nil)
      exception = to_exception(error)
      backtrace = Array(exception.backtrace)
      stack_frames = BacktraceParser.parse(backtrace)
      envelope = {
        "eventId" => event_id || @id_generator.call,
        "type" => exception.class.name,
        "message" => exception_message(exception),
        "stackFrames" => stack_frames,
        "occurredAt" => @time_source.call.utc.iso8601(3),
        "service" => @configuration.service_context,
        "attributes" => enriched_attributes(stack_frames, attributes || {})
      }
      envelope["stack"] = stack_string(exception, backtrace) unless backtrace.empty?
      envelope
    end

    private

    def enriched_attributes(stack_frames, attributes)
      deep_merge(default_attributes(stack_frames), normalize_attributes(attributes))
    end

    def default_attributes(stack_frames)
      handled = true
      host_name = server_name

      compact_hash(
        "framework" => "rails",
        "level" => "error",
        "platform" => "ruby",
        "environment" => present_string(@configuration.deployment_environment),
        "release" => present_string(@configuration.release),
        "commit" => present_string(@configuration.commit_sha),
        "serverName" => host_name,
        "server_name" => host_name,
        "handled" => handled,
        "mechanism" => {
          "type" => "manual",
          "handled" => handled
        },
        "contexts" => {
          "runtime" => runtime_context,
          "os" => os_context
        },
        "sdk" => sdk_context,
        "modules" => loaded_modules,
        "stackFrames" => stack_frames
      )
    end

    def runtime_context
      {
        "type" => "runtime",
        "name" => "ruby",
        "version" => RUBY_VERSION,
        "description" => RUBY_DESCRIPTION
      }
    end

    def os_context
      {
        "type" => "os",
        "name" => RbConfig::CONFIG["host_os"],
        "machine" => RbConfig::CONFIG["host_cpu"],
        "kernelVersion" => RUBY_PLATFORM
      }
    end

    def sdk_context
      {
        "name" => "atlas.ruby.rails",
        "version" => AtlasRails::VERSION,
        "packages" => sdk_packages
      }
    end

    def loaded_modules
      Gem.loaded_specs
        .sort_by { |name, _spec| name }
        .first(MAX_MODULES)
        .to_h { |name, spec| [name, spec.version.to_s] }
    end

    def sdk_packages
      Gem.loaded_specs
        .sort_by { |name, _spec| name }
        .first(MAX_SDK_PACKAGES)
        .map { |name, spec| { "name" => "gem:#{name}", "version" => spec.version.to_s } }
    end

    def server_name
      Socket.gethostname
    rescue StandardError
      nil
    end

    def exception_message(exception)
      message = exception.message.to_s
      message.empty? ? exception.class.name : message
    end

    def deep_merge(left, right)
      left.merge(right) do |_key, left_value, right_value|
        if left_value.is_a?(Hash) && right_value.is_a?(Hash)
          deep_merge(left_value, right_value)
        else
          right_value
        end
      end
    end

    def compact_hash(values)
      values.each_with_object({}) do |(key, value), result|
        result[key] = value unless value.nil?
      end
    end

    def normalize_attributes(value)
      case value
      when Hash
        value.each_with_object({}) do |(key, entry), result|
          result[key.to_s] = normalize_attributes(entry)
        end
      when Array
        value.map { |entry| normalize_attributes(entry) }
      when String, Numeric, TrueClass, FalseClass, NilClass
        value
      when Time
        value.utc.iso8601(3)
      else
        value.to_s
      end
    end

    def present_string(value)
      return nil unless value.is_a?(String)

      stripped = value.strip
      stripped.empty? ? nil : stripped
    end

    def stack_string(exception, backtrace)
      "#{exception.class}: #{exception_message(exception)}\n#{backtrace.join("\n")}"
    end

    def to_exception(error)
      return error if error.is_a?(Exception)

      StandardError.new(error.to_s)
    end
  end
end
