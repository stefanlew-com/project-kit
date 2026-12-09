{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.project.providers.scaleway;

  endpoint = "https://s3.${cfg.region}.scw.cloud";

  # Scaleway's Object Storage speaks the S3 API with the project's own key.
  # A profile reads the key from SCW_* when a tool asks for it, so nothing
  # in the shell is pointed at Scaleway that was meant for AWS.
  credentials = pkgs.writeShellScript "scaleway-s3-credentials" ''
    set -eu
    : "''${SCW_ACCESS_KEY:?no Scaleway key in SCW_ACCESS_KEY}"
    : "''${SCW_SECRET_KEY:?no Scaleway key in SCW_SECRET_KEY}"
    ${lib.getExe pkgs.jq} -n --arg id "$SCW_ACCESS_KEY" --arg secret "$SCW_SECRET_KEY" \
      '{Version: 1, AccessKeyId: $id, SecretAccessKey: $secret}'
  '';

  plugins = lib.concatStrings (
    lib.mapAttrsToList (name: plugin: ''
      install_plugin ${lib.escapeShellArgs [ name plugin.package plugin.repo ]}
    '') cfg.pulumi.plugins
  );
in
{
  options.project.providers.scaleway = {
    enable = lib.mkEnableOption "the Scaleway CLI and the `scaleway` S3 profile";

    region = lib.mkOption {
      type = lib.types.str;
      default = "fr-par";
      description = "Region of the state bucket and default region of the CLI.";
    };

    pulumi = {
      enable = lib.mkEnableOption "Pulumi with its state in a bucket of the project, and `scaleway-pulumi-login`";

      plugins = lib.mkOption {
        type = lib.types.attrsOf (
          lib.types.submodule {
            options = {
              package = lib.mkOption {
                type = lib.types.str;
                description = "npm package whose installed version picks the plugin's.";
              };
              repo = lib.mkOption {
                type = lib.types.str;
                description = "GitHub repository whose release holds the plugin.";
              };
            };
          }
        );
        default = { };
        description = "Resource plugins installed from their GitHub release, keyed by plugin name; `scaleway` is always there.";
      };

      emptyPassphrase = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = "Keep a stack made with an empty passphrase working; its secrets stay readable in the bucket.";
      };
    };
  };

  config = lib.mkIf cfg.enable {
    packages = [
      pkgs.scaleway-cli
    ]
    ++ lib.optionals cfg.pulumi.enable [
      pkgs.pulumi
      pkgs.pulumiPackages.pulumi-nodejs
      pkgs.curl
    ];

    env.SCW_DEFAULT_REGION = lib.mkDefault cfg.region;

    project.providers.scaleway.pulumi.plugins.scaleway = lib.mkDefault {
      package = "@pulumiverse/scaleway";
      repo = "pulumiverse/pulumi-scaleway";
    };

    # The AWS module writes the profile and brings the CLI.
    project.providers.aws.enable = lib.mkDefault true;
    project.providers.aws.profile.scaleway = {
      credential_process = "${credentials}";
      region = cfg.region;
      endpoint_url = endpoint;
    };

    # The state lives in `pulumi-state-<project id>` of the project itself,
    # made on first use with versioning, so an overwritten checkpoint can be
    # had back. Plugins come from their GitHub release: Pulumi would look
    # them up through the GitHub API, whose anonymous limit a build's shared
    # address runs out of, while release assets are not rate limited.
    scripts.scaleway-pulumi-login.exec = lib.mkIf cfg.pulumi.enable ''
      set -euo pipefail
      : "''${SCW_DEFAULT_PROJECT_ID:?no Scaleway project in SCW_DEFAULT_PROJECT_ID}"
      bucket="pulumi-state-$SCW_DEFAULT_PROJECT_ID"
      s3() { aws --profile scaleway s3api "$@"; }

      if ! s3 head-bucket --bucket "$bucket" 2>/dev/null; then
        s3 create-bucket --bucket "$bucket"
        s3 put-bucket-versioning --bucket "$bucket" --versioning-configuration Status=Enabled
      fi

      case "$(uname -m)" in
        x86_64) arch=amd64 ;;
        aarch64 | arm64) arch=arm64 ;;
      esac
      case "$(uname -s)" in
        Linux) os=linux ;;
        Darwin) os=darwin ;;
      esac
      install_plugin() {
        local name=$1 package=$2 repo=$3 version file
        version=$(node -p "require('$package/package.json').version")
        if ! pulumi plugin ls | grep -q "^$name .*$version"; then
          file=$(mktemp)
          curl -fsSL -o "$file" "https://github.com/$repo/releases/download/v$version/pulumi-resource-$name-v$version-$os-$arch.tar.gz"
          pulumi plugin install resource "$name" "v$version" -f "$file"
          rm -f "$file"
        fi
      }
      ${plugins}

      ${
        if cfg.pulumi.emptyPassphrase then
          ''
            echo "scaleway-pulumi-login: emptyPassphrase is set, so this stack's secrets are stored readable" >&2
          ''
        else
          ''
            if [ -z "''${PULUMI_CONFIG_PASSPHRASE:-}''${PULUMI_CONFIG_PASSPHRASE_FILE:-}" ]; then
              echo "scaleway-pulumi-login: no PULUMI_CONFIG_PASSPHRASE; the build pipeline provides it, locally set it yourself" >&2
              exit 1
            fi
          ''
      }
      pulumi login "s3://$bucket?endpoint=${endpoint}&region=${cfg.region}&profile=scaleway"
      pulumi stack select --create "${config.project.environment}"
    '';
  };
}
