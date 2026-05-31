require "test_helper"

class BrowserRumHelperTest < Minitest::Test
  include AtlasRails::BrowserRumHelper

  def setup
    AtlasRails.reset!
  end

  def teardown
    AtlasRails.reset!
  end

  def test_returns_browser_sdk_config_shape
    AtlasRails.configuration = configuration(
      dsn: "https://installation:secret@gateway.test/api/ingest/exceptions",
      service_namespace: "commerce",
      release: "2026.05.03",
      commit_sha: "abc123",
      browser_rum_enabled: true,
      browser_rum_public_key: "rum_pk_123",
      browser_rum_gateway_url: "https://atlas.test",
      browser_rum_sample_rate: 50,
      browser_rum_replay_enabled: true,
      browser_rum_replay_sample_rate: 10,
      browser_rum_mask_selectors: [".email"],
      browser_rum_block_selectors: [".payment"],
      browser_rum_ignore_selectors: [".debug"]
    )

    config = atlas_browser_rum_config

    assert_equal "rum_pk_123", config.fetch("publicKey")
    assert_equal "https://atlas.test", config.fetch("gatewayUrl")
    assert_equal(
      {
        "name" => "checkout-api",
        "namespace" => "commerce",
        "environment" => "test",
        "release" => "2026.05.03",
        "commitSha" => "abc123"
      },
      config.fetch("service")
    )
    assert_equal 50.0, config.fetch("sampleRate")
    assert_equal true, config.fetch("replayEnabled")
    assert_equal 10.0, config.fetch("replaySampleRate")
    assert_equal(
      {
        "maskSelectors" => [".email"],
        "blockSelectors" => [".payment"],
        "ignoreSelectors" => [".debug"]
      },
      config.fetch("privacy")
    )
    refute config.to_s.include?("secret")
    refute config.to_s.include?("ATLAS_DSN")
  end

  def test_omits_empty_optional_values
    AtlasRails.configuration = configuration(
      service_namespace: nil,
      release: nil,
      commit_sha: nil,
      browser_rum_enabled: true,
      browser_rum_public_key: "rum_pk_123",
      browser_rum_gateway_url: "https://atlas.test"
    )

    config = atlas_browser_rum_config

    assert_equal({ "name" => "checkout-api", "environment" => "test" }, config.fetch("service"))
    refute config.key?("privacy")
  end

  def test_disabled_or_incomplete_browser_rum_renders_no_tag
    AtlasRails.configuration = configuration(
      browser_rum_enabled: false,
      browser_rum_public_key: "rum_pk_123",
      browser_rum_gateway_url: "https://atlas.test"
    )

    assert_equal({}, atlas_browser_rum_config)
    assert_equal "", atlas_browser_rum_config_tag

    AtlasRails.configuration = configuration(
      browser_rum_enabled: true,
      browser_rum_public_key: "rum_pk_123"
    )

    assert_equal({}, atlas_browser_rum_config)
    assert_equal "", atlas_browser_rum_config_tag
  end

  def test_config_tag_is_inert_escaped_json
    AtlasRails.configuration = configuration(
      browser_rum_enabled: true,
      browser_rum_public_key: "rum_pk_123",
      browser_rum_gateway_url: "https://atlas.test",
      browser_rum_mask_selectors: ["</script><script>alert(1)</script>"]
    )

    tag = atlas_browser_rum_config_tag
    json = tag.match(%r{<script type="application/json" id="atlas-browser-rum-config">(.*)</script>}m)[1]
    parsed = JSON.parse(json)

    assert_includes tag, "type=\"application/json\""
    refute_includes json, "</script>"
    refute_includes tag, "createAtlasBrowserClient"
    assert_equal ["</script><script>alert(1)</script>"], parsed.fetch("privacy").fetch("maskSelectors")
  end
end
