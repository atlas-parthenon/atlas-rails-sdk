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

  def test_net_http_requests_emit_client_spans_and_traceparent_headers
    request = FakeNetHttpRequest.new(method: "GET", path: "/inventory?sku=1")
    http = FakeNetHttpClient.new(address: "api.example.com", code: 201, port: 443, use_ssl: true)

    AtlasRails.with_span(operation_name: "orders#create", span_kind: "server") do
      http.request(request)
    end
    AtlasRails.flush

    batch = decode_batch_body(@calls[1][:body])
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

    batch = decode_batch_body(@calls[1][:body])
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
      base_url: "http://atlas.test",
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
      end
    )

    AtlasRails.with_span(operation_name: "orders#create", span_kind: "server") do
      transport.create_lease_session(
        installation_id: "inst_123",
        installation_secret: "atlas_sec_live"
      )
    end
    AtlasRails.flush

    batch = decode_batch_body(@calls[1][:body])
    trace_spans = batch[:events].select { |event| event[:signalType] == "trace_span" }

    assert_equal 1, trace_spans.length
    assert_nil transport_calls.first["traceparent"]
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
