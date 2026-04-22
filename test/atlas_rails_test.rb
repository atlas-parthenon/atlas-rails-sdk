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
      base_url: "http://atlas.test",
      http_adapter: method(:fake_http_adapter),
      installation_id: "inst_123",
      installation_secret: "atlas_sec_live",
      service_name: "checkout-api"
    )

    AtlasRails.with_span(operation_name: "orders.create", span_kind: "server") do
      AtlasRails.capture_log(body_text: "inside request")
    end
    AtlasRails.flush

    batch = decode_batch_body(@calls[1][:body])
    log_event = batch[:events].find { |event| event[:signalType] == "log_record" }
    span_event = batch[:events].find { |event| event[:signalType] == "trace_span" }

    assert_equal "inside request", log_event[:bodyText]
    assert_equal "orders.create", span_event[:operationName]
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
