describe ManageIQ::Providers::Slurm::Inventory::Parser do
  let(:zone) { EvmSpecHelper.local_miq_server.zone }
  let(:ems) do
    ManageIQ::Providers::Slurm::HpcManager.create!(:name => "slurm", :hostname => "slurm.example.com", :port => 6820, :zone => zone).tap do |e|
      e.update_authentication(:bearer => {:auth_key => "tok"})
    end
  end
  let(:base_url) { "https://slurm.example.com:6820/slurm/#{ManageIQ::Providers::Slurm::HpcManager::SLURMRESTD_DATA_PARSER_VERSION}" }

  def fixture(name)
    File.read(File.join(__dir__, "../../../../../fixtures/slurm/#{name}.json"))
  end

  before do
    stub_request(:get, "#{base_url}/ping").to_return(:status => 200, :body => {"meta" => {"slurm" => {"release" => "26.05.5"}}}.to_json)
    stub_request(:get, "#{base_url}/partitions").to_return(:status => 200, :body => fixture("partitions"))
    stub_request(:get, "#{base_url}/nodes").to_return(:status => 200, :body => fixture("nodes"))
    stub_request(:get, "#{base_url}/jobs").to_return(:status => 200, :body => fixture("jobs"))

    inventory = ManageIQ::Providers::Slurm::Inventory.build(ems, ems)
    inventory.parse.persist!
  end

  describe "queues" do
    it "saves partitions" do
      expect(ems.hpc_queues.pluck(:ems_ref)).to match_array(%w[cpu gpu])
    end

    it "maps an UP partition" do
      queue = ems.hpc_queues.find_by(:ems_ref => "cpu")

      expect(queue).to have_attributes(
        :name            => "cpu",
        :accepts_jobs    => true,
        :dispatches_jobs => true,
        :native_status   => "UP",
        :max_run_time    => nil,
        :priority        => 1
      )
      expect(queue.extra_attributes).to include("node_set" => "cpu_nodes", "configured_nodes" => "c[1-2]", "total_nodes" => 2, "total_cpus" => 14)
    end

    it "maps a DRAIN partition with a time limit" do
      expect(ems.hpc_queues.find_by(:ems_ref => "gpu")).to have_attributes(
        :accepts_jobs    => false,
        :dispatches_jobs => true,
        :native_status   => "DRAIN",
        :max_run_time    => 3600,
        :priority        => 2
      )
    end
  end

  describe "nodes" do
    it "saves nodes" do
      expect(ems.hpc_nodes.pluck(:ems_ref)).to match_array(%w[c1 c2])
    end

    it "maps an idle node" do
      node = ems.hpc_nodes.find_by(:ems_ref => "c1")

      expect(node).to have_attributes(
        :name         => "c1",
        :state        => "IDLE",
        :state_flags  => ["DYNAMIC_NORM"],
        :native_state => "IDLE,DYNAMIC_NORM",
        :state_reason => nil,
        :cpus         => 7,
        :memory_bytes => 3608.megabytes,
        :gpus         => 0,
        :power_state  => nil
      )
      expect(node.extra_attributes).to include("hostname" => "c1", "address" => "10.89.0.6", "architecture" => "aarch64", "partitions" => ["cpu"])
    end

    it "maps a down, drained and powered-down node with GPUs" do
      expect(ems.hpc_nodes.find_by(:ems_ref => "c2")).to have_attributes(
        :state        => "DOWN",
        :state_flags  => %w[DRAIN POWERED_DOWN],
        :state_reason => "maintenance",
        :gpus         => 3,
        :power_state  => "powered_down"
      )
    end
  end

  describe "queue nodes" do
    it "relates nodes to every partition they belong to" do
      expect(ems.hpc_queues.find_by(:ems_ref => "cpu").hpc_nodes.pluck(:ems_ref)).to match_array(%w[c1 c2])
      expect(ems.hpc_queues.find_by(:ems_ref => "gpu").hpc_nodes.pluck(:ems_ref)).to eq(%w[c2])
    end
  end

  describe "jobs" do
    it "saves jobs" do
      expect(ems.hpc_jobs.pluck(:ems_ref)).to match_array(%w[1001 1002 1003 1004 1005 1006 1008 1009])
    end

    it "maps a running job without leaking Slurm's projected end time" do
      job = ems.hpc_jobs.find_by(:ems_ref => "1001")

      expect(job).to have_attributes(
        :name                   => "wrap",
        :state                  => "RUNNING",
        :native_state           => "RUNNING",
        :state_reason           => "None",
        :user_name              => "root",
        :array_job_ref          => nil,
        :array_task_ref         => nil,
        :requested_cpus         => 1,
        :requested_memory_bytes => 3608.megabytes,
        :requested_gpus         => nil,
        :requested_nodes        => 1,
        :native_node_list       => "c1",
        :submitted_on           => Time.at(1_796_143_839).utc,
        :started_on             => Time.at(1_796_143_839).utc,
        :finished_on            => nil,
        :exit_code              => nil
      )
      expect(job.hpc_queue.ems_ref).to eq("cpu")
      expect(job.extra_attributes).to include("account" => "root", "qos" => "normal", "working_directory" => "/data")
      expect(job.extra_attributes).not_to have_key("time_limit") # unlimited
    end

    it "maps a running array task" do
      expect(ems.hpc_jobs.find_by(:ems_ref => "1004")).to have_attributes(
        :state            => "RUNNING",
        :array_job_ref    => "1002",
        :array_task_ref   => 1,
        :native_node_list => "c2"
      )
    end

    it "maps the pending array parent" do
      expect(ems.hpc_jobs.find_by(:ems_ref => "1002")).to have_attributes(
        :state            => "PENDING",
        :state_reason     => "Resources",
        :array_job_ref    => "1002",
        :array_task_ref   => nil,
        :native_node_list => nil,
        :started_on       => nil,
        :finished_on      => nil
      )
    end

    it "ignores the scheduler's estimated start time of a pending job" do
      expect(ems.hpc_jobs.find_by(:ems_ref => "1003")).to have_attributes(
        :state        => "PENDING",
        :state_reason => "Priority",
        :started_on   => nil,
        :finished_on  => nil,
        :exit_code    => nil
      )
    end

    it "maps a completed job with its exit code" do
      expect(ems.hpc_jobs.find_by(:ems_ref => "1006")).to have_attributes(
        :state       => "COMPLETED",
        :started_on  => Time.at(1_796_100_010).utc,
        :finished_on => Time.at(1_796_100_070).utc,
        :exit_code   => 0
      )
    end
  end

  describe "jobs that failed or were cancelled" do
    it "stores the exit code of a job that exited non-zero" do
      expect(ems.hpc_jobs.find_by(:ems_ref => "1008")).to have_attributes(
        :state        => "FAILED",
        :state_reason => "NonZeroExitCode",
        :exit_code    => 3,
        :started_on   => Time.at(1_796_145_045).utc,
        :finished_on  => Time.at(1_796_145_045).utc
      )
    end

    it "has no exit code for a job killed by a signal, and keeps who ran it" do
      expect(ems.hpc_jobs.find_by(:ems_ref => "1005")).to have_attributes(
        :state        => "FAILED",
        :state_reason => "RaisedSignal",
        :user_name    => "slurm",
        :exit_code    => nil,
        :finished_on  => Time.at(1_796_145_043).utc
      )
    end

    it "maps a cancelled job" do
      expect(ems.hpc_jobs.find_by(:ems_ref => "1009")).to have_attributes(
        :state       => "CANCELLED",
        :exit_code   => nil,
        :started_on  => Time.at(1_796_145_045).utc,
        :finished_on => Time.at(1_796_145_060).utc
      )
    end
  end

  describe "job nodes" do
    it "expands the node list into related nodes" do
      expect(ems.hpc_jobs.find_by(:ems_ref => "1001").hpc_nodes.pluck(:ems_ref)).to eq(%w[c1])
      expect(ems.hpc_jobs.find_by(:ems_ref => "1002").hpc_nodes).to be_empty
      expect(ems.hpc_jobs.find_by(:ems_ref => "1006").hpc_nodes.pluck(:ems_ref)).to match_array(%w[c1 c2])
    end
  end
end

describe ManageIQ::Providers::Slurm::Inventory::Parser, "second refresh" do
  let(:zone) { EvmSpecHelper.local_miq_server.zone }
  let(:ems) do
    ManageIQ::Providers::Slurm::HpcManager.create!(:name => "slurm", :hostname => "slurm.example.com", :port => 6820, :zone => zone).tap do |e|
      e.update_authentication(:bearer => {:auth_key => "tok"})
    end
  end
  let(:base_url) { "https://slurm.example.com:6820/slurm/#{ManageIQ::Providers::Slurm::HpcManager::SLURMRESTD_DATA_PARSER_VERSION}" }

  def fixture(name)
    File.read(File.join(__dir__, "../../../../../fixtures/slurm/#{name}.json"))
  end

  def refresh(nodes: fixture("nodes"), jobs: fixture("jobs"))
    stub_request(:get, "#{base_url}/ping").to_return(:status => 200, :body => {"meta" => {"slurm" => {"release" => "26.05.5"}}}.to_json)
    stub_request(:get, "#{base_url}/partitions").to_return(:status => 200, :body => fixture("partitions"))
    stub_request(:get, "#{base_url}/nodes").to_return(:status => 200, :body => nodes)
    stub_request(:get, "#{base_url}/jobs").to_return(:status => 200, :body => jobs)

    ManageIQ::Providers::Slurm::Inventory.build(ems, ems).parse.persist!
  end

  it "does not duplicate relationships" do
    refresh
    expect { refresh }.not_to(change { [HpcQueueNode.count, HpcJobNode.count, HpcJob.count] })
  end

  it "removes relationships that no longer exist" do
    refresh
    expect(HpcQueueNode.count).to eq(3)
    expect(HpcJobNode.count).to eq(7)

    nodes = JSON.parse(fixture("nodes"))
    nodes["nodes"].each { |n| n["partitions"] = ["cpu"] }
    jobs = JSON.parse(fixture("jobs"))
    jobs["jobs"].detect { |j| j["job_id"] == 1006 }["nodes"] = "c1"
    refresh(:nodes => nodes.to_json, :jobs => jobs.to_json)

    expect(HpcQueueNode.count).to eq(2)
    expect(ems.hpc_jobs.find_by(:ems_ref => "1006").hpc_nodes.pluck(:ems_ref)).to eq(%w[c1])
  end

  context "when Slurm forgets a job" do
    def refresh_without(job_id)
      refresh
      jobs = JSON.parse(fixture("jobs"))
      jobs["jobs"].reject! { |j| j["job_id"] == job_id }
      refresh(:jobs => jobs.to_json)
    end

    it "archives a finished job, keeping its last seen state and finish time" do
      refresh_without(1009)

      archived = HpcJob.find_by(:ems_ref => "1009")
      expect(archived).to have_attributes(
        :state       => "CANCELLED",
        :finished_on => Time.at(1_796_145_060).utc
      )
      expect(archived.deleted_on).to be_within(1.minute).of(Time.now.utc)
      expect(ems.hpc_jobs.pluck(:ems_ref)).not_to include("1009")
      expect(ems.all_hpc_jobs.count).to eq(8)
      expect(ems.hpc_jobs.count).to eq(7)
    end

    it "archives a job that finished between two polls with an unknown state instead of its stale running state" do
      refresh_without(1001)

      archived = HpcJob.find_by(:ems_ref => "1001")
      expect(archived).to have_attributes(:state => "unknown", :finished_on => nil, :exit_code => nil)
      expect(archived.deleted_on).not_to be_nil
      expect(ems.hpc_jobs.pluck(:ems_ref)).not_to include("1001")
    end
  end

  it "uses the first partition of a multi-partition job and counts requested GPUs" do
    jobs = JSON.parse(fixture("jobs"))
    job  = jobs["jobs"].detect { |j| j["job_id"] == 1003 }
    job["partition"]    = "gpu,cpu"
    job["tres_req_str"] = "cpu=1,mem=1G,node=1,billing=1,gres/gpu=2"
    refresh(:jobs => jobs.to_json)

    saved = ems.hpc_jobs.find_by(:ems_ref => "1003")
    expect(saved.hpc_queue.ems_ref).to eq("gpu")
    expect(saved).to have_attributes(:requested_gpus => 2, :requested_memory_bytes => 1.gigabyte)
  end
end

describe ManageIQ::Providers::Slurm::Inventory::Parser, "#expand_hostlist" do
  subject(:parser) { described_class.new }

  it "expands ranges, lists, padding and multiple prefixes" do
    expect(parser.send(:expand_hostlist, "c[1-2,5],gpu[001-003],head")).to eq(%w[c1 c2 c5 gpu001 gpu002 gpu003 head])
  end

  it "returns nothing for a blank list" do
    expect(parser.send(:expand_hostlist, "")).to eq([])
    expect(parser.send(:expand_hostlist, nil)).to eq([])
  end
end
