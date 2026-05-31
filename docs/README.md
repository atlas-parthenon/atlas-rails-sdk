# Maintainer Docs

The root [README.md](../README.md) is the customer setup guide.

V1 supports server exception telemetry plus an optional Browser RUM config bootstrap:

- normalize Ruby exceptions into the Atlas collector envelope
- send batches directly to Atlas gateway `POST /api/ingest/exceptions` from `ATLAS_DSN`
- keep collector mode available only when `ATLAS_COLLECTOR_URL` is explicitly configured
- auto-capture Rails request and ActiveJob perform exceptions when configured
- render inert Browser RUM JSON config through `AtlasRails::BrowserRumHelper`
- keep browser capture, queueing, privacy handling, and ingest in `@atlas/sdk-browser`
- avoid traces, logs, metrics, receipts, SQL instrumentation, Redis instrumentation, outbound HTTP instrumentation, and Ruby-side browser ingest

Rails auto-capture is best-effort. Request and job paths flush immediately, re-raise the host exception, and swallow SDK capture failures. Scripts and tests should use explicit `AtlasRails.flush` when they need observable manual-capture delivery. Direct mode does not require a collector flush endpoint; collector mode still calls `/v1/flush`.

Every normalized exception carries Atlas/Sentry-compatible enrichment inside `attributes`: level, platform, release, environment, server name, handled/mechanism state, runtime and OS contexts, SDK metadata, bounded loaded gem modules/packages, and stack frame aliases. Request capture adds route, transaction, status, controller/action, request ID, and a bounded request context without body, cookie, authorization, or raw user email capture. ActiveJob capture adds transaction-like job class, queue, execution, and priority context.

Browser RUM configuration lives in `lib/atlas_rails/configuration.rb`, `lib/atlas_rails/browser_rum_helper.rb`, and `lib/atlas_rails/railtie.rb`. The helper returns `{}` and renders no tag unless Browser RUM is enabled with `ATLAS_BROWSER_RUM_PUBLIC_KEY`, `ATLAS_BROWSER_RUM_GATEWAY_URL`, and `ATLAS_SERVICE_NAME`. Rendered config includes public key, gateway URL, service context, sampling, replay flags, and privacy selectors. It must never include `ATLAS_DSN`, SDK installation IDs, or SDK installation secrets.

Replay remains an application JavaScript concern. The Rails SDK only passes replay flags/selectors through config; it does not ship a browser bundle, rrweb adapter, replay recorder, or replay object storage integration.

## Browser Bundle Decision

V1 is config-only. Rails apps install `@atlas/sdk-browser` in their JavaScript bundle and use `atlas_browser_rum_config_tag` to pass public config from Rails to that bundle. Do not vendor `@atlas/sdk-browser`, rrweb, or a generated browser asset into this gem in this scope.

Revisit a bundled asset only in a separate scope that covers Sprockets, Propshaft, importmap, jsbundling, CSP, browser SDK versioning, and replay-recorder startup tests.

## Smoke Fixture

`bin/rails-smoke` runs the embedded fixture in `smoke/rails_fixture.rb` with three scenarios:

- `unhandled`: controller raises and Rack middleware captures it
- `handled`: controller manually calls `AtlasRails.capture_exception`
- `active_job`: controller runs an inline ActiveJob that raises

The smoke fixture also renders `atlas_browser_rum_config_tag`. When `ATLAS_RAILS_SMOKE_BROWSER_RUM=true` or Browser RUM is fully configured, it sends one minimal browser pageview batch to `/api/ingest/browser-events` using `ATLAS_BROWSER_RUM_PUBLIC_KEY`, `ATLAS_BROWSER_RUM_GATEWAY_URL`, and `ATLAS_BROWSER_RUM_ORIGIN`.

The boot smoke in `test/support/rails_boot_smoke.rb` renders `atlas_browser_rum_config_tag` through the Railtie-registered ActionView helper. `test/browser_rum_helper_test.rb` covers disabled state, missing config, JSON escaping, browser SDK option shape, release/commit metadata, privacy selectors, and credential exclusion.

All three scenarios use stable event IDs and include `atlas.smoke_id` in attributes. A live Atlas smoke is complete when the Rails fixture has been sent to Atlas and Atlas has verified persisted/projected state:

```sh
ATLAS_REPO_PATH=/path/to/atlas bundle exec ruby bin/rails-atlas-smoke --smoke-id=local-smoke
```

`bin/rails-atlas-smoke` runs the Rails fixture twice with the same event IDs, then runs this command in the Atlas repo:

```sh
pnpm fixture:rails:assert -- --smoke-id=local-smoke
```

If Browser RUM env vars are present, `bin/rails-atlas-smoke` adds `--browser-rum`, `--browser-public-key`, and `--browser-origin` to the Atlas assertion. Use `--no-exceptions --browser-rum --browser-public-key=<key> --browser-origin=<origin>` with `pnpm fixture:rails:assert` to validate Browser RUM rows separately.

Run:

```sh
bundle exec rake test
```
