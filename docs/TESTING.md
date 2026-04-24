# Testing

## Local Layers

- `bundle exec rake test`
  covers unit and integration-style tests inside the gem.
- the Rails fixture smoke uses the sibling `atlas` and
  `test-rails-observability` repositories to prove the current SDK against a
  live Atlas control plane and raw-table writes.

## Local Smoke

From the `atlas-rails-sdk` checkout:

1. start Atlas and Postgres from the sibling Atlas repo
2. provision a fixture installation from Atlas
3. run the sibling Rails fixture against this SDK checkout with a Bundler local
   override
4. hit both the request-path Faraday smoke and the ActiveJob Net::HTTP smoke
5. assert raw `sdk_ingest_batches`, `telemetry_events`, and `metric_points`
   rows through the Atlas helper script

The Atlas-side commands are:

```sh
pnpm --dir ../atlas fixture:rails:provision -- --fixture rails-observability
pnpm --dir ../atlas fixture:rails:assert -- --fixture rails-observability --installation-id inst_... --smoke-id local-smoke
```

## CI Smoke

`.github/workflows/smoke.yml` checks out three repositories together:

- this SDK repo
- `atlas-parthenon/atlas`
- `atlas-parthenon/test-rails-observability`

That workflow needs a repo secret named `ATLAS_PRIVATE_REPO_READ_TOKEN` with
fine-grained read access to the sibling private repositories. Without it,
GitHub falls back to the workflow `github.token`, which cannot read those
private checkouts.

It then:

1. boots Atlas against Postgres
2. provisions a Rails fixture installation through the Atlas helper
3. starts a local Atlas collector with the provisioned install credentials
4. runs the observability fixture against the current SDK checkout with
   `ATLAS_COLLECTOR_URL` pointed at that collector
5. sends one Faraday request-path smoke and one ActiveJob Net::HTTP smoke
6. retries Atlas’s raw-row assertion until the SDK’s scheduled flush has pushed
   the finished request and job spans

That workflow is the main guardrail for end-to-end Rails ingest behavior.
It also caches Atlas’s pnpm store and the fixture app’s Bundler path, so repeat
smoke runs should avoid full cold installs unless the lockfiles or gemspec
change.
The Atlas install is also scoped to the root package plus `@atlas/web` and its
dependency closure, plus `@atlas/collector`, instead of the full monorepo.

The workflow uses a Bundler local override to point the fixture app at the
current SDK checkout, so it disables Bundler's local branch and revision checks
for that install step and creates a local `main` ref at the checkout commit.
The fixture Gemfile tracks `main`, but CI needs to prove the pull request
branch before it is merged.

Until the collector cutover lands in Atlas `main`, this smoke workflow checks
out the Atlas branch that contains `@atlas/collector`.
