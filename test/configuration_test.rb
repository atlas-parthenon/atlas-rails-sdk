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

  def test_reads_browser_rum_env_contract
    config = AtlasRails::Configuration.from_env(
      {
        "ATLAS_SERVICE_NAME" => "checkout-api",
        "ATLAS_BROWSER_RUM_ENABLED" => "true",
        "ATLAS_BROWSER_RUM_PUBLIC_KEY" => "rum_pk_123",
        "ATLAS_BROWSER_RUM_GATEWAY_URL" => "https://atlas.test",
        "ATLAS_BROWSER_RUM_SAMPLE_RATE" => "25.5",
        "ATLAS_BROWSER_RUM_REPLAY_ENABLED" => "true",
        "ATLAS_BROWSER_RUM_REPLAY_SAMPLE_RATE" => "10",
        "ATLAS_BROWSER_RUM_MASK_SELECTORS" => ".email, [data-private]",
        "ATLAS_BROWSER_RUM_BLOCK_SELECTORS" => ".payment",
        "ATLAS_BROWSER_RUM_IGNORE_SELECTORS" => ".atlas-ignore, .debug"
      },
      rails_env: "test"
    )

    assert config.browser_rum_enabled?
    assert_equal "rum_pk_123", config.browser_rum_public_key
    assert_equal "https://atlas.test", config.browser_rum_gateway_url
    assert_equal 25.5, config.browser_rum_sample_rate
    assert config.browser_rum_replay_enabled
    assert_equal 10.0, config.browser_rum_replay_sample_rate
    assert_equal [".email", "[data-private]"], config.browser_rum_mask_selectors
    assert_equal [".payment"], config.browser_rum_block_selectors
    assert_equal [".atlas-ignore", ".debug"], config.browser_rum_ignore_selectors
    assert_equal "test", config.deployment_environment
    assert config.browser_rum_configured?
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

  def test_bounds_browser_rum_sample_rates
    config = AtlasRails::Configuration.from_env(
      {
        "ATLAS_BROWSER_RUM_SAMPLE_RATE" => "200",
        "ATLAS_BROWSER_RUM_REPLAY_SAMPLE_RATE" => "-10"
      }
    )

    assert_equal 100, config.browser_rum_sample_rate
    assert_equal 0, config.browser_rum_replay_sample_rate
  end

  def test_direct_browser_rum_setters_normalize_values
    config = AtlasRails::Configuration.new
    config.exception_monitoring_enabled = "false"
    config.browser_rum_enabled = "true"
    config.browser_rum_replay_enabled = "true"

    refute config.exception_monitoring_enabled?
    assert config.browser_rum_enabled?
    assert config.browser_rum_replay_enabled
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

  def test_validate_ignores_browser_rum_configuration
    config = AtlasRails::Configuration.new(
      browser_rum_enabled: true,
      browser_rum_public_key: "rum_pk_123",
      browser_rum_gateway_url: "https://atlas.test",
      service_name: "checkout-api"
    )

    error = assert_raises(ArgumentError) do
      config.validate!
    end

    assert_includes error.message, "ATLAS_DSN or ATLAS_COLLECTOR_URL"
    assert config.browser_rum_configured?
  end

  def test_browser_rum_missing_configuration_is_separate_from_exception_validation
    config = AtlasRails::Configuration.new(
      browser_rum_enabled: true,
      dsn: "https://installation:secret@gateway.test/api/ingest/exceptions",
      service_name: "checkout-api"
    )

    assert config.configured?
    assert_equal ["ATLAS_BROWSER_RUM_PUBLIC_KEY", "ATLAS_BROWSER_RUM_GATEWAY_URL"], config.browser_rum_missing_configuration
    refute config.browser_rum_configured?
  end

  def test_browser_rum_requires_gateway_url_to_be_configured
    config = AtlasRails::Configuration.new(
      browser_rum_enabled: true,
      browser_rum_public_key: "rum_pk_123",
      service_name: "checkout-api"
    )

    assert_equal ["ATLAS_BROWSER_RUM_GATEWAY_URL"], config.browser_rum_missing_configuration
    refute config.browser_rum_configured?
  end

  def test_exception_monitoring_can_be_disabled_independently
    config = AtlasRails::Configuration.new(
      exception_monitoring_enabled: false,
      browser_rum_enabled: true,
      browser_rum_public_key: "rum_pk_123",
      browser_rum_gateway_url: "https://atlas.test",
      service_name: "checkout-api"
    )

    refute config.exception_monitoring_enabled?
    assert config.browser_rum_configured?
    assert_same config, config.validate!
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

  def test_browser_rum_service_context_excludes_transport_credentials
    config = AtlasRails::Configuration.new(
      dsn: "https://installation:secret@gateway.test/api/ingest/exceptions",
      service_name: "checkout-api",
      service_namespace: "commerce",
      deployment_environment: "test",
      release: "2026.05.03",
      commit_sha: "abc123"
    )

    assert_equal(
      {
        "name" => "checkout-api",
        "namespace" => "commerce",
        "environment" => "test",
        "release" => "2026.05.03",
        "commitSha" => "abc123"
      },
      config.browser_rum_service_context
    )
    refute config.browser_rum_service_context.to_s.include?("secret")
    refute config.browser_rum_service_context.to_s.include?("ATLAS_DSN")
  end
end
