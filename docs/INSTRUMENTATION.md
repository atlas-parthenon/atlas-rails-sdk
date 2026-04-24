# Instrumentation

## Mental Models

Atlas Rails SDK should behave more like Datadog than Sentry by default.

- Datadog is the primary reference for telemetry-first defaults:
  install once, configure once, auto-instrument broad Rails surfaces, then let
  users add custom spans only where they need more detail.
- Sentry is the secondary reference for Rails-specific exception behavior:
  middleware placement near exception handling, rescued-exception capture, and
  timing-sensitive callback registration.

## Current Auto Instrumentation

- Rack request root spans via `AtlasRails::RackMiddleware`
- Controller child spans via `AtlasRails::ActionControllerInstrumentation`
- ActiveJob enqueue and perform spans via `AtlasRails::ActiveJobInstrumentation`
- Sidekiq enqueue and perform spans via `AtlasRails::SidekiqInstrumentation`
- ActionView render spans via `ActiveSupport::Notifications`
- ActiveRecord SQL spans via `ActiveSupport::Notifications`
- Redis command spans via `AtlasRails::RedisInstrumentation`
- Net::HTTP client spans via `AtlasRails::HttpClientInstrumentation`
- Faraday client spans via `AtlasRails::HttpClientInstrumentation`

## Current Manual Surfaces

- Other Ruby HTTP clients beyond Net::HTTP and Faraday
- gRPC instrumentation

## Design Rules

- Request root spans should start at the top of the Rack stack.
- Nested Rails work should inherit active context automatically.
- Controller, view, SQL, and job spans should be emitted without user wrappers.
- Net::HTTP and Faraday spans should be children of the active span and should
  inject `traceparent` automatically.
- Exception handling should prefer Rails-native behavior over broad monkeypatches
  when the framework already exposes the needed seam.
- Avoid noisy spans for cached or schema-level SQL unless Atlas gains a reason
  to keep them.
- Atlas transport traffic must stay suppressed so collector delivery does not
  recurse into the SDK's own telemetry.
- Automatic instrumentation must be best-effort. Atlas delivery failures should
  be visible to operators but must not fail the host request or job path.

## Maintenance

- When auto-instrumented surfaces change, update:
  - [README.md](../README.md)
  - [AGENTS.md](../AGENTS.md)
  - [TESTING.md](TESTING.md)
  - tests under [`test/`](../test)
- Keep `.github/workflows/smoke.yml` aligned with the real fixture surfaces so
  request traces, ActiveJob propagation, outbound clients, and raw-table asserts
  stay covered end to end.
- Keep collector delivery and the collector-to-Atlas receipt-chain behavior
  aligned with the main Atlas repository.
