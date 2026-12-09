# project-kit

A devenv module for project repositories.

## Usage

In your `devenv.yaml`:

```yaml
inputs:
  project-kit:
    url: github:stefanlew-com/project-kit/v1.5.0
    flake: false
imports:
  - project-kit/modules
```

In your `devenv.nix`:

```nix
{
  project.providers.aws = {
    enable = true;
    region = "eu-central-1";

    ssoSession.corp = {
      sso_start_url = "https://d-1234567890.awsapps.com/start";
    };

    profile.default = {
      sso_session = "corp";
      sso_account_id = "111122223333";
      sso_role_name = "AWSReadOnlyAccess";
    };

    profile.deploy = {
      role_arn = "arn:aws:iam::444455556666:role/DeploymentRole";
      credential_source = "Environment";
      region = "us-east-1";
    };
  };
}
```

## Options

| Option | Default | Effect |
|---|---|---|
| `project.environment` | — | Deploy target, supplied by the build pipeline. |
| `project.providers.aws.enable` | `false` | Adds `awscli2`. |
| `project.providers.aws.profile.<name>` | `{ }` | `[profile <name>]`; the name `default` renders as `[default]`. |
| `project.providers.aws.ssoSession.<name>` | `{ }` | `[sso-session <name>]`. |
| `project.providers.aws.region` | `null` | Fallback `region` for profiles, `sso_region` for sessions. |
| `project.providers.aws.output` | `"json"` | Fallback `output` for profiles. |
| `project.providers.aws.pager` | `""` | Fallback `cli_pager` for profiles. Empty disables the pager. |
| `project.providers.scaleway.enable` | `false` | Adds `scw`, sets `SCW_DEFAULT_REGION`, enables `project.providers.aws` and declares its profile `scaleway`. |
| `project.providers.scaleway.region` | `"fr-par"` | Region of the state bucket and the CLI's default. |
| `project.providers.scaleway.pulumi.enable` | `false` | Adds `pulumi` with its Node.js language host and `scaleway-pulumi-login`. |
| `project.providers.scaleway.pulumi.plugins.<name>` | `scaleway` | Resource plugins installed from their GitHub release: `{ package; repo; }`. |
| `project.providers.scaleway.pulumi.emptyPassphrase` | `false` | Lets a stack made with an empty passphrase go on without one. |
| `project.browsers.chromium.enable` | `false` | Adds `chromium` + `chromedriver`; sets `CHROME_BIN`, `CHROMEWEBDRIVER`. |
| `project.browsers.firefox.enable` | `false` | Adds `firefox` + `geckodriver`; sets `FIREFOX_BIN`, `GECKOWEBDRIVER`. |

Keys are written as [AWS defines them](https://docs.aws.amazon.com/cli/latest/userguide/cli-configure-files.html)
and a section always wins over a fallback. Sessions also default
`sso_registration_scopes` to `sso:account:access`, the minimum that yields a
refresh token.

## The generated file

Declaring a profile or session points `AWS_CONFIG_FILE` at a file in the Nix
store. Nothing is written to the repository or to `$HOME`.

- It is read-only, so `aws configure set` and `aws configure sso` fail. Edit
  `devenv.nix` instead.
- It is read instead of `~/.aws/config`, not alongside it, so every profile you
  need in the shell has to be declared here. `~/.aws/credentials` is a separate
  file and still applies.
- `aws sso login` is unaffected; its tokens live in `~/.aws/sso/cache`, keyed by
  session name, so an existing login is reused.

No `AWS_*` variable other than `AWS_CONFIG_FILE` is set or cleared.

## Scaleway

The build pipeline hands a Scaleway project's deploy key in as `SCW_*` variables
(the list is in [`AGENTS.md`](./AGENTS.md)). Scaleway's Object Storage speaks
the S3 API with that key, so the module declares an AWS profile `scaleway` whose
`credential_process` reads `SCW_ACCESS_KEY` and `SCW_SECRET_KEY` when a tool asks
for them, with Scaleway's S3 endpoint. Nothing in the shell meant for AWS is
pointed at Scaleway; `aws --profile scaleway s3 ls` works as it is.

A Pulumi project on Scaleway deploys with:

```nix
{
  languages.javascript = {
    enable = true;
    npm.enable = true;
    npm.install.enable = true;
  };

  project.providers.scaleway = {
    enable = true;
    pulumi.enable = true;
    pulumi.plugins.random = {
      package = "@pulumi/random";
      repo = "pulumi/pulumi-random";
    };
  };

  scripts.deploy.exec = ''
    set -euo pipefail
    scaleway-pulumi-login
    pulumi up --yes --skip-preview
  '';
}
```

`scaleway-pulumi-login`:

1. makes the bucket `pulumi-state-<SCW_DEFAULT_PROJECT_ID>` in the project on
   first use, with versioning, so an overwritten checkpoint can be had back;
2. installs each plugin at the version of its npm package in `node_modules`,
   from the GitHub release (Pulumi would look it up through the GitHub API,
   whose anonymous limit a build's shared address runs out of);
3. requires `PULUMI_CONFIG_PASSPHRASE` (or `PULUMI_CONFIG_PASSPHRASE_FILE`),
   which the pipeline provides, so stack secrets are encrypted in the bucket;
4. logs in to the bucket through the `scaleway` profile and selects, or creates,
   the stack named after `project.environment`.

A stack made with an empty passphrase cannot be opened with the platform's
passphrase. Set `pulumi.emptyPassphrase = true` and export
`PULUMI_CONFIG_PASSPHRASE=""` before the login to keep it going, until its
secrets are moved to the new passphrase (`pulumi stack change-secrets-provider
passphrase`, which asks for the old and the new one).

Pushing an image to the project's Container Registry needs no extra login tool:
`skopeo login rg.<region>.scw.cloud -u nologin --password-stdin <<< "$SCW_SECRET_KEY"`.

## Browsers

```nix
{
  project.browsers.chromium.enable = true;
  project.browsers.firefox.enable = true;
}
```

The enabled browsers are also rendered into an ES module at
`.devenv/state/project-kit/browsers/index.mjs` on shell entry, typed by an
`index.d.mts` next to it:

```ts
export interface Browser {
  readonly binary: string;      // the browser executable
  readonly driver: string;      // its WebDriver executable
  readonly capability: { readonly browserName: string; readonly [key: string]: unknown };
}
export const chromium: Browser;
export const firefox: Browser;
export const browsers: readonly Browser[];   // the enabled ones
```

[WebdriverIO](https://webdriver.io/):

```ts
// wdio.conf.ts
import { browsers } from "./.devenv/state/project-kit/browsers/index.mjs";

export const config: WebdriverIO.Config = {
  runner: "local",
  capabilities: browsers.map((b) => b.capability),
  specs: ["./tests/e2e/**/*.spec.ts"],
  framework: "mocha",
  reporters: ["spec"],
};
```

Playwright (Chromium only; Playwright does not run a stock Firefox):

```ts
// playwright.config.ts
import { chromium } from "./.devenv/state/project-kit/browsers/index.mjs";

export default defineConfig({
  use: { launchOptions: { executablePath: chromium.binary } },
});
```

Capabilities are headless. Spread one to override it, e.g. to add `--no-sandbox`
in a container that runs as root. After a `devenv update` the module points at
the new browsers.

## Versioning

[SemVer 2.0](https://semver.org/), tagged `vX.Y.Z`. Tags are immutable and there
is no moving major tag — pin an exact version and bump it deliberately.
