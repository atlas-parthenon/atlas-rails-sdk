module AtlasRails
  class Configuration
    DEFAULT_COLLECTOR_URL = "http://127.0.0.1:4319"
    DEFAULT_MAX_QUEUE_SIZE = 100
    DEFAULT_TIMEOUT_MS = 5_000
    DEFAULT_BROWSER_RUM_SAMPLE_RATE = 100
    DEFAULT_BROWSER_RUM_REPLAY_SAMPLE_RATE = 1

    attr_reader(
      :browser_rum_block_selectors,
      :browser_rum_enabled,
      :browser_rum_ignore_selectors,
      :browser_rum_mask_selectors,
      :browser_rum_replay_enabled,
      :browser_rum_replay_sample_rate,
      :browser_rum_sample_rate,
      :exception_monitoring_enabled
    )

    attr_accessor(
      :browser_rum_gateway_url,
      :browser_rum_public_key,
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
        enabled: parse_boolean(env["ATLAS_SDK_ENABLED"], default: true),
        exception_monitoring_enabled: parse_boolean(env["ATLAS_EXCEPTION_MONITORING_ENABLED"], default: true),
        browser_rum_enabled: parse_boolean(env["ATLAS_BROWSER_RUM_ENABLED"], default: false),
        browser_rum_public_key: read_string(env["ATLAS_BROWSER_RUM_PUBLIC_KEY"]),
        browser_rum_gateway_url: read_string(env["ATLAS_BROWSER_RUM_GATEWAY_URL"]),
        browser_rum_sample_rate: read_percentage(env["ATLAS_BROWSER_RUM_SAMPLE_RATE"], default: DEFAULT_BROWSER_RUM_SAMPLE_RATE),
        browser_rum_replay_enabled: parse_boolean(env["ATLAS_BROWSER_RUM_REPLAY_ENABLED"], default: false),
        browser_rum_replay_sample_rate: read_percentage(env["ATLAS_BROWSER_RUM_REPLAY_SAMPLE_RATE"], default: DEFAULT_BROWSER_RUM_REPLAY_SAMPLE_RATE),
        browser_rum_mask_selectors: read_string_list(env["ATLAS_BROWSER_RUM_MASK_SELECTORS"]),
        browser_rum_block_selectors: read_string_list(env["ATLAS_BROWSER_RUM_BLOCK_SELECTORS"]),
        browser_rum_ignore_selectors: read_string_list(env["ATLAS_BROWSER_RUM_IGNORE_SELECTORS"]),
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
      exception_monitoring_enabled: true,
      browser_rum_enabled: false,
      browser_rum_public_key: nil,
      browser_rum_gateway_url: nil,
      browser_rum_sample_rate: DEFAULT_BROWSER_RUM_SAMPLE_RATE,
      browser_rum_replay_enabled: false,
      browser_rum_replay_sample_rate: DEFAULT_BROWSER_RUM_REPLAY_SAMPLE_RATE,
      browser_rum_mask_selectors: [],
      browser_rum_block_selectors: [],
      browser_rum_ignore_selectors: [],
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
      self.exception_monitoring_enabled = exception_monitoring_enabled
      self.browser_rum_enabled = browser_rum_enabled
      @browser_rum_public_key = browser_rum_public_key
      @browser_rum_gateway_url = browser_rum_gateway_url
      self.browser_rum_sample_rate = browser_rum_sample_rate
      self.browser_rum_replay_enabled = browser_rum_replay_enabled
      self.browser_rum_replay_sample_rate = browser_rum_replay_sample_rate
      self.browser_rum_mask_selectors = browser_rum_mask_selectors
      self.browser_rum_block_selectors = browser_rum_block_selectors
      self.browser_rum_ignore_selectors = browser_rum_ignore_selectors
      @max_queue_size = max_queue_size
      @timeout_ms = timeout_ms
      @http_adapter = http_adapter
    end

    def enabled?
      @enabled != false
    end

    def exception_monitoring_enabled?
      enabled? && @exception_monitoring_enabled != false
    end

    def browser_rum_enabled?
      enabled? && @browser_rum_enabled == true
    end

    def exception_monitoring_enabled=(value)
      @exception_monitoring_enabled = self.class.normalize_boolean(value, default: true)
    end

    def browser_rum_enabled=(value)
      @browser_rum_enabled = self.class.normalize_boolean(value, default: false)
    end

    def browser_rum_replay_enabled=(value)
      @browser_rum_replay_enabled = self.class.normalize_boolean(value, default: false)
    end

    def browser_rum_sample_rate=(value)
      @browser_rum_sample_rate = self.class.normalize_percentage(value, default: DEFAULT_BROWSER_RUM_SAMPLE_RATE)
    end

    def browser_rum_replay_sample_rate=(value)
      @browser_rum_replay_sample_rate = self.class.normalize_percentage(value, default: DEFAULT_BROWSER_RUM_REPLAY_SAMPLE_RATE)
    end

    def browser_rum_mask_selectors=(value)
      @browser_rum_mask_selectors = self.class.normalize_string_list(value)
    end

    def browser_rum_block_selectors=(value)
      @browser_rum_block_selectors = self.class.normalize_string_list(value)
    end

    def browser_rum_ignore_selectors=(value)
      @browser_rum_ignore_selectors = self.class.normalize_string_list(value)
    end

    def apply!(values)
      values.each do |key, value|
        next if value.nil?
        next unless respond_to?("#{key}=")

        public_send("#{key}=", normalize_value(key, value))
      end

      self
    end

    def configured?
      present_string?(service_name) && transport_configured?
    end

    def browser_rum_configured?
      browser_rum_enabled? && present_string?(browser_rum_public_key) && present_string?(browser_rum_gateway_url) && present_string?(service_name)
    end

    def missing_configuration
      missing = []
      missing << "ATLAS_SERVICE_NAME" unless present_string?(service_name)
      missing << "ATLAS_DSN or ATLAS_COLLECTOR_URL" unless transport_configured?
      missing
    end

    def browser_rum_missing_configuration
      return [] unless browser_rum_enabled?

      missing = []
      missing << "ATLAS_BROWSER_RUM_PUBLIC_KEY" unless present_string?(browser_rum_public_key)
      missing << "ATLAS_BROWSER_RUM_GATEWAY_URL" unless present_string?(browser_rum_gateway_url)
      missing << "ATLAS_SERVICE_NAME" unless present_string?(service_name)
      missing
    end

    def validate!
      return self unless exception_monitoring_enabled?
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

    def browser_rum_service_context
      compact_string_hash(
        "name" => service_name,
        "namespace" => service_namespace,
        "environment" => deployment_environment,
        "release" => release,
        "commitSha" => commit_sha
      )
    end

    class << self
      def normalize_percentage(value, default:)
        parsed = Float(value.nil? || value == "" ? default : value)
        [[parsed, 0].max, 100].min
      rescue ArgumentError, TypeError
        default
      end

      def normalize_string_list(value)
        Array(value).flat_map { |entry| entry.to_s.split(",") }.filter_map do |entry|
          stripped = entry.strip
          stripped.empty? ? nil : stripped
        end
      end

      def normalize_boolean(value, default:)
        return default if value.nil?
        return value if value == true || value == false

        !%w[0 false no off].include?(value.to_s.strip.downcase)
      end

      private

      def parse_boolean(value, default:)
        normalize_boolean(value, default: default)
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

      def read_percentage(value, default:)
        normalize_percentage(value, default: default)
      end

      def read_string_list(value)
        normalize_string_list(value)
      end
    end

    private

    def normalize_value(key, value)
      case key
      when :browser_rum_sample_rate
        self.class.normalize_percentage(value, default: DEFAULT_BROWSER_RUM_SAMPLE_RATE)
      when :browser_rum_replay_sample_rate
        self.class.normalize_percentage(value, default: DEFAULT_BROWSER_RUM_REPLAY_SAMPLE_RATE)
      when :browser_rum_mask_selectors, :browser_rum_block_selectors, :browser_rum_ignore_selectors
        self.class.normalize_string_list(value)
      else
        value
      end
    end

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
