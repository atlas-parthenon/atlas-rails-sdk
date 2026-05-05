require "test_helper"

class ActiveJobInstrumentationTest < Minitest::Test
  FakeJob = Struct.new(:executions, :job_id, :priority, :queue_name) do
    def self.name
      "SyncOrderJob"
    end

    def atlas_exception_attributes
      {
        "atlas.smoke_id" => "smoke-123"
      }
    end

    def atlas_exception_event_id
      "rails-smoke-123-job"
    end
  end

  def setup
    AtlasRails.reset!
    @collector = FakeCollector.new
    AtlasRails.configuration = configuration(http_adapter: @collector)
  end

  def teardown
    AtlasRails.reset!
  end

  def test_install_registers_perform_callback
    base = Class.new do
      class << self
        attr_reader :perform_callback

        def around_perform(&block)
          @perform_callback = block
        end
      end
    end

    AtlasRails::ActiveJobInstrumentation.install!(base)

    refute_nil base.perform_callback
  end

  def test_captures_perform_exception_with_job_metadata_and_reraises
    job = FakeJob.new(2, "job_123", 5, "critical")

    error = assert_raises(RuntimeError) do
      AtlasRails::ActiveJobInstrumentation.with_exception_capture(job) do
        raise RuntimeError, "job failed"
      end
    end

    assert_equal "job failed", error.message
    envelope = collector_exceptions(@collector).first
    attributes = envelope.fetch("attributes")
    assert_equal "RuntimeError", envelope.fetch("type")
    assert_equal "SyncOrderJob", attributes.fetch("job.class")
    assert_equal "job_123", attributes.fetch("job.id")
    assert_equal "critical", attributes.fetch("job.queue")
    assert_equal 2, attributes.fetch("job.executions")
    assert_equal 5, attributes.fetch("job.priority")
    assert_equal "SyncOrderJob", attributes.fetch("transaction")
    assert_equal false, attributes.fetch("handled")
    assert_equal "active_job", attributes.fetch("mechanism").fetch("type")
    assert_equal false, attributes.fetch("mechanism").fetch("handled")
    assert_equal "SyncOrderJob", attributes.fetch("job").fetch("class")
    assert_equal "critical", attributes.fetch("job").fetch("queue")
    assert_equal 2, attributes.fetch("job").fetch("executions")
    assert_equal "ruby", attributes.fetch("contexts").fetch("runtime").fetch("name")
    assert_equal "atlas.ruby.rails", attributes.fetch("sdk").fetch("name")
    assert_equal "smoke-123", attributes.fetch("atlas.smoke_id")
    assert_equal "rails-smoke-123-job", envelope.fetch("eventId")
    assert_empty AtlasRails.client.queue.to_a
    assert_equal ["http://127.0.0.1:4319/v1/exceptions", "http://127.0.0.1:4319/v1/flush"], @collector.calls.map { |call| call.fetch(:url) }
  end

  def test_auto_capture_preserves_integration_semantics_over_custom_attributes
    job_class = Class.new(FakeJob) do
      def atlas_exception_attributes
        {
          "handled" => true,
          "mechanism" => { "type" => "manual", "handled" => true },
          "transaction" => "custom",
          "job" => { "class" => "CustomJob" }
        }
      end
    end
    job = job_class.new(2, "job_123", 5, "critical")

    assert_raises(RuntimeError) do
      AtlasRails::ActiveJobInstrumentation.with_exception_capture(job) do
        raise RuntimeError, "job failed"
      end
    end

    attributes = collector_exceptions(@collector).first.fetch("attributes")
    assert_equal false, attributes.fetch("handled")
    assert_equal "active_job", attributes.fetch("mechanism").fetch("type")
    assert_equal false, attributes.fetch("mechanism").fetch("handled")
    assert_equal "SyncOrderJob", attributes.fetch("transaction")
    assert_equal "SyncOrderJob", attributes.fetch("job").fetch("class")
  end

  def test_capture_failures_do_not_replace_job_exception
    AtlasRails.configuration = configuration(max_queue_size: 0, http_adapter: @collector)
    job = FakeJob.new(1, "job_123", nil, "default")

    error = assert_raises(RuntimeError) do
      AtlasRails::ActiveJobInstrumentation.with_exception_capture(job) do
        raise RuntimeError, "job failed"
      end
    end

    assert_equal "job failed", error.message
  end

  def test_inert_when_disabled
    AtlasRails.configuration = configuration(enabled: false, http_adapter: @collector)
    job = FakeJob.new(1, "job_123", nil, "default")

    assert_raises(RuntimeError) do
      AtlasRails::ActiveJobInstrumentation.with_exception_capture(job) do
        raise RuntimeError, "job failed"
      end
    end

    assert_empty AtlasRails.client.queue.to_a
  end
end
