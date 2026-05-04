require_relative "lib/atlas_rails/version"

Gem::Specification.new do |spec|
  spec.name = "atlas-rails-sdk"
  spec.version = AtlasRails::VERSION
  spec.authors = ["Atlas Parthenon"]
  spec.email = ["dev@atlas-parthenon.dev"]
  spec.summary = "Rails SDK for Atlas exception telemetry ingest."
  spec.description = "Rails SDK for sending exception envelopes to a local Atlas collector."
  spec.homepage = "https://github.com/atlas-parthenon/atlas-rails-sdk"
  spec.license = "MIT"
  spec.required_ruby_version = ">= 3.1"

  spec.metadata = {
    "bug_tracker_uri" => "https://github.com/atlas-parthenon/atlas-rails-sdk/issues",
    "source_code_uri" => "https://github.com/atlas-parthenon/atlas-rails-sdk"
  }

  spec.files = Dir.chdir(__dir__) do
    Dir["README.md", "LICENSE", "lib/**/*.rb"]
  end
  spec.require_paths = ["lib"]

  spec.add_dependency "railties", ">= 7.1.5", "< 8.0"

  spec.add_development_dependency "activejob", ">= 7.1.5", "< 8.0"
  spec.add_development_dependency "minitest", "~> 5.0"
  spec.add_development_dependency "rake", ">= 13.0"
end
