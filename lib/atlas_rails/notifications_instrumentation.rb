require "active_support/notifications"

module AtlasRails
  module NotificationsInstrumentation
    EVENT_NAMES = [
      "enqueue.active_job",
      "enqueue_at.active_job",
      "render_collection.action_view",
      "render_partial.action_view",
      "render_template.action_view",
      "sql.active_record"
    ].freeze

    class << self
      def install!
        return if @installed

        @subscriptions = []
        @subscriptions << subscribe("enqueue.active_job") { |*args| handle_enqueue(*args) }
        @subscriptions << subscribe("enqueue_at.active_job") { |*args| handle_enqueue(*args) }
        @subscriptions << subscribe("render_collection.action_view") { |*args| handle_render(*args) }
        @subscriptions << subscribe("render_partial.action_view") { |*args| handle_render(*args) }
        @subscriptions << subscribe("render_template.action_view") { |*args| handle_render(*args) }
        @subscriptions << subscribe("sql.active_record") { |*args| handle_sql(*args) }
        @installed = true
      end

      def reset!
        Array(@subscriptions).each { |subscription| ActiveSupport::Notifications.unsubscribe(subscription) }
        @subscriptions = []
        @installed = false
      end

      private

      def capture_notification_span(operation_name:, started_at:, finished_at:, **record)
        return unless AtlasRails.configured?

        AtlasRails.capture_span(
          duration_ns: duration_ns(started_at, finished_at),
          observed_at: finished_at,
          occurred_at: started_at,
          operation_name: operation_name,
          span_kind: record.delete(:span_kind) || "internal",
          **record
        )
      end

      def duration_ns(started_at, finished_at)
        [((finished_at.to_f - started_at.to_f) * 1_000_000_000).to_i, 0].max
      end

      def handle_enqueue(_name, started_at, finished_at, _id, payload)
        job = payload[:job]
        return unless job

        capture_notification_span(
          event_attrs: job_event_attrs(job).merge(
            adapter: string_value(job.class.queue_adapter.class.name),
            scheduled_at: scheduled_at_string(job)
          ).compact,
          operation_name: "#{job.class.name}#enqueue",
          started_at: started_at,
          finished_at: finished_at,
          span_kind: "producer"
        )
      end

      def handle_render(name, started_at, finished_at, _id, payload)
        capture_notification_span(
          event_attrs: render_event_attrs(name, payload),
          operation_name: name,
          started_at: started_at,
          finished_at: finished_at
        )
      end

      def handle_sql(_name, started_at, finished_at, _id, payload)
        return if skip_sql_event?(payload)

        sql = string_value(payload[:sql])
        capture_notification_span(
          body_text: sql,
          db_operation: extract_sql_operation(sql),
          db_system: db_system(payload),
          event_attrs: sql_event_attrs(payload),
          operation_name: string_value(payload[:name]) || "sql.active_record",
          started_at: started_at,
          finished_at: finished_at
        )
      end

      def subscribe(name, &block)
        ActiveSupport::Notifications.subscribe(name, &block)
      end

      def render_event_attrs(name, payload)
        {
          count: payload[:count],
          event_name: name,
          identifier: normalize_identifier(payload[:identifier]),
          layout: normalize_identifier(payload[:layout])
        }.compact
      end

      def sql_event_attrs(payload)
        {
          cached: payload[:cached],
          connection: payload[:connection]&.class&.name,
          event_name: "sql.active_record",
          name: string_value(payload[:name]),
          row_count: payload[:row_count]
        }.compact
      end

      def skip_sql_event?(payload)
        name = string_value(payload[:name])
        payload[:cached] || name == "CACHE" || name == "SCHEMA"
      end

      def extract_sql_operation(sql)
        return nil unless sql.is_a?(String)

        sql[/\A\s*([A-Za-z]+)/, 1]&.upcase
      end

      def db_system(payload)
        adapter =
          payload[:connection]&.respond_to?(:adapter_name) ? payload[:connection].adapter_name : nil
        string_value(adapter)&.downcase
      end

      def job_event_attrs(job)
        {
          executions: numeric_value(job.executions),
          job_class: string_value(job.class.name),
          job_id: string_value(job.job_id),
          priority: numeric_value(job.priority),
          provider_job_id: string_value(job.provider_job_id),
          queue_name: string_value(job.queue_name)
        }.compact
      end

      def normalize_identifier(value)
        identifier = string_value(value)
        return nil unless identifier

        root = atlas_root
        return identifier unless root && identifier.start_with?(root)

        identifier.delete_prefix("#{root}/")
      end

      def atlas_root
        rails_root = defined?(::Rails) && ::Rails.respond_to?(:root) ? ::Rails.root : nil
        path = rails_root&.to_s
        string_value(path)
      end

      def scheduled_at_string(job)
        scheduled_at = job.scheduled_at if job.respond_to?(:scheduled_at)
        return nil unless scheduled_at

        scheduled_at.respond_to?(:utc) ? scheduled_at.utc.iso8601(3) : scheduled_at.to_s
      end

      def string_value(value)
        return nil unless value.is_a?(String)

        stripped = value.strip
        stripped.empty? ? nil : stripped
      end

      def numeric_value(value)
        value.is_a?(Numeric) ? value : nil
      end
    end
  end
end
