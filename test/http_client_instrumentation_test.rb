require "json"
require "ostruct"
require "test_helper"

class AtlasRailsHttpClientInstrumentationTest < Minitest::Test
  class FakeNetHttpRequest
    attr_accessor :body

    def initialize(method:, path:)
      @headers = {}
      @method = method
      @path = path
    end

    def [](key)
      @headers[key]
    end

    def []=(key, value)
      @headers[key] = value
    end

    def method
      @method
    end

    def path
      @path
    end
  end

  class FakeNetHttpResponse
    attr_reader :code

    def initialize(code)
      @code = code.to_s
    end
  end

  class FakeNetHttpClient
    prepend AtlasRails::HttpClientInstrumentation::NetHTTPPatch

    attr_reader :address, :port, :requests

    def initialize(address:, code:, port:, use_ssl:)
      @address = address
      @code = code
      @port = port
      @requests = []
      @use_ssl = use_ssl
    end

    def request(request, _body = nil)
      @requests << request
      FakeNetHttpResponse.new(@code)
    end

    def use_ssl?
      @use_ssl
    end
  end

  class FakeFaradayConnection
    prepend AtlasRails::HttpClientInstrumentation::FaradayPatch

    attr_reader :calls, :url_prefix

    def initialize(status:, url_prefix:)
      @calls = []
      @status = status
      @url_prefix = URI.parse(url_prefix)
    end

    def run_request(method, url, body, headers)
      @calls << {
        body: body,
        headers: headers,
        method: method,
        url: url
      }
      OpenStruct.new(status: @status)
    end
  end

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

  def test_net_http_requests_emit_client_spans_and_traceparent_headers
    request = FakeNetHttpRequest.new(method: "GET", path: "/inventory?sku=1")
    http = FakeNetHttpClient.new(address: "api.example.com", code: 201, port: 443, use_ssl: true)

    AtlasRails.with_span(operation_name: "orders#create", span_kind: "server") do
      http.request(request)
    end
    AtlasRails.flush

    batch = decode_collector_body(@calls[0][:body])
    root_span = batch[:events].find { |event| event[:signalType] == "trace_span" && event[:operationName] == "orders#create" }
    http_span = batch[:events].find { |event| event[:signalType] == "trace_span" && event[:operationName] == "net.http.request" }

    refute_nil request["traceparent"]
    assert_equal root_span[:spanId], http_span[:parentSpanId]
    assert_equal "client", http_span[:spanKind]
    assert_equal "GET", http_span[:httpMethod]
    assert_equal "/inventory?sku=1", http_span[:httpRoute]
    assert_equal 201, http_span[:httpStatusCode]
    assert_equal "api.example.com", http_span[:eventAttrs][:host]
  end

  def test_faraday_requests_emit_client_spans_and_traceparent_headers
    connection = FakeFaradayConnection.new(status: 202, url_prefix: "https://api.example.com/v1/")
    headers = {}

    AtlasRails.with_span(operation_name: "orders#create", span_kind: "server") do
      connection.run_request(:post, "orders", "{\"id\":1}", headers)
    end
    AtlasRails.flush

    batch = decode_collector_body(@calls[0][:body])
    root_span = batch[:events].find { |event| event[:signalType] == "trace_span" && event[:operationName] == "orders#create" }
    faraday_span = batch[:events].find { |event| event[:signalType] == "trace_span" && event[:operationName] == "faraday.request" }

    refute_nil headers["traceparent"]
    assert_equal root_span[:spanId], faraday_span[:parentSpanId]
    assert_equal "client", faraday_span[:spanKind]
    assert_equal "POST", faraday_span[:httpMethod]
    assert_equal "/v1/orders", faraday_span[:httpRoute]
    assert_equal 202, faraday_span[:httpStatusCode]
    assert_equal "faraday", faraday_span[:eventAttrs][:component]
  end

  def test_transport_suppresses_atlas_internal_http_spans
    transport_calls = []
    transport = AtlasRails::Transport.new(
      collector_url: "http://collector.test",
      http_adapter: lambda do |url:, body:, headers:, timeout_ms:|
        request = FakeNetHttpRequest.new(method: "POST", path: URI.parse(url).request_uri)
        client = FakeNetHttpClient.new(address: "atlas.test", code: 200, port: 80, use_ssl: false)

        headers.each do |key, value|
          request[key] = value
        end

        client.request(request)
        transport_calls << request

        {
          body: JSON.generate(
            accepted: true,
            queuedEvents: 1
          ),
          status: 202
        }
      end
    )

    AtlasRails.with_span(operation_name: "orders#create", span_kind: "server") do
      transport.send_events([
        {
          bodyText: "internal atlas transport",
          eventAttrs: {},
          occurredAt: Time.now.utc.iso8601(3),
          resourceAttrs: {},
          scopeAttrs: {},
          serviceName: "checkout-api",
          signalType: "log_record"
        }
      ])
    end
    AtlasRails.flush

    batch = decode_collector_body(@calls[0][:body])
    trace_spans = batch[:events].select { |event| event[:signalType] == "trace_span" }

    assert_equal 1, trace_spans.length
    assert_nil transport_calls.first["traceparent"]
  end
end
