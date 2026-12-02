if ENV['CI']
  require 'simplecov'
  SimpleCov.start
end

Rails.root.glob("spec/shared/**/*.rb").each { |f| require f }
Dir[File.join(__dir__, "support/**/*.rb")].each { |f| require f }

require "manageiq/providers/slurm"

VCR.configure do |config|
  config.cassette_library_dir = File.join(ManageIQ::Providers::Slurm::Engine.root, 'spec/vcr_cassettes')

  VcrSecrets.define_all_cassette_placeholders(config, :slurm)
end
