# project-kit

The devenv module that managed project repositories import. Its options and their
effects are in [`README.md`](./README.md).

A repository is deployed by the build pipeline, which runs exactly one command:

```sh
devenv shell -O project.environment:string "$PROJECT_ENVIRONMENT" -- deploy
```

Everything happens inside `devenv shell` as the repository's `deploy` script; the
pipeline does not care what the project is built with, only that `deploy` exists.
Importing this module is enough — it declares the `project.environment` option the
command sets.

The module installs a `project-kit` command for anything else the pipeline needs,
so future additions land under it instead of as new top-level scripts. Today that
is only the version, which the pipeline may call to learn which contract to apply:

```sh
devenv shell -- project-kit --version
```

It prints the exact project-kit version as a bare semver; a repository without the
command is treated as the 1.x contract.

The target account, credentials and the project id are pipeline provided and
injected automatically. On AWS, resolve them through the normal AWS credential
chain, never static keys; Scaleway has no roles, so there the pipeline hands in
the project's keys as variables. Do not hardcode the account or the project; they
are not repository config.

## What reaches `deploy`

| Variable | When | What |
|---|---|---|
| `PROJECT_ENVIRONMENT` | always | The environment (`production`, `test`, …). Read it as `config.project.environment`, which the pipeline sets from it. |
| `PROJECT_ID` | always | The console project's id. |
| `TARGET_PROVIDER` | always | `aws` or `scaleway`. |
| `ENTRYPOINT_PATH` | always | The project's path in the repository, `.` for the root; `deploy` already runs there. |
| `BUILD_TRIGGER` | always | `manual`, `push` or `promote`. |
| `AWS_REGION`, `AWS_DEFAULT_REGION` | always | The pipeline's region, `eu-central-1`. |
| `TARGET_ACCOUNT_ID`, `AWS_PROFILE=deploy` | AWS | The target account and the profile whose role deploys into it. Empty or unset on Scaleway. |
| `SCW_ACCESS_KEY`, `SCW_SECRET_KEY` | Scaleway | The deploy key: every product, only in the project's Scaleway project. |
| `SCW_DEFAULT_PROJECT_ID`, `SCW_DEFAULT_ORGANIZATION_ID` | Scaleway | Where that project lives. Scaleway's CLI, SDKs, Terraform and Pulumi read all four as they are. |
| `SCW_RUNTIME_ACCESS_KEY`, `SCW_RUNTIME_SECRET_KEY`, `SCW_RUNTIME_APPLICATION_ID` | Scaleway, once a runtime key is asked for in the console | The key the workload runs with, limited to the permission sets chosen there (Container Registry pull among them). Hand it to the workload, as a secret variable of a function or container or in an instance's cloud-init; the application id is Serverless SQL's user name. |
| `PULUMI_CONFIG_PASSPHRASE` | Scaleway, once the platform made the project's state passphrase | Encrypts the stack's secrets in its state. Made once and never changed, so it opens every earlier state. |

Nothing else is set. The build also writes the containers project's default trust
policy to `/etc/containers/policy.json`, so skopeo, podman and buildah copy images
without `--insecure-policy`; point `CONTAINERS_POLICY_JSON` at a stricter one if
the repository has one.

On Scaleway, `project.providers.scaleway` (see [`README.md`](./README.md)) does the
rest: the state bucket, the S3 login and the plugin installs.

project-kit follows SemVer and reports it through `project-kit --version`, so the
pipeline can tell majors apart without guessing. All 1.x share the current
contract; a later major won't break them, and newer docs apply to an older pin in
parts but never invalidate it.
