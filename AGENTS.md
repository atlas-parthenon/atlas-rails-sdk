# Atlas Rails SDK Agent Rules

Atlas Rails SDK is the standalone Ruby gem that sends Rails exception telemetry to Atlas and can bootstrap Browser RUM config for Rails layouts.

## Start Here

- [README.md](README.md)
- [docs/README.md](docs/README.md)

## Working Rules

- Keep the customer setup shape minimal: `gem`, env vars, optional initializer.
- Keep V1 scoped to server exceptions plus optional Browser RUM config: no traces, logs, metrics, leases, receipts, SQL instrumentation, Redis instrumentation, outbound HTTP instrumentation, Ruby-side browser ingest, or direct browser gateway writes from Ruby.
- Keep the credential boundary hard: `ATLAS_DSN` is server-side exception transport only; Browser RUM uses `ATLAS_BROWSER_RUM_PUBLIC_KEY` and inert config rendered by `atlas_browser_rum_config_tag`.
- Do not require controller or job wrapper code for default request and job exception coverage.
- Prefer Rails-native hooks such as Railties, middleware insertion, and ActiveJob callbacks over customer-authored wrappers.
- Keep manual `capture_exception` first-class for handled exceptions.
- Suppress Atlas's own collector traffic so the SDK never captures itself.
- Keep Browser RUM capture in `@atlas/sdk-browser`; do not add Rails response rewriting or automatic script injection.
- When changing instrumented surfaces, update tests and both maintainer docs and customer docs in the same change.
- Keep Atlas ingest contract semantics aligned with the main Atlas repository.
