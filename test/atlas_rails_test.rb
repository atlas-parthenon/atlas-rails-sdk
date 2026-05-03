require "test_helper"

class AtlasRailsTest < Minitest::Test
  def teardown
    AtlasRails.reset!
  end

  def test_configure_builds_public_client
    collector = FakeCollector.new(
      [
        { status: 202, body: "{}" },
        { status: 202, body: "{}" }
      ]
    )

    AtlasRails.configuration = configuration(http_adapter: collector)
    AtlasRails.configure do |config|
      config.service_name = "orders-api"
    end

    envelope = AtlasRails.capture_exception(StandardError.new("boom"), event_id: "event-123")
    AtlasRails.flush

    assert_equal "orders-api", envelope.fetch("service").fetch("name")
    assert_equal ["http://127.0.0.1:4319/v1/exceptions", "http://127.0.0.1:4319/v1/flush"],
      collector.calls.map { |call| call.fetch(:url) }
  end
end
