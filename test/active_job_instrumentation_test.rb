require "json"
require "test_helper"

class AtlasRailsActiveJobInstrumentationTest < Minitest::Test
  FakeJob = Struct.new(:atlas_traceparent, :executions, :job_id, :priority, :queue_name, keyword_init: true) do
    def serialize
      {}
    end

    def deserialize(job_data)
      @deserialized_payload = job_data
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

  def test_job_extensions_serialize_and_restore_traceparent
    context = AtlasRails::SpanContext.new(
      trace_flags: "01",
      trace_id: AtlasRails.create_trace_id,
      span_id: AtlasRails.create_span_id
    )
    job_class = Class.new(FakeJob) do
      prepend AtlasRails::ActiveJobInstrumentation::JobExtensions

      def self.name
        "SyncOrderJob"
      end
    end
    payload = nil
    restored_job = job_class.new

    AtlasRails::Tracing.with_active_span_context(
      AtlasRails::ActiveSpanContext.new(
        operation_name: "orders#create",
        span_id: context.span_id,
        trace_flags: context.trace_flags,
        trace_id: context.trace_id
      )
    ) do
      payload = job_class.new.serialize
    end

    restored_job.deserialize(payload)

    assert_equal AtlasRails.format_traceparent(context), payload["atlas_traceparent"]
    assert_equal payload["atlas_traceparent"], restored_job.atlas_traceparent
  end

  def test_active_job_wrapper_emits_consumer_span_and_correlates_nested_logs
    job = build_job

    AtlasRails::ActiveJobInstrumentation.with_span(job) do
      AtlasRails.capture_log(body_text: "inside job")
    end
    AtlasRails.flush

    batch = decode_batch_body(@calls[1][:body])
    log_event = batch[:events].find { |event| event[:signalType] == "log_record" }
    span_event = batch[:events].find { |event| event[:signalType] == "trace_span" }

    assert_equal "SyncOrderJob#perform", span_event[:operationName]
    assert_equal "consumer", span_event[:spanKind]
    assert_equal "inside job", log_event[:bodyText]
    assert_equal "critical", span_event[:eventAttrs][:queue_name]
    assert_equal span_event[:traceId], log_event[:traceId]
    assert_equal span_event[:spanId], log_event[:spanId]
  end

  def test_active_job_wrapper_captures_unhandled_exceptions
    job = build_job

    error =
      assert_raises(StandardError) do
        AtlasRails::ActiveJobInstrumentation.with_span(job) do
          raise StandardError, "job failed"
        end
      end

    assert_equal "job failed", error.message

    batch = decode_batch_body(@calls[1][:body])
    exception_event = batch[:events].find { |event| event[:signalType] == "log_record" }
    span_event = batch[:events].find { |event| event[:signalType] == "trace_span" }

    assert_equal "SyncOrderJob#perform", span_event[:operationName]
    assert_equal "error", span_event[:statusCode]
    assert_equal "StandardError", span_event[:exceptionType]
    assert_equal "StandardError", exception_event[:exceptionType]
    assert_equal span_event[:traceId], exception_event[:traceId]
    assert_equal span_event[:spanId], exception_event[:spanId]
  end

  private

  def build_job
    Class.new(FakeJob) do
      def self.name
        "SyncOrderJob"
      end
    end.new(
      executions: 2,
      job_id: "job_123",
      priority: 5,
      queue_name: "critical"
    )
  end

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
