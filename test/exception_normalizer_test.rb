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
    assert_equal "rails", envelope.fetch("attributes").fetch("framework")
    assert_equal "POST", envelope.fetch("attributes").fetch("http.method")
    assert_equal "/orders", envelope.fetch("attributes").fetch("route")
    assert_equal "2026-05-03T12:31:00.000Z", envelope.fetch("attributes").fetch("nested").fetch("at")
    assert_equal "create", envelope.fetch("stackFrames").first.fetch("functionName")
    assert_includes envelope.fetch("stack"), "RuntimeError: boom"
  end

  def test_uses_supplied_event_id_for_idempotent_capture
    normalizer = AtlasRails::ExceptionNormalizer.new(configuration)
    envelope = normalizer.normalize(StandardError.new("handled"), event_id: "stable-id")

    assert_equal "stable-id", envelope.fetch("eventId")
  end
end
