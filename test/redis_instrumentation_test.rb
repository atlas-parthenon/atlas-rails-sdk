require "json"
require "test_helper"

class AtlasRailsRedisInstrumentationTest < Minitest::Test
  class FakeRedisClientBase
    attr_reader :calls

    def initialize
      @calls = []
    end

    def call(*command, **kwargs)
      @calls << { method: :call, command: command, kwargs: kwargs }
      "OK"
    end

    def call_v(command)
      @calls << { method: :call_v, command: command }
      "OK_V"
    end

    def blocking_call_v(timeout, command)
      @calls << { method: :blocking_call_v, command: command, timeout: timeout }
      "BLOCKING_OK_V"
    end

    def db
      4
    end

    def server_url
      "redis://cache.test:6379/4"
    end
  end

  class FakeRedisClient < FakeRedisClientBase
    def call_loop(command, timeout = 0)
      @calls << { method: :call_loop, command: command, timeout: timeout }
      "BLOCKING_OK"
    end

    def call_pipelined(commands)
      @calls << { method: :call_pipelined, commands: commands }
      Array.new(commands.length, "QUEUED")
    end
  end

  class FakeCompatClient
    def initialize(client = RedisClient.new)
      @client = client
    end

    def set(*args, **kwargs)
      @client.call("set", *args, **kwargs)
    end

    def get(*args, **kwargs)
      @client.call("get", *args, **kwargs)
    end

    def del(*args, **kwargs)
      @client.call("del", *args, **kwargs)
    end
  end

  def setup
    AtlasRails.reset!
    AtlasRails::RedisInstrumentation.reset!
    @calls = []
    @redis_previously_defined = Object.const_defined?(:Redis)
    @previous_redis = Object.const_get(:Redis) if @redis_previously_defined
    @redis_client_previously_defined = Object.const_defined?(:RedisClient)
    @previous_redis_client = Object.const_get(:RedisClient) if @redis_client_previously_defined
    Object.send(:remove_const, :Redis) if @redis_previously_defined
    Object.send(:remove_const, :RedisClient) if @redis_client_previously_defined

    Object.const_set(:RedisClient, FakeRedisClientBase)

    fake_redis = Module.new
    fake_redis.const_set(:Client, FakeRedisClient)
    Object.const_set(:Redis, fake_redis)

    AtlasRails.init(
      collector_url: "http://collector.test",
      http_adapter: method(:fake_collector_http_adapter),
      service_name: "checkout-api"
    )
    AtlasRails::RedisInstrumentation.install!
  end

  def teardown
    AtlasRails.reset!
    AtlasRails::RedisInstrumentation.reset!
    Object.send(:remove_const, :Redis) if Object.const_defined?(:Redis)
    Object.send(:remove_const, :RedisClient) if Object.const_defined?(:RedisClient)
    Object.const_set(:Redis, @previous_redis) if @redis_previously_defined
    Object.const_set(:RedisClient, @previous_redis_client) if @redis_client_previously_defined
  end

  def test_install_prepends_base_and_legacy_client_patches
    assert RedisClient < AtlasRails::RedisInstrumentation::ModernClientPatch
    assert Redis::Client < AtlasRails::RedisInstrumentation::LegacyClientPatch
  end

  def test_single_redis_commands_emit_client_spans
    client = Redis::Client.new

    AtlasRails.with_span(operation_name: "orders#create", span_kind: "server") do
      client.call(%w[get cart:1])
      client.call_v(%w[set cart:1 ready])
    end
    AtlasRails.flush

    batch = decode_collector_body(@calls[0][:body])
    root_span =
      batch[:events].find do |event|
        event[:signalType] == "trace_span" && event[:operationName] == "orders#create"
      end
    redis_spans =
      batch[:events].select do |event|
        event[:signalType] == "trace_span" && event[:operationName] == "redis.command"
      end

    assert_equal 2, redis_spans.length
    assert_equal root_span[:spanId], redis_spans[0][:parentSpanId]
    assert_equal "client", redis_spans[0][:spanKind]
    assert_equal "redis", redis_spans[0][:dbSystem]
    assert_equal "GET", redis_spans[0][:dbOperation]
    assert_equal "cache.test", redis_spans[0][:eventAttrs][:host]
    assert_equal 6379, redis_spans[0][:eventAttrs][:port]
    assert_equal 4, redis_spans[0][:eventAttrs][:redis_target_db]
    assert_equal "GET", redis_spans[0][:eventAttrs][:redis_command]
    assert_equal "SET", redis_spans[1][:dbOperation]
  end

  def test_sidekiq_compat_client_commands_emit_redis_spans
    client = FakeCompatClient.new

    AtlasRails.with_span(operation_name: "orders#create", span_kind: "server") do
      client.set("checkout:1", "ready", ex: 60)
      client.get("checkout:1")
      client.del("checkout:1")
    end
    AtlasRails.flush

    batch = decode_collector_body(@calls[0][:body])
    redis_spans =
      batch[:events].select do |event|
        event[:signalType] == "trace_span" && event[:operationName] == "redis.command"
      end

    assert_equal %w[SET GET DEL], redis_spans.map { |event| event[:dbOperation] }
    assert_equal "redis", redis_spans[0][:dbSystem]
    assert_equal "cache.test", redis_spans[0][:eventAttrs][:host]
    assert_equal 4, redis_spans[0][:eventAttrs][:redis_target_db]
  end

  def test_blocking_and_pipelined_redis_commands_capture_metadata
    client = Redis::Client.new

    AtlasRails.with_span(operation_name: "orders#create", span_kind: "server") do
      client.call_loop(%w[blpop checkout:queue], 5)
      client.call_pipelined([
        %w[get checkout:1],
        %w[del checkout:2]
      ])
      client.blocking_call_v(2, %w[brpop checkout:queue])
    end
    AtlasRails.flush

    batch = decode_collector_body(@calls[0][:body])
    blocking_span =
      batch[:events].find do |event|
        event[:signalType] == "trace_span" &&
          event[:operationName] == "redis.command" &&
          event[:dbOperation] == "BLPOP"
      end
    pipeline_span =
      batch[:events].find do |event|
        event[:signalType] == "trace_span" && event[:operationName] == "redis.pipeline"
      end
    blocking_v_span =
      batch[:events].find do |event|
        event[:signalType] == "trace_span" &&
          event[:operationName] == "redis.command" &&
          event[:dbOperation] == "BRPOP"
      end

    assert_equal 5, blocking_span[:eventAttrs][:redis_blocking_timeout_seconds]
    assert_equal "PIPELINE", pipeline_span[:dbOperation]
    assert_equal 2, pipeline_span[:eventAttrs][:redis_pipeline_length]
    assert_equal "GET,DEL", pipeline_span[:eventAttrs][:redis_command_names]
    assert_equal 2, blocking_v_span[:eventAttrs][:redis_blocking_timeout_seconds]
  end
end
