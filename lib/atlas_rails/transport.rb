require "json"
require "net/http"
require "stringio"
require "uri"
require "zlib"

module AtlasRails
  class Transport
    DEFAULT_TIMEOUT_MS = 5_000

    def initialize(base_url:, headers: {}, http_adapter: nil, timeout_ms: nil)
      raise ArgumentError, "AtlasRails::Client requires a base_url" unless base_url.is_a?(String) && !base_url.strip.empty?

      @base_url = base_url.sub(%r{/+\z}, "")
      @headers = headers || {}
      @http_adapter = http_adapter
      @timeout_ms = timeout_ms || DEFAULT_TIMEOUT_MS
    end

    def create_lease_session(installation_id:, installation_secret:)
      response = request(
        "#{@base_url}/api/ingest/session",
        body: JSON.generate(
          installationId: installation_id,
          installationSecret: installation_secret
        ),
        headers: {
          "content-type" => "application/json"
        }
      )

      payload = parse_json(response[:body])
      unless success_status?(response[:status])
        raise StandardError, payload[:error] || "Atlas ingest session failed: #{response[:status]}"
      end

      payload
    end

    def send_batch(url, batch)
      serialized = JSON.generate(batch)
      body =
        batch[:compression] == "gzip" ? gzip(serialized) : serialized

      response = request(
        url,
        body: body,
        headers: {
          "content-encoding" => batch[:compression],
          "content-type" => "application/json"
        }
      )
      payload = parse_json(response[:body])

      unless success_status?(response[:status]) && payload[:accepted]
        raise StandardError, payload[:error] || "Atlas batch request failed with status #{response[:status]}"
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

    def gzip(body)
      io = StringIO.new
      writer = Zlib::GzipWriter.new(io)
      writer.write(body)
      writer.close
      io.string
    end

    def success_status?(status)
      status >= 200 && status < 300
    end
  end
end
