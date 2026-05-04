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

  def test_posts_flush_to_collector_flush_endpoint
    collector = FakeCollector.new([{ status: 202, body: JSON.generate("queued" => 0) }])
    transport = AtlasRails::Transport.new(collector_url: "http://collector.test", http_adapter: collector)

    assert_equal({ "queued" => 0 }, transport.flush)
    assert_equal "http://collector.test/v1/flush", collector.calls.first.fetch(:url)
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

  def test_suppresses_sdk_instrumentation_around_transport
    collector = FakeCollector.new([{ status: 202, body: "{}" }])
    transport = AtlasRails::Transport.new(collector_url: "http://collector.test", http_adapter: collector)

    transport.flush

    assert collector.calls.first.fetch(:suppressed)
    refute AtlasRails.instrumentation_suppressed?
  end
end
