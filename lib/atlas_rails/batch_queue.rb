module AtlasRails
  class QueueFullError < StandardError; end

  class BatchQueue
    attr_reader :max_size

    def initialize(max_size:)
      @max_size = max_size
      @items = []
      @in_flight = 0
      @mutex = Mutex.new
    end

    def push(item)
      @mutex.synchronize do
        raise QueueFullError, "AtlasRails queue is full" if current_size >= max_size

        @items << item
      end
      item
    end

    def drain
      @mutex.synchronize do
        drained = @items
        @items = []
        @in_flight += drained.length
        drained
      end
    end

    def complete(items)
      @mutex.synchronize do
        @in_flight -= items.length
        @in_flight = 0 if @in_flight.negative?
      end
    end

    def requeue(items)
      @mutex.synchronize do
        @in_flight -= items.length
        @in_flight = 0 if @in_flight.negative?
        raise QueueFullError, "AtlasRails queue is full" if @items.length + @in_flight + items.length > max_size

        @items = items + @items
      end
    end

    def size
      @mutex.synchronize { current_size }
    end

    def empty?
      size.zero?
    end

    def to_a
      @mutex.synchronize { @items.dup }
    end

    private

    def current_size
      @items.length + @in_flight
    end
  end
end
