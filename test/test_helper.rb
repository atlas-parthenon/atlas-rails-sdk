require "minitest/autorun"
require "json"
require "zlib"

require "atlas_rails"

module AtlasRailsCollectorTestHelper
  def decode_collector_body(body)
    JSON.parse(body.to_s, symbolize_names: true)
  end

  def fake_collector_http_adapter(url:, body:, headers:, timeout_ms:)
    @calls << {
      body: body,
      headers: headers,
      timeout_ms: timeout_ms,
      url: url
    }

    case url
    when /\/v1\/events\z/
      payload = decode_collector_body(body)

      {
        body: JSON.generate(
          accepted: true,
          queuedEvents: payload[:events].length
        ),
        status: 202
      }
    when /\/v1\/flush\z/
      {
        body: JSON.generate(
          accepted: true,
          flushed: true
        ),
        status: 200
      }
    else
      raise "Unexpected collector adapter request: #{url}"
    end
  end
end

class Minitest::Test
  include AtlasRailsCollectorTestHelper
end
