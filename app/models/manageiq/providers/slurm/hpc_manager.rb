class ManageIQ::Providers::Slurm::HpcManager < ManageIQ::Providers::HpcManager
  supports :create

  # Form schema for creating/editing a provider, it should follow the DDF specification
  # For more information check the DDF documentation at: https://data-driven-forms.org
  #
  # If for some reason some fields should not be included in the submitted data, there's
  # a `skipSubmit` flag. This is useful for components that provide local-only behavior,
  # like the validate-provider-credentials or protocol-selector.
  #
  # There's validation built on top on these fields in the API, so if some field isn't
  # specified here, the API endpoint won't allow the request to go through.
  # Make sure you don't dot-prefix match any field with any other field, because it can
  # confuse the validation. For example you should not have `x` and `x.y` fields at the
  # same time.
  def self.params_for_create
    {
      :fields => [
        {
          :component => 'sub-form',
          :name      => 'endpoints-subform',
          :title     => _('Endpoints'),
          :fields    => [
            {
              :component              => 'validate-provider-credentials',
              :name                   => 'authentications.default.valid',
              :skipSubmit             => true,
              :validationDependencies => %w[type zone_id provider_region],
              :fields                 => [
                {
                  :component    => "select",
                  :id           => "endpoints.default.verify_ssl",
                  :name         => "endpoints.default.verify_ssl",
                  :label        => _("SSL verification"),
                  :dataType     => "integer",
                  :isRequired   => true,
                  :validate     => [{:type => "required"}],
                  :initialValue => OpenSSL::SSL::VERIFY_PEER,
                  :options      => [
                    {
                      :label => _('Do not verify'),
                      :value => OpenSSL::SSL::VERIFY_NONE,
                    },
                    {
                      :label => _('Verify'),
                      :value => OpenSSL::SSL::VERIFY_PEER,
                    },
                  ]
                },
                {
                  :component  => "text-field",
                  :name       => "endpoints.default.hostname",
                  :label      => _("Hostname (or IPv4 or IPv6 address)"),
                  :isRequired => true,
                  :validate   => [{:type => "required"}],
                },
                {
                  :component    => "text-field",
                  :name         => "endpoints.default.port",
                  :label        => _("API Port"),
                  :type         => "number",
                  :initialValue => 6820,
                  :isRequired   => true,
                  :validate     => [{:type => "required"}]
                },
                {
                  :component  => "password-field",
                  :id         => "authentications.bearer.auth_key",
                  :name       => "authentications.bearer.auth_key",
                  :label      => _("Token"),
                  :type       => "password",
                  :isRequired => true,
                  :validate   => [{:type => "required"}]
                },
              ]
            }
          ]
        }
      ]
    }
  end

  # Verify the credentials without having an actual record created.
  # This method is being called from the UI upon validation when adding/editing a provider via DDF
  def self.verify_credentials(args) # rubocop:disable Naming/PredicateMethod
    endpoint = args.dig("endpoints", "default")

    token = args.dig("authentications", "bearer", "auth_key")
    token = ManageIQ::Password.try_decrypt(token)
    token ||= find(args["id"]).authentication_token("bearer") if args["id"]

    hostname, port, verify_ssl = endpoint&.values_at("hostname", "port", "verify_ssl")

    !!raw_connect(hostname, port, token, :verify_ssl => verify_ssl)
  end

  def verify_credentials(auth_type = nil, options = {}) # rubocop:disable Naming/PredicateMethod
    sdk = connect(options.merge(:auth_type => auth_type))

    self.api_version = sdk.version
    save! if persisted? && api_version_changed?

    true
  end

  def connect(options = {})
    raise MiqException::MiqHostError, "No credentials defined" if missing_credentials?(options[:auth_type])

    self.class.raw_connect(
      hostname,
      port,
      authentication_token(options[:auth_type]),
      :verify_ssl => verify_ssl,
      :proxy_uri  => options[:proxy_uri] || http_proxy_uri
    )
  end

  # The token is never sent down to the client, so no authentication data is submitted when it is unchanged.
  # Keep the stored bearer authentication by submitting a placeholder, otherwise super would delete it.
  def edit_with_params(params, endpoints, authentications)
    authentications << {"authtype" => "bearer"} if authentications.none? { |a| a["authtype"] == "bearer" }

    super
  end

  def required_credential_fields(_type)
    [:auth_key]
  end

  def supported_auth_attributes
    %w[auth_key]
  end

  def supported_auth_types
    %w[bearer]
  end

  def default_authentication_type
    :bearer
  end

  def self.hostname_required?
    # TODO: ExtManagementSystem is validating this
    false
  end

  # Version of the slurmrestd OpenAPI plugin used in request paths
  SLURMRESTD_API_VERSION = "v0.0.40".freeze

  # Pings slurmrestd to validate the token and returns an SDK object carrying the Slurm version.
  def self.raw_connect(hostname, port, token, options = {})
    connection = Faraday.new(
      :url     => "https://#{hostname}:#{port}",
      :headers => {"X-SLURM-USER-TOKEN" => token, "Accept" => "application/json"},
      :ssl     => {:verify => (options[:verify_ssl] || OpenSSL::SSL::VERIFY_PEER).to_i != OpenSSL::SSL::VERIFY_NONE},
      :proxy   => (options[:proxy_uri] || http_proxy_uri)&.to_s,
      :request => {:open_timeout => 10, :timeout => 30}
    )

    response = connection.get("/slurm/#{SLURMRESTD_API_VERSION}/ping")

    case response.status
    when 401, 403
      raise MiqException::MiqInvalidCredentialsError, _("Slurm rejected the API token (HTTP %{status})") % {:status => response.status}
    when 200..299
      MyRubySDK.new(JSON.parse(response.body).dig("meta", "slurm", "release"))
    else
      raise MiqException::MiqUnreachableError, _("Slurm ping failed (HTTP %{status})") % {:status => response.status}
    end
  rescue Faraday::ConnectionFailed, Faraday::TimeoutError, Faraday::SSLError => err
    raise MiqException::MiqUnreachableError, err.message
  end

  def self.ems_type
    @ems_type ||= "slurm".freeze
  end

  def self.description
    @description ||= "Slurm".freeze
  end

  # TODO: This class represents a fake Ruby SDK with sample data.
  #       Remove this and use a real Ruby SDK in the raw_connect method
  class MyRubySDK
    attr_reader :version

    def initialize(version = nil)
      @version = version
    end

    def hpc_queues
      [OpenStruct.new(:id => '1', :name => 'debug')]
    end

    def hpc_nodes
      [OpenStruct.new(:id => '1', :name => 'node001')]
    end

    def hpc_jobs
      [OpenStruct.new(:id => '1', :name => 'job1')]
    end
  end
end
