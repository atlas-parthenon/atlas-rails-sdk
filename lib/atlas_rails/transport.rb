require "json"
require "net/http"
require "uri"

module AtlasRails
  class Transport
    class Error < StandardError; end

    def initialize(collector_url:, http_adapter: nil, timeout_ms: Configuration::DEFAULT_TIMEOUT_MS)
      @collector_url = trim_trailing_slashes(collector_url)
      @http_adapter = http_adapter
      @timeout_ms = timeout_ms
    end

    def post_exceptions(exceptions)
      request(
        "#{@collector_url}/v1/exceptions",
        body: JSON.generate("exceptions" => exceptions),
        headers: {
          "content-type" => "application/json"
        }
      )
    end

    def flush
      request(
        "#{@collector_url}/v1/flush",
        body: "",
        headers: {}
      )
    end

    private

    def trim_trailing_slashes(url)
      trimmed = url.to_s
      trimmed = trimmed.delete_suffix("/") while trimmed.end_with?("/")
      trimmed
    end

    def request(url, body:, headers:)
      AtlasRails.suppress_instrumentation do
        if @http_adapter
          return assert_success(
            normalize_response(
              @http_adapter.call(url: url, body: body, headers: headers, timeout_ms: @timeout_ms)
            )
          )
        end

        assert_success(perform_request(url, body: body, headers: headers))
      end
    rescue Error
      raise
    rescue StandardError => error
      raise Error, "Atlas collector request failed: #{error.message}"
    end

    def perform_request(url, body:, headers:)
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
      raise Error, "Atlas collector request timed out after #{@timeout_ms}ms"
    rescue SystemCallError => error
      raise Error, "Atlas collector request failed: #{error.message}"
    end

    def assert_success(response)
      return parse_json(response[:body]) if response[:status] >= 200 && response[:status] < 300

      payload = parse_json(response[:body])
      message = payload.dig("error", "message") || "Atlas collector request failed with status #{response[:status]}"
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
  end
end
