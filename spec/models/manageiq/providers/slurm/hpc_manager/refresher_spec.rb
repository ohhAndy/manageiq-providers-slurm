describe ManageIQ::Providers::Slurm::HpcManager::Refresher do
  let(:zone) { EvmSpecHelper.local_miq_server.zone }
  let(:ems) do
    ManageIQ::Providers::Slurm::HpcManager.create!(:name => "slurm", :hostname => "slurm.example.com", :port => 6820, :zone => zone).tap do |e|
      e.update_authentication(:bearer => {:auth_key => "tok"})
      e.authentications.each { |a| a.update!(:status => "Valid") }
    end
  end
  let(:base_url) { "https://slurm.example.com:6820/slurm/#{ManageIQ::Providers::Slurm::HpcManager::SLURMRESTD_DATA_PARSER_VERSION}" }

  def fixture(name)
    File.read(File.join(__dir__, "../../../../../fixtures/slurm/#{name}.json"))
  end

  before do
    stub_request(:get, "#{base_url}/partitions").to_return(:status => 200, :body => fixture("partitions"))
    stub_request(:get, "#{base_url}/nodes").to_return(:status => 200, :body => fixture("nodes"))
    stub_request(:get, "#{base_url}/jobs").to_return(:status => 200, :body => fixture("jobs"))
  end

  it "does a full refresh through EmsRefresh" do
    EmsRefresh.refresh(ems)

    expect(ems.reload).to have_attributes(:last_refresh_error => nil)
    expect(ems.last_refresh_date).not_to be_nil
    expect(ems.hpc_queues.count).to eq(2)
    expect(ems.hpc_nodes.count).to eq(2)
    expect(ems.hpc_jobs.count).to eq(8)
  end

  it "records the error and keeps existing inventory when Slurm fails" do
    EmsRefresh.refresh(ems)
    allow(EmsRefresh).to receive(:debug_failures).and_return(false)
    stub_request(:get, "#{base_url}/partitions").to_return(:status => 500, :body => "boom")

    expect { EmsRefresh.refresh(ems) }.to raise_error(described_class::PartialRefreshError)

    expect(ems.reload.last_refresh_error).to match(/500/)
    expect(ems.hpc_nodes.count).to eq(2)
  end
end
