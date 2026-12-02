# Replays a refresh recorded against a real slurmrestd (see README for how to re-record).
#
# To re-record: put a valid JWT in spec/config/secrets.yml under slurm/token, delete the cassette
# spec/vcr_cassettes/manageiq/providers/slurm/hpc_manager/refresher.yml and run this spec while the
# cluster answers on localhost:6820. The token is replaced with SLURM_TOKEN in the recorded file.
describe ManageIQ::Providers::Slurm::HpcManager::Refresher do
  let(:zone) { EvmSpecHelper.local_miq_server.zone }
  let!(:ems) do
    ManageIQ::Providers::Slurm::HpcManager.create!(
      :name              => "slurm",
      :hostname          => "localhost",
      :port              => 6820,
      :security_protocol => "non-ssl",
      :zone              => zone
    ).tap do |e|
      e.update_authentication(:bearer => {:auth_key => VcrSecrets.slurm.token})
      e.authentications.each { |a| a.update!(:status => "Valid") }
    end
  end

  it "refreshes queues, nodes and jobs from a real cluster" do
    VCR.use_cassette(described_class.name.underscore) do
      EmsRefresh.refresh(ems)
    end

    ems.reload
    expect(ems.last_refresh_error).to be_nil
    expect(ems.hpc_queues.pluck(:ems_ref)).to include("cpu")
    expect(ems.hpc_nodes.pluck(:ems_ref)).to match_array(%w[c1 c2])
    expect(ems.hpc_jobs).not_to be_empty

    expect(HpcQueueNode.count).to be > 0
    ems.hpc_jobs.where.not(:native_node_list => nil).each do |job|
      expect(job.hpc_nodes).not_to be_empty
    end

    failed = ems.hpc_jobs.find_by(:state => "FAILED", :state_reason => "NonZeroExitCode")
    expect(failed.exit_code).to eq(3) if failed
  end
end
