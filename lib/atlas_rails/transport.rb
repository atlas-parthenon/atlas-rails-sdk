require "json"
require "net/http"
require "uri"

module AtlasRails
  class Transport
    class Error < StandardError; end

    def initialize(dsn: nil, collector_url: nil, http_adapter: nil, timeout_ms: Configuration::DEFAULT_TIMEOUT_MS)
      @direct = parse_dsn(dsn) if present_string?(dsn)
      @collector_url = trim_trailing_slashes(collector_url) unless @direct
      raise Error, "Atlas collector URL is required unless ATLAS_DSN is configured" unless @direct || present_string?(@collector_url)

      @http_adapter = http_adapter
      @timeout_ms = timeout_ms
    end

    def post_exceptions(exceptions)
      return post_direct_exceptions(exceptions) if @direct

      request(
        "#{@collector_url}/v1/exceptions",
        body: JSON.generate("exceptions" => exceptions),
        headers: {
          "content-type" => "application/json"
        },
        target: "collector"
      )
    end

    def flush
      return {} if @direct

      request(
        "#{@collector_url}/v1/flush",
        body: "",
        headers: {},
        target: "collector"
      )
    end

    def self.mask_dsn(value)
      parsed = parse_dsn(value)
      uri = URI.parse(parsed.fetch(:ingest_url))
      uri.user = mask_credential(parsed.fetch(:installation_id))
      uri.password = "****"
      uri.to_s
    rescue StandardError
      "<invalid atlas dsn>"
    end

    private

    def post_direct_exceptions(exceptions)
      request(
        @direct.fetch(:ingest_url),
        body: JSON.generate("exceptions" => exceptions),
        headers: {
          "content-type" => "application/json",
          "x-atlas-installation-id" => @direct.fetch(:installation_id),
          "x-atlas-installation-secret" => @direct.fetch(:installation_secret)
        },
        target: "gateway"
      )
    end

    def parse_dsn(value)
      self.class.send(:parse_dsn, value)
    end

    def trim_trailing_slashes(url)
      trimmed = url.to_s
      trimmed = trimmed.delete_suffix("/") while trimmed.end_with?("/")
      trimmed
    end

    def request(url, body:, headers:, target:)
      AtlasRails.suppress_instrumentation do
        if @http_adapter
          return assert_success(
            normalize_response(
              @http_adapter.call(url: url, body: body, headers: headers, timeout_ms: @timeout_ms)
            ),
            target: target
          )
        end

        assert_success(perform_request(url, body: body, headers: headers, target: target), target: target)
      end
    rescue Error
      raise
    rescue StandardError => error
      raise Error, "Atlas #{target} request failed: #{error.message}"
    end

    def perform_request(url, body:, headers:, target:)
      uri = URI.parse(url)
      request = Net::HTTP::Post.new(uri)
      headers.each do |key, value|
        request[key] = value
      end
      request.body = body

      http = Net::HTTP.new(uri.host, uri.port)
      http.use_ssl = uri.scheme == "https"
      http.open_timeout = @timeout_ms / 1_000.0
      http.read_timeout = @timeout_ms / 1_000.0

      response = http.request(request)

      {
        body: response.body.to_s,
        status: response.code.to_i
      }
    rescue Net::OpenTimeout, Net::ReadTimeout, Timeout::Error
      raise Error, "Atlas #{target} request timed out after #{@timeout_ms}ms"
    rescue SystemCallError => error
      raise Error, "Atlas #{target} request failed: #{error.message}"
    end

    def assert_success(response, target:)
      return parse_json(response[:body]) if response[:status] >= 200 && response[:status] < 300

      payload = parse_json(response[:body])
      message = payload.dig("error", "message") || "Atlas #{target} request failed with status #{response[:status]}"
      raise Error, message
    end

    def normalize_response(response)
      case response
      when Hash
        {
          body: (response[:body] || response["body"]).to_s,
          status: Integer(response[:status] || response["status"])
        }
      when Array
        {
          body: response[1].to_s,
          status: Integer(response[0])
        }
      else
        raise ArgumentError, "http_adapter must return a Hash or [status, body] tuple"
      end
    end

    def parse_json(body)
      JSON.parse(body.to_s)
    rescue JSON::ParserError
      {}
    end

    def present_string?(value)
      value.is_a?(String) && !value.strip.empty?
    end

    class << self
      private

      def parse_dsn(value)
        raise Error, "Atlas DSN must be a non-empty string" unless value.is_a?(String) && !value.strip.empty?

        uri = URI.parse(value.strip)
        raise Error, "Atlas DSN must use http or https" unless %w[http https].include?(uri.scheme)
        raise Error, "Atlas DSN is missing host" unless present_string?(uri.host)
        raise Error, "Atlas DSN must point to /api/ingest/exceptions" unless uri.path == "/api/ingest/exceptions"
        raise Error, "Atlas DSN is missing installation ID" unless present_string?(uri.user)
        raise Error, "Atlas DSN is missing installation secret" unless present_string?(uri.password)

        installation_id = decode_userinfo(uri.user)
        installation_secret = decode_userinfo(uri.password)
        uri.user = nil
        uri.password = nil

        {
          ingest_url: uri.to_s,
          installation_id: installation_id,
          installation_secret: installation_secret
        }
      rescue URI::InvalidURIError
        raise Error, "Atlas DSN must be a valid URL"
      end

      def decode_userinfo(value)
        raise Error, "Atlas DSN credentials must use valid percent encoding" if value.match?(/%(?![0-9A-Fa-f]{2})/)

        URI::RFC2396_PARSER.unescape(value)
      end

      def present_string?(value)
        value.is_a?(String) && !value.strip.empty?
      end

      def mask_credential(value)
        value.length <= 8 ? "****" : "#{value[0, 8]}..."
      end
    end
  end
end
