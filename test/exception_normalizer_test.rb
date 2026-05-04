require "test_helper"

class ExceptionNormalizerTest < Minitest::Test
  def test_normalizes_ruby_exception_to_collector_envelope
    error = RuntimeError.new("boom")
    error.set_backtrace(["app/controllers/orders_controller.rb:42:in `create'"])
    normalizer = AtlasRails::ExceptionNormalizer.new(
      configuration(service_namespace: "commerce", release: "2026.05.03", commit_sha: "abc123"),
      id_generator: -> { "event-123" },
      time_source: -> { Time.utc(2026, 5, 3, 12, 30, 0) }
    )

    envelope = normalizer.normalize(
      error,
      attributes: {
        "http.method" => "POST",
        route: "/orders",
        nested: {
          count: 2,
          at: Time.utc(2026, 5, 3, 12, 31, 0)
        }
      }
    )

    assert_collector_exception_shape envelope
    assert_equal "event-123", envelope.fetch("eventId")
    assert_equal "RuntimeError", envelope.fetch("type")
    assert_equal "boom", envelope.fetch("message")
    assert_equal "2026-05-03T12:30:00.000Z", envelope.fetch("occurredAt")
    assert_equal "checkout-api", envelope.fetch("service").fetch("name")
    attributes = envelope.fetch("attributes")
    assert_equal "rails", attributes.fetch("framework")
    assert_equal "error", attributes.fetch("level")
    assert_equal "ruby", attributes.fetch("platform")
    assert_equal "test", attributes.fetch("environment")
    assert_equal "2026.05.03", attributes.fetch("release")
    assert_equal "abc123", attributes.fetch("commit")
    assert_equal attributes.fetch("serverName"), attributes.fetch("server_name")
    assert_equal true, attributes.fetch("handled")
    assert_equal true, attributes.fetch("mechanism").fetch("handled")
    assert_equal "manual", attributes.fetch("mechanism").fetch("type")
    assert_equal "ruby", attributes.fetch("contexts").fetch("runtime").fetch("name")
    assert_equal RUBY_VERSION, attributes.fetch("contexts").fetch("runtime").fetch("version")
    assert attributes.fetch("contexts").fetch("os").fetch("name")
    assert_equal "atlas.ruby.rails", attributes.fetch("sdk").fetch("name")
    assert_equal AtlasRails::VERSION, attributes.fetch("sdk").fetch("version")
    assert_operator attributes.fetch("sdk").fetch("packages").length, :<=, AtlasRails::ExceptionNormalizer::MAX_SDK_PACKAGES
    assert_operator attributes.fetch("modules").length, :<=, AtlasRails::ExceptionNormalizer::MAX_MODULES
    assert attributes.fetch("modules").key?("minitest")
    assert_equal "POST", attributes.fetch("http.method")
    assert_equal "/orders", attributes.fetch("route")
    assert_equal "2026-05-03T12:31:00.000Z", attributes.fetch("nested").fetch("at")
    assert_equal "app/controllers/orders_controller.rb", attributes.fetch("stackFrames").first.fetch("filename")
    assert_equal 42, attributes.fetch("stackFrames").first.fetch("lineno")
    assert_equal true, attributes.fetch("stackFrames").first.fetch("in_app")
    assert_equal "create", envelope.fetch("stackFrames").first.fetch("functionName")
    assert_includes envelope.fetch("stack"), "RuntimeError: boom"
  end

  def test_uses_supplied_event_id_for_idempotent_capture
    normalizer = AtlasRails::ExceptionNormalizer.new(configuration)
    envelope = normalizer.normalize(StandardError.new("handled"), event_id: "stable-id")

    assert_equal "stable-id", envelope.fetch("eventId")
  end
end
