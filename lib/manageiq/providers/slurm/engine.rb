module ManageIQ
  module Providers
    module Slurm
      class Engine < ::Rails::Engine
        isolate_namespace ManageIQ::Providers::Slurm

        config.autoload_paths << root.join('lib').to_s

        def self.vmdb_plugin?
          true
        end

        def self.plugin_name
          _('Slurm Provider')
        end

        def self.init_loggers
          $slurm_log ||= Vmdb::Loggers.create_logger("slurm.log")
        end

        def self.apply_logger_config(config)
          Vmdb::Loggers.apply_config_value(config, $slurm_log, :level_slurm)
        end
      end
    end
  end
end
