require "test_helper"

class ClientTest < Minitest::Test
  def test_capture_exception_enqueues_collector_envelope
    client = AtlasRails::Client.new(configuration)

    envelope = client.capture_exception(StandardError.new("boom"), attributes: { "atlas.smoke_id" => "smoke-1" })

    assert_collector_exception_shape envelope
    assert_equal 1, client.pending_count
    assert_equal "smoke-1", envelope.fetch("attributes").fetch("atlas.smoke_id")
  end

  def test_flush_posts_exceptions_and_collector_flush
    collector = FakeCollector.new(
      [
        { status: 202, body: JSON.generate("accepted" => 1) },
        { status: 202, body: JSON.generate("queued" => 0) }
      ]
    )
    client = AtlasRails::Client.new(configuration(http_adapter: collector))
    client.capture_exception(StandardError.new("boom"), event_id: "event-123")

    assert client.flush

    assert_equal 0, client.pending_count
    assert_equal ["http://127.0.0.1:4319/v1/exceptions", "http://127.0.0.1:4319/v1/flush"],
      collector.calls.map { |call| call.fetch(:url) }
    exception_body = decode_json(collector.calls.first.fetch(:body))
    assert_equal "event-123", exception_body.fetch("exceptions").first.fetch("eventId")
  end

  def test_flush_posts_direct_gateway_exceptions_without_collector_flush
    gateway = FakeCollector.new([{ status: 202, body: JSON.generate("accepted" => 1) }])
    client = AtlasRails::Client.new(
      configuration(
        dsn: "https://installation_123:ats_secret@gateway.test/api/ingest/exceptions",
        http_adapter: gateway
      )
    )
    client.capture_exception(StandardError.new("boom"), event_id: "event-123")

    assert client.flush

    assert_equal 0, client.pending_count
    assert_equal ["https://gateway.test/api/ingest/exceptions"], gateway.calls.map { |call| call.fetch(:url) }
    assert_equal "installation_123", gateway.calls.first.fetch(:headers).fetch("x-atlas-installation-id")
    assert_equal "ats_secret", gateway.calls.first.fetch(:headers).fetch("x-atlas-installation-secret")
    exception_body = decode_json(gateway.calls.first.fetch(:body))
    assert_equal "event-123", exception_body.fetch("exceptions").first.fetch("eventId")
  end

  def test_failed_delivery_keeps_events_queued_for_retry
    collector = FakeCollector.new(
      [
        { status: 503, body: JSON.generate("error" => { "message" => "gateway unavailable" }) }
      ]
    )
    client = AtlasRails::Client.new(configuration(http_adapter: collector))
    client.capture_exception(StandardError.new("boom"), event_id: "event-123")

    error = assert_raises(AtlasRails::Transport::Error) do
      client.flush
    end

    assert_equal "gateway unavailable", error.message
    assert_equal 1, client.pending_count
    assert_equal "event-123", client.queue.to_a.first.fetch("eventId")
  end

  def test_adapter_exceptions_keep_events_queued_for_retry
    collector = FakeCollector.new([IOError.new("socket closed")])
    client = AtlasRails::Client.new(configuration(http_adapter: collector))
    client.capture_exception(StandardError.new("boom"), event_id: "event-123")

    error = assert_raises(AtlasRails::Transport::Error) do
      client.flush
    end

    assert_includes error.message, "socket closed"
    assert_equal 1, client.pending_count
    assert_equal "event-123", client.queue.to_a.first.fetch("eventId")
  end

  def test_collector_flush_failure_does_not_requeue_accepted_exceptions
    collector = FakeCollector.new(
      [
        { status: 202, body: JSON.generate("accepted" => 1) },
        { status: 500, body: JSON.generate("error" => { "message" => "flush failed" }) }
      ]
    )
    client = AtlasRails::Client.new(configuration(http_adapter: collector))
    client.capture_exception(StandardError.new("boom"), event_id: "event-123")

    error = assert_raises(AtlasRails::Transport::Error) do
      client.flush
    end

    assert_equal "flush failed", error.message
    assert_equal 0, client.pending_count
    assert_empty client.queue.to_a
  end

  def test_queue_max_count_is_enforced
    client = AtlasRails::Client.new(configuration(max_queue_size: 1))
    client.capture_exception(StandardError.new("first"))

    assert_raises(AtlasRails::QueueFullError) do
      client.capture_exception(StandardError.new("second"))
    end
  end

  def test_disabled_client_is_inert
    collector = FakeCollector.new
    client = AtlasRails::Client.new(
      AtlasRails::Configuration.new(enabled: false, collector_url: nil, http_adapter: collector)
    )

    assert_nil client.capture_exception(StandardError.new("boom"))
    assert client.flush
    assert_empty collector.calls
  end

  def test_exception_monitoring_disabled_client_is_inert
    collector = FakeCollector.new
    client = AtlasRails::Client.new(
      AtlasRails::Configuration.new(
        exception_monitoring_enabled: false,
        browser_rum_enabled: true,
        browser_rum_public_key: "rum_pk_123",
        service_name: "checkout-api",
        http_adapter: collector
      )
    )

    assert_nil client.capture_exception(StandardError.new("boom"))
    assert client.flush
    assert_empty collector.calls
  end

  def test_shutdown_flushes_and_rejects_later_capture
    collector = FakeCollector.new(
      [
        { status: 202, body: "{}" },
        { status: 202, body: "{}" }
      ]
    )
    client = AtlasRails::Client.new(configuration(http_adapter: collector))
    client.capture_exception(StandardError.new("boom"))

    assert client.shutdown

    assert_equal 2, collector.calls.length
    assert_raises(StandardError) do
      client.capture_exception(StandardError.new("late"))
    end
  end
end
