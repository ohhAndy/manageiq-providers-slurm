class ManageIQ::Providers::Slurm::Inventory::Persister < ManageIQ::Providers::Inventory::Persister
  def initialize_inventory_collections
    add_hpc_collection(:hpc_queues)
    add_hpc_collection(:hpc_nodes)
    add_hpc_collection(:hpc_jobs)
  end
end
