require "time"

module AtlasRails
  class LeaseManager
    DEFAULT_BATCH_POLICY = {
      compression: "gzip",
      flush_interval_ms: 2_000,
      max_bytes: 256 * 1024,
      max_events: 200
    }.freeze

    def initialize(
      transport,
      flush_interval_ms: nil,
      installation_id:,
      installation_secret:,
      max_batch_bytes: nil,
      max_batch_events: nil
    )
      @transport = transport
      @installation_id = installation_id
      @installation_secret = installation_secret
      @local_overrides = {
        flush_interval_ms: flush_interval_ms,
        max_batch_bytes: max_batch_bytes,
        max_batch_events: max_batch_events
      }
      @lease = nil
    end

    def get_pending_policy
      {
        compression: DEFAULT_BATCH_POLICY[:compression],
        flush_interval_ms: @local_overrides[:flush_interval_ms] || DEFAULT_BATCH_POLICY[:flush_interval_ms],
        max_bytes: @local_overrides[:max_batch_bytes] || DEFAULT_BATCH_POLICY[:max_bytes],
        max_events: @local_overrides[:max_batch_events] || DEFAULT_BATCH_POLICY[:max_events]
      }
    end

    def get_lease(force_refresh = false)
      return @lease if !force_refresh && @lease && !expiring_soon?(@lease)

      fetched_lease = @transport.create_lease_session(
        installation_id: @installation_id,
        installation_secret: @installation_secret
      )
      lease_batch = fetched_lease.fetch(:batch)

      @lease = fetched_lease.merge(
        batch: lease_batch.merge(
          compression: lease_batch.fetch(:compression),
          flush_interval_ms: [
            @local_overrides[:flush_interval_ms] || lease_batch.fetch(:flushIntervalMs),
            lease_batch.fetch(:flushIntervalMs)
          ].min,
          max_bytes: [
            @local_overrides[:max_batch_bytes] || lease_batch.fetch(:maxBytes),
            lease_batch.fetch(:maxBytes)
          ].min,
          max_events: [
            @local_overrides[:max_batch_events] || lease_batch.fetch(:maxEvents),
            lease_batch.fetch(:maxEvents)
          ].min
        )
      )
    end

    def clear_lease
      @lease = nil
    end

    private

    def expiring_soon?(lease)
      Time.parse(lease.fetch(:expiresAt)) - Time.now < 5
    end
  end
end
