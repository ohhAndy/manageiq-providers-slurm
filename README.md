# ManageIQ::Providers::Slurm

[![CI](https://github.com/ManageIQ/manageiq-providers-slurm/actions/workflows/ci.yaml/badge.svg?branch=master)](https://github.com/ManageIQ/manageiq-providers-slurm/actions/workflows/ci.yaml)

ManageIQ plugin for the Slurm provider.

It connects to a cluster through `slurmrestd` and collects partitions (queues), nodes and jobs, along with which nodes belong to which partition and which nodes each job runs on.

## Requirements

* `slurmrestd` reachable from the ManageIQ appliance, with JWT authentication (`AuthAltTypes=auth/jwt` in `slurm.conf`).
* The `v0.0.44` slurmrestd data parser, which is available in Slurm 25.11 or newer. Earlier releases (for example 25.05) do not serve it, so the provider will not work against them. The version is set by `SLURMRESTD_DATA_PARSER_VERSION` in `HpcManager`.

## Adding a provider

Create a token on the Slurm controller:

```
scontrol token lifespan=86400
```

This prints `SLURM_JWT=<token>`. Tokens expire (30 minutes by default), and an expired token makes every refresh fail, so choose a lifespan that suits how long you want the provider to keep working, and update the provider's token before it runs out.

Then add a provider of type *Slurm* with:

| Field | Value |
|---|---|
| Security Protocol | `SSL`, or `Non-SSL` for a plain-HTTP slurmrestd (for example a local test cluster) |
| SSL verification | Only used with SSL. Choose *Do not verify* for self-signed certificates |
| Hostname | slurmrestd host |
| API Port | slurmrestd port, `6820` by default |
| Token | the token created above |

Inventory is refreshed every 2 minutes (`:ems_refresh: :slurm: :refresh_interval:` in `config/settings.yml`).

The refresh interval must stay below the cluster's `MinJobAge`, the time `slurmctld` keeps a finished job before forgetting it. Check it with `scontrol show config | grep MinJobAge`. It is 300 seconds (the Slurm default) on the dev cluster, so a job is normally seen at least once after it finishes. If your cluster sets a smaller `MinJobAge`, lower the refresh interval to match.

## Limitations

* ManageIQ keeps a live view of the cluster. Jobs come from `slurmctld`, which forgets a job `MinJobAge` seconds after it finishes. Job history from `slurmdbd` is not collected, and is out of scope for now.
* When `slurmctld` forgets a job, the next refresh archives it instead of deleting it. Archived jobs are hidden from the default views (`ems.hpc_jobs`). Core ManageIQ purges them after `:hpc_entities: :history: :keep_archived_jobs:` (7 days by default), which is separate from the 6 months that queues and nodes are kept (`:keep_archived_entities:`).
* A job that finishes between two refreshes, or while a refresh is failing, is never seen in its final state. It is archived with state `unknown` and no exit code instead of its last seen state (for example `RUNNING`). A job that was seen finishing keeps its final state and exit code.
* Only full refreshes are supported.

## Development

See the section on plugins in the [ManageIQ Developer Setup](http://manageiq.org/docs/guides/developer_setup/plugins)

For quick local setup run `bin/setup`, which will clone the core ManageIQ repository under the *spec* directory and setup necessary config files. If you have already cloned it, you can run `bin/update` to bring the core ManageIQ code up to date.

## License

The gem is available as open source under the terms of the [Apache License 2.0](http://www.apache.org/licenses/LICENSE-2.0).

## Contributing

1. Fork it
2. Create your feature branch (`git checkout -b my-new-feature`)
3. Commit your changes (`git commit -am 'Add some feature'`)
4. Push to the branch (`git push origin my-new-feature`)
5. Create new Pull Request
