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

It then:

1. boots Atlas against Postgres
2. provisions a Rails fixture installation through the Atlas helper
3. runs the observability fixture against the current SDK checkout
4. sends one Faraday request-path smoke and one ActiveJob Net::HTTP smoke
5. verifies recent raw rows through Atlas’s assertion script

That workflow is the main guardrail for end-to-end Rails ingest behavior.
