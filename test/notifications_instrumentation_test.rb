require "json"
require "ostruct"
require "test_helper"

class AtlasRailsNotificationsInstrumentationTest < Minitest::Test
  def setup
    AtlasRails.reset!
    @calls = []
    AtlasRails.init(
      collector_url: "http://collector.test",
      http_adapter: method(:fake_collector_http_adapter),
      service_name: "checkout-api"
    )
    AtlasRails::NotificationsInstrumentation.install!
  end

  def teardown
    AtlasRails.reset!
  end

  def test_render_and_sql_notifications_emit_internal_spans
    AtlasRails.with_span(operation_name: "orders#create", span_kind: "server") do
      ActiveSupport::Notifications.instrument(
        "render_template.action_view",
        identifier: "/app/views/orders/show.html.erb",
        layout: "/app/views/layouts/application.html.erb"
      ) do
      end

      ActiveSupport::Notifications.instrument(
        "sql.active_record",
        connection: OpenStruct.new(adapter_name: "PostgreSQL"),
        name: "Order Load",
        sql: "SELECT * FROM orders WHERE id = 1"
      ) do
      end
    end
    AtlasRails.flush

    events = decode_collector_body(@calls[0][:body])[:events]
    render_span = events.find { |event| event[:signalType] == "trace_span" && event[:operationName] == "render_template.action_view" }
    sql_span = events.find { |event| event[:signalType] == "trace_span" && event[:operationName] == "Order Load" }

    assert_equal "/app/views/orders/show.html.erb", render_span[:eventAttrs][:identifier]
    assert_equal "/app/views/layouts/application.html.erb", render_span[:eventAttrs][:layout]
    assert_equal "SELECT * FROM orders WHERE id = 1", sql_span[:bodyText]
    assert_equal "SELECT", sql_span[:dbOperation]
    assert_equal "postgresql", sql_span[:dbSystem]
  end

  def test_sql_notifications_skip_schema_and_cached_queries
    ActiveSupport::Notifications.instrument("sql.active_record", name: "SCHEMA", sql: "SELECT 1") do
    end
    ActiveSupport::Notifications.instrument("sql.active_record", cached: true, name: "Order Load", sql: "SELECT 1") do
    end
    AtlasRails.flush

    assert_equal ["http://collector.test/v1/flush"], @calls.map { |call| call[:url] }
  end
end
