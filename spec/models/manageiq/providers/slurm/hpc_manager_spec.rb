describe ManageIQ::Providers::Slurm::HpcManager do
  let(:ping_url) { "https://slurm.example.com:6820/slurm/#{described_class::SLURMRESTD_DATA_PARSER_VERSION}/ping" }
  let(:ping_body) { {"meta" => {"slurm" => {"release" => "24.05.3"}}, "pings" => []}.to_json }

  describe ".params_for_create" do
    let(:fields) do
      described_class.params_for_create[:fields].first[:fields].first[:fields].pluck(:name)
    end

    it "lets the user choose between SSL and non-SSL" do
      expect(fields).to include("endpoints.default.security_protocol")
    end

    it "asks for a single bearer token instead of username and password" do
      expect(fields).to include("authentications.bearer.auth_key")
      expect(fields).not_to include("authentications.default.userid", "authentications.default.password")
    end
  end

  describe ".raw_connect" do
    it "returns a client exposing the Slurm version on a successful ping" do
      stub = stub_request(:get, ping_url).with(:headers => {"X-SLURM-USER-TOKEN" => "tok"}).to_return(:status => 200, :body => ping_body)

      expect(described_class.raw_connect("slurm.example.com", 6820, "tok").slurm_version).to eq("24.05.3")
      expect(stub).to have_been_requested
    end

    it "talks plain HTTP when the security protocol is non-ssl" do
      stub = stub_request(:get, ping_url.sub("https", "http")).to_return(:status => 200, :body => ping_body)

      client = described_class.raw_connect("slurm.example.com", 6820, "tok", :security_protocol => "non-ssl")

      expect(client.slurm_version).to eq("24.05.3")
      expect(stub).to have_been_requested.once
    end

    it "uses HTTPS for the ssl security protocol" do
      stub = stub_request(:get, ping_url).to_return(:status => 200, :body => ping_body)

      described_class.raw_connect("slurm.example.com", 6820, "tok", :security_protocol => "ssl")

      expect(stub).to have_been_requested
    end

    it "does not ping when :validate is false" do
      client = described_class.raw_connect("slurm.example.com", 6820, "tok", :validate => false)

      expect(client).to be_a(ManageIQ::Providers::Slurm::Client)
      expect(a_request(:get, ping_url)).not_to have_been_made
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

    it "uses the submitted security protocol" do
      stub = stub_request(:get, ping_url.sub("https", "http")).to_return(:status => 200, :body => ping_body)
      args["endpoints"]["default"]["security_protocol"] = "non-ssl"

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

    describe "#connect" do
      it "uses the endpoint's security protocol" do
        ems.default_endpoint.update!(:security_protocol => "non-ssl")
        stub = stub_request(:get, ping_url.sub("https", "http")).to_return(:status => 200, :body => ping_body)

        ems.connect

        expect(stub).to have_been_requested
      end

      it "skips the ping with :validate => false" do
        expect(ems.connect(:validate => false)).to be_a(ManageIQ::Providers::Slurm::Client)
        expect(a_request(:get, ping_url)).not_to have_been_made
      end
    end

    describe "refresh worker" do
      it "is the provider's refresh worker class" do
        expect(described_class.refresh_worker_class).to eq(described_class::RefreshWorker)
        expect(ems.refresh_worker_class).to eq(described_class::RefreshWorker)
      end

      it "uses the provider's refresher" do
        expect(ems.refresher).to eq(described_class::Refresher)
      end

      it "is stopped when the token changes" do
        ems # create it first
        expect(ems).to receive(:stop_refresh_worker_queue)

        ems.update_authentication({:bearer => {:auth_key => "new-token"}}, :save => true)
      end

      it "is left alone when the token is unchanged" do
        ems
        expect(ems).not_to receive(:stop_refresh_worker_queue)

        ems.update_authentication({:bearer => {:auth_key => "tok"}}, :save => true)
      end

      it "is stopped when the hostname changes" do
        ems
        expect(ems).to receive(:stop_refresh_worker_queue)

        ems.update!(:hostname => "other.example.com")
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
