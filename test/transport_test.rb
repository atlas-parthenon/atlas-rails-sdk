require "json"
require "test_helper"

class AtlasRailsTransportTest < Minitest::Test
  def create_events
    [
      {
        bodyText: "hello",
        eventAttrs: {},
        occurredAt: "2026-04-20T00:00:00.000Z",
        resourceAttrs: {},
        scopeAttrs: {},
        serviceName: "checkout-api",
        signalType: "log_record"
      }
    ]
  end

  def test_sends_event_envelopes_and_reuses_custom_headers
    request_body = nil
    request_headers = nil
    transport = AtlasRails::Transport.new(
      collector_url: "http://collector.test/",
      headers: {
        "x-atlas-test" => "true"
      },
      http_adapter: lambda do |url:, body:, headers:, timeout_ms:|
        request_body = body
        request_headers = headers

        assert_equal "http://collector.test/v1/events", url
        assert_equal 100, timeout_ms

        {
          body: JSON.generate(
            accepted: true,
            queuedEvents: 1
          ),
          status: 202
        }
      end,
      timeout_ms: 100
    )

    response = transport.send_events(create_events)
    decoded = JSON.parse(request_body, symbolize_names: true)

    assert_equal true, response[:accepted]
    assert_equal "true", request_headers["x-atlas-test"]
    assert_equal "hello", decoded[:events].first[:bodyText]
  end

  def test_surfaces_api_errors_from_event_delivery
    transport = AtlasRails::Transport.new(
      collector_url: "http://collector.test",
      http_adapter: lambda do |url:, body:, headers:, timeout_ms:|
        assert_equal "http://collector.test/v1/events", url
        assert_includes body, "hello"
        assert_equal "application/json", headers["content-type"]
        assert_equal 5_000, timeout_ms

        {
          body: JSON.generate(error: "collector unavailable"),
          status: 503
        }
      end
    )

    error = assert_raises(StandardError) do
      transport.send_events(create_events)
    end

    assert_match(/collector unavailable/, error.message)
  end
end
