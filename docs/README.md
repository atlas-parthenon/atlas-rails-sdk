# Maintainer Docs

The root [README.md](../README.md) is the customer setup guide.

V1 is exception-only:

- normalize Ruby exceptions into the Atlas collector envelope
- send batches directly to Atlas gateway `POST /api/ingest/exceptions` from `ATLAS_DSN`
- keep collector mode available only when `ATLAS_COLLECTOR_URL` is explicitly configured
- auto-capture Rails request and ActiveJob perform exceptions when configured
- avoid traces, logs, metrics, sessions, receipts, SQL instrumentation, and Redis instrumentation

Rails auto-capture is best-effort. Request and job paths flush immediately, re-raise the host exception, and swallow SDK capture failures. Scripts and tests should use explicit `AtlasRails.flush` when they need observable manual-capture delivery. Direct mode does not require a collector flush endpoint; collector mode still calls `/v1/flush`.

Every normalized exception carries Atlas/Sentry-compatible enrichment inside `attributes`: level, platform, release, environment, server name, handled/mechanism state, runtime and OS contexts, SDK metadata, bounded loaded gem modules/packages, and stack frame aliases. Request capture adds route, transaction, status, controller/action, request ID, and a bounded request context without body, cookie, authorization, or raw user email capture. ActiveJob capture adds transaction-like job class, queue, execution, and priority context.

## Smoke Fixture

`bin/rails-smoke` runs the embedded fixture in `smoke/rails_fixture.rb` with three scenarios:

- `unhandled`: controller raises and Rack middleware captures it
- `handled`: controller manually calls `AtlasRails.capture_exception`
- `active_job`: controller runs an inline ActiveJob that raises

All three scenarios use stable event IDs and include `atlas.smoke_id` in attributes. A live Atlas smoke is complete when the Rails fixture has been sent to Atlas and Atlas has verified persisted/projected state:

```sh
ATLAS_REPO_PATH=/path/to/atlas bundle exec ruby bin/rails-atlas-smoke --smoke-id=local-smoke
```

`bin/rails-atlas-smoke` runs the Rails fixture twice with the same event IDs, then runs this command in the Atlas repo:

```sh
pnpm fixture:rails:assert -- --smoke-id=local-smoke
```

Run:

```sh
bundle exec rake test
```
