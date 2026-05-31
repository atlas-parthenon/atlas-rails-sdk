require "open3"
require "rbconfig"
require "test_helper"

class RailtieTest < Minitest::Test
  def test_configuration_accepts_rails_bridge_values
    config = AtlasRails::Configuration.from_env(
      {
        "ATLAS_SERVICE_NAME" => "checkout-api"
      },
      rails_env: "test"
    ).apply!(
      service_name: "orders-api",
      service_namespace: "commerce",
      release: "2026.05.03",
      commit_sha: "abc123",
      browser_rum_enabled: true,
      browser_rum_public_key: "rum_pk_override",
      browser_rum_gateway_url: "https://atlas.test",
      browser_rum_sample_rate: 120,
      browser_rum_replay_enabled: "true",
      browser_rum_replay_sample_rate: "-1",
      browser_rum_mask_selectors: ".email, [data-private]",
      browser_rum_block_selectors: [".payment"],
      browser_rum_ignore_selectors: ".debug",
      max_queue_size: 25
    )

    assert_equal "orders-api", config.service_name
    assert_equal "commerce", config.service_namespace
    assert_equal "test", config.deployment_environment
    assert_equal "2026.05.03", config.release
    assert_equal "abc123", config.commit_sha
    assert config.browser_rum_enabled?
    assert_equal "rum_pk_override", config.browser_rum_public_key
    assert_equal "https://atlas.test", config.browser_rum_gateway_url
    assert_equal 100, config.browser_rum_sample_rate
    assert config.browser_rum_replay_enabled
    assert_equal 0, config.browser_rum_replay_sample_rate
    assert_equal [".email", "[data-private]"], config.browser_rum_mask_selectors
    assert_equal [".payment"], config.browser_rum_block_selectors
    assert_equal [".debug"], config.browser_rum_ignore_selectors
    assert_equal 25, config.max_queue_size
  end

  def test_railtie_boots_rails_and_installs_exception_capture
    script = File.expand_path("support/rails_boot_smoke.rb", __dir__)
    stdout, stderr, status = Open3.capture3(RbConfig.ruby, script, chdir: File.expand_path("..", __dir__))

    assert status.success?, stderr

    result = JSON.parse(stdout)
    assert_equal "rails-integration", result.fetch("service_name")
    assert result.fetch("middleware_installed")
    assert result.fetch("browser_rum_helper_installed")
    assert_equal "rum_pk_rails_boot", result.fetch("browser_rum_config").fetch("publicKey")
    assert_equal "https://atlas.test", result.fetch("browser_rum_config").fetch("gatewayUrl")
    assert_includes result.fetch("browser_rum_config_tag"), "type=\"application/json\""
    assert_equal "controller failed", result.fetch("request_exception").fetch("message")
    assert_equal "rails-boot-smoke-unhandled", result.fetch("request_exception").fetch("eventId")
    assert_equal "rails-boot-smoke", result.fetch("request_exception").fetch("attributes").fetch("atlas.smoke_id")
    assert_equal "job failed", result.fetch("job_exception").fetch("message")
    assert_equal "rails-boot-smoke-active-job", result.fetch("job_exception").fetch("eventId")
    assert_equal "SmokeJob", result.fetch("job_exception").fetch("attributes").fetch("job.class")
  end

  def test_smoke_runner_exercises_all_fixture_paths_without_collector
    stdout, stderr, status = Open3.capture3(
      {
        "ATLAS_SERVICE_NAME" => "fixture",
        "ATLAS_DSN" => "https://installation_123:ats_secret@gateway.test/api/ingest/exceptions",
        "ATLAS_RAILS_SMOKE_SKIP_FLUSH" => "true"
      },
      RbConfig.ruby,
      "bin/rails-smoke",
      "--smoke-id=local-smoke",
      chdir: File.expand_path("..", __dir__)
    )

    assert status.success?, stderr

    result = JSON.parse(stdout)
    assert_equal "local-smoke", result.fetch("smoke_id")
    assert_equal(
      ["rails-smoke-local-smoke-unhandled", "rails-smoke-local-smoke-handled", "rails-smoke-local-smoke-active-job"],
      result.fetch("queued_event_ids")
    )
    assert_equal ["unhandled", "handled", "active_job"], result.fetch("queued_scenarios")
    assert_equal "Atlas Rails unhandled smoke local-smoke", result.fetch("results").fetch("unhandled").fetch("message")
    assert_equal 202, result.fetch("results").fetch("handled").fetch("status")
    assert_equal 202, result.fetch("results").fetch("active_job").fetch("status")
    assert_equal false, result.fetch("results").fetch("browser_rum_config").fetch("configured")
    assert_equal false, result.fetch("results").fetch("browser_rum_config").fetch("contains_dsn")
  end

  def test_smoke_runner_renders_browser_rum_config_without_exception_credentials
    stdout, stderr, status = Open3.capture3(
      {
        "ATLAS_SERVICE_NAME" => "fixture",
        "ATLAS_DSN" => "https://installation_123:ats_secret@gateway.test/api/ingest/exceptions",
        "ATLAS_RAILS_SMOKE_SKIP_FLUSH" => "true",
        "ATLAS_BROWSER_RUM_ENABLED" => "true",
        "ATLAS_BROWSER_RUM_PUBLIC_KEY" => "rum_pk_smoke",
        "ATLAS_BROWSER_RUM_GATEWAY_URL" => "https://atlas.example.com"
      },
      RbConfig.ruby,
      "bin/rails-smoke",
      "--smoke-id=local-rum-config-smoke",
      chdir: File.expand_path("..", __dir__)
    )

    assert status.success?, stderr

    result = JSON.parse(stdout)
    config = result.fetch("results").fetch("browser_rum_config").fetch("config")
    assert result.fetch("results").fetch("browser_rum_config").fetch("configured")
    assert_equal false, result.fetch("results").fetch("browser_rum_config").fetch("contains_dsn")
    assert_equal "rum_pk_smoke", config.fetch("publicKey")
    refute config.to_s.include?("ats_secret")
    refute config.to_s.include?("ATLAS_DSN")
  end
end
