# coding: utf-8

lib = File.expand_path('lib', __dir__)
$LOAD_PATH.unshift(lib) unless $LOAD_PATH.include?(lib)
require 'manageiq/providers/slurm/version'

Gem::Specification.new do |spec|
  spec.name          = "manageiq-providers-slurm"
  spec.version       = ManageIQ::Providers::Slurm::VERSION
  spec.authors       = ["ManageIQ Authors"]

  spec.summary       = "ManageIQ plugin for the Slurm provider."
  spec.description   = "ManageIQ plugin for the Slurm provider."
  spec.homepage      = "https://github.com/ManageIQ/manageiq-providers-slurm"
  spec.license       = "Apache-2.0"

  spec.files         = `git ls-files -z`.split("\x0").reject { |f| f.match(%r{^(test|spec|features)/}) }
  spec.bindir        = "exe"
  spec.executables   = spec.files.grep(%r{^exe/}) { |f| File.basename(f) }
  spec.require_paths = ["lib"]

  spec.add_dependency "faraday", "~> 2.14"

  spec.add_development_dependency "manageiq-style"
  spec.add_development_dependency "simplecov", ">= 0.21.2"
  spec.metadata['rubygems_mfa_required'] = 'true'
end
