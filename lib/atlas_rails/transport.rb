require "json"
require "net/http"
require "stringio"
require "uri"
require "zlib"

module AtlasRails
  class Transport
    DEFAULT_TIMEOUT_MS = 5_000

    def initialize(collector_url:, headers: {}, http_adapter: nil, timeout_ms: nil)
      unless collector_url.is_a?(String) && !collector_url.strip.empty?
        raise ArgumentError, "AtlasRails::Client requires a collector_url"
      end

      @collector_url = collector_url.sub(%r{/+\z}, "")
      @headers = headers || {}
      @http_adapter = http_adapter
      @timeout_ms = timeout_ms || DEFAULT_TIMEOUT_MS
    end

    def send_events(events)
      response = request(
        "#{@collector_url}/v1/events",
        body: JSON.generate(
          events: events
        ),
        headers: {
          "content-type" => "application/json"
        }
      )

      payload = parse_json(response[:body])
      unless success_status?(response[:status])
        raise StandardError, payload[:error] || "Atlas collector request failed with status #{response[:status]}"
      end

      payload
    end

    def flush
      response = request(
        "#{@collector_url}/v1/flush",
        body: "",
        headers: {}
      )
      payload = parse_json(response[:body])

      unless success_status?(response[:status]) && payload[:accepted]
        raise StandardError, payload[:error] || "Atlas collector flush failed with status #{response[:status]}"
      end

      payload
    end

    private

    def request(url, body:, headers:)
      AtlasRails::Tracing.with_instrumentation_suppressed do
        merged_headers = @headers.merge(headers)

        if @http_adapter
          response =
            if @http_adapter.respond_to?(:call)
              @http_adapter.call(
                url: url,
                body: body,
                headers: merged_headers,
                timeout_ms: @timeout_ms
              )
            else
              @http_adapter.post(
                url: url,
                body: body,
                headers: merged_headers,
                timeout_ms: @timeout_ms
              )
            end

          return normalize_response(response)
        end

        perform_request(url, body: body, headers: merged_headers)
      end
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
      raise StandardError, "Atlas request timed out after #{@timeout_ms}ms"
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
      payload = JSON.parse(body.to_s)
      deep_symbolize(payload)
    rescue JSON::ParserError
      {}
    end

    def deep_symbolize(value)
      case value
      when Array
        value.map { |entry| deep_symbolize(entry) }
      when Hash
        value.each_with_object({}) do |(key, entry), result|
          result[key.to_sym] = deep_symbolize(entry)
        end
      else
        value
      end
    end

    def success_status?(status)
      status >= 200 && status < 300
    end
  end
end
