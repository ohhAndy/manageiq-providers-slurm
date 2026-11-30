class ManageIQ::Providers::Slurm::HpcManager::MetricsCollectorWorker < ManageIQ::Providers::BaseManager::MetricsCollectorWorker
  self.default_queue_name = "slurm"

  def friendly_name
    @friendly_name ||= "C&U Metrics Collector for ManageIQ::Providers::Slurm"
  end
end
