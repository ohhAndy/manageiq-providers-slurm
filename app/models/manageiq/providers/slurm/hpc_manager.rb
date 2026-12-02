class ManageIQ::Providers::Slurm::HpcManager < ManageIQ::Providers::HpcManager
  before_save :stop_refresh_worker_queue_on_change
  before_destroy :stop_refresh_worker

  supports :create

  def self.refresh_worker_class
    self::RefreshWorker
  end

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
                  :id           => "endpoints.default.security_protocol",
                  :name         => "endpoints.default.security_protocol",
                  :label        => _("Security Protocol"),
                  :isRequired   => true,
                  :validate     => [{:type => "required"}],
                  :initialValue => "ssl",
                  :options      => [
                    {
                      :label => _('SSL'),
                      :value => "ssl",
                    },
                    {
                      :label => _('Non-SSL'),
                      :value => "non-ssl",
                    },
                  ]
                },
                {
                  :component    => "select",
                  :id           => "endpoints.default.verify_ssl",
                  :name         => "endpoints.default.verify_ssl",
                  :label        => _("SSL verification"),
                  :dataType     => "integer",
                  :isRequired   => true,
                  :validate     => [{:type => "required"}],
                  :initialValue => OpenSSL::SSL::VERIFY_PEER,
                  :condition    => {
                    :when => "endpoints.default.security_protocol",
                    :is   => "ssl",
                  },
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

    hostname, port, verify_ssl, security_protocol = endpoint&.values_at("hostname", "port", "verify_ssl", "security_protocol")

    !!raw_connect(hostname, port, token, :verify_ssl => verify_ssl, :security_protocol => security_protocol)
  end

  def verify_credentials(auth_type = nil, options = {}) # rubocop:disable Naming/PredicateMethod
    sdk = connect(options.merge(:auth_type => auth_type))

    self.api_version = sdk.slurm_version
    save! if persisted? && api_version_changed?

    true
  end

  def connect(options = {})
    raise MiqException::MiqHostError, "No credentials defined" if missing_credentials?(options[:auth_type])

    self.class.raw_connect(
      hostname,
      port,
      authentication_token(options[:auth_type]),
      :verify_ssl        => verify_ssl,
      :security_protocol => security_protocol,
      :proxy_uri         => options[:proxy_uri] || http_proxy_uri,
      :validate          => options.fetch(:validate, true)
    )
  end

  # Core snapshots auth_user_pwd before an authentication update and compares against it afterwards.
  # A bearer token has no userid, so core would see "none" before and after and never notice a changed
  # token. Swap in the token so a change restarts the refresh worker, and an unchanged token does not.
  def auth_user_pwd(type = nil)
    super || authentication_token(type || default_authentication_type)
  end

  def after_update_authentication
    super
    stop_refresh_worker_queue_on_credential_change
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

  # The slurmrestd data parser (OpenAPI plugin) version, used as the /slurm/<version>/ URL prefix.
  # It decides the JSON shape the Parser expects. It is unrelated to the `api_version` column, which holds the Slurm release.
  SLURMRESTD_DATA_PARSER_VERSION = "v0.0.44".freeze

  # Returns a client for slurmrestd. By default it pings slurmrestd first to validate the token,
  # pass :validate => false to skip that request when the caller is about to make real ones.
  def self.raw_connect(hostname, port, token, options = {})
    client = ManageIQ::Providers::Slurm::Client.new(
      :hostname            => hostname,
      :port                => port,
      :token               => token,
      :data_parser_version => SLURMRESTD_DATA_PARSER_VERSION,
      :verify_ssl          => options[:verify_ssl],
      :scheme              => options[:security_protocol] == "non-ssl" ? "http" : "https",
      :proxy               => options[:proxy_uri] || http_proxy_uri
    )

    options.fetch(:validate, true) ? client.tap(&:slurm_version) : client
  end

  def self.ems_type
    @ems_type ||= "slurm".freeze
  end

  def self.description
    @description ||= "Slurm".freeze
  end
end
