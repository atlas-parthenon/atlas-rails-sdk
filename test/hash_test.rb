require "test_helper"

class AtlasRailsHashTest < Minitest::Test
  BASE_BATCH = {
    compression: "gzip",
    events: [
      {
        bodyText: "hello",
        eventAttrs: {
          feature: "cart",
          nested: {
            retry: true
          }
        },
        occurredAt: "2026-04-20T00:00:00.000Z",
        resourceAttrs: {},
        scopeAttrs: {},
        serviceName: "checkout-api",
        signalType: "log_record"
      }
    ],
    installationId: "inst_live",
    sentAt: "2026-04-20T00:00:01.000Z",
    sequence: 1
  }.freeze

  def test_batch_hash_is_stable_across_key_ordering
    first = AtlasRails::Hashing.create_ingest_batch_hash(BASE_BATCH)
    second = AtlasRails::Hashing.create_ingest_batch_hash(
      {
        compression: "gzip",
        events: [
          {
            bodyText: "hello",
            eventAttrs: {
              nested: {
                retry: true
              },
              feature: "cart"
            },
            occurredAt: "2026-04-20T00:00:00.000Z",
            resourceAttrs: {},
            scopeAttrs: {},
            serviceName: "checkout-api",
            signalType: "log_record"
          }
        ],
        installationId: "inst_live",
        sentAt: "2026-04-20T00:00:01.000Z",
        sequence: 1
      }
    )

    assert_equal first, second
  end

  def test_batch_hash_changes_when_payload_changes
    first = AtlasRails::Hashing.create_ingest_batch_hash(BASE_BATCH)
    second = AtlasRails::Hashing.create_ingest_batch_hash(BASE_BATCH.merge(prevBatchHash: "sha256:previous"))

    refute_equal first, second
  end
end
