# Atlas Rails SDK Agent Rules

Atlas Rails SDK is the standalone Ruby gem that sends Rails exception telemetry to Atlas.

## Start Here

- [README.md](README.md)
- [docs/README.md](docs/README.md)

## Working Rules

- Keep the customer setup shape minimal: `gem`, env vars, optional initializer.
- Keep V1 exception-only: no traces, logs, metrics, sessions, leases, receipts, SQL instrumentation, Redis instrumentation, outbound HTTP instrumentation, or direct gateway writes.
- Do not require controller or job wrapper code for default request and job exception coverage.
- Prefer Rails-native hooks such as Railties, middleware insertion, and ActiveJob callbacks over customer-authored wrappers.
- Keep manual `capture_exception` first-class for handled exceptions.
- Suppress Atlas's own collector traffic so the SDK never captures itself.
- When changing instrumented surfaces, update tests and both maintainer docs and customer docs in the same change.
- Keep Atlas ingest contract semantics aligned with the main Atlas repository.
