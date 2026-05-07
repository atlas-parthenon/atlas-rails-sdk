require "test_helper"

class ConfigurationTest < Minitest::Test
  def test_reads_env_contract
    config = AtlasRails::Configuration.from_env(
      {
        "ATLAS_COLLECTOR_URL" => "http://collector.test",
        "ATLAS_DSN" => "https://installation:secret@gateway.test/api/ingest/exceptions",
        "ATLAS_SERVICE_NAME" => "checkout-api",
        "ATLAS_SERVICE_NAMESPACE" => "commerce",
        "ATLAS_DEPLOYMENT_ENVIRONMENT" => "staging",
        "ATLAS_RELEASE_VERSION" => "2026.05.03",
        "ATLAS_COMMIT_SHA" => "abc123",
        "ATLAS_SDK_ENABLED" => "true",
        "ATLAS_TIMEOUT_MS" => "2500",
        "ATLAS_MAX_QUEUE_SIZE" => "25"
      }
    )

    assert_equal "http://collector.test", config.collector_url
    assert_equal "https://installation:secret@gateway.test/api/ingest/exceptions", config.dsn
    assert_equal "checkout-api", config.service_name
    assert_equal "commerce", config.service_namespace
    assert_equal "staging", config.deployment_environment
    assert_equal "2026.05.03", config.release
    assert_equal "abc123", config.commit_sha
    assert_equal 2500, config.timeout_ms
    assert_equal 25, config.max_queue_size
    assert config.enabled?
  end

  def test_defaults_queue_timeout_and_disabled_flag
    config = AtlasRails::Configuration.from_env(
      {
        "ATLAS_SERVICE_NAME" => "checkout-api",
        "ATLAS_SDK_ENABLED" => "0"
      }
    )

    assert_nil config.collector_url
    assert_nil config.dsn
    assert_equal 5_000, config.timeout_ms
    assert_equal 100, config.max_queue_size
    refute config.enabled?
  end

  def test_bounds_queue_and_timeout_env_values
    config = AtlasRails::Configuration.from_env(
      {
        "ATLAS_SERVICE_NAME" => "checkout-api",
        "ATLAS_TIMEOUT_MS" => "1",
        "ATLAS_MAX_QUEUE_SIZE" => "20000"
      }
    )

    assert_equal 100, config.timeout_ms
    assert_equal 10_000, config.max_queue_size
  end

  def test_release_falls_back_to_app_version
    config = AtlasRails::Configuration.from_env(
      {
        "ATLAS_SERVICE_NAME" => "checkout-api",
        "APP_VERSION" => "2026.05.05"
      }
    )

    assert_equal "2026.05.05", config.release
  end

  def test_validate_requires_service_name_when_enabled
    error = assert_raises(ArgumentError) do
      AtlasRails::Configuration.new.validate!
    end

    assert_includes error.message, "ATLAS_SERVICE_NAME"
    assert_includes error.message, "ATLAS_DSN or ATLAS_COLLECTOR_URL"
  end

  def test_validate_accepts_direct_dsn_configuration
    config = AtlasRails::Configuration.new(
      dsn: "https://installation:secret@gateway.test/api/ingest/exceptions",
      service_name: "checkout-api"
    )

    assert config.configured?
    assert_same config, config.validate!
  end

  def test_service_context_uses_collector_envelope_keys
    context = configuration(
      service_namespace: "commerce",
      release: "2026.05.03",
      commit_sha: "abc123"
    ).service_context

    assert_equal(
      {
        "name" => "checkout-api",
        "namespace" => "commerce",
        "environment" => "test",
        "release" => "2026.05.03",
        "commitSha" => "abc123"
      },
      context
    )
  end
end
