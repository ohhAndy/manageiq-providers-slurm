class ManageIQ::Providers::Slurm::Inventory::Parser < ManageIQ::Providers::Inventory::Parser
  def parse
    hpc_queues
    hpc_nodes
    hpc_jobs
  end

  def hpc_queues
    collector.hpc_queues.each do |inventory|
      inventory_object = persister.hpc_queues.find_or_build(inventory.id.to_s)
      inventory_object.name = inventory.name
    end
  end

  def hpc_nodes
    collector.hpc_nodes.each do |inventory|
      inventory_object = persister.hpc_nodes.find_or_build(inventory.id.to_s)
      inventory_object.name = inventory.name
    end
  end

  def hpc_jobs
    collector.hpc_jobs.each do |inventory|
      inventory_object = persister.hpc_jobs.find_or_build(inventory.id.to_s)
      inventory_object.name = inventory.name
    end
  end
end
