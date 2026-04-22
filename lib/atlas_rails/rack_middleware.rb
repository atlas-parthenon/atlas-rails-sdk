require "rack"

module AtlasRails
  class RackMiddleware
    def initialize(app)
      @app = app
    end

    def call(env)
      return @app.call(env) unless AtlasRails.configured?

      request_method = normalized_request_method(env)
      request_path = normalized_request_path(env)
      span = AtlasRails.client.start_span(
        operation_name: request_operation_name(env, request_method, request_path),
        http_method: request_method,
        http_route: request_path,
        span_kind: "server",
        traceparent: env["HTTP_TRACEPARENT"]
      )

      span.run do
        begin
          status, headers, body = @app.call(env)
          route = request_route(env, request_path)
          rescued_exception = rescued_exception(env)

          if rescued_exception && server_error_status?(status)
            span.record_exception(
              rescued_exception,
              event_attrs: request_event_attrs(env),
              http_method: request_method,
              http_route: route,
              http_status_code: status.to_i,
              operation_name: request_operation_name(env, request_method, route)
            )
            AtlasRails.capture_exception(
              rescued_exception,
              event_attrs: request_event_attrs(env),
              http_method: request_method,
              http_route: route,
              http_status_code: status.to_i,
              operation_name: request_operation_name(env, request_method, route)
            )
          end

          span.finish(
            event_attrs: request_event_attrs(env),
            http_method: request_method,
            http_route: route,
            http_status_code: status.to_i,
            operation_name: request_operation_name(env, request_method, route),
            status_code: status_code_for_response(status, rescued_exception)
          )

          [status, headers, body]
        rescue Exception => error
          route = request_route(env, request_path)
          operation_name = request_operation_name(env, request_method, route)
          event_attrs = request_event_attrs(env)

          span.record_exception(
            error,
            event_attrs: event_attrs,
            http_method: request_method,
            http_route: route,
            http_status_code: 500,
            operation_name: operation_name
          )
          span.finish(
            event_attrs: event_attrs,
            http_method: request_method,
            http_route: route,
            http_status_code: 500,
            operation_name: operation_name,
            status_code: "error",
            status_message: error.message
          )
          AtlasRails.capture_exception(
            error,
            event_attrs: event_attrs,
            http_method: request_method,
            http_route: route,
            http_status_code: 500,
            operation_name: operation_name
          )

          raise
        end
      end
    end

    private

    def controller_name(env)
      path_parameters = env["action_dispatch.request.path_parameters"]
      return nil unless path_parameters.is_a?(Hash)

      value = path_parameters[:controller] || path_parameters["controller"]
      present_string?(value) ? value : nil
    end

    def action_name(env)
      path_parameters = env["action_dispatch.request.path_parameters"]
      return nil unless path_parameters.is_a?(Hash)

      value = path_parameters[:action] || path_parameters["action"]
      present_string?(value) ? value : nil
    end

    def normalized_request_method(env)
      value = env["REQUEST_METHOD"]
      present_string?(value) ? value.upcase : "GET"
    end

    def normalized_request_path(env)
      value = env["PATH_INFO"]
      present_string?(value) ? value : "/"
    end

    def request_event_attrs(env)
      {
        action: action_name(env),
        controller: controller_name(env),
        request_id: env["action_dispatch.request_id"]
      }.compact
    end

    def request_operation_name(env, request_method, route)
      controller = controller_name(env)
      action = action_name(env)

      return "#{controller}##{action}" if controller && action

      "#{request_method} #{route}"
    end

    def request_route(env, fallback)
      route_pattern = env["action_dispatch.route_uri_pattern"]

      if route_pattern.respond_to?(:spec)
        value = route_pattern.spec.to_s
        return value if present_string?(value)
      end

      if route_pattern.respond_to?(:to_s)
        value = route_pattern.to_s
        return value if present_string?(value)
      end

      fallback
    end

    def present_string?(value)
      value.is_a?(String) && !value.strip.empty?
    end

    def rescued_exception(env)
      value = env["action_dispatch.exception"]
      value if value.is_a?(Exception)
    end

    def server_error_status?(status)
      status.to_i >= 500
    end

    def status_code_for_response(status, rescued_exception = nil)
      return "error" if rescued_exception && server_error_status?(status)

      server_error_status?(status) ? "error" : "ok"
    end
  end
end
