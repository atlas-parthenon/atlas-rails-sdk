require "json"
require "logger"
require "net/http"
require "rack/mock"
require "uri"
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
      "active_job" => trigger_active_job(request, smoke_id),
      "browser_rum_config" => trigger_browser_rum_config(request)
    }
    results["browser_rum"] = trigger_browser_rum(smoke_id) if browser_rum_smoke_enabled? && flush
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
      get "/atlas-smoke/rum-config", to: "atlas_rails_smoke#rum_config"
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

  def trigger_browser_rum_config(request)
    response = request.get("/atlas-smoke/rum-config")
    json = response.body[%r{<script type="application/json" id="atlas-browser-rum-config">(.*)</script>}m, 1]
    config = json ? JSON.parse(json) : {}
    dsn = ENV["ATLAS_DSN"]
    contains_dsn = response.body.include?("ATLAS_DSN") || (dsn ? response.body.include?(dsn) : false)
    raise "Browser RUM config rendered server DSN" if contains_dsn

    {
      "status" => response.status,
      "configured" => !config.empty?,
      "config" => config,
      "contains_dsn" => contains_dsn
    }
  end

  def trigger_browser_rum(smoke_id)
    configuration = AtlasRails.configuration
    unless configuration.browser_rum_configured?
      raise "Browser RUM smoke requires ATLAS_BROWSER_RUM_ENABLED, ATLAS_BROWSER_RUM_PUBLIC_KEY, ATLAS_BROWSER_RUM_GATEWAY_URL, and ATLAS_SERVICE_NAME"
    end

    uri = URI("#{configuration.browser_rum_gateway_url}/api/ingest/browser-events")
    session_id = "rails-rum-#{smoke_id}"
    request = Net::HTTP::Post.new(uri)
    request["content-type"] = "application/json"
    request["origin"] = browser_rum_origin
    request.body = JSON.generate(
      publicKey: configuration.browser_rum_public_key,
      session: {
        sessionId: session_id,
        initialPath: "/atlas-smoke/rum-config",
        metadata: {
          "atlas.smoke_id": smoke_id,
          "atlas.smoke.source": "atlas-rails-sdk"
        }
      },
      events: [
        {
          type: "pageview",
          path: "/atlas-smoke/rum-config",
          payload: {
            "atlas.smoke_id": smoke_id,
            "atlas.smoke.scenario": "browser_rum"
          }
        }
      ]
    )
    response = Net::HTTP.start(uri.host, uri.port, use_ssl: uri.scheme == "https", open_timeout: 5, read_timeout: 5) do |http|
      http.request(request)
    end

    unless response.code.to_i == 202
      raise "Browser RUM smoke failed with #{response.code}: #{response.body}"
    end

    {
      "status" => response.code.to_i,
      "session_id" => session_id,
      "origin" => browser_rum_origin
    }
  end

  def browser_rum_smoke_enabled?
    ENV["ATLAS_RAILS_SMOKE_BROWSER_RUM"] == "true" || AtlasRails.configuration.browser_rum_configured?
  end

  def browser_rum_origin
    ENV["ATLAS_BROWSER_RUM_ORIGIN"] || "http://rails-fixture.test"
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
  config.atlas.browser_rum_enabled = ENV.fetch("ATLAS_BROWSER_RUM_ENABLED", "false") == "true"
  config.atlas.browser_rum_public_key = ENV["ATLAS_BROWSER_RUM_PUBLIC_KEY"]
  config.atlas.browser_rum_gateway_url = ENV["ATLAS_BROWSER_RUM_GATEWAY_URL"]
  config.atlas.browser_rum_sample_rate = ENV["ATLAS_BROWSER_RUM_SAMPLE_RATE"] if ENV["ATLAS_BROWSER_RUM_SAMPLE_RATE"]
  config.atlas.browser_rum_replay_enabled = ENV.fetch("ATLAS_BROWSER_RUM_REPLAY_ENABLED", "false") == "true"
  config.atlas.browser_rum_replay_sample_rate = ENV["ATLAS_BROWSER_RUM_REPLAY_SAMPLE_RATE"] if ENV["ATLAS_BROWSER_RUM_REPLAY_SAMPLE_RATE"]
  config.atlas.browser_rum_mask_selectors = ENV["ATLAS_BROWSER_RUM_MASK_SELECTORS"] if ENV["ATLAS_BROWSER_RUM_MASK_SELECTORS"]
  config.atlas.browser_rum_block_selectors = ENV["ATLAS_BROWSER_RUM_BLOCK_SELECTORS"] if ENV["ATLAS_BROWSER_RUM_BLOCK_SELECTORS"]
  config.atlas.browser_rum_ignore_selectors = ENV["ATLAS_BROWSER_RUM_IGNORE_SELECTORS"] if ENV["ATLAS_BROWSER_RUM_IGNORE_SELECTORS"]
end

class AtlasRailsSmokeController < ActionController::Base
  def healthz
    render plain: "ok"
  end

  def rum_config
    render inline: "<%= atlas_browser_rum_config_tag %>"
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
