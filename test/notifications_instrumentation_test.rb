require "json"
require "ostruct"
require "test_helper"

class AtlasRailsNotificationsInstrumentationTest < Minitest::Test
  class FakeJob
    attr_reader :executions, :job_id, :priority, :provider_job_id, :queue_name, :scheduled_at

    def self.name
      "SyncOrderJob"
    end

    def self.queue_adapter
      OpenStruct.new(class: OpenStruct.new(name: "InlineAdapter"))
    end

    def initialize
      @executions = 1
      @job_id = "job_123"
      @priority = 10
      @provider_job_id = "provider_123"
      @queue_name = "default"
      @scheduled_at = Time.utc(2026, 4, 22, 12, 0, 0)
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

  def test_render_and_sql_notifications_emit_internal_spans
    AtlasRails.with_span(operation_name: "orders#create", span_kind: "server") do
      ActiveSupport::Notifications.instrument(
        "render_template.action_view",
        identifier: "/app/views/orders/show.html.erb",
        layout: "/app/views/layouts/application.html.erb"
      ) do
      end

      ActiveSupport::Notifications.instrument(
        "sql.active_record",
        connection: OpenStruct.new(adapter_name: "PostgreSQL"),
        name: "Order Load",
        sql: "SELECT * FROM orders WHERE id = 1"
      ) do
      end
    end
    AtlasRails.flush

    batch = decode_batch_body(@calls[1][:body])
    render_span = batch[:events].find { |event| event[:signalType] == "trace_span" && event[:operationName] == "render_template.action_view" }
    sql_span = batch[:events].find { |event| event[:signalType] == "trace_span" && event[:operationName] == "Order Load" }

    assert_equal "/app/views/orders/show.html.erb", render_span[:eventAttrs][:identifier]
    assert_equal "/app/views/layouts/application.html.erb", render_span[:eventAttrs][:layout]
    assert_equal "SELECT * FROM orders WHERE id = 1", sql_span[:bodyText]
    assert_equal "SELECT", sql_span[:dbOperation]
    assert_equal "postgresql", sql_span[:dbSystem]
  end

  def test_sql_notifications_skip_schema_and_cached_queries
    ActiveSupport::Notifications.instrument("sql.active_record", name: "SCHEMA", sql: "SELECT 1") do
    end
    ActiveSupport::Notifications.instrument("sql.active_record", cached: true, name: "Order Load", sql: "SELECT 1") do
    end
    AtlasRails.flush

    assert_empty @calls
  end

  def test_enqueue_notifications_emit_producer_spans
    AtlasRails.with_span(operation_name: "orders#create", span_kind: "server") do
      ActiveSupport::Notifications.instrument("enqueue.active_job", job: FakeJob.new) do
      end
    end
    AtlasRails.flush

    batch = decode_batch_body(@calls[1][:body])
    enqueue_span = batch[:events].find { |event| event[:signalType] == "trace_span" && event[:operationName] == "SyncOrderJob#enqueue" }

    assert_equal "producer", enqueue_span[:spanKind]
    assert_equal "default", enqueue_span[:eventAttrs][:queue_name]
    assert_equal "provider_123", enqueue_span[:eventAttrs][:provider_job_id]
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
