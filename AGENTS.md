# Atlas Rails SDK Agent Rules

Atlas Rails SDK is the standalone Ruby gem that sends Rails telemetry to Atlas.

## Start Here

- [README.md](README.md)
- [docs/README.md](docs/README.md)
- [docs/INSTRUMENTATION.md](docs/INSTRUMENTATION.md)
- [docs/TESTING.md](docs/TESTING.md)

## Working Rules

- Keep the customer setup shape minimal: `gem`, env vars, optional initializer.
- Do not require controller or job wrapper code for default request and job coverage.
- Use Datadog as the primary reference for instrumentation breadth, middleware placement, and telemetry-first defaults.
- Use Sentry as the secondary reference for Rails exception semantics, callback timing, and rescued-exception behavior.
- Prefer Rails-native hooks such as Railties, middleware insertion, callbacks, and `ActiveSupport::Notifications` over customer-authored wrappers.
- Keep manual APIs like `with_span` and `capture_exception` for custom child spans and suppressed exceptions, not baseline integration.
- When adding outbound client coverage, suppress Atlas's own lease and batch traffic so the SDK never traces itself.
- When changing instrumented surfaces, update tests and both maintainer docs and customer docs in the same change.
- Keep the end-to-end smoke in `.github/workflows/smoke.yml` passing alongside the in-repo test suite.
- Keep Atlas ingest contract semantics aligned with the main Atlas repository.
