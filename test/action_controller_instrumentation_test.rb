require "json"
require "ostruct"
require "test_helper"

class AtlasRailsActionControllerInstrumentationTest < Minitest::Test
  class OrdersController
    class << self
      attr_reader :registered_callback

      def prepend_around_action(callback_name)
        @registered_callback = callback_name
      end
    end

    include AtlasRails::ActionControllerInstrumentation

    attr_reader :request, :response

    def initialize
      @request = OpenStruct.new(
        filtered_path: "/orders/1",
        format: :json,
        request_id: "req_123",
        request_method: "POST"
      )
      @response = OpenStruct.new(status: 201)
    end

    def action_name
      "create"
    end
  end

  def setup
    AtlasRails.reset!
    @calls = []
    AtlasRails.init(
      base_url: "http://atlas.test",
      http_adapter: method(:fake_http_adapter),
      installation_id: "inst_123",
      installation_secret: "atlas_sec_live",
      service_name: "checkout-api"
    )
    AtlasRails::NotificationsInstrumentation.install!
  end

  def teardown
    AtlasRails.reset!
  end

  def test_module_registers_an_around_action
    assert_equal :atlas_rails_around_action, OrdersController.registered_callback
  end

  def test_controller_span_wraps_nested_notifications
    controller = OrdersController.new

    AtlasRails.with_span(operation_name: "orders#create", span_kind: "server") do
      controller.send(:atlas_rails_around_action) do
        ActiveSupport::Notifications.instrument(
          "sql.active_record",
          connection: OpenStruct.new(adapter_name: "PostgreSQL"),
          name: "Order Load",
          sql: "SELECT * FROM orders WHERE id = 1"
        ) do
        end
      end
    end
    AtlasRails.flush

    batch = decode_batch_body(@calls[1][:body])
    root_span = batch[:events].find { |event| event[:signalType] == "trace_span" && event[:operationName] == "orders#create" }
    controller_span = batch[:events].find { |event| event[:signalType] == "trace_span" && event[:operationName] == "AtlasRailsActionControllerInstrumentationTest::OrdersController#create" }
    sql_span = batch[:events].find { |event| event[:signalType] == "trace_span" && event[:operationName] == "Order Load" }

    assert_equal root_span[:spanId], controller_span[:parentSpanId]
    assert_equal controller_span[:spanId], sql_span[:parentSpanId]
    assert_equal "/orders/1", controller_span[:httpRoute]
    assert_equal 201, controller_span[:httpStatusCode]
    assert_equal "POST", controller_span[:httpMethod]
    assert_equal "req_123", controller_span[:eventAttrs][:request_id]
  end

  private

  def fake_http_adapter(url:, body:, headers:, timeout_ms:)
    @calls << {
      body: body,
      headers: headers,
      timeout_ms: timeout_ms,
      url: url
    }

    if url.end_with?("/api/ingest/session")
      {
        body: JSON.generate(
          batch: {
            compression: "gzip",
            flushIntervalMs: 2_000,
            maxBytes: 262_144,
            maxEvents: 200
          },
          expiresAt: "2999-01-01T00:00:00.000Z",
          highestContiguousSequence: 0,
          ingestUrl: "http://atlas.test/custom-ingest",
          leaseToken: "atlas_lease_live",
          sampling: {
            defaultRate: 1
          }
        ),
        status: 200
      }
    else
      batch = decode_batch_body(body)

      {
        body: JSON.generate(
          accepted: true,
          highestContiguousSequence: batch[:sequence],
          insertedEvents: batch[:events].length,
          insertedMetrics: 0,
          sequence: batch[:sequence]
        ),
        status: 200
      }
    end
  end

  def decode_batch_body(body)
    JSON.parse(Zlib::GzipReader.new(StringIO.new(body)).read, symbolize_names: true)
  end
end
