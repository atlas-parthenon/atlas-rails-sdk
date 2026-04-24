require "test_helper"

class AtlasRailsConfigurationTest < Minitest::Test
  def test_from_env_reads_shared_atlas_environment_variables
    configuration = AtlasRails::Configuration.from_env(
      {
        "ATLAS_COLLECTOR_URL" => " http://127.0.0.1:4319 ",
        "ATLAS_COMMIT_SHA" => "abc123",
        "ATLAS_DEPLOYMENT_ENVIRONMENT" => " production ",
        "ATLAS_RELEASE_VERSION" => "2026.04.22",
        "ATLAS_REPO" => "atlas-parthenon/atlas",
        "ATLAS_SERVICE_NAME" => " rails-api ",
        "ATLAS_SERVICE_NAMESPACE" => "spacetagram",
        "ATLAS_SERVICE_VERSION" => "1.2.3"
      }
    )

    assert configuration.configured?
    assert_equal "http://127.0.0.1:4319", configuration.collector_url
    assert_equal "rails-api", configuration.service_name
    assert_equal "production", configuration.deployment_environment
    assert_equal "abc123", configuration.commit_sha
    assert_equal "1.2.3", configuration.service_version
    assert_equal({ framework: "rails" }, configuration.resource_attrs)
  end

  def test_from_env_merges_default_resource_attrs_with_overrides
    configuration = AtlasRails::Configuration.from_env(
      {
        "ATLAS_COLLECTOR_URL" => "http://127.0.0.1:4319",
        "ATLAS_SERVICE_NAME" => "rails-api"
      },
      {
        resource_attrs: {
          component: "checkout"
        }
      }
    )

    assert_equal(
      {
        component: "checkout",
        framework: "rails"
      },
      configuration.resource_attrs
    )
  end

  def test_to_client_options_preserves_default_framework_attr_after_direct_assignment
    configuration = AtlasRails::Configuration.from_env(
      {
        "ATLAS_COLLECTOR_URL" => "http://127.0.0.1:4319",
        "ATLAS_SERVICE_NAME" => "rails-api"
      }
    )

    configuration.resource_attrs = {
      component: "checkout"
    }

    assert_equal(
      {
        component: "checkout",
        framework: "rails"
      },
      configuration.to_client_options[:resource_attrs]
    )
  end

  def test_missing_configuration_reports_required_env_vars
    configuration = AtlasRails::Configuration.from_env(
      {}
    )

    refute configuration.configured?
    assert_equal ["ATLAS_COLLECTOR_URL", "ATLAS_SERVICE_NAME"], configuration.missing_env_vars
  end
end
