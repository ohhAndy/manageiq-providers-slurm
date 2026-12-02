class ManageIQ::Providers::Slurm::Client
  def initialize(hostname:, port:, token:, data_parser_version:, verify_ssl:, scheme: "https", proxy: nil, timeout: 30)
    @data_parser_version = data_parser_version
    @connection = Faraday.new(
      :url     => "#{scheme}://#{hostname}:#{port}",
      :headers => {"X-SLURM-USER-TOKEN" => token, "Accept" => "application/json"},
      :ssl     => {:verify => (verify_ssl || OpenSSL::SSL::VERIFY_PEER).to_i != OpenSSL::SSL::VERIFY_NONE},
      :proxy   => proxy&.to_s,
      :request => {:open_timeout => 10, :timeout => timeout}
    )
  end

  def ping
    get("ping")
  end

  def partitions
    get("partitions")["partitions"] || []
  end

  def nodes
    get("nodes")["nodes"] || []
  end

  def jobs
    get("jobs")["jobs"] || []
  end

  def slurm_version
    @slurm_version ||= ping.dig("meta", "slurm", "release")
  end

  private

  def get(path)
    response = @connection.get("/slurm/#{@data_parser_version}/#{path}")

    case response.status
    when 401, 403
      raise MiqException::MiqInvalidCredentialsError, _("Slurm rejected the API token (HTTP %{status})") % {:status => response.status}
    when 200..299
      parse_body(response)
    else
      raise MiqException::MiqUnreachableError, _("Slurm request failed (HTTP %{status}): %{body}") % {:status => response.status, :body => response.body.to_s.truncate(200)}
    end
  rescue Faraday::ConnectionFailed, Faraday::TimeoutError, Faraday::SSLError => err
    raise MiqException::MiqUnreachableError, err.message
  end

  def parse_body(response)
    body = JSON.parse(response.body)

    errors = body["errors"]
    if errors.present?
      messages = errors.map { |e| e.kind_of?(Hash) ? (e["error"] || e.to_s) : e.to_s }.join("; ")
      raise MiqException::MiqUnreachableError, _("Slurm returned errors: %{errors}") % {:errors => messages}
    end

    body
  rescue JSON::ParserError => err
    raise MiqException::MiqUnreachableError, _("Slurm returned an invalid JSON response: %{error}") % {:error => err.message}
  end
end
