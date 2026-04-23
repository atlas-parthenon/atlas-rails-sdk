require "json"
require "test_helper"

class AtlasRailsSidekiqInstrumentationTest < Minitest::Test
  class FakeChain
    attr_reader :entries

    def initialize
      @entries = []
    end

    def add(entry)
      @entries << entry
    end
  end

  class FakeSidekiqConfig
    attr_reader :client_chain, :server_chain

    def client_middleware
      @client_chain ||= FakeChain.new
      yield @client_chain
    end

    def server_middleware
      @server_chain ||= FakeChain.new
      yield @server_chain
    end
  end

  class FakeSidekiq
    class << self
      attr_reader :client_config, :server_config

      def configure_client
        @client_config ||= FakeSidekiqConfig.new
        yield @client_config
      end

      def configure_server
        @server_config ||= FakeSidekiqConfig.new
        yield @server_config
      end
    end
  end

  def setup
    AtlasRails.reset!
    AtlasRails::SidekiqInstrumentation.reset!
    @calls = []
    @sidekiq_previously_defined = Object.const_defined?(:Sidekiq)
    @previous_sidekiq = Object.const_get(:Sidekiq) if @sidekiq_previously_defined
    Object.send(:remove_const, :Sidekiq) if @sidekiq_previously_defined
    Object.const_set(:Sidekiq, FakeSidekiq)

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
    AtlasRails::SidekiqInstrumentation.reset!
    Object.send(:remove_const, :Sidekiq) if Object.const_defined?(:Sidekiq)
    Object.const_set(:Sidekiq, @previous_sidekiq) if @sidekiq_previously_defined
  end

  def test_install_registers_client_and_server_middlewares
    AtlasRails::SidekiqInstrumentation.install!

    assert_includes Sidekiq.client_config.client_chain.entries, AtlasRails::SidekiqInstrumentation::ClientMiddleware
    assert_includes Sidekiq.server_config.client_chain.entries, AtlasRails::SidekiqInstrumentation::ClientMiddleware
    assert_includes Sidekiq.server_config.server_chain.entries, AtlasRails::SidekiqInstrumentation::ServerMiddleware
  end

  def test_sidekiq_middlewares_emit_enqueue_and_perform_spans
    job = {
      "class" => "SyncOrderWorker",
      "jid" => "jid_123",
      "queue" => "critical",
      "retry" => true
    }
    worker = Class.new do
      def self.name
        "SyncOrderWorker"
      end
    end.new

    AtlasRails.with_span(operation_name: "orders#create", span_kind: "server") do
      AtlasRails::SidekiqInstrumentation::ClientMiddleware.new.call(nil, job, "critical", nil) do
        AtlasRails::SidekiqInstrumentation::ServerMiddleware.new.call(worker, job, "critical") do
          AtlasRails.capture_log(body_text: "inside worker")
        end
      end
    end
    AtlasRails.flush

    batch = decode_batch_body(@calls[1][:body])
    enqueue_span =
      batch[:events].find do |event|
        event[:signalType] == "trace_span" && event[:operationName] == "SyncOrderWorker#enqueue"
      end
    perform_span =
      batch[:events].find do |event|
        event[:signalType] == "trace_span" && event[:operationName] == "SyncOrderWorker#perform"
      end
    log_event =
      batch[:events].find do |event|
        event[:signalType] == "log_record" && event[:bodyText] == "inside worker"
      end

    assert_equal "producer", enqueue_span[:spanKind]
    assert_equal "consumer", perform_span[:spanKind]
    assert_equal "critical", enqueue_span[:eventAttrs][:queue_name]
    assert_equal true, enqueue_span[:eventAttrs][:retry]
    assert_equal enqueue_span[:traceId], perform_span[:traceId]
    assert_equal perform_span[:traceId], log_event[:traceId]
    assert_equal perform_span[:spanId], log_event[:spanId]
  end

  def test_sidekiq_middlewares_skip_active_job_wrappers
    job = {
      "class" => "ActiveJob::QueueAdapters::SidekiqAdapter::JobWrapper",
      "jid" => "jid_123",
      "queue" => "critical",
      "wrapped" => "SyncOrderJob"
    }

    AtlasRails::SidekiqInstrumentation::ClientMiddleware.new.call(nil, job, "critical", nil) do
      AtlasRails::SidekiqInstrumentation::ServerMiddleware.new.call(nil, job, "critical") do
        AtlasRails.capture_log(body_text: "inside job wrapper")
      end
    end
    AtlasRails.flush

    batch = decode_batch_body(@calls[1][:body])
    span_events = batch[:events].select { |event| event[:signalType] == "trace_span" }

    assert_empty span_events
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
