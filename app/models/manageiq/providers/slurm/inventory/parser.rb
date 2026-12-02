class ManageIQ::Providers::Slurm::Inventory::Parser < ManageIQ::Providers::Inventory::Parser
  # Slurm reports a node's state as one array: a base state plus any number of flags,
  # e.g. ["IDLE", "DYNAMIC_NORM"]. Only these values are base states, the rest are flags.
  NODE_BASE_STATES = %w[ALLOCATED DOWN ERROR FUTURE IDLE MIXED UNKNOWN].freeze
  NODE_POWER_FLAGS = %w[POWER_DOWN POWERING_DOWN POWERED_DOWN POWER_UP POWERING_UP].freeze
  # A pending job's start_time is only the scheduler's estimate, so it is only real once the job has begun
  JOB_STARTED_STATES = %w[RUNNING COMPLETING SUSPENDED STOPPED SIGNALING STAGE_OUT RESIZING REQUEUED].freeze
  # For jobs in these states Slurm's end_time and exit_code are real, otherwise end_time is only a projection
  JOB_TERMINAL_STATES = %w[BOOT_FAIL CANCELLED COMPLETED DEADLINE FAILED NODE_FAIL OUT_OF_MEMORY PREEMPTED TIMEOUT].freeze

  def parse
    hpc_queues
    hpc_nodes
    hpc_queue_nodes
    hpc_jobs
    hpc_job_nodes
  end

  def hpc_queues
    collector.hpc_queues.each do |partition|
      state = Array(partition.dig("partition", "state"))

      persister.hpc_queues.find_or_build(partition["name"].to_s).assign_attributes(
        :name             => partition["name"],
        :accepts_jobs     => state.intersect?(%w[UP DOWN]),
        :dispatches_jobs  => state.intersect?(%w[UP DRAIN]),
        :native_status    => state.join(","),
        :max_run_time     => minutes_to_seconds(slurm_number(partition.dig("maximums", "time"))),
        :priority         => partition.dig("priority", "tier"),
        :extra_attributes => {
          "node_set"         => partition["node_sets"].presence,
          "configured_nodes" => partition.dig("nodes", "configured").presence,
          "total_nodes"      => partition.dig("nodes", "total"),
          "total_cpus"       => partition.dig("cpus", "total"),
          "tres"             => partition.dig("tres", "configured").presence
        }.compact
      )
    end
  end

  def hpc_nodes
    collector.hpc_nodes.each do |node|
      state      = Array(node["state"])
      base_state = (state & NODE_BASE_STATES).first || state.first
      flags      = state - [base_state]

      persister.hpc_nodes.find_or_build(node["name"].to_s).assign_attributes(
        :name             => node["name"],
        :state            => base_state,
        :state_flags      => flags,
        :native_state     => state.join(","),
        :state_reason     => node["reason"].presence,
        :cpus             => node["cpus"],
        :memory_bytes     => node["real_memory"]&.megabytes,
        :gpus             => gpu_count(node["gres"]),
        :power_state      => (flags & NODE_POWER_FLAGS).first&.downcase,
        :extra_attributes => {
          "hostname"         => node["hostname"],
          "address"          => node["address"],
          "architecture"     => node["architecture"],
          "operating_system" => node["operating_system"],
          "features"         => node["features"],
          "partitions"       => node["partitions"],
          "boards"           => node["boards"],
          "sockets"          => node["sockets"],
          "cores_per_socket" => node["cores"],
          "threads_per_core" => node["threads"],
          "weight"           => node["weight"],
          "gres"             => node["gres"].presence,
          "tres"             => node["tres"].presence,
          "slurm_version"    => node["version"]
        }.compact
      )
    end
  end

  # A node belongs to every partition named in its "partitions" list.
  # Called after hpc_queues and hpc_nodes so that both sides exist in the persister.
  def hpc_queue_nodes
    collector.hpc_nodes.each do |node|
      Array(node["partitions"]).each do |partition|
        persister.hpc_queue_nodes.build(
          :hpc_queue => persister.hpc_queues.lazy_find(partition.to_s),
          :hpc_node  => persister.hpc_nodes.lazy_find(node["name"].to_s)
        )
      end
    end
  end

  def hpc_jobs
    collector.hpc_jobs.each do |job|
      state    = Array(job["job_state"])
      tres     = parse_tres(job["tres_req_str"])
      ref      = job["job_id"].to_s
      finished = state.intersect?(JOB_TERMINAL_STATES)
      started  = finished || state.intersect?(JOB_STARTED_STATES)

      # Slurm reports 0 for jobs that are not part of an array
      array_job_id = slurm_number(job["array_job_id"])

      persister.hpc_jobs.find_or_build(ref).assign_attributes(
        :name                   => job["name"],
        :state                  => state.first,
        :native_state           => state.join(","),
        :state_reason           => job["state_reason"].presence,
        :user_name              => job["user_name"],
        :array_job_ref          => array_job_id&.positive? ? array_job_id.to_s : nil,
        :array_task_ref         => slurm_number(job["array_task_id"]),
        :requested_cpus         => tres["cpu"]&.to_i || slurm_number(job["cpus"]),
        :requested_memory_bytes => tres_memory_bytes(tres["mem"]),
        :requested_gpus         => tres["gres/gpu"]&.to_i,
        :requested_nodes        => tres["node"]&.to_i || slurm_number(job["node_count"]),
        :native_node_list       => job["nodes"].presence,
        :submitted_on           => slurm_time(job["submit_time"]),
        :started_on             => started ? slurm_time(job["start_time"]) : nil,
        :finished_on            => finished ? slurm_time(job["end_time"]) : nil,
        :exit_code              => finished ? slurm_number(job.dig("exit_code", "return_code")) : nil,
        :hpc_queue              => job["partition"].presence && persister.hpc_queues.lazy_find(job["partition"].split(",").first),
        :extra_attributes       => {
          "account"           => job["account"].presence,
          "qos"               => job["qos"].presence,
          "working_directory" => job["current_working_directory"].presence,
          "command"           => job["command"].presence,
          "priority"          => slurm_number(job["priority"]),
          "time_limit"        => slurm_number(job["time_limit"]),
          "tres_requested"    => job["tres_req_str"].presence
        }.compact
      )
    end
  end

  # Relates each job to the nodes it was allocated, expanded from the compact node list (e.g. "c[1-2]").
  def hpc_job_nodes
    collector.hpc_jobs.each do |job|
      expand_hostlist(job["nodes"]).each do |node_name|
        persister.hpc_job_nodes.build(
          :hpc_job  => persister.hpc_jobs.lazy_find(job["job_id"].to_s),
          :hpc_node => persister.hpc_nodes.lazy_find(node_name)
        )
      end
    end
  end

  private

  # Slurm wraps many numbers as {"set" => true, "infinite" => false, "number" => 5}.
  # Returns nil when the value is unset or infinite.
  def slurm_number(value)
    return value unless value.kind_of?(Hash)

    value["number"] if value["set"] && !value["infinite"]
  end

  # Slurm timestamps are epoch seconds, 0 or unset means "not happened yet"
  def slurm_time(value)
    seconds = slurm_number(value)
    Time.at(seconds).utc if seconds&.positive?
  end

  # "cpu=4,mem=2G,node=1,billing=4,gres/gpu=2" => {"cpu" => "4", "mem" => "2G", ...}
  def parse_tres(tres)
    tres.to_s.split(",").filter_map { |entry| entry.split("=", 2) if entry.include?("=") }.to_h
  end

  # TRES memory is a number with an optional K/M/G/T suffix, megabytes when there is none
  def tres_memory_bytes(value)
    return if value.blank?

    number, unit = value.match(/\A(\d+(?:\.\d+)?)([KMGT]?)\z/i)&.captures
    return if number.nil?

    multiplier = {"K" => 1.kilobyte, "M" => 1.megabyte, "G" => 1.gigabyte, "T" => 1.terabyte}[unit.upcase.presence || "M"]
    (number.to_f * multiplier).round
  end

  # Expands a Slurm hostlist such as "c[1-2,5],gpu[001-003]" into individual node names
  def expand_hostlist(list)
    list.to_s.scan(/(?:[^,\[]|\[[^\]]*\])+/).flat_map { |entry| expand_hostlist_entry(entry) }
  end

  def expand_hostlist_entry(entry)
    prefix, ranges, suffix = entry.match(/\A(.*?)\[([^\]]+)\](.*)\z/)&.captures
    return [entry] if ranges.nil?

    ranges.split(",").flat_map do |range|
      first, last = range.split("-", 2)
      numbers = last ? (first.to_i..last.to_i).map { |i| i.to_s.rjust(first.length, "0") } : [first]
      numbers.flat_map { |number| expand_hostlist_entry("#{prefix}#{number}#{suffix}") }
    end
  end

  def minutes_to_seconds(minutes)
    minutes && (minutes * 60)
  end

  # Sums GPUs from a gres string such as "gpu:2", "gpu:a100:4(S:0-1)" or "gpu:a100:2,gpu:t4:1"
  def gpu_count(gres)
    gres.to_s.split(",").sum { |entry| entry[/\Agpu(?::[^:(,]+)?:(\d+)/, 1].to_i }
  end
end
