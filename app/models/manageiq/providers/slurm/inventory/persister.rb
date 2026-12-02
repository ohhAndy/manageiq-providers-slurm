class ManageIQ::Providers::Slurm::Inventory::Persister < ManageIQ::Providers::Inventory::Persister
  def initialize_inventory_collections
    add_hpc_collection(:hpc_queues)
    add_hpc_collection(:hpc_nodes)
    add_hpc_collection(:hpc_jobs)

    # Join tables have no ems_id and the manager has no association for them,
    # so they are scoped through the queues and jobs that belong to this manager.
    add_hpc_collection(
      :hpc_queue_nodes,
      :manager_ref                  => %i[hpc_queue hpc_node],
      :parent_inventory_collections => %i[hpc_queues],
      :arel                         => HpcQueueNode.where(:hpc_queue_id => manager.all_hpc_queues.select(:id))
    )
    add_hpc_collection(
      :hpc_job_nodes,
      :manager_ref                  => %i[hpc_job hpc_node],
      :parent_inventory_collections => %i[hpc_jobs],
      :arel                         => HpcJobNode.where(:hpc_job_id => manager.all_hpc_jobs.select(:id))
    )
  end
end
