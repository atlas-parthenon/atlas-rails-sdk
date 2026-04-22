# Atlas Rails SDK

`atlas-rails-sdk` sends Rails telemetry to Atlas through the same
installation-authenticated, lease-based ingest contract used by the Atlas
server SDKs.

## Install

Add the gem to your Rails app:

```rb
gem "atlas-rails-sdk"
```

Then install dependencies:

```sh
bundle install
```

## Configure

Create one Atlas SDK installation for the Rails service, then add these env
vars to the app:

```sh
ATLAS_INGEST_BASE_URL=https://atlas.example.com
ATLAS_INSTALLATION_ID=inst_...
ATLAS_INSTALLATION_SECRET=atlasins_...
ATLAS_SERVICE_NAME=checkout-api
ATLAS_DEPLOYMENT_ENVIRONMENT=production
```

Optional metadata:

```sh
ATLAS_SERVICE_NAMESPACE=storefront
ATLAS_SERVICE_VERSION=2026-04-22
ATLAS_RELEASE_VERSION=2026.04.22
ATLAS_REPO=github.com/acme/checkout
ATLAS_COMMIT_SHA=abc123def456
```

With those env vars present, the SDK can boot without an initializer.

`ATLAS_INGEST_BASE_URL` is still required because the gem has to know which
Atlas deployment should receive `POST /api/ingest/session`. A Rails process has
no implicit current Atlas origin.

## Optional Initializer

Use an initializer only if you want extra metadata or non-default batch
behavior:

```rb
# config/initializers/atlas.rb
AtlasRails.init do |config|
  config.deployment_environment = ENV.fetch("ATLAS_DEPLOYMENT_ENVIRONMENT", Rails.env)
  config.resource_attrs = {
    component: "checkout"
  }
  config.scope_attrs = {
    team: "payments"
  }
  config.flush_interval_ms = 1_000
end
```

If you prefer Rails config over direct initialization, the Railtie also reads
`config.atlas.*` from `config/application.rb`.

## Instrumentation

There is no automatic controller, job, or HTTP-client instrumentation yet.
Wrap the boundary you care about with `AtlasRails.with_span` and emit logs,
metrics, spans, or exceptions through the top-level API.

```rb
class OrdersController < ApplicationController
  def create
    result =
      AtlasRails.with_span(
        operation_name: "orders.create",
        http_method: request.request_method,
        http_route: "/orders",
        span_kind: "server",
        traceparent: request.headers["traceparent"]
      ) do
        AtlasRails.capture_log(
          body_text: "creating order",
          event_attrs: {
            order_id: params[:id]
          }
        )

        OrderCreator.call(params)
      end

    render json: result
  rescue => error
    AtlasRails.capture_exception(error, operation_name: "orders.create")
    raise
  end
end
```

Job example:

```rb
class SyncOrderJob < ApplicationJob
  def perform(order_id)
    AtlasRails.with_span(
      operation_name: "orders.sync",
      span_kind: "consumer"
    ) do
      OrderSync.call(order_id)
    end
  end
end
```

## Trace Propagation

If the app makes outbound HTTP calls, forward the active span as a W3C
`traceparent` header:

```rb
headers = {}

if (context = AtlasRails.active_span_context)
  headers["traceparent"] = AtlasRails.format_traceparent(context)
end
```

## Shutdown

Long-lived web processes can rely on scheduled flushing plus exception-triggered
flushes. Short-lived scripts, jobs, or one-off tasks should flush before exit:

```rb
AtlasRails.flush
AtlasRails.shutdown
```

## Runtime Contract

- The SDK exchanges `installationId` and `installationSecret` for a lease at
  `POST /api/ingest/session`.
- Events are buffered in memory, grouped into ordered batches, gzip-compressed
  by default, and sent to the lease-provided ingest URL.
- Each batch carries `sequence`, `prevBatchHash`, and `batchHash` so retries are
  idempotent and Atlas can validate the receipt chain.
- `capture_exception` serializes Ruby exceptions into Atlas exception fields and
  sends them through the same batched transport.
- Span APIs emit `trace_span` events with `traceId`, `spanId`, `parentSpanId`,
  `spanKind`, `durationNs`, and exception, HTTP, or DB context.
- Active span context uses `ActiveSupport::IsolatedExecutionState` so nested
  Rails work inherits trace metadata automatically.
- The gem adds `resourceAttrs.framework = "rails"` by default. App-specific
  attrs can extend or override that through `resource_attrs`.

## Public API

- `AtlasRails.init`
- `AtlasRails.configure`
- `AtlasRails.capture_log`
- `AtlasRails.capture_exception`
- `AtlasRails.capture_metric`
- `AtlasRails.capture_span`
- `AtlasRails.start_span`
- `AtlasRails.with_span`
- `AtlasRails.flush`
- `AtlasRails.shutdown`
- `AtlasRails.active_span_context`
- `AtlasRails.parse_traceparent`
- `AtlasRails.format_traceparent`

## Current Limitation

The gem does not yet auto-instrument Rails controllers, ActiveJob, or Net::HTTP
for you. Today you need to opt in explicitly at the request, job, or service
boundary with `with_span`, `start_span`, and `capture_*` calls.

Atlas maintainers should keep transport changes aligned with the installation
and ingest contract docs in the main Atlas repository.
