# Atlas Rails SDK

`atlas-rails-sdk` sends exception telemetry from Rails and Ruby code to Atlas and can render Browser RUM configuration for Rails layouts.

Server exceptions and Browser RUM use different credentials. The Rails process reads `ATLAS_DSN`, strips credentials from the request URL, and sends normalized exception envelopes directly to Atlas gateway `POST /api/ingest/exceptions` with SDK installation credentials in headers. Browser RUM uses `ATLAS_BROWSER_RUM_PUBLIC_KEY` and never exposes the server exception DSN to browser code. A local collector remains available as an explicit advanced exception deployment mode.

## Install

```rb
gem "atlas-rails-sdk"
```

```sh
bundle install
```

## Configure Server Exceptions

Required in the Rails app:

```sh
ATLAS_DSN=https://<installation-id>:<installation-secret>@atlas.example.com/api/ingest/exceptions
ATLAS_SERVICE_NAME=checkout-api
```

Optional:

```sh
ATLAS_SERVICE_NAMESPACE=commerce
ATLAS_DEPLOYMENT_ENVIRONMENT=development
ATLAS_RELEASE_VERSION=2026.05.03
ATLAS_COMMIT_SHA=abc123
ATLAS_SDK_ENABLED=true
ATLAS_EXCEPTION_MONITORING_ENABLED=true
ATLAS_TIMEOUT_MS=5000
ATLAS_MAX_QUEUE_SIZE=100
```

For advanced local collector deployments, set `ATLAS_COLLECTOR_URL` instead of `ATLAS_DSN`:

```sh
ATLAS_COLLECTOR_URL=http://127.0.0.1:4319
ATLAS_SERVICE_NAME=checkout-api
```

You can also configure explicitly:

```rb
AtlasRails.configure do |config|
  config.dsn = ENV.fetch("ATLAS_DSN")
  config.service_name = ENV.fetch("ATLAS_SERVICE_NAME")
  config.deployment_environment = Rails.env
end
```

Inside a Rails app you can use `config.atlas`:

```rb
module Checkout
  class Application < Rails::Application
    config.atlas.service_name = "checkout-api"
    config.atlas.service_namespace = "commerce"
    config.atlas.deployment_environment = Rails.env
    config.atlas.dsn = Rails.application.credentials.atlas_dsn
  end
end
```

When Rails is present, the Railtie installs request and ActiveJob exception capture after configuration.

## Configure Browser RUM

Browser RUM is optional. The Rails SDK renders inert JSON config for pages, then your JavaScript initializes `@atlas/sdk-browser`. Browser telemetry is sent from the browser to Atlas with a public RUM key; it does not use `ATLAS_DSN`.

```sh
ATLAS_SERVICE_NAME=checkout-api
ATLAS_BROWSER_RUM_ENABLED=true
ATLAS_BROWSER_RUM_PUBLIC_KEY=rum_pk_...
ATLAS_BROWSER_RUM_GATEWAY_URL=https://atlas.example.com
ATLAS_BROWSER_RUM_SAMPLE_RATE=100
ATLAS_BROWSER_RUM_REPLAY_ENABLED=false
ATLAS_BROWSER_RUM_REPLAY_SAMPLE_RATE=1
ATLAS_BROWSER_RUM_MASK_SELECTORS=.email,[data-private]
ATLAS_BROWSER_RUM_BLOCK_SELECTORS=.payment
ATLAS_BROWSER_RUM_IGNORE_SELECTORS=.atlas-ignore
```

Install the browser SDK in the JavaScript app that owns your Rails frontend bundle:

```sh
pnpm add @atlas/sdk-browser
```

Render the config tag from a layout:

```erb
<%= atlas_browser_rum_config_tag %>
```

Then initialize the browser SDK from your application JavaScript:

```ts
import { createAtlasBrowserClient } from "@atlas/sdk-browser";

const element = document.getElementById("atlas-browser-rum-config");
const config = element ? JSON.parse(element.textContent || "{}") : null;

if (config?.publicKey) {
  createAtlasBrowserClient(config);
}
```

Replay is disabled by default. The browser SDK supports replay only when application JavaScript supplies a replay recorder adapter; this gem does not ship a vendored browser bundle or recorder.

## Manual Capture

```rb
begin
  Checkout.call
rescue PaymentGateway::Declined => error
  AtlasRails.capture_exception(
    error,
    attributes: {
      "http.route" => "/orders",
      "atlas.smoke_id" => ENV["SMOKE_ID"]
    },
    event_id: "stable-event-id"
  )
  raise
end
```

`capture_exception` buffers the normalized envelope in memory. Use `flush` in scripts, tests, and short-lived jobs:

```rb
AtlasRails.flush
AtlasRails.shutdown
```

In direct mode, `flush` posts queued exceptions to the gateway endpoint encoded in `ATLAS_DSN`. In collector mode, `flush` posts queued exceptions to `POST /v1/exceptions`, then calls collector `POST /v1/flush`. If delivery fails, queued exceptions remain in memory for retry and `flush` raises.

## Rails Auto-Capture

The Railtie captures:

- unhandled request exceptions and re-raises them
- Rails-rescued exceptions exposed at `action_dispatch.exception` when the response status is 5xx
- ActiveJob perform exceptions and re-raises them

Automatic capture adds request and job attributes such as `http.method`, `http.route`, `http.status_code`, `route`, `transaction`, `rails.controller`, `rails.action`, `rails.request_id`, `job.class`, `job.id`, `job.queue`, and bounded `request`/`job` context objects. The SDK also adds runtime, OS, SDK, package/module, release, environment, handled state, mechanism, and Sentry-compatible stack frame aliases to every normalized exception.

The SDK does not capture request bodies, cookies, authorization headers, or raw user emails by default. Applications can pass explicit user or business context through `capture_exception` attributes when that is intentional.

Automatic request and ActiveJob captures flush through the configured transport immediately. Automatic capture is best-effort: SDK queue or transport failures do not replace host app request or job failures. Explicit `flush` still surfaces transport failures for scripts and tests.

## Local Atlas Smoke

The repo includes an embedded Rails fixture runner that exercises:

- an unhandled controller exception
- a handled manual `capture_exception`
- an ActiveJob perform exception
- Browser RUM config rendering, and Browser RUM event ingest when public RUM env vars are present

Start local Atlas gateway and worker from the Atlas repo, then provision fixture credentials:

```sh
cp .env.example .env
docker compose up -d atlas-db atlas-gateway atlas-worker
pnpm fixture:rails:provision
```

Provisioning prints an `ATLAS_DSN` for direct gateway mode and Browser RUM public-key env vars. If you use collector mode instead, start the collector with the printed collector exports.

Collector mode:

```sh
pnpm --filter @atlas/collector dev
```

In this SDK repo, use the printed Rails app exports and run the live smoke plus Atlas assertion:

```sh
ATLAS_REPO_PATH=/path/to/atlas bundle exec ruby bin/rails-atlas-smoke --smoke-id=local-smoke
```

`bin/rails-atlas-smoke` runs the Rails fixture twice with the same stable event IDs, then runs `pnpm fixture:rails:assert -- --smoke-id=<id>` in the Atlas repo. That verifies raw exception rows, `telemetry.exception.received`, issue occurrences, projected issues, and duplicate prevention. When `ATLAS_BROWSER_RUM_PUBLIC_KEY` and `ATLAS_BROWSER_RUM_GATEWAY_URL` are set, it also sends one Browser RUM pageview and verifies `browser_sessions` and `browser_events` rows.

You can also run each step manually:

```sh
SMOKE_ID=local-smoke bundle exec ruby bin/rails-smoke --smoke-id=local-smoke
```

The smoke uses stable event IDs:

- `rails-smoke-<smoke-id>-unhandled`
- `rails-smoke-<smoke-id>-handled`
- `rails-smoke-<smoke-id>-active-job`

Each exception carries `atlas.smoke_id`, so Atlas can verify ingest and projection:

```sh
pnpm fixture:rails:assert -- --smoke-id=local-smoke
```

Browser RUM can be asserted separately:

```sh
pnpm fixture:rails:assert -- --smoke-id=local-smoke --browser-rum --no-exceptions --browser-public-key=$ATLAS_BROWSER_RUM_PUBLIC_KEY --browser-origin=$ATLAS_BROWSER_RUM_ORIGIN
```

For a local SDK-only check that does not contact the collector:

```sh
ATLAS_SERVICE_NAME=fixture ATLAS_DSN=https://installation:secret@gateway.test/api/ingest/exceptions ATLAS_RAILS_SMOKE_SKIP_FLUSH=true bundle exec ruby bin/rails-smoke --smoke-id=local-smoke
```

The Rails boot smoke also renders `atlas_browser_rum_config_tag` and asserts that the browser config contains only public RUM settings.

## Envelope Contract

The SDK sends this exception envelope shape:

```json
{
  "exceptions": [
    {
      "eventId": "stable-event-id",
      "type": "RuntimeError",
      "message": "boom",
      "stack": "RuntimeError: boom\napp/controllers/orders_controller.rb:42:in `create'",
      "stackFrames": [
        {
          "functionName": "create",
          "function": "create",
          "fileName": "app/controllers/orders_controller.rb",
          "filename": "app/controllers/orders_controller.rb",
          "lineNumber": 42,
          "lineno": 42,
          "inApp": true,
          "in_app": true,
          "raw": "app/controllers/orders_controller.rb:42:in `create'"
        }
      ],
      "occurredAt": "2026-05-03T12:30:00.000Z",
      "service": {
        "name": "checkout-api",
        "namespace": "commerce",
        "environment": "development",
        "release": "2026.05.03",
        "commitSha": "abc123"
      },
      "attributes": {
        "framework": "rails",
        "level": "error",
        "platform": "ruby",
        "environment": "development",
        "release": "2026.05.03",
        "serverName": "checkout-web-01",
        "server_name": "checkout-web-01",
        "handled": false,
        "mechanism": {
          "type": "rack",
          "handled": false
        },
        "contexts": {
          "runtime": {
            "name": "ruby",
            "version": "3.4.1"
          },
          "os": {
            "name": "linux",
            "machine": "aarch64"
          }
        },
        "sdk": {
          "name": "atlas.ruby.rails",
          "version": "0.1.0",
          "packages": [
            { "name": "gem:rails", "version": "7.2.3.1" }
          ]
        },
        "modules": {
          "rails": "7.2.3.1"
        },
        "stackFrames": [
          {
            "functionName": "create",
            "function": "create",
            "fileName": "app/controllers/orders_controller.rb",
            "filename": "app/controllers/orders_controller.rb",
            "lineNumber": 42,
            "lineno": 42,
            "inApp": true,
            "in_app": true,
            "raw": "app/controllers/orders_controller.rb:42:in `create'"
          }
        ],
        "http.route": "/orders",
        "route": "/orders",
        "transaction": "orders#create",
        "rails.controller": "orders",
        "rails.action": "create"
      }
    }
  ]
}
```

## Checks

```sh
bundle exec rake test
```
