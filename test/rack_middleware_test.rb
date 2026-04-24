require "json"
require "test_helper"

class AtlasRailsRackMiddlewareTest < Minitest::Test
  FakeRoutePattern = Struct.new(:spec)

  def setup
    AtlasRails.reset!
    @calls = []
    AtlasRails.init(
      collector_url: "http://collector.test",
      http_adapter: method(:fake_collector_http_adapter),
      service_name: "checkout-api"
    )
  end

  def teardown
    AtlasRails.reset!
  end

  def test_request_middleware_emits_server_span_and_correlates_nested_logs
    app = lambda do |env|
      env["action_dispatch.request.path_parameters"] = {
        action: "create",
        controller: "orders"
      }
      env["action_dispatch.route_uri_pattern"] = FakeRoutePattern.new("/orders")

      AtlasRails.capture_log(body_text: "inside request")

      [201, { "content-type" => "application/json" }, ["ok"]]
    end

    middleware = AtlasRails::RackMiddleware.new(app)
    middleware.call(
      "PATH_INFO" => "/orders",
      "REQUEST_METHOD" => "POST",
      "action_dispatch.request_id" => "req_123"
    )
    AtlasRails.flush

    events = decode_collector_body(@calls[0][:body])[:events]
    log_event = events.find { |event| event[:signalType] == "log_record" }
    span_event = events.find { |event| event[:signalType] == "trace_span" }

    assert_equal "orders#create", span_event[:operationName]
    assert_equal "server", span_event[:spanKind]
    assert_equal "POST", span_event[:httpMethod]
    assert_equal "/orders", span_event[:httpRoute]
    assert_equal 201, span_event[:httpStatusCode]
    assert_equal "ok", span_event[:statusCode]
    assert_equal "inside request", log_event[:bodyText]
    assert_equal "req_123", span_event[:eventAttrs][:request_id]
    assert_equal span_event[:traceId], log_event[:traceId]
    assert_equal span_event[:spanId], log_event[:spanId]
  end

  def test_request_middleware_captures_unhandled_exceptions_without_controller_code
    app = lambda do |env|
      env["action_dispatch.request.path_parameters"] = {
        action: "create",
        controller: "orders"
      }

      raise StandardError, "boom"
    end

    middleware = AtlasRails::RackMiddleware.new(app)

    error =
      assert_raises(StandardError) do
        middleware.call(
          "PATH_INFO" => "/orders",
          "REQUEST_METHOD" => "POST"
        )
      end

    assert_equal "boom", error.message
    AtlasRails.flush

    events = decode_collector_body(@calls[0][:body])[:events]
    exception_event = events.find { |event| event[:signalType] == "log_record" }
    span_event = events.find { |event| event[:signalType] == "trace_span" }

    assert_equal "orders#create", span_event[:operationName]
    assert_equal 500, span_event[:httpStatusCode]
    assert_equal "error", span_event[:statusCode]
    assert_equal "StandardError", span_event[:exceptionType]
    assert_equal "StandardError", exception_event[:exceptionType]
    assert_equal span_event[:traceId], exception_event[:traceId]
    assert_equal span_event[:spanId], exception_event[:spanId]
  end
end
