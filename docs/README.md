# Maintainer Docs

The root [README.md](../README.md) is the customer setup guide.

V1 is exception-only:

- normalize Ruby exceptions into the Atlas collector envelope
- send batches to local collector `POST /v1/exceptions`
- call collector `POST /v1/flush` during explicit flushes
- auto-capture Rails request and ActiveJob perform exceptions when configured
- keep Atlas installation credentials out of the Rails process
- avoid traces, logs, metrics, sessions, receipts, and direct gateway writes

Rails auto-capture is best-effort. Request and job paths re-raise the host exception and swallow SDK capture failures. Scripts and tests should use explicit `AtlasRails.flush` when they need observable collector delivery.

## Smoke Fixture

`bin/rails-smoke` runs the embedded fixture in `smoke/rails_fixture.rb` with three scenarios:

- `unhandled`: controller raises and Rack middleware captures it
- `handled`: controller manually calls `AtlasRails.capture_exception`
- `active_job`: controller runs an inline ActiveJob that raises

All three scenarios use stable event IDs and include `atlas.smoke_id` in attributes. A live Atlas smoke is complete when:

```sh
bundle exec ruby bin/rails-smoke --smoke-id=local-smoke
```

is followed by this command in the Atlas repo:

```sh
pnpm fixture:rails:assert -- --smoke-id=local-smoke
```

Run:

```sh
bundle exec rake test
```
