module AtlasRails
  module ActionControllerInstrumentation
    def self.included(base)
      base.prepend_around_action(:atlas_rails_around_action)
    end

    private

    def atlas_rails_around_action
      return yield unless AtlasRails.configured?

      operation_name = "#{self.class.name}##{action_name}"
      span = AtlasRails.client.start_span(
        event_attrs: controller_event_attrs,
        http_method: request.request_method,
        http_route: controller_path,
        operation_name: operation_name,
        span_kind: "internal"
      )

      span.run do
        begin
          result = yield
          span.finish(
            event_attrs: controller_event_attrs,
            http_method: request.request_method,
            http_route: controller_path,
            http_status_code: response.status,
            operation_name: operation_name,
            status_code: controller_status_code(response.status)
          )
          result
        rescue Exception => error
          span.record_exception(
            error,
            event_attrs: controller_event_attrs,
            http_method: request.request_method,
            http_route: controller_path,
            http_status_code: 500,
            operation_name: operation_name
          )
          span.finish(
            event_attrs: controller_event_attrs,
            http_method: request.request_method,
            http_route: controller_path,
            http_status_code: 500,
            operation_name: operation_name,
            status_code: "error",
            status_message: error.message
          )
          raise
        end
      end
    end

    def controller_event_attrs
      {
        action: action_name,
        controller: self.class.name,
        format: request.format&.to_s,
        request_id: request.request_id
      }.compact
    end

    def controller_path
      filtered_path = request.filtered_path if request.respond_to?(:filtered_path)
      return filtered_path if filtered_path.is_a?(String) && !filtered_path.strip.empty?

      path = request.path if request.respond_to?(:path)
      return path if path.is_a?(String) && !path.strip.empty?

      "/"
    end

    def controller_status_code(status)
      status.to_i >= 500 ? "error" : "ok"
    end
  end
end
