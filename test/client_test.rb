require "test_helper"

class AtlasRailsClientTest < Minitest::Test
  def setup
    @calls = []
    @client = AtlasRails::Client.new(
      collector_url: "http://collector.test",
      http_adapter: method(:fake_collector_http_adapter),
      service_name: "checkout-api"
    )
  end

  def test_flush_posts_logs_and_exceptions_to_the_collector
    @client.capture_log(body_text: "started checkout")
    @client.capture_exception(
      StandardError.new("payment timeout"),
      http_method: "POST",
      http_route: "/checkout"
    )
    @client.flush

    assert_equal ["http://collector.test/v1/events", "http://collector.test/v1/flush"], @calls.map { |call| call[:url] }

    events = decode_collector_body(@calls[0][:body])[:events]

    assert_equal 2, events.length
    assert_equal "started checkout", events[0][:bodyText]
    assert_equal "StandardError", events[1][:exceptionType]
    assert_equal "/checkout", events[1][:httpRoute]
  end

  def test_shutdown_flushes_pending_events
    @client.capture_log(body_text: "pending")
    @client.shutdown

    assert_equal 2, @calls.length
    assert_equal "http://collector.test/v1/events", @calls[0][:url]
    assert_equal "http://collector.test/v1/flush", @calls[1][:url]
  end

  def test_capture_exception_does_not_raise_when_background_flush_fails
    client = AtlasRails::Client.new(
      collector_url: "http://collector.test",
      http_adapter: lambda do |url:, body:, headers:, timeout_ms:|
        raise StandardError, "Atlas collector request timed out after 5000ms" if url.end_with?("/v1/events")

        {
          body: JSON.generate(accepted: true, flushed: true),
          status: 200
        }
      end,
      service_name: "checkout-api"
    )

    assert_nil client.capture_exception(StandardError.new("payment timeout"))

    flush_thread = client.instance_variable_get(:@scheduled_flush_thread)
    flush_thread&.join

    assert_equal 1, client.send(:queue_size)
  end

  def test_queue_threshold_flushes_in_background_without_raising
    client = AtlasRails::Client.new(
      collector_url: "http://collector.test",
      http_adapter: lambda do |url:, body:, headers:, timeout_ms:|
        if url.end_with?("/v1/events")
          raise StandardError, "collector unavailable"
        end

        {
          body: JSON.generate(accepted: true, flushed: true),
          status: 200
        }
      end,
      max_batch_events: 1,
      service_name: "checkout-api"
    )

    assert_nil client.capture_log(body_text: "threshold event")

    flush_thread = client.instance_variable_get(:@scheduled_flush_thread)
    flush_thread&.join

    assert_equal 1, client.send(:queue_size)
  end

  def test_capture_metric_uses_same_collector_transport
    @client.capture_metric(
      metric_name: "shopify.request.duration",
      metric_unit: "ms",
      operation_name: "getProducts",
      point_attrs: {
        route: "/products"
      },
      value_double: 42.5
    )
    @client.flush

    event = decode_collector_body(@calls[0][:body])[:events].first

    assert_equal "metric_point", event[:signalType]
    assert_equal "shopify.request.duration", event[:metricName]
    assert_equal 42.5, event[:valueDouble]
  end

  def test_with_span_propagates_active_context_to_nested_logs
    @client.with_span(operation_name: "checkout.request", span_kind: "server") do
      active = @client.active_span_context
      refute_nil active

      @client.capture_log(body_text: "inside span")
    end
    @client.flush

    events = decode_collector_body(@calls[0][:body])[:events]
    log_event = events.find { |event| event[:signalType] == "log_record" }
    span_event = events.find { |event| event[:signalType] == "trace_span" }

    assert_equal "trace_span", span_event[:signalType]
    assert_equal "log_record", log_event[:signalType]
    assert_equal span_event[:traceId], log_event[:traceId]
    assert_equal span_event[:spanId], log_event[:spanId]
  end
end
