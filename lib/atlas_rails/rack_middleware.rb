require "rack"

module AtlasRails
  class RackMiddleware
    def initialize(app)
      @app = app
    end

    def call(env)
      return @app.call(env) unless capture_enabled?

      begin
        status, headers, body = @app.call(env)
        exception = rescued_exception(env)
        capture_request_exception(exception, env, status) if exception && server_error_status?(status)
        [status, headers, body]
      rescue Exception => error
        capture_request_exception(error, env, 500)
        raise
      end
    end

    private

    def capture_enabled?
      AtlasRails.configured? && !AtlasRails.instrumentation_suppressed?
    end

    def capture_request_exception(error, env, status)
      AtlasRails.capture_exception(
        error,
        attributes: exception_attributes(env).merge(request_attributes(env, status)),
        event_id: exception_event_id(env)
      )
      AtlasRails.flush
    rescue StandardError
      nil
    end

    def request_attributes(env, status)
      method = request_method(env)
      route = request_route(env)
      controller = controller_name(env)
      action = action_name(env)
      request_id = request_id(env)
      status_code = status.to_i
      transaction = transaction_name(method, route, controller, action)

      {
        "http.method" => method,
        "http.route" => route,
        "http.status_code" => status_code,
        "rails.action" => action,
        "rails.controller" => controller,
        "rails.request_id" => request_id,
        "route" => route,
        "transaction" => transaction,
        "statusCode" => status_code,
        "controller" => controller,
        "action" => action,
        "handled" => false,
        "mechanism" => {
          "type" => "rack",
          "handled" => false
        },
        "request" => compact_hash(
          "method" => method,
          "route" => route,
          "path" => request_path(env),
          "url" => request_path(env),
          "requestId" => request_id,
          "userAgent" => present_string(env["HTTP_USER_AGENT"])
        )
      }.compact
    end

    def exception_attributes(env)
      value = env["atlas.exception_attributes"]
      value.is_a?(Hash) ? value : {}
    end

    def exception_event_id(env)
      present_string(env["atlas.exception_event_id"])
    end

    def action_name(env)
      path_parameters = env["action_dispatch.request.path_parameters"]
      return nil unless path_parameters.is_a?(Hash)

      present_string(path_parameters[:action]) || present_string(path_parameters["action"])
    end

    def controller_name(env)
      path_parameters = env["action_dispatch.request.path_parameters"]
      return nil unless path_parameters.is_a?(Hash)

      present_string(path_parameters[:controller]) || present_string(path_parameters["controller"])
    end

    def request_id(env)
      present_string(env["action_dispatch.request_id"]) || present_string(env["HTTP_X_REQUEST_ID"])
    end

    def request_method(env)
      present_string(env["REQUEST_METHOD"])&.upcase || "GET"
    end

    def request_path(env)
      present_string(env["PATH_INFO"]) || "/"
    end

    def request_route(env)
      route_pattern = env["action_dispatch.route_uri_pattern"]

      if route_pattern.respond_to?(:spec)
        value = present_string(route_pattern.spec.to_s)
        return value if value
      end

      if route_pattern.respond_to?(:to_s)
        value = present_string(route_pattern.to_s)
        return value if value
      end

      request_path(env)
    end

    def transaction_name(method, route, controller, action)
      if controller && action
        return "#{controller}##{action}"
      end

      "#{method} #{route}"
    end

    def rescued_exception(env)
      value = env["action_dispatch.exception"]
      value if value.is_a?(Exception)
    end

    def server_error_status?(status)
      status.to_i >= 500
    end

    def present_string(value)
      return nil unless value.is_a?(String)

      stripped = value.strip
      stripped.empty? ? nil : stripped
    end

    def compact_hash(values)
      values.each_with_object({}) do |(key, value), result|
        result[key] = value unless value.nil?
      end
    end
  end
end
