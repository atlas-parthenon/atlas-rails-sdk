require "json"
require "test_helper"

class AtlasRailsTransportTest < Minitest::Test
  def create_batch
    {
      batchHash: "sha256:batch",
      compression: "gzip",
      events: [
        {
          bodyText: "hello",
          eventAttrs: {},
          occurredAt: "2026-04-20T00:00:00.000Z",
          resourceAttrs: {},
          scopeAttrs: {},
          serviceName: "checkout-api",
          signalType: "log_record"
        }
      ],
      installationId: "inst_live",
      leaseToken: "atlas_lease_live",
      sentAt: "2026-04-20T00:00:01.000Z",
      sequence: 1
    }
  end

  def test_sends_gzip_batches_and_reuses_custom_headers
    request_body = nil
    request_headers = nil
    transport = AtlasRails::Transport.new(
      base_url: "http://atlas.test/",
      headers: {
        "x-atlas-test" => "true"
      },
      http_adapter: lambda do |url:, body:, headers:, timeout_ms:|
        request_body = body
        request_headers = headers

        assert_equal "http://atlas.test/api/ingest/batches", url
        assert_equal 100, timeout_ms

        {
          body: JSON.generate(
            accepted: true,
            highestContiguousSequence: 1,
            insertedEvents: 1,
            insertedMetrics: 0,
            sequence: 1
          ),
          status: 200
        }
      end,
      timeout_ms: 100
    )

    response = transport.send_batch("http://atlas.test/api/ingest/batches", create_batch)
    decoded = JSON.parse(Zlib::GzipReader.new(StringIO.new(request_body)).read, symbolize_names: true)

    assert_equal true, response[:accepted]
    assert_equal "gzip", request_headers["content-encoding"]
    assert_equal "true", request_headers["x-atlas-test"]
    assert_equal "inst_live", decoded[:installationId]
  end

  def test_surfaces_api_errors_from_lease_creation
    transport = AtlasRails::Transport.new(
      base_url: "http://atlas.test",
      http_adapter: lambda do |url:, body:, headers:, timeout_ms:|
        assert_equal "http://atlas.test/api/ingest/session", url
        assert_includes body, "inst_live"
        assert_equal "application/json", headers["content-type"]
        assert_equal 5_000, timeout_ms

        {
          body: JSON.generate(error: "bad credentials"),
          status: 401
        }
      end
    )

    error = assert_raises(StandardError) do
      transport.create_lease_session(
        installation_id: "inst_live",
        installation_secret: "atlas_sec_live"
      )
    end

    assert_match(/bad credentials/, error.message)
  end
end
