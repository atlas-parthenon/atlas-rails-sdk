require "json"
require "test_helper"

class AtlasRailsClientTest < Minitest::Test
  def setup
    @calls = []
    @client = AtlasRails::Client.new(
      base_url: "http://atlas.test",
      http_adapter: method(:fake_http_adapter),
      installation_id: "inst_123",
      installation_secret: "atlas_sec_live",
      service_name: "checkout-api"
    )
  end

  def test_flush_exchanges_installation_secret_for_lease_and_uploads_gzip_batch
    @client.capture_log(body_text: "started checkout")
    @client.capture_exception(
      StandardError.new("payment timeout"),
      http_method: "POST",
      http_route: "/checkout"
    )
    @client.flush

    assert_equal 2, @calls.length
    assert_equal "http://atlas.test/api/ingest/session", @calls[0][:url]
    assert_equal "http://atlas.test/custom-ingest", @calls[1][:url]

    batch = decode_batch_body(@calls[1][:body])

    assert_equal "inst_123", batch[:installationId]
    assert_equal "atlas_lease_live", batch[:leaseToken]
    assert_equal 1, batch[:sequence]
    assert_equal 2, batch[:events].length
    assert_equal "rails", batch[:events][0][:resourceAttrs][:framework]
    assert_equal "StandardError", batch[:events][1][:exceptionType]
    assert_equal(
      AtlasRails::Hashing.create_ingest_batch_hash(
        {
          compression: "gzip",
          events: batch[:events],
          installationId: "inst_123",
          sentAt: batch[:sentAt],
          sequence: 1
        }
      ),
      batch[:batchHash]
    )
  end

  def test_multiple_flushes_chain_sequence_numbers_and_previous_batch_hashes
    client = AtlasRails::Client.new(
      base_url: "http://atlas.test",
      http_adapter: method(:fake_http_adapter_single_event),
      installation_id: "inst_456",
      installation_secret: "atlas_sec_live",
      max_batch_events: 1,
      service_name: "checkout-api"
    )

    client.capture_log(body_text: "one")
    client.instance_variable_get(:@scheduled_flush_thread)&.join
    client.capture_log(body_text: "two")
    client.instance_variable_get(:@scheduled_flush_thread)&.join
    client.flush

    assert_equal 3, @calls.length
    first_batch = decode_batch_body(@calls[1][:body])
    second_batch = decode_batch_body(@calls[2][:body])

    assert_equal 1, first_batch[:sequence]
    assert_equal 2, second_batch[:sequence]
    assert_equal first_batch[:batchHash], second_batch[:prevBatchHash]
  end

  def test_shutdown_flushes_pending_events
    batch_count = 0
    client = AtlasRails::Client.new(
      base_url: "http://atlas.test",
      http_adapter: lambda do |url:, body:, headers:, timeout_ms:|
        if url.end_with?("/api/ingest/session")
          {
            body: JSON.generate(
              batch: {
                compression: "gzip",
                flushIntervalMs: 5_000,
                maxBytes: 262_144,
                maxEvents: 200
              },
              expiresAt: "2999-01-01T00:00:00.000Z",
              highestContiguousSequence: 0,
              ingestUrl: "http://atlas.test/api/ingest/batches",
              leaseToken: "atlas_lease_live",
              sampling: {
                defaultRate: 1
              }
            ),
            status: 200
          }
        else
          batch_count += 1
          {
            body: JSON.generate(
              accepted: true,
              highestContiguousSequence: batch_count,
              insertedEvents: 1,
              insertedMetrics: 0,
              sequence: batch_count
            ),
            status: 200
          }
        end
      end,
      installation_id: "inst_789",
      installation_secret: "atlas_sec_live",
      service_name: "checkout-api"
    )

    client.capture_log(body_text: "pending")
    client.shutdown

    assert_equal 1, batch_count
  end

  def test_capture_exception_does_not_raise_when_background_flush_fails
    client = AtlasRails::Client.new(
      base_url: "http://atlas.test",
      http_adapter: lambda do |url:, body:, headers:, timeout_ms:|
        if url.end_with?("/api/ingest/session")
          {
            body: JSON.generate(
              batch: {
                compression: "gzip",
                flushIntervalMs: 5_000,
                maxBytes: 262_144,
                maxEvents: 200
              },
              expiresAt: "2999-01-01T00:00:00.000Z",
              highestContiguousSequence: 0,
              ingestUrl: "http://atlas.test/api/ingest/batches",
              leaseToken: "atlas_lease_live",
              sampling: {
                defaultRate: 1
              }
            ),
            status: 200
          }
        else
          raise StandardError, "Atlas request timed out after 5000ms"
        end
      end,
      installation_id: "inst_789",
      installation_secret: "atlas_sec_live",
      service_name: "checkout-api"
    )

    assert_nil client.capture_exception(StandardError.new("payment timeout"))

    flush_thread = client.instance_variable_get(:@scheduled_flush_thread)
    flush_thread&.join

    assert_equal 1, client.send(:queue_size)
  end

  def test_queue_threshold_flushes_in_background_without_raising
    client = AtlasRails::Client.new(
      base_url: "http://atlas.test",
      http_adapter: lambda do |url:, body:, headers:, timeout_ms:|
        if url.end_with?("/api/ingest/session")
          {
            body: JSON.generate(
              batch: {
                compression: "gzip",
                flushIntervalMs: 5_000,
                maxBytes: 262_144,
                maxEvents: 1
              },
              expiresAt: "2999-01-01T00:00:00.000Z",
              highestContiguousSequence: 0,
              ingestUrl: "http://atlas.test/api/ingest/batches",
              leaseToken: "atlas_lease_live",
              sampling: {
                defaultRate: 1
              }
            ),
            status: 200
          }
        else
          raise StandardError, "Sequence already exists with a different batch hash"
        end
      end,
      installation_id: "inst_789",
      installation_secret: "atlas_sec_live",
      max_batch_events: 1,
      service_name: "checkout-api"
    )

    assert_nil client.capture_log(body_text: "threshold event")

    flush_thread = client.instance_variable_get(:@scheduled_flush_thread)
    flush_thread&.join

    assert_equal 1, client.send(:queue_size)
  end

  def test_sequence_conflicts_retry_until_a_new_chain_head_is_available
    session_responses = [
      {
        batch: {
          compression: "gzip",
          flushIntervalMs: 2_000,
          maxBytes: 262_144,
          maxEvents: 200
        },
        expiresAt: "2999-01-01T00:00:00.000Z",
        highestContiguousSequence: 0,
        ingestUrl: "http://atlas.test/api/ingest/batches",
        leaseToken: "atlas_lease_first",
        sampling: {
          defaultRate: 1
        }
      },
      {
        batch: {
          compression: "gzip",
          flushIntervalMs: 2_000,
          maxBytes: 262_144,
          maxEvents: 200
        },
        expiresAt: "2999-01-01T00:00:00.000Z",
        highestContiguousSequence: 7,
        ingestUrl: "http://atlas.test/api/ingest/batches",
        lastBatchHash: "sha256:head",
        leaseToken: "atlas_lease_second",
        sampling: {
          defaultRate: 1
        }
      },
      {
        batch: {
          compression: "gzip",
          flushIntervalMs: 2_000,
          maxBytes: 262_144,
          maxEvents: 200
        },
        expiresAt: "2999-01-01T00:00:00.000Z",
        highestContiguousSequence: 8,
        ingestUrl: "http://atlas.test/api/ingest/batches",
        lastBatchHash: "sha256:next-head",
        leaseToken: "atlas_lease_third",
        sampling: {
          defaultRate: 1
        }
      }
    ]
    attempted_sequences = []

    client = AtlasRails::Client.new(
      base_url: "http://atlas.test",
      http_adapter: lambda do |url:, body:, headers:, timeout_ms:|
        if url.end_with?("/api/ingest/session")
          session = session_responses.shift
          refute_nil session

          {
            body: JSON.generate(session),
            status: 200
          }
        else
          batch = decode_batch_body(body)
          attempted_sequences << batch[:sequence]

          if attempted_sequences.length < 3
            {
              body: JSON.generate(
                accepted: false,
                error: "Sequence already exists with a different batch hash",
                highestContiguousSequence: batch[:sequence],
                insertedEvents: 0,
                insertedMetrics: 0,
                sequence: batch[:sequence]
              ),
              status: 409
            }
          else
            {
              body: JSON.generate(
                accepted: true,
                decision: "accepted",
                highestContiguousSequence: batch[:sequence],
                insertedEvents: batch[:events].length,
                insertedMetrics: 0,
                sequence: batch[:sequence]
              ),
              status: 200
            }
          end
        end
      end,
      installation_id: "inst_retry",
      installation_secret: "atlas_sec_retry",
      service_name: "checkout-api"
    )

    client.capture_log(body_text: "retry me")
    client.flush

    assert_equal [1, 8, 9], attempted_sequences
  end

  def test_capture_metric_uses_same_batch_transport
    @client.capture_metric(
      metric_name: "shopify.request.duration",
      metric_unit: "ms",
      operation_name: "getProducts",
      point_attrs: {
        route: "/products"
      },
      value_double: 42.5
    )
    @client.flush

    batch = decode_batch_body(@calls[1][:body])
    first_event = batch[:events].first

    assert_equal "metric_point", first_event[:signalType]
    assert_equal "shopify.request.duration", first_event[:metricName]
    assert_equal 42.5, first_event[:valueDouble]
  end

  def test_with_span_propagates_active_context_to_nested_logs
    @client.with_span(operation_name: "checkout.request", span_kind: "server") do
      active = @client.active_span_context
      refute_nil active

      @client.capture_log(body_text: "inside span")
    end
    @client.flush

    batch = decode_batch_body(@calls[1][:body])
    log_event = batch[:events].find { |event| event[:signalType] == "log_record" }
    span_event = batch[:events].find { |event| event[:signalType] == "trace_span" }

    assert_equal "trace_span", span_event[:signalType]
    assert_equal "log_record", log_event[:signalType]
    assert_equal span_event[:traceId], log_event[:traceId]
    assert_equal span_event[:spanId], log_event[:spanId]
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
          decision: "accepted",
          highestContiguousSequence: batch[:sequence],
          insertedEvents: batch[:events].length,
          insertedMetrics: batch[:events].count { |event| event[:signalType] == "metric_point" },
          sequence: batch[:sequence]
        ),
        status: 200
      }
    end
  end

  def fake_http_adapter_single_event(url:, body:, headers:, timeout_ms:)
    return fake_http_adapter(url: url, body: body, headers: headers, timeout_ms: timeout_ms) if url.end_with?("/api/ingest/session")

    @calls << {
      body: body,
      headers: headers,
      timeout_ms: timeout_ms,
      url: url
    }
    batch = decode_batch_body(body)

    {
      body: JSON.generate(
        accepted: true,
        decision: "accepted",
        highestContiguousSequence: batch[:sequence],
        insertedEvents: batch[:events].length,
        insertedMetrics: 0,
        sequence: batch[:sequence]
      ),
      status: 200
    }
  end

  def decode_batch_body(body)
    JSON.parse(Zlib::GzipReader.new(StringIO.new(body)).read, symbolize_names: true)
  end
end
