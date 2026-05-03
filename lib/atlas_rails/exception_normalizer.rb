require "securerandom"
require "time"

module AtlasRails
  class ExceptionNormalizer
    def initialize(configuration, id_generator: SecureRandom.method(:uuid), time_source: -> { Time.now.utc })
      @configuration = configuration
      @id_generator = id_generator
      @time_source = time_source
    end

    def normalize(error, attributes: {}, event_id: nil)
      exception = to_exception(error)
      backtrace = Array(exception.backtrace)
      envelope = {
        "eventId" => event_id || @id_generator.call,
        "type" => exception.class.name,
        "message" => exception_message(exception),
        "stackFrames" => BacktraceParser.parse(backtrace),
        "occurredAt" => @time_source.call.utc.iso8601(3),
        "service" => @configuration.service_context,
        "attributes" => normalize_attributes({ "framework" => "rails" }.merge(attributes || {}))
      }
      envelope["stack"] = stack_string(exception, backtrace) unless backtrace.empty?
      envelope
    end

    private

    def exception_message(exception)
      message = exception.message.to_s
      message.empty? ? exception.class.name : message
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

    def stack_string(exception, backtrace)
      "#{exception.class}: #{exception_message(exception)}\n#{backtrace.join("\n")}"
    end

    def to_exception(error)
      return error if error.is_a?(Exception)

      StandardError.new(error.to_s)
    end
  end
end
