$LOAD_PATH.unshift File.expand_path("../../lib", __dir__)

ENV["RAILS_ENV"] = "test"
ENV.delete("ATLAS_SERVICE_NAME")

require "json"
require "logger"
require "rack/mock"
require "action_controller/railtie"
require "active_job/railtie"
require "atlas_rails"

class RailsSmokeApp < Rails::Application
  config.root = File.expand_path("../tmp/rails_boot_smoke", __dir__)
  config.eager_load = false
  config.secret_key_base = "test-secret"
  config.logger = Logger.new(IO::NULL)
  config.hosts.clear
  config.consider_all_requests_local = false
  config.action_dispatch.show_exceptions = :none
  config.active_job.queue_adapter = :inline
  config.atlas.service_name = "rails-integration"
  config.atlas.collector_url = "http://collector.test"
  config.atlas.browser_rum_enabled = true
  config.atlas.browser_rum_public_key = "rum_pk_rails_boot"
  config.atlas.browser_rum_gateway_url = "https://atlas.test"
end

class SmokeController < ActionController::Base
  def rum
    render inline: "<%= atlas_browser_rum_config_tag %>"
  end

  def boom
    request.env["atlas.exception_attributes"] = {
      "atlas.smoke_id" => "rails-boot-smoke",
      "atlas.smoke.scenario" => "unhandled"
    }
    request.env["atlas.exception_event_id"] = "rails-boot-smoke-unhandled"
    raise RuntimeError, "controller failed"
  end
end

class SmokeJob < ActiveJob::Base
  queue_as :default

  def perform
    raise RuntimeError, "job failed"
  end

  def atlas_exception_attributes
    {
      "atlas.smoke_id" => "rails-boot-smoke",
      "atlas.smoke.scenario" => "active_job"
    }
  end

  def atlas_exception_event_id
    "rails-boot-smoke-active-job"
  end
end

RailsSmokeApp.initialize!

RailsSmokeApp.routes.draw do
  get "/boom", to: "smoke#boom"
  get "/rum", to: "smoke#rum"
end

begin
  Rack::MockRequest.new(RailsSmokeApp).get("/boom")
rescue RuntimeError => error
  raise unless error.message == "controller failed"
end

begin
  SmokeJob.perform_now
rescue RuntimeError => error
  raise unless error.message == "job failed"
end

envelopes = AtlasRails.client.queue.to_a
request_exception = envelopes.find { |envelope| envelope.fetch("message") == "controller failed" }
job_exception = envelopes.find { |envelope| envelope.fetch("message") == "job failed" }
rum_response = Rack::MockRequest.new(RailsSmokeApp).get("/rum")
rum_config_json = rum_response.body.match(%r{<script type="application/json" id="atlas-browser-rum-config">(.*)</script>}m)[1]
rum_config = JSON.parse(rum_config_json)

payload = {
  service_name: AtlasRails.configuration.service_name,
  middleware_installed: RailsSmokeApp.middleware.any? { |entry| entry.klass == AtlasRails::RackMiddleware },
  browser_rum_helper_installed: SmokeController.helpers.respond_to?(:atlas_browser_rum_config_tag),
  browser_rum_config: rum_config,
  browser_rum_config_tag: rum_response.body,
  request_exception: request_exception,
  job_exception: job_exception
}

puts JSON.generate(payload)
