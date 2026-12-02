class ManageIQ::Providers::Slurm::Inventory::Collector < ManageIQ::Providers::Inventory::Collector
  # The refresh requests themselves report a bad token or an unreachable host,
  # so there is no need to spend an extra ping validating the connection first.
  def connection
    @connection ||= manager.connect(:validate => false)
  end

  # The parser reads nodes and jobs twice (for the records and for their relationships),
  # so each result is kept for the length of the refresh instead of asking Slurm again.
  def hpc_queues
    @hpc_queues ||= connection.partitions
  end

  def hpc_nodes
    @hpc_nodes ||= connection.nodes
  end

  def hpc_jobs
    @hpc_jobs ||= connection.jobs
  end
end
