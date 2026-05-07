require "json"
require "logger"
require "rack/mock"
require "action_controller/railtie"
require "active_job/railtie"
require "atlas_rails"

module AtlasRailsSmoke
  module_function

  def run(smoke_id:, flush: true)
    initialize_app
    request = Rack::MockRequest.new(RailsFixtureApp)
    results = {
      "unhandled" => trigger_unhandled(request, smoke_id),
      "handled" => trigger_handled(request, smoke_id),
      "active_job" => trigger_active_job(request, smoke_id)
    }
    queued_exceptions = AtlasRails.client.queue.to_a

    AtlasRails.flush if flush

    {
      "smoke_id" => smoke_id,
      "queued_event_ids" => queued_exceptions.map { |envelope| envelope.fetch("eventId") },
      "queued_scenarios" => queued_exceptions.map { |envelope| envelope.fetch("attributes").fetch("atlas.smoke.scenario") },
      "results" => results
    }
  end

  def initialize_app
    return if @initialized

    RailsFixtureApp.initialize!
    RailsFixtureApp.routes.draw do
      get "/healthz", to: "atlas_rails_smoke#healthz"
      post "/atlas-smoke/unhandled", to: "atlas_rails_smoke#unhandled"
      post "/atlas-smoke/handled", to: "atlas_rails_smoke#handled"
      post "/atlas-smoke/job", to: "atlas_rails_smoke#job"
    end
    @initialized = true
  end

  def trigger_unhandled(request, smoke_id)
    request.post("/atlas-smoke/unhandled?smoke_id=#{Rack::Utils.escape(smoke_id)}")
    { "raised" => false }
  rescue RuntimeError => error
    {
      "raised" => true,
      "message" => error.message
    }
  end

  def trigger_handled(request, smoke_id)
    response = request.post("/atlas-smoke/handled?smoke_id=#{Rack::Utils.escape(smoke_id)}")
    {
      "status" => response.status
    }
  end

  def trigger_active_job(request, smoke_id)
    response = request.post("/atlas-smoke/job?smoke_id=#{Rack::Utils.escape(smoke_id)}")
    {
      "status" => response.status
    }
  end
end

class RailsFixtureApp < Rails::Application
  config.root = File.expand_path("..", __dir__)
  config.eager_load = false
  config.secret_key_base = "atlas-rails-fixture"
  config.logger = Logger.new(IO::NULL)
  config.hosts.clear
  config.consider_all_requests_local = false
  config.action_dispatch.show_exceptions = :none
  config.active_job.queue_adapter = :inline
  config.atlas.service_name = ENV.fetch("ATLAS_SERVICE_NAME")
  config.atlas.dsn = ENV["ATLAS_DSN"]
  config.atlas.collector_url = ENV["ATLAS_COLLECTOR_URL"]
  config.atlas.service_namespace = ENV["ATLAS_SERVICE_NAMESPACE"]
  config.atlas.deployment_environment = ENV.fetch("ATLAS_DEPLOYMENT_ENVIRONMENT", Rails.env)
  config.atlas.release = ENV["ATLAS_RELEASE_VERSION"]
  config.atlas.commit_sha = ENV["ATLAS_COMMIT_SHA"]
end

class AtlasRailsSmokeController < ActionController::Base
  def healthz
    render plain: "ok"
  end

  def unhandled
    request.env["atlas.exception_attributes"] = smoke_attributes("unhandled")
    request.env["atlas.exception_event_id"] = stable_event_id("unhandled")
    raise RuntimeError, "Atlas Rails unhandled smoke #{smoke_id}"
  end

  def handled
    error = RuntimeError.new("Atlas Rails handled smoke #{smoke_id}")
    error.set_backtrace(["app/controllers/atlas_rails_smoke_controller.rb:99:in `handled'"])

    AtlasRails.capture_exception(
      error,
      attributes: smoke_attributes("handled"),
      event_id: stable_event_id("handled")
    )
    head :accepted
  end

  def job
    AtlasRailsSmokeJob.perform_now(smoke_id)
  rescue RuntimeError => error
    raise unless error.message == "Atlas Rails job smoke #{smoke_id}"

    head :accepted
  end

  private

  def smoke_id
    params.fetch("smoke_id")
  end

  def smoke_attributes(scenario)
    {
      "atlas.smoke_id" => smoke_id,
      "atlas.smoke.scenario" => scenario
    }
  end

  def stable_event_id(scenario)
    "rails-smoke-#{smoke_id}-#{scenario}"
  end
end

class AtlasRailsSmokeJob < ActiveJob::Base
  queue_as :default

  def perform(smoke_id)
    @atlas_smoke_id = smoke_id
    raise RuntimeError, "Atlas Rails job smoke #{smoke_id}"
  end

  def atlas_exception_attributes
    {
      "atlas.smoke_id" => @atlas_smoke_id || arguments.first,
      "atlas.smoke.scenario" => "active_job"
    }
  end

  def atlas_exception_event_id
    "rails-smoke-#{@atlas_smoke_id || arguments.first}-active-job"
  end
end
