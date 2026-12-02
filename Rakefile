require 'bundler/setup'

begin
  require 'rspec/core/rake_task'

  APP_RAKEFILE = File.expand_path("spec/manageiq/Rakefile", __dir__)
  load 'rails/tasks/engine.rake'
rescue LoadError
  # ignore
end

require 'bundler/gem_tasks'

FileList['lib/tasks_private/**/*.rake'].each { |r| load r }

task :default => :spec
