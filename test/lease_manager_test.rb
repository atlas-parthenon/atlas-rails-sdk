require "test_helper"

class AtlasRailsLeaseManagerTest < Minitest::Test
  class FakeTransport
    attr_reader :calls

    def initialize
      @calls = 0
    end

    def create_lease_session(installation_id:, installation_secret:)
      @calls += 1
      {
        batch: {
          compression: "gzip",
          flushIntervalMs: 2_000,
          maxBytes: 1_024,
          maxEvents: 100
        },
        expiresAt: "2999-01-01T00:00:00.000Z",
        highestContiguousSequence: 0,
        ingestUrl: "http://atlas.test/api/ingest/batches",
        leaseToken: "atlas_lease_live",
        sampling: {
          defaultRate: 1
        }
      }
    end
  end

  def test_applies_local_batch_limits_without_exceeding_lease_policy
    transport = FakeTransport.new
    manager = AtlasRails::LeaseManager.new(
      transport,
      flush_interval_ms: 500,
      installation_id: "inst_live",
      installation_secret: "atlas_sec_live",
      max_batch_bytes: 512,
      max_batch_events: 10
    )

    lease = manager.get_lease

    assert_equal 500, lease[:batch][:flush_interval_ms]
    assert_equal 512, lease[:batch][:max_bytes]
    assert_equal 10, lease[:batch][:max_events]
    assert_equal 1, transport.calls

    cached_lease = manager.get_lease
    assert_same lease, cached_lease

    manager.clear_lease
    manager.get_lease

    assert_equal 2, transport.calls
  end

  def test_exposes_default_pending_batch_policy_overrides
    manager = AtlasRails::LeaseManager.new(
      FakeTransport.new,
      flush_interval_ms: 750,
      installation_id: "inst_live",
      installation_secret: "atlas_sec_live",
      max_batch_bytes: 2_048,
      max_batch_events: 25
    )

    assert_equal(
      {
        compression: "gzip",
        flush_interval_ms: 750,
        max_bytes: 2_048,
        max_events: 25
      },
      manager.get_pending_policy
    )
  end
end
