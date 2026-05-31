module AtlasRails
  class Client
    attr_reader :queue

    def initialize(configuration)
      @configuration = configuration
      @configuration.validate!
      @queue = BatchQueue.new(max_size: @configuration.max_queue_size)
      return unless @configuration.exception_monitoring_enabled?

      @normalizer = ExceptionNormalizer.new(@configuration)
      @transport = Transport.new(
        dsn: @configuration.dsn,
        collector_url: @configuration.collector_url,
        http_adapter: @configuration.http_adapter,
        timeout_ms: @configuration.timeout_ms
      )
      @shutdown = false
    end

    def capture_exception(error, attributes: {}, event_id: nil)
      return nil unless @configuration.exception_monitoring_enabled?
      raise StandardError, "AtlasRails client has shut down" if @shutdown

      envelope = @normalizer.normalize(error, attributes: attributes, event_id: event_id)
      @queue.push(envelope)
      envelope
    end

    def flush
      return true unless @configuration.exception_monitoring_enabled?

      exceptions = @queue.drain
      if exceptions.empty?
        @transport.flush
        return true
      end

      @transport.post_exceptions(exceptions)
      @queue.complete(exceptions)
      exceptions = []
      @transport.flush
      true
    rescue Transport::Error
      @queue.requeue(exceptions) if exceptions && !exceptions.empty?
      raise
    end

    def shutdown
      flush
      @shutdown = true
      true
    end

    def pending_count
      @queue.size
    end
  end
end
