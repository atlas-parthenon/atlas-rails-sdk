require "net/http"
require "uri"

module AtlasRails
  module HttpClientInstrumentation
    TRACEPARENT_HEADER = "traceparent"

    class << self
      def install!
        install_net_http!
        install_faraday!
      end

      def install_net_http!
        return if @net_http_installed

        Net::HTTP.prepend(NetHTTPPatch) unless Net::HTTP < NetHTTPPatch
        @net_http_installed = true
      end

      def install_faraday!
        return if @faraday_installed

        require "faraday"
        Faraday::Connection.prepend(FaradayPatch) unless Faraday::Connection < FaradayPatch
        @faraday_installed = true
      rescue LoadError
      end

      def instrument_request(component:, method:, url:, headers:)
        return yield unless AtlasRails.configured?
        return yield if AtlasRails::Tracing.instrumentation_suppressed?

        uri = normalize_uri(url)
        span = AtlasRails.client.start_span(
          event_attrs: request_event_attrs(component, uri),
          http_method: normalize_method(method),
          http_route: request_route(uri, url),
          operation_name: "#{component}.request",
          span_kind: "client"
        )
        inject_traceparent(headers, span.to_traceparent)

        span.run do
          begin
            response = AtlasRails::Tracing.with_instrumentation_suppressed { yield }
            status = response_status(response)
            span.finish(
              event_attrs: request_event_attrs(component, uri),
              http_method: normalize_method(method),
              http_route: request_route(uri, url),
              http_status_code: status,
              status_code: client_status_code(status)
            )
            response
          rescue Exception => error
            span.record_exception(
              error,
              event_attrs: request_event_attrs(component, uri),
              http_method: normalize_method(method),
              http_route: request_route(uri, url)
            )
            span.finish(
              event_attrs: request_event_attrs(component, uri),
              http_method: normalize_method(method),
              http_route: request_route(uri, url),
              status_code: "error",
              status_message: error.message
            )
            raise
          end
        end
      end

      def net_http_url(http, request)
        scheme = http.respond_to?(:use_ssl?) && http.use_ssl? ? "https" : "http"
        path = request.respond_to?(:path) ? request.path.to_s : "/"
        URI.parse("#{scheme}://#{http.address}:#{http.port}#{path}")
      rescue URI::InvalidURIError
        "#{scheme}://#{http.address}:#{http.port}#{path}"
      end

      def faraday_url(connection, url)
        raw_url = url.to_s
        return normalize_uri(raw_url) if absolute_url?(raw_url)

        base = normalize_uri(connection.url_prefix)
        return normalize_uri(raw_url) unless base
        return base if raw_url.empty?

        base.merge(raw_url)
      rescue URI::InvalidURIError
        raw_url
      end

      private

      def absolute_url?(value)
        value.match?(%r{\Ahttps?://}i)
      end

      def client_status_code(status)
        return "ok" unless status

        status.to_i >= 500 ? "error" : "ok"
      end

      def inject_traceparent(headers, traceparent)
        return unless headers.respond_to?(:[]=)

        headers[TRACEPARENT_HEADER] = traceparent
      end

      def normalize_method(method)
        method.to_s.upcase
      end

      def normalize_uri(url)
        return url if url.is_a?(URI::Generic)
        return nil unless url

        URI.parse(url.to_s)
      rescue URI::InvalidURIError
        nil
      end

      def request_event_attrs(component, uri)
        attrs = {
          component: component
        }

        if uri
          attrs[:host] = uri.host if uri.host
          attrs[:port] = uri.port if uri.port
          attrs[:scheme] = uri.scheme if uri.scheme
        end

        attrs
      end

      def request_route(uri, fallback)
        return uri.request_uri if uri&.respond_to?(:request_uri) && present_string?(uri.request_uri)
        return uri.path if uri&.respond_to?(:path) && present_string?(uri.path)

        fallback.to_s
      end

      def response_status(response)
        if response.respond_to?(:status) && response.status
          return response.status.to_i
        end

        if response.respond_to?(:code) && response.code
          return response.code.to_i
        end

        nil
      end

      def present_string?(value)
        value.is_a?(String) && !value.strip.empty?
      end
    end

    module NetHTTPPatch
      def request(request, body = nil, &block)
        AtlasRails::HttpClientInstrumentation.instrument_request(
          component: "net.http",
          headers: request,
          method: request.method,
          url: AtlasRails::HttpClientInstrumentation.net_http_url(self, request)
        ) do
          super(request, body, &block)
        end
      end
    end

    module FaradayPatch
      def run_request(method, url, body, headers, &block)
        request_headers = headers || {}

        AtlasRails::HttpClientInstrumentation.instrument_request(
          component: "faraday",
          headers: request_headers,
          method: method,
          url: AtlasRails::HttpClientInstrumentation.faraday_url(self, url)
        ) do
          super(method, url, body, request_headers, &block)
        end
      end
    end
  end
end
