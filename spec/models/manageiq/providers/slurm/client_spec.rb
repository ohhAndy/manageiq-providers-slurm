describe ManageIQ::Providers::Slurm::Client do
  let(:data_parser_version) { "v0.0.40" }
  let(:base_url) { "https://slurm.example.com:6820/slurm/#{data_parser_version}" }
  let(:client) do
    described_class.new(
      :hostname            => "slurm.example.com",
      :port                => 6820,
      :token               => "tok",
      :data_parser_version => data_parser_version,
      :verify_ssl          => OpenSSL::SSL::VERIFY_PEER
    )
  end

  def stub_get(path, body = {}, status: 200)
    stub_request(:get, "#{base_url}/#{path}")
      .with(:headers => {"X-SLURM-USER-TOKEN" => "tok"})
      .to_return(:status => status, :body => body.kind_of?(String) ? body : body.to_json)
  end

  describe "scheme" do
    it "defaults to https" do
      stub = stub_get("ping", {})

      client.ping

      expect(stub).to have_been_requested
    end

    it "can be set to http" do
      http_client = described_class.new(:hostname => "slurm.example.com", :port => 6820, :token => "tok", :data_parser_version => data_parser_version, :verify_ssl => nil, :scheme => "http")
      stub = stub_request(:get, "http://slurm.example.com:6820/slurm/#{data_parser_version}/ping").to_return(:status => 200, :body => {}.to_json)

      http_client.ping

      expect(stub).to have_been_requested
    end
  end

  describe "#ping" do
    it "returns the whole body" do
      body = {"meta" => {"slurm" => {"release" => "24.05.3"}}, "pings" => []}
      stub_get("ping", body)

      expect(client.ping).to eq(body)
    end
  end

  describe "#slurm_version" do
    it "returns the release from ping" do
      stub_get("ping", {"meta" => {"slurm" => {"release" => "24.05.3"}}})

      expect(client.slurm_version).to eq("24.05.3")
    end
  end

  {:partitions => "partitions", :nodes => "nodes", :jobs => "jobs"}.each do |method, key|
    describe "##{method}" do
      it "returns the #{key} payload" do
        stub_get(key, {key => [{"name" => "a"}]})

        expect(client.public_send(method)).to eq([{"name" => "a"}])
      end

      it "returns an empty array when the payload key is missing" do
        stub_get(key, {})

        expect(client.public_send(method)).to eq([])
      end
    end
  end

  describe "error handling" do
    it "raises MiqInvalidCredentialsError on 401" do
      stub_get("nodes", {}, :status => 401)

      expect { client.nodes }.to raise_error(MiqException::MiqInvalidCredentialsError)
    end

    it "raises MiqInvalidCredentialsError on 403" do
      stub_get("nodes", {}, :status => 403)

      expect { client.nodes }.to raise_error(MiqException::MiqInvalidCredentialsError)
    end

    it "raises MiqUnreachableError with the status on other HTTP errors" do
      stub_get("nodes", "boom", :status => 500)

      expect { client.nodes }.to raise_error(MiqException::MiqUnreachableError, /500.*boom/)
    end

    it "raises MiqUnreachableError on connection failures" do
      stub_request(:get, "#{base_url}/nodes").to_raise(Faraday::ConnectionFailed.new("refused"))

      expect { client.nodes }.to raise_error(MiqException::MiqUnreachableError, /refused/)
    end

    it "raises MiqUnreachableError on timeouts" do
      stub_request(:get, "#{base_url}/nodes").to_timeout

      expect { client.nodes }.to raise_error(MiqException::MiqUnreachableError)
    end

    it "raises when a 200 response carries errors" do
      stub_get("nodes", {"errors" => [{"error" => "Unable to query nodes"}], "nodes" => []})

      expect { client.nodes }.to raise_error(MiqException::MiqUnreachableError, /Unable to query nodes/)
    end

    it "raises on an invalid JSON body" do
      stub_get("nodes", "<html>bad gateway</html>")

      expect { client.nodes }.to raise_error(MiqException::MiqUnreachableError, /invalid JSON/)
    end
  end
end
