module AtlasRails
  class Configuration
    DEFAULT_RESOURCE_ATTRS = {
      framework: "rails"
    }.freeze

    REQUIRED_ENV_VAR_NAMES = [
      "ATLAS_INGEST_BASE_URL",
      "ATLAS_INSTALLATION_ID",
      "ATLAS_INSTALLATION_SECRET"
    ].freeze

    attr_accessor(
      :base_url,
      :commit_sha,
      :deployment_environment,
      :enabled,
      :flush_interval_ms,
      :headers,
      :http_adapter,
      :installation_id,
      :installation_secret,
      :max_batch_bytes,
      :max_batch_events,
      :release_version,
      :repo,
      :resource_attrs,
      :scope_attrs,
      :service_instance_id,
      :service_name,
      :service_namespace,
      :service_version,
      :timeout_ms
    )

    def self.from_env(env = ENV, overrides = {})
      configuration = new

      configuration.base_url =
        read_string(overrides[:base_url]) || read_string(env["ATLAS_INGEST_BASE_URL"])
      configuration.installation_id =
        read_string(overrides[:installation_id]) || read_string(env["ATLAS_INSTALLATION_ID"])
      configuration.installation_secret =
        read_string(overrides[:installation_secret]) ||
        read_string(env["ATLAS_INSTALLATION_SECRET"])
      configuration.service_name =
        read_string(overrides[:service_name]) ||
        read_string(env["ATLAS_SERVICE_NAME"]) ||
        read_string(env["ATLAS_FIXTURE_SERVICE_NAME"])
      configuration.service_namespace =
        read_string(overrides[:service_namespace]) ||
        read_string(env["ATLAS_SERVICE_NAMESPACE"]) ||
        read_string(env["ATLAS_FIXTURE_SERVICE_NAMESPACE"])
      configuration.service_version =
        read_string(overrides[:service_version]) || read_string(env["ATLAS_SERVICE_VERSION"])
      configuration.service_instance_id = read_string(overrides[:service_instance_id])
      configuration.deployment_environment =
        read_string(overrides[:deployment_environment]) ||
        read_string(env["ATLAS_DEPLOYMENT_ENVIRONMENT"]) ||
        read_string(env["ATLAS_FIXTURE_ENVIRONMENT"]) ||
        read_string(env["RAILS_ENV"]) ||
        read_string(env["RACK_ENV"]) ||
        read_string(env["NODE_ENV"]) ||
        "development"
      configuration.release_version =
        read_string(overrides[:release_version]) || read_string(env["ATLAS_RELEASE_VERSION"])
      configuration.repo = read_string(overrides[:repo]) || read_string(env["ATLAS_REPO"])
      configuration.commit_sha =
        read_string(overrides[:commit_sha]) || read_string(env["ATLAS_COMMIT_SHA"])
      configuration.headers = copy_hash(overrides[:headers]) || {}
      configuration.timeout_ms = overrides[:timeout_ms]
      configuration.flush_interval_ms = overrides[:flush_interval_ms]
      configuration.max_batch_bytes = overrides[:max_batch_bytes]
      configuration.max_batch_events = overrides[:max_batch_events]
      configuration.resource_attrs =
        merge_hash(configuration.resource_attrs, copy_hash(overrides[:resource_attrs]))
      configuration.scope_attrs = copy_hash(overrides[:scope_attrs]) || {}
      configuration.http_adapter = overrides[:http_adapter]
      configuration.enabled = overrides.key?(:enabled) ? overrides[:enabled] : true

      configuration
    end

    def initialize
      @enabled = true
      @headers = {}
      @resource_attrs = DEFAULT_RESOURCE_ATTRS.dup
      @scope_attrs = {}
    end

    def apply!(values = {})
      values.each do |key, value|
        next if value.nil?
        next unless respond_to?("#{key}=")

        public_send("#{key}=", value)
      end

      self
    end

    def configured?
      missing_env_vars.empty?
    end

    def missing_env_vars
      missing = REQUIRED_ENV_VAR_NAMES.select do |name|
        case name
        when "ATLAS_INGEST_BASE_URL"
          !present_string?(base_url)
        when "ATLAS_INSTALLATION_ID"
          !present_string?(installation_id)
        else
          !present_string?(installation_secret)
        end
      end

      missing << "ATLAS_SERVICE_NAME" unless present_string?(service_name)
      missing
    end

    def to_client_options
      if !enabled
        raise ArgumentError, "AtlasRails is disabled for this process"
      end

      unless configured?
        raise ArgumentError, "AtlasRails is missing required configuration: #{missing_env_vars.join(', ')}"
      end

      {
        base_url: String(base_url),
        commit_sha: commit_sha,
        deployment_environment: deployment_environment,
        flush_interval_ms: flush_interval_ms,
        headers: copy_hash(headers) || {},
        http_adapter: http_adapter,
        installation_id: String(installation_id),
        installation_secret: String(installation_secret),
        max_batch_bytes: max_batch_bytes,
        max_batch_events: max_batch_events,
        release_version: release_version,
        repo: repo,
        resource_attrs: merge_hash(DEFAULT_RESOURCE_ATTRS, copy_hash(resource_attrs)) || {},
        scope_attrs: copy_hash(scope_attrs) || {},
        service_instance_id: service_instance_id,
        service_name: String(service_name),
        service_namespace: service_namespace,
        service_version: service_version,
        timeout_ms: timeout_ms
      }
    end

    class << self
      private

      def copy_hash(value)
        return nil unless value.is_a?(Hash)

        value.dup
      end

      def merge_hash(defaults, incoming)
        return defaults unless incoming

        defaults.merge(incoming)
      end

      def read_string(value)
        return nil unless value.is_a?(String)

        stripped = value.strip
        stripped.empty? ? nil : stripped
      end
    end

    private

    def present_string?(value)
      value.is_a?(String) && !value.strip.empty?
    end

    def copy_hash(value)
      return nil unless value.is_a?(Hash)

      value.dup
    end

    def merge_hash(defaults, incoming)
      return defaults unless incoming

      defaults.merge(incoming)
    end
  end
end
