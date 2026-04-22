require "digest"
require "json"

module AtlasRails
  module Hashing
    module_function

    def create_ingest_batch_hash(batch)
      "sha256:#{Digest::SHA256.hexdigest(stable_serialize(batch))}"
    end

    def stable_serialize(value)
      case value
      when nil
        "null"
      when true, false, Numeric, String
        JSON.generate(value)
      when Array
        "[#{value.map { |entry| stable_serialize(entry) }.join(',')}]"
      when Hash
        entries = value.map { |key, entry| [key.to_s, entry] }.sort_by(&:first)
        "{#{entries.map { |key, entry| "#{JSON.generate(key)}:#{stable_serialize(entry)}" }.join(',')}}"
      else
        JSON.generate(value)
      end
    end
  end
end
