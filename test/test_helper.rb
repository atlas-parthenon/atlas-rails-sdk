$LOAD_PATH.unshift File.expand_path("../lib", __dir__)

require "json"
require "minitest/autorun"
require "time"

require "atlas_rails"

class FakeCollector
  attr_reader :calls

  def initialize(responses = [])
    @responses = responses.dup
    @calls = []
  end

  def call(url:, body:, headers:, timeout_ms:)
    @calls << {
      url: url,
      body: body,
      headers: headers,
      timeout_ms: timeout_ms,
      suppressed: AtlasRails.instrumentation_suppressed?
    }

    response = @responses.shift || { status: 202, body: "{}" }
    raise response if response.is_a?(Exception)

    response
  end
end

class Minitest::Test
  def configuration(**overrides)
    AtlasRails::Configuration.new(
      collector_url: "http://127.0.0.1:4319",
      service_name: "checkout-api",
      deployment_environment: "test",
      **overrides
    )
  end

  def decode_json(body)
    JSON.parse(body)
  end

  def collector_exceptions(collector)
    call = collector.calls.find { |entry| entry.fetch(:url).end_with?("/v1/exceptions") }
    decode_json(call.fetch(:body)).fetch("exceptions")
  end

  def assert_collector_exception_shape(envelope)
    assert_kind_of String, envelope.fetch("eventId")
    refute_empty envelope.fetch("eventId")
    assert_kind_of String, envelope.fetch("type")
    refute_empty envelope.fetch("type")
    assert_kind_of String, envelope.fetch("message")
    refute_empty envelope.fetch("message")
    assert_kind_of Array, envelope.fetch("stackFrames")
    assert_kind_of String, envelope.fetch("occurredAt")
    assert Time.iso8601(envelope.fetch("occurredAt"))
    assert_kind_of Hash, envelope.fetch("service")
    assert_kind_of Hash, envelope.fetch("attributes")
  end
end
