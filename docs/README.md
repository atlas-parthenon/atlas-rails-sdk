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

Run:

```sh
bundle exec rake test
```
