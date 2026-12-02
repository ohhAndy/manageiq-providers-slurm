describe ManageIQ::Providers::Slurm::Inventory::Collector::HpcManager do
  let(:zone) { EvmSpecHelper.local_miq_server.zone }
  let(:ems) do
    ManageIQ::Providers::Slurm::HpcManager.create!(:name => "slurm", :hostname => "slurm.example.com", :port => 6820, :zone => zone).tap do |e|
      e.update_authentication(:bearer => {:auth_key => "tok"})
    end
  end
  let(:base_url)  { "https://slurm.example.com:6820/slurm/#{ManageIQ::Providers::Slurm::HpcManager::SLURMRESTD_DATA_PARSER_VERSION}" }
  let(:collector) { described_class.new(ems, ems) }

  it "does not ping slurmrestd before collecting" do
    stub_request(:get, "#{base_url}/nodes").to_return(:status => 200, :body => {"nodes" => [{"name" => "c1"}]}.to_json)

    expect(collector.hpc_nodes).to eq([{"name" => "c1"}])
    expect(a_request(:get, "#{base_url}/ping")).not_to have_been_made
  end

  it "reuses a single connection" do
    stub_request(:get, "#{base_url}/partitions").to_return(:status => 200, :body => {"partitions" => []}.to_json)
    stub_request(:get, "#{base_url}/nodes").to_return(:status => 200, :body => {"nodes" => []}.to_json)

    expect(ems).to receive(:connect).once.and_call_original

    collector.hpc_queues
    collector.hpc_nodes
  end

  it "asks Slurm only once per endpoint no matter how often the data is read" do
    nodes = stub_request(:get, "#{base_url}/nodes").to_return(:status => 200, :body => {"nodes" => [{"name" => "c1"}]}.to_json)
    jobs  = stub_request(:get, "#{base_url}/jobs").to_return(:status => 200, :body => {"jobs" => []}.to_json)
    parts = stub_request(:get, "#{base_url}/partitions").to_return(:status => 200, :body => {"partitions" => []}.to_json)

    2.times { [collector.hpc_queues, collector.hpc_nodes, collector.hpc_jobs] }

    expect(nodes).to have_been_requested.once
    expect(jobs).to have_been_requested.once
    expect(parts).to have_been_requested.once
  end

  it "surfaces a rejected token from the first request" do
    stub_request(:get, "#{base_url}/nodes").to_return(:status => 401)

    expect { collector.hpc_nodes }.to raise_error(MiqException::MiqInvalidCredentialsError)
  end
end
