module AtlasRails
  class Configuration
    DEFAULT_COLLECTOR_URL = "http://127.0.0.1:4319"
    DEFAULT_MAX_QUEUE_SIZE = 100
    DEFAULT_TIMEOUT_MS = 5_000

    attr_accessor(
      :commit_sha,
      :collector_url,
      :deployment_environment,
      :dsn,
      :enabled,
      :http_adapter,
      :max_queue_size,
      :release,
      :service_name,
      :service_namespace,
      :timeout_ms
    )

    def self.from_env(env = ENV, rails_env: nil)
      new(
        dsn: read_string(env["ATLAS_DSN"]),
        collector_url: read_string(env["ATLAS_COLLECTOR_URL"]),
        service_name: read_string(env["ATLAS_SERVICE_NAME"]),
        service_namespace: read_string(env["ATLAS_SERVICE_NAMESPACE"]),
        deployment_environment: read_string(env["ATLAS_DEPLOYMENT_ENVIRONMENT"]) || rails_env,
        release: read_string(env["ATLAS_RELEASE_VERSION"]) || read_string(env["APP_VERSION"]),
        commit_sha: read_string(env["ATLAS_COMMIT_SHA"]),
        enabled: parse_enabled(env["ATLAS_SDK_ENABLED"]),
        max_queue_size: read_integer(env["ATLAS_MAX_QUEUE_SIZE"], default: DEFAULT_MAX_QUEUE_SIZE, min: 1, max: 10_000),
        timeout_ms: read_integer(env["ATLAS_TIMEOUT_MS"], default: DEFAULT_TIMEOUT_MS, min: 100, max: 60_000)
      )
    end

    def initialize(
      dsn: nil,
      collector_url: nil,
      service_name: nil,
      service_namespace: nil,
      deployment_environment: nil,
      release: nil,
      commit_sha: nil,
      enabled: true,
      max_queue_size: DEFAULT_MAX_QUEUE_SIZE,
      timeout_ms: DEFAULT_TIMEOUT_MS,
      http_adapter: nil
    )
      @dsn = dsn
      @collector_url = collector_url
      @service_name = service_name
      @service_namespace = service_namespace
      @deployment_environment = deployment_environment
      @release = release
      @commit_sha = commit_sha
      @enabled = enabled
      @max_queue_size = max_queue_size
      @timeout_ms = timeout_ms
      @http_adapter = http_adapter
    end

    def enabled?
      @enabled != false
    end

    def apply!(values)
      values.each do |key, value|
        next if value.nil?
        next unless respond_to?("#{key}=")

        public_send("#{key}=", value)
      end

      self
    end

    def configured?
      present_string?(service_name) && transport_configured?
    end

    def missing_configuration
      missing = []
      missing << "ATLAS_SERVICE_NAME" unless present_string?(service_name)
      missing << "ATLAS_DSN or ATLAS_COLLECTOR_URL" unless transport_configured?
      missing
    end

    def validate!
      return self unless enabled?
      return self if configured?

      raise ArgumentError, "AtlasRails is missing required configuration: #{missing_configuration.join(', ')}"
    end

    def service_context
      validate!

      compact_string_hash(
        "name" => service_name,
        "namespace" => service_namespace,
        "environment" => deployment_environment,
        "release" => release,
        "commitSha" => commit_sha
      )
    end

    class << self
      private

      def parse_enabled(value)
        return true if value.nil?

        !%w[0 false no off].include?(value.to_s.strip.downcase)
      end

      def read_string(value)
        return nil unless value.is_a?(String)

        stripped = value.strip
        stripped.empty? ? nil : stripped
      end

      def read_integer(value, default:, min:, max:)
        parsed = Integer(value || default)
        [[parsed, min].max, max].min
      rescue ArgumentError, TypeError
        default
      end
    end

    private

    def transport_configured?
      present_string?(dsn) || present_string?(collector_url)
    end

    def compact_string_hash(values)
      values.each_with_object({}) do |(key, value), result|
        result[key] = value if present_string?(value)
      end
    end

    def present_string?(value)
      value.is_a?(String) && !value.strip.empty?
    end
  end
end
