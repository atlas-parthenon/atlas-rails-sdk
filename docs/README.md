# Maintainer Docs

The root [README.md](../README.md) is the customer setup guide.

V1 is exception-only:

- normalize Ruby exceptions into the Atlas collector envelope
- send batches to local collector `POST /v1/exceptions`
- call collector `POST /v1/flush` during explicit flushes
- keep Atlas installation credentials out of the Rails process
- avoid traces, logs, metrics, sessions, receipts, and direct gateway writes

Run:

```sh
bundle exec rake test
```
