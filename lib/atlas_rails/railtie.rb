require "active_support/ordered_options"
require "rails/railtie"

module AtlasRails
  class Railtie < Rails::Railtie
    config.atlas = ActiveSupport::OrderedOptions.new

    initializer "atlas_rails.configure" do |app|
      AtlasRails.configuration = Configuration.from_env(ENV, rails_env: Rails.env.to_s).apply!(
        dsn: app.config.atlas.dsn,
        collector_url: app.config.atlas.collector_url,
        service_name: app.config.atlas.service_name,
        service_namespace: app.config.atlas.service_namespace,
        deployment_environment: app.config.atlas.deployment_environment,
        release: app.config.atlas.release,
        commit_sha: app.config.atlas.commit_sha,
        enabled: app.config.atlas.enabled,
        max_queue_size: app.config.atlas.max_queue_size,
        timeout_ms: app.config.atlas.timeout_ms,
        http_adapter: app.config.atlas.http_adapter
      )
    end

    initializer "atlas_rails.request_exception_capture", after: "atlas_rails.configure" do |app|
      app.middleware.insert_before(0, AtlasRails::RackMiddleware)
    end

    initializer "atlas_rails.active_job_exception_capture", after: "atlas_rails.configure" do
      ActiveSupport.on_load(:active_job) do
        AtlasRails::ActiveJobInstrumentation.install!(self)
      end
    end
  end
end
