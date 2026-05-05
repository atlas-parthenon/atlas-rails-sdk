require "test_helper"

class RackMiddlewareTest < Minitest::Test
  FakeRoutePattern = Struct.new(:spec)

  def setup
    AtlasRails.reset!
    @collector = FakeCollector.new
    AtlasRails.configuration = configuration(http_adapter: @collector)
  end

  def teardown
    AtlasRails.reset!
  end

  def test_captures_unhandled_request_exception_with_rails_metadata
    app = lambda do |env|
      env["action_dispatch.request.path_parameters"] = {
        action: "create",
        controller: "orders"
      }
      env["action_dispatch.route_uri_pattern"] = FakeRoutePattern.new("/orders/:id")
      env["atlas.exception_attributes"] = {
        "atlas.smoke_id" => "smoke-123"
      }
      env["atlas.exception_event_id"] = "rails-smoke-123-unhandled"
      raise RuntimeError, "boom"
    end
    middleware = AtlasRails::RackMiddleware.new(app)

    error = assert_raises(RuntimeError) do
      middleware.call(
        "PATH_INFO" => "/orders/123",
        "REQUEST_METHOD" => "POST",
        "action_dispatch.request_id" => "req_123",
        "HTTP_USER_AGENT" => "RailsSmoke/1.0"
      )
    end

    assert_equal "boom", error.message
    envelope = collector_exceptions(@collector).first
    assert_equal "RuntimeError", envelope.fetch("type")
    attributes = envelope.fetch("attributes")
    assert_equal "POST", attributes.fetch("http.method")
    assert_equal "/orders/:id", attributes.fetch("http.route")
    assert_equal 500, attributes.fetch("http.status_code")
    assert_equal "orders", attributes.fetch("rails.controller")
    assert_equal "create", attributes.fetch("rails.action")
    assert_equal "req_123", attributes.fetch("rails.request_id")
    assert_equal "/orders/:id", attributes.fetch("route")
    assert_equal "orders#create", attributes.fetch("transaction")
    assert_equal 500, attributes.fetch("statusCode")
    assert_equal "orders", attributes.fetch("controller")
    assert_equal "create", attributes.fetch("action")
    assert_equal false, attributes.fetch("handled")
    assert_equal "rack", attributes.fetch("mechanism").fetch("type")
    assert_equal false, attributes.fetch("mechanism").fetch("handled")
    assert_equal "POST", attributes.fetch("request").fetch("method")
    assert_equal "/orders/:id", attributes.fetch("request").fetch("route")
    assert_equal "/orders/123", attributes.fetch("request").fetch("path")
    assert_equal "req_123", attributes.fetch("request").fetch("requestId")
    assert_equal "RailsSmoke/1.0", attributes.fetch("request").fetch("userAgent")
    assert_equal "ruby", attributes.fetch("contexts").fetch("runtime").fetch("name")
    assert_equal "atlas.ruby.rails", attributes.fetch("sdk").fetch("name")
    assert attributes.fetch("modules").is_a?(Hash)
    assert_equal "smoke-123", attributes.fetch("atlas.smoke_id")
    assert_equal "rails-smoke-123-unhandled", envelope.fetch("eventId")
    assert_empty AtlasRails.client.queue.to_a
    assert_equal ["http://127.0.0.1:4319/v1/exceptions", "http://127.0.0.1:4319/v1/flush"], @collector.calls.map { |call| call.fetch(:url) }
  end

  def test_captures_rails_rescued_5xx_exception
    rescued = RuntimeError.new("rescued")
    app = lambda do |env|
      env["action_dispatch.exception"] = rescued
      [500, { "content-type" => "text/plain" }, ["error"]]
    end
    middleware = AtlasRails::RackMiddleware.new(app)

    status, = middleware.call(
      "PATH_INFO" => "/error",
      "REQUEST_METHOD" => "GET"
    )

    assert_equal 500, status
    envelope = collector_exceptions(@collector).first
    assert_equal "rescued", envelope.fetch("message")
    assert_equal "/error", envelope.fetch("attributes").fetch("http.route")
    assert_equal "GET /error", envelope.fetch("attributes").fetch("transaction")
    assert_equal false, envelope.fetch("attributes").fetch("handled")
    assert_equal 500, envelope.fetch("attributes").fetch("http.status_code")
  end

  def test_auto_capture_preserves_integration_semantics_over_custom_attributes
    app = lambda do |env|
      env["atlas.exception_attributes"] = {
        "handled" => true,
        "mechanism" => { "type" => "manual", "handled" => true },
        "transaction" => "custom",
        "request" => { "body" => "secret" }
      }
      raise RuntimeError, "boom"
    end
    middleware = AtlasRails::RackMiddleware.new(app)

    assert_raises(RuntimeError) do
      middleware.call(
        "PATH_INFO" => "/orders/123",
        "REQUEST_METHOD" => "POST"
      )
    end

    attributes = collector_exceptions(@collector).first.fetch("attributes")
    assert_equal false, attributes.fetch("handled")
    assert_equal "rack", attributes.fetch("mechanism").fetch("type")
    assert_equal false, attributes.fetch("mechanism").fetch("handled")
    assert_equal "POST /orders/123", attributes.fetch("transaction")
    assert_nil attributes.fetch("request")["body"]
  end

  def test_ignores_rescued_non_5xx_exception
    app = lambda do |env|
      env["action_dispatch.exception"] = RuntimeError.new("not found")
      [404, {}, ["missing"]]
    end
    middleware = AtlasRails::RackMiddleware.new(app)

    middleware.call("PATH_INFO" => "/missing", "REQUEST_METHOD" => "GET")

    assert_empty AtlasRails.client.queue.to_a
  end

  def test_handled_manual_capture_stays_first_class
    app = lambda do |_env|
      AtlasRails.capture_exception(
        RuntimeError.new("handled"),
        attributes: {
          "http.route" => "/handled"
        }
      )
      [200, {}, ["ok"]]
    end
    middleware = AtlasRails::RackMiddleware.new(app)

    status, = middleware.call("PATH_INFO" => "/handled", "REQUEST_METHOD" => "GET")

    assert_equal 200, status
    assert_equal "handled", AtlasRails.client.queue.to_a.first.fetch("message")
  end

  def test_auto_capture_does_not_raise_sdk_failures
    AtlasRails.configuration = configuration(max_queue_size: 0, http_adapter: @collector)
    app = lambda do |_env|
      raise RuntimeError, "host failure"
    end
    middleware = AtlasRails::RackMiddleware.new(app)

    error = assert_raises(RuntimeError) do
      middleware.call("PATH_INFO" => "/orders", "REQUEST_METHOD" => "POST")
    end

    assert_equal "host failure", error.message
  end

  def test_inert_when_missing_configuration
    AtlasRails.configuration = AtlasRails::Configuration.new
    app = lambda do |_env|
      raise RuntimeError, "host failure"
    end
    middleware = AtlasRails::RackMiddleware.new(app)

    assert_raises(RuntimeError) do
      middleware.call("PATH_INFO" => "/orders", "REQUEST_METHOD" => "POST")
    end

    refute AtlasRails.configured?
  end

  def test_suppressed_collector_paths_are_not_auto_captured
    app = lambda do |_env|
      raise RuntimeError, "collector failure"
    end
    middleware = AtlasRails::RackMiddleware.new(app)

    assert_raises(RuntimeError) do
      AtlasRails.suppress_instrumentation do
        middleware.call("PATH_INFO" => "/v1/exceptions", "REQUEST_METHOD" => "POST")
      end
    end

    assert_empty AtlasRails.client.queue.to_a
  end
end
