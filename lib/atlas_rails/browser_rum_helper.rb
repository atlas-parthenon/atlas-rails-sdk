require "active_support/core_ext/erb/util"
require "active_support/core_ext/string/output_safety"
require "json"

module AtlasRails
  module BrowserRumHelper
    CONFIG_TAG_ID = "atlas-browser-rum-config"

    def atlas_browser_rum_config
      configuration = AtlasRails.configuration
      return {} unless configuration.browser_rum_configured?

      config = {
        "publicKey" => configuration.browser_rum_public_key,
        "gatewayUrl" => configuration.browser_rum_gateway_url,
        "service" => configuration.browser_rum_service_context,
        "sampleRate" => configuration.browser_rum_sample_rate,
        "replayEnabled" => configuration.browser_rum_replay_enabled == true,
        "replaySampleRate" => configuration.browser_rum_replay_sample_rate,
        "privacy" => compact_browser_rum_hash(
          "maskSelectors" => configuration.browser_rum_mask_selectors,
          "blockSelectors" => configuration.browser_rum_block_selectors,
          "ignoreSelectors" => configuration.browser_rum_ignore_selectors
        )
      }

      compact_browser_rum_hash(config)
    end

    def atlas_browser_rum_config_tag
      config = atlas_browser_rum_config
      return "" if config.empty?

      json = ERB::Util.json_escape(JSON.generate(config))
      tag = %(<script type="application/json" id="#{CONFIG_TAG_ID}">#{json}</script>)
      tag.respond_to?(:html_safe) ? tag.html_safe : tag
    end

    private

    def compact_browser_rum_hash(values)
      values.each_with_object({}) do |(key, value), result|
        next if value.nil?
        next if value.respond_to?(:empty?) && value.empty?

        result[key] = value
      end
    end
  end
end
