require "json"
require "test_helper"

class AtlasRailsTopLevelTest < Minitest::Test
  def setup
    AtlasRails.reset!
    @calls = []
  end

  def teardown
    AtlasRails.reset!
  end

  def test_init_and_top_level_capture_helpers_delegate_to_the_client
    AtlasRails.init(
      collector_url: "http://collector.test",
      http_adapter: method(:fake_collector_http_adapter),
      service_name: "checkout-api"
    )

    AtlasRails.with_span(operation_name: "orders.create", span_kind: "server") do
      AtlasRails.capture_log(body_text: "inside request")
    end
    AtlasRails.flush

    events = decode_collector_body(@calls[0][:body])[:events]
    log_event = events.find { |event| event[:signalType] == "log_record" }
    span_event = events.find { |event| event[:signalType] == "trace_span" }

    assert_equal "inside request", log_event[:bodyText]
    assert_equal "orders.create", span_event[:operationName]
  end
end
