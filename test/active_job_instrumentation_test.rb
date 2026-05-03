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
    envelope = AtlasRails.client.queue.to_a.first
    attributes = envelope.fetch("attributes")
    assert_equal "RuntimeError", envelope.fetch("type")
    assert_equal "SyncOrderJob", attributes.fetch("job.class")
    assert_equal "job_123", attributes.fetch("job.id")
    assert_equal "critical", attributes.fetch("job.queue")
    assert_equal 2, attributes.fetch("job.executions")
    assert_equal 5, attributes.fetch("job.priority")
    assert_equal "smoke-123", attributes.fetch("atlas.smoke_id")
    assert_equal "rails-smoke-123-job", envelope.fetch("eventId")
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
