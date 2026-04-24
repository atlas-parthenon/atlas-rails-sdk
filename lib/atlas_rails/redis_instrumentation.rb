require "uri"

module AtlasRails
  module RedisInstrumentation
    class << self
      def install!
        return if @installed

        require "redis" unless Object.const_defined?(:Redis)

        if defined?(RedisClient)
          RedisClient.prepend(ModernClientPatch) if modern_client?(RedisClient)
        elsif defined?(Redis::Client)
          Redis::Client.prepend(ModernClientPatch) if modern_client?(Redis::Client)
        end

        if defined?(Redis::Client)
          Redis::Client.prepend(LegacyClientPatch) if legacy_client?(Redis::Client)
        end

        @installed = true
      rescue LoadError
      end

      def reset!
        @installed = false
      end

      def instrument_command(client:, command:, blocking_timeout: nil, pipelined: false)
        return yield unless AtlasRails.configured?
        return yield if AtlasRails::Tracing.instrumentation_suppressed?

        metadata = build_metadata(client:, command:, blocking_timeout:, pipelined:)
        span = AtlasRails.client.start_span(
          body_text: metadata[:body_text],
          db_operation: metadata[:db_operation],
          db_system: "redis",
          event_attrs: metadata[:event_attrs],
          operation_name: metadata[:operation_name],
          span_kind: "client"
        )

        span.run do
          begin
            result = AtlasRails::Tracing.with_instrumentation_suppressed { yield }
            span.finish(
              db_operation: metadata[:db_operation],
              db_system: "redis",
              event_attrs: metadata[:event_attrs],
              status_code: "ok"
            )
            result
          rescue Exception => error
            span.record_exception(
              error,
              db_operation: metadata[:db_operation],
              db_system: "redis",
              event_attrs: metadata[:event_attrs]
            )
            span.finish(
              db_operation: metadata[:db_operation],
              db_system: "redis",
              event_attrs: metadata[:event_attrs],
              status_code: "error",
              status_message: error.message
            )
            raise
          end
        end
      end

      private

      def build_metadata(client:, command:, blocking_timeout:, pipelined:)
        commands = normalize_commands(command, pipelined: pipelined)
        command_names = commands.filter_map { |entry| entry.first }
        primary_command = command_names.first
        server = extract_server_attrs(client)
        event_attrs = {
          component: "redis",
          redis_blocking_timeout_seconds: blocking_timeout,
          redis_command: primary_command,
          redis_command_count: commands.length,
          redis_command_names: command_names.join(","),
          redis_pipeline_length: pipelined ? commands.length : nil,
          redis_target_db: extract_db(client)
        }.merge(server).compact

        {
          body_text: primary_command || (pipelined ? "PIPELINE" : "REDIS"),
          db_operation: pipelined ? "PIPELINE" : primary_command,
          event_attrs: event_attrs,
          operation_name: pipelined ? "redis.pipeline" : "redis.command"
        }
      end

      def extract_db(client)
        value = client.respond_to?(:db) ? client.db : nil
        return nil unless value.is_a?(Integer) || value.is_a?(String)

        value
      end

      def extract_server_attrs(client)
        uri = parse_server_uri(client)
        attrs = {}

        if uri
          attrs[:host] = uri.host if present_string?(uri.host)
          attrs[:port] = uri.port if uri.port
          attrs[:scheme] = uri.scheme if present_string?(uri.scheme)
          attrs[:redis_socket_path] = uri.path if uri.scheme == "unix" && present_string?(uri.path)
        else
          attrs[:host] = client.host if client.respond_to?(:host) && present_string?(client.host)
          attrs[:port] = client.port if client.respond_to?(:port) && client.port
        end

        attrs
      end

      def legacy_client?(client_class)
        client_class.instance_methods(false).include?(:call_loop) ||
          client_class.instance_methods(false).include?(:call_pipelined)
      end

      def modern_client?(client_class)
        client_class.instance_methods(false).include?(:call) ||
        client_class.instance_methods(false).include?(:call_v) ||
          client_class.instance_methods(false).include?(:blocking_call_v)
      end

      def normalize_commands(command, pipelined:)
        return Array(command).filter_map { |entry| normalize_single_command(entry) } if pipelined

        normalized = normalize_single_command(command)
        normalized ? [normalized] : []
      end

      def normalize_single_command(command)
        values =
          if command.is_a?(Array)
            command
          else
            [command]
          end

        normalized = values.filter_map do |value|
          case value
          when String
            value.strip.empty? ? nil : value.upcase
          when Symbol
            value.to_s.upcase
          else
            value.respond_to?(:to_s) ? value.to_s.upcase : nil
          end
        end

        normalized.empty? ? nil : normalized
      end

      def parse_server_uri(client)
        return nil unless client.respond_to?(:server_url)

        URI.parse(client.server_url.to_s)
      rescue URI::InvalidURIError
        nil
      end

      def present_string?(value)
        value.is_a?(String) && !value.strip.empty?
      end
    end

    module LegacyClientPatch
      def call_loop(command, timeout = 0, &block)
        AtlasRails::RedisInstrumentation.instrument_command(
          client: self,
          command: command,
          blocking_timeout: timeout
        ) do
          super(command, timeout, &block)
        end
      end

      def call_pipelined(commands, &block)
        AtlasRails::RedisInstrumentation.instrument_command(
          client: self,
          command: commands,
          pipelined: true
        ) do
          super(commands, &block)
        end
      end
    end

    module ModernClientPatch
      def call(*command, **kwargs, &block)
        normalized_command = command.length == 1 ? command.first : command

        AtlasRails::RedisInstrumentation.instrument_command(
          client: self,
          command: normalized_command
        ) do
          super(*command, **kwargs, &block)
        end
      end

      def call_v(command, &block)
        AtlasRails::RedisInstrumentation.instrument_command(client: self, command: command) do
          super(command, &block)
        end
      end

      def blocking_call_v(timeout, command, &block)
        AtlasRails::RedisInstrumentation.instrument_command(
          client: self,
          command: command,
          blocking_timeout: timeout
        ) do
          super(timeout, command, &block)
        end
      end
    end
  end
end
