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
      max_queue_size: 25
    )

    assert_equal "orders-api", config.service_name
    assert_equal "commerce", config.service_namespace
    assert_equal "test", config.deployment_environment
    assert_equal "2026.05.03", config.release
    assert_equal "abc123", config.commit_sha
    assert_equal 25, config.max_queue_size
  end

  def test_railtie_boots_rails_and_installs_exception_capture
    script = File.expand_path("support/rails_boot_smoke.rb", __dir__)
    stdout, stderr, status = Open3.capture3(RbConfig.ruby, script, chdir: File.expand_path("..", __dir__))

    assert status.success?, stderr

    result = JSON.parse(stdout)
    assert_equal "rails-integration", result.fetch("service_name")
    assert result.fetch("middleware_installed")
    assert_equal "controller failed", result.fetch("request_exception").fetch("message")
    assert_equal "job failed", result.fetch("job_exception").fetch("message")
    assert_equal "SmokeJob", result.fetch("job_exception").fetch("attributes").fetch("job.class")
  end
end
