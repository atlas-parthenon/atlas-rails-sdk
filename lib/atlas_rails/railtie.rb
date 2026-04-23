require "active_support/ordered_options"
require "rails/railtie"

module AtlasRails
  class Railtie < Rails::Railtie
    config.atlas = ActiveSupport::OrderedOptions.new

    initializer "atlas_rails.configure" do |app|
      overrides = {
        base_url: app.config.atlas.base_url,
        commit_sha: app.config.atlas.commit_sha,
        deployment_environment: app.config.atlas.deployment_environment,
        enabled: app.config.atlas.enabled,
        flush_interval_ms: app.config.atlas.flush_interval_ms,
        headers: app.config.atlas.headers,
        http_adapter: app.config.atlas.http_adapter,
        installation_id: app.config.atlas.installation_id,
        installation_secret: app.config.atlas.installation_secret,
        max_batch_bytes: app.config.atlas.max_batch_bytes,
        max_batch_events: app.config.atlas.max_batch_events,
        release_version: app.config.atlas.release_version,
        repo: app.config.atlas.repo,
        resource_attrs: app.config.atlas.resource_attrs,
        scope_attrs: app.config.atlas.scope_attrs,
        service_instance_id: app.config.atlas.service_instance_id,
        service_name: app.config.atlas.service_name,
        service_namespace: app.config.atlas.service_namespace,
        service_version: app.config.atlas.service_version,
        timeout_ms: app.config.atlas.timeout_ms
      }

      AtlasRails.configuration = Configuration.from_env(ENV, overrides)
    end

    initializer "atlas_rails.instrumentation", after: "atlas_rails.configure" do |app|
      app.middleware.insert_before(0, AtlasRails::RackMiddleware)
      AtlasRails::HttpClientInstrumentation.install!
      AtlasRails::SidekiqInstrumentation.install!

      ActiveSupport.on_load(:action_controller) do
        include AtlasRails::ActionControllerInstrumentation
      end

      ActiveSupport.on_load(:active_job) do
        AtlasRails::ActiveJobInstrumentation.install!(self)
      end

      AtlasRails::NotificationsInstrumentation.install!
    end
  end
end
