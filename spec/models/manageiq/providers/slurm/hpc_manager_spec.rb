describe ManageIQ::Providers::Slurm::HpcManager do
  let(:ping_url) { "https://slurm.example.com:6820/slurm/#{described_class::SLURMRESTD_API_VERSION}/ping" }
  let(:ping_body) { {"meta" => {"slurm" => {"release" => "24.05.3"}}, "pings" => []}.to_json }

  describe ".params_for_create" do
    let(:fields) do
      described_class.params_for_create[:fields].first[:fields].first[:fields].pluck(:name)
    end

    it "asks for a single bearer token instead of username and password" do
      expect(fields).to include("authentications.bearer.auth_key")
      expect(fields).not_to include("authentications.default.userid", "authentications.default.password")
    end
  end

  describe ".raw_connect" do
    it "returns an SDK with the Slurm version on a successful ping" do
      stub = stub_request(:get, ping_url).with(:headers => {"X-SLURM-USER-TOKEN" => "tok"}).to_return(:status => 200, :body => ping_body)

      expect(described_class.raw_connect("slurm.example.com", 6820, "tok").version).to eq("24.05.3")
      expect(stub).to have_been_requested
    end

    it "raises MiqInvalidCredentialsError when the token is rejected" do
      stub_request(:get, ping_url).to_return(:status => 401)

      expect { described_class.raw_connect("slurm.example.com", 6820, "bad") }.to raise_error(MiqException::MiqInvalidCredentialsError)
    end

    it "raises MiqUnreachableError on other HTTP errors" do
      stub_request(:get, ping_url).to_return(:status => 500)

      expect { described_class.raw_connect("slurm.example.com", 6820, "tok") }.to raise_error(MiqException::MiqUnreachableError)
    end

    it "raises MiqUnreachableError when the host cannot be reached" do
      stub_request(:get, ping_url).to_raise(Faraday::ConnectionFailed.new("refused"))

      expect { described_class.raw_connect("slurm.example.com", 6820, "tok") }.to raise_error(MiqException::MiqUnreachableError)
    end
  end

  describe ".verify_credentials" do
    let(:args) do
      {
        "endpoints"       => {"default" => {"hostname" => "slurm.example.com", "port" => 6820, "verify_ssl" => OpenSSL::SSL::VERIFY_NONE}},
        "authentications" => {"bearer" => {"auth_key" => "tok"}}
      }
    end

    it "pings with the submitted token" do
      stub = stub_request(:get, ping_url).with(:headers => {"X-SLURM-USER-TOKEN" => "tok"}).to_return(:status => 200, :body => ping_body)

      expect(described_class.verify_credentials(args)).to be(true)
      expect(stub).to have_been_requested
    end

    it "raises MiqInvalidCredentialsError on a bad token" do
      stub_request(:get, ping_url).to_return(:status => 403)

      expect { described_class.verify_credentials(args) }.to raise_error(MiqException::MiqInvalidCredentialsError)
    end
  end

  context "with a saved manager" do
    let(:zone) { EvmSpecHelper.local_miq_server.zone }
    let(:ems) do
      described_class.create!(:name => "slurm", :hostname => "slurm.example.com", :port => 6820, :zone => zone).tap do |e|
        e.update_authentication(:bearer => {:auth_key => "tok"})
      end
    end

    describe "#verify_credentials" do
      it "stores the Slurm version in api_version" do
        stub_request(:get, ping_url).with(:headers => {"X-SLURM-USER-TOKEN" => "tok"}).to_return(:status => 200, :body => ping_body)

        expect(ems.verify_credentials).to be(true)
        expect(ems.reload.api_version).to eq("24.05.3")
      end
    end

    describe "#edit_with_params" do
      it "keeps the stored token when none is submitted" do
        ems.edit_with_params({}, [{"role" => "default", "hostname" => "slurm.example.com", "port" => 6820}], [])

        expect(ems.reload.authentication_token("bearer")).to eq("tok")
      end
    end
  end
end
