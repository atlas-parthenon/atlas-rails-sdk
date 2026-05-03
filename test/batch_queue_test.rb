require "test_helper"

class BatchQueueTest < Minitest::Test
  def test_enforces_max_size
    queue = AtlasRails::BatchQueue.new(max_size: 1)
    queue.push("first")

    assert_raises(AtlasRails::QueueFullError) do
      queue.push("second")
    end
  end

  def test_drain_and_requeue_preserve_retry_order
    queue = AtlasRails::BatchQueue.new(max_size: 10)
    queue.push("first")
    queue.push("second")

    drained = queue.drain
    assert_empty queue.to_a

    queue.push("third")
    queue.requeue(drained)

    assert_equal ["first", "second", "third"], queue.to_a
  end

  def test_in_flight_items_count_against_max_size
    queue = AtlasRails::BatchQueue.new(max_size: 1)
    drained = nil
    queue.push("first")
    drained = queue.drain

    assert_raises(AtlasRails::QueueFullError) do
      queue.push("second")
    end

    queue.requeue(drained)

    assert_equal ["first"], queue.to_a
  end
end
