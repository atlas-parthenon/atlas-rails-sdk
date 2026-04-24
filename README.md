# Atlas Rails SDK

`atlas-rails-sdk` sends Rails telemetry to a local Atlas collector.

The collector owns the Atlas installation credentials, lease exchange, ordered
batch uploads, and receipt-chain semantics. The Rails app only needs to know
how to reach the collector.

The default integration shape is Datadog-like: install once, configure once,
and let the gem auto-instrument the common Rails surfaces. Manual spans are
for custom work, not baseline request wiring.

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

Add these env vars to the Rails app:

```sh
ATLAS_COLLECTOR_URL=http://127.0.0.1:4319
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

The collector process, not the Rails app, holds:

```sh
ATLAS_INGEST_BASE_URL=https://atlas.example.com
ATLAS_INSTALLATION_ID=inst_...
ATLAS_INSTALLATION_SECRET=atlasins_...
```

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

The Railtie auto-instruments these Rails surfaces:

- Rack request roots
- controller actions
- ActionView renders
- ActiveRecord SQL
- `ActiveJob` enqueue and perform
- native Sidekiq enqueue and perform
- Redis commands
- outbound Net::HTTP and Faraday requests

Once the gem is installed and configured, controllers and jobs do not need
wrapper code just to get baseline telemetry.

```rb
class OrdersController < ApplicationController
  def create
    AtlasRails.capture_log(
      body_text: "creating order",
      event_attrs: {
        order_id: params[:id]
      }
    )

    render json: OrderCreator.call(params)
  end
end
```

Custom work inside a request, controller action, or job can still add child
spans:

```rb
result = AtlasRails.with_span(operation_name: "order_creator.call", span_kind: "internal") do
  OrderCreator.call(params)
end
```

`ActiveJob` performs are auto-instrumented too. The gem serializes the active
`traceparent` at enqueue time, then restores it when the job runs:

```rb
class SyncOrderJob < ApplicationJob
  def perform(order_id)
    AtlasRails.capture_log(body_text: "syncing order", event_attrs: { order_id: order_id })
    OrderSync.call(order_id)
  end
end
```

Use `AtlasRails.capture_exception` when the app rescues and suppresses an
exception that should still be reported:

```rb
rescue PaymentGateway::Declined => error
  AtlasRails.capture_exception(error, event_attrs: { order_id: params[:id] })
  render json: { error: "declined" }, status: :payment_required
```

## Trace Propagation

Inbound Rails requests, controller actions, view renders, SQL, `ActiveJob`,
native Sidekiq workers, Redis commands, Net::HTTP, and Faraday work are
automatic.

Net::HTTP and Faraday requests automatically create client spans and inject a
W3C `traceparent` header. For other HTTP clients, forward the active span
manually:

```rb
headers = {}

if (context = AtlasRails.active_span_context)
  headers["traceparent"] = AtlasRails.format_traceparent(context)
end
```

## Shutdown

Long-lived web processes can rely on scheduled flushing plus immediate
background flushes after exception capture. Atlas delivery is best-effort on
the request and job path, so transport failures do not raise back into the host
app. Short-lived scripts, jobs, or one-off tasks should flush before exit:

```rb
AtlasRails.flush
AtlasRails.shutdown
```

## Runtime Contract

- The SDK buffers Atlas-native envelopes in memory and posts them to
  `POST /v1/events` on the configured collector.
- Explicit `flush` and `shutdown` calls also trigger the collector
  `POST /v1/flush` route so short-lived processes can wait for delivery.
- `capture_exception` serializes Ruby exceptions into Atlas exception fields and
  sends them through the same batched transport.
- Span APIs emit `trace_span` events with `traceId`, `spanId`, `parentSpanId`,
  `spanKind`, `durationNs`, and exception, HTTP, or DB context.
- Active span context uses `ActiveSupport::IsolatedExecutionState` so nested
  Rails work inherits trace metadata automatically.
- The Railtie installs Rack, controller, notification, and ActiveJob hooks so
  requests, controller actions, renders, SQL, enqueues, and performs emit
  spans without per-controller or per-job wrapper code.
- If Sidekiq is loaded, the Railtie also adds client and server middleware so
  non-ActiveJob Sidekiq workers emit producer and consumer spans without
  touching worker code.
- If the `redis` gem is loaded, the Railtie also instruments Redis client
  commands as `client` spans with `dbSystem=redis`.
- The Railtie also auto-instruments outbound Net::HTTP and Faraday requests as
  client spans and injects `traceparent` automatically.
- ActiveJob serialization carries the active `traceparent` so enqueued jobs
  continue the current trace when they execute.
- Atlas suppresses auto-instrumentation around collector traffic so the SDK
  does not trace its own ingest transport.
- Automatic request, controller, job, and worker instrumentation never blocks
  the host app on Atlas delivery. Explicit `flush` and `shutdown` calls still
  surface transport failures so scripts and operators can detect them.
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

The gem still does not auto-instrument every Ruby client surface. Today
Net::HTTP, Faraday, and Redis are automatic, but other HTTP clients and gRPC
still need explicit instrumentation and header propagation.

## Maintainers

Maintainer docs live in [docs/README.md](docs/README.md). Atlas maintainers
should keep collector-to-Atlas transport changes aligned with the installation
and ingest contract docs in the main Atlas repository.
