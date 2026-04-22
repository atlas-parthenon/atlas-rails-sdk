require "json"

module AtlasRails
  class BatchQueue
    def initialize
      @items = []
    end

    def enqueue(event)
      @items << event
    end

    def size
      @items.length
    end

    def peek_batch(policy)
      batch = []

      @items.each do |event|
        next_batch = batch + [event]
        next_bytes = JSON.generate(next_batch).bytesize

        break if !batch.empty? && next_bytes > policy[:max_bytes]

        batch << event
        break if batch.length >= policy[:max_events]
      end

      batch
    end

    def commit_batch(batch_size)
      @items.shift(batch_size)
    end
  end
end
