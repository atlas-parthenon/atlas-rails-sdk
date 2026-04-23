require "json"
require "test_helper"

class AtlasRailsRackMiddlewareTest < Minitest::Test
  FakeRoutePattern = Struct.new(:spec)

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

    batch = decode_batch_body(@calls[1][:body])
    log_event = batch[:events].find { |event| event[:signalType] == "log_record" }
    span_event = batch[:events].find { |event| event[:signalType] == "trace_span" }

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

    batch = decode_batch_body(@calls[1][:body])
    exception_event = batch[:events].find { |event| event[:signalType] == "log_record" }
    span_event = batch[:events].find { |event| event[:signalType] == "trace_span" }

    assert_equal "orders#create", span_event[:operationName]
    assert_equal 500, span_event[:httpStatusCode]
    assert_equal "error", span_event[:statusCode]
    assert_equal "StandardError", span_event[:exceptionType]
    assert_equal "StandardError", exception_event[:exceptionType]
    assert_equal span_event[:traceId], exception_event[:traceId]
    assert_equal span_event[:spanId], exception_event[:spanId]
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
