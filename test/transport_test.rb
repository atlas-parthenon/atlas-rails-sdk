require "test_helper"

class TransportTest < Minitest::Test
  def test_posts_exception_batches_to_collector_endpoint
    collector = FakeCollector.new([{ status: 202, body: JSON.generate("accepted" => 1) }])
    transport = AtlasRails::Transport.new(collector_url: "http://collector.test/", http_adapter: collector)

    response = transport.post_exceptions([{ "eventId" => "event-123" }])

    assert_equal({ "accepted" => 1 }, response)
    call = collector.calls.first
    assert_equal "http://collector.test/v1/exceptions", call.fetch(:url)
    assert_equal "application/json", call.fetch(:headers).fetch("content-type")
    assert_equal [{ "eventId" => "event-123" }], decode_json(call.fetch(:body)).fetch("exceptions")
  end

  def test_posts_exception_batches_to_direct_gateway_endpoint_from_dsn
    gateway = FakeCollector.new([{ status: 202, body: JSON.generate("accepted" => 1) }])
    transport = AtlasRails::Transport.new(
      dsn: "https://installation_123:ats_secret%2Fplus+raw@gateway.test/api/ingest/exceptions",
      http_adapter: gateway
    )

    response = transport.post_exceptions([{ "eventId" => "event-123" }])

    assert_equal({ "accepted" => 1 }, response)
    call = gateway.calls.first
    assert_equal "https://gateway.test/api/ingest/exceptions", call.fetch(:url)
    assert_equal "application/json", call.fetch(:headers).fetch("content-type")
    assert_equal "installation_123", call.fetch(:headers).fetch("x-atlas-installation-id")
    assert_equal "ats_secret/plus+raw", call.fetch(:headers).fetch("x-atlas-installation-secret")
    assert_equal [{ "eventId" => "event-123" }], decode_json(call.fetch(:body)).fetch("exceptions")
  end

  def test_posts_flush_to_collector_flush_endpoint
    collector = FakeCollector.new([{ status: 202, body: JSON.generate("queued" => 0) }])
    transport = AtlasRails::Transport.new(collector_url: "http://collector.test", http_adapter: collector)

    assert_equal({ "queued" => 0 }, transport.flush)
    assert_equal "http://collector.test/v1/flush", collector.calls.first.fetch(:url)
  end

  def test_direct_gateway_flush_does_not_require_collector_flush_endpoint
    gateway = FakeCollector.new
    transport = AtlasRails::Transport.new(
      dsn: "https://installation_123:ats_secret@gateway.test/api/ingest/exceptions",
      http_adapter: gateway
    )

    assert_equal({}, transport.flush)
    assert_empty gateway.calls
  end

  def test_raises_collector_errors
    collector = FakeCollector.new(
      [
        {
          status: 429,
          body: JSON.generate("error" => { "message" => "Collector queue is full" })
        }
      ]
    )
    transport = AtlasRails::Transport.new(collector_url: "http://collector.test", http_adapter: collector)

    error = assert_raises(AtlasRails::Transport::Error) do
      transport.post_exceptions([{ "eventId" => "event-123" }])
    end
    assert_equal "Collector queue is full", error.message
  end

  def test_rejects_invalid_direct_dsn_without_leaking_secret
    error = assert_raises(AtlasRails::Transport::Error) do
      AtlasRails::Transport.new(dsn: "https://installation_123:%raw_secret@gateway.test/api/ingest/exceptions")
    end

    assert_equal "Atlas DSN must be a valid URL", error.message
    refute_includes error.message, "raw_secret"
  end

  def test_rejects_direct_dsn_without_host
    error = assert_raises(AtlasRails::Transport::Error) do
      AtlasRails::Transport.new(dsn: "https://installation_123:ats_secret@/api/ingest/exceptions")
    end

    assert_equal "Atlas DSN is missing host", error.message
  end

  def test_rejects_direct_dsn_without_ingest_endpoint
    error = assert_raises(AtlasRails::Transport::Error) do
      AtlasRails::Transport.new(dsn: "https://installation_123:ats_secret@gateway.test")
    end

    assert_equal "Atlas DSN must point to /api/ingest/exceptions", error.message
  end

  def test_requires_direct_dsn_or_collector_url
    error = assert_raises(AtlasRails::Transport::Error) do
      AtlasRails::Transport.new
    end

    assert_equal "Atlas collector URL is required unless ATLAS_DSN is configured", error.message
  end

  def test_masks_direct_dsn
    masked = AtlasRails::Transport.mask_dsn("https://installation_123:ats_secret@gateway.test/api/ingest/exceptions")

    assert_equal "https://installa...:****@gateway.test/api/ingest/exceptions", masked
    refute_includes masked, "ats_secret"
  end

  def test_suppresses_sdk_instrumentation_around_transport
    collector = FakeCollector.new([{ status: 202, body: "{}" }])
    transport = AtlasRails::Transport.new(collector_url: "http://collector.test", http_adapter: collector)

    transport.flush

    assert collector.calls.first.fetch(:suppressed)
    refute AtlasRails.instrumentation_suppressed?
  end
end
