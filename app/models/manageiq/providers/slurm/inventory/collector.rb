class ManageIQ::Providers::Slurm::Inventory::Collector < ManageIQ::Providers::Inventory::Collector
  def connection
    @connection ||= manager.connect
  end

  def hpc_queues
    connection.hpc_queues
  end

  def hpc_nodes
    connection.hpc_nodes
  end

  def hpc_jobs
    connection.hpc_jobs
  end
end
