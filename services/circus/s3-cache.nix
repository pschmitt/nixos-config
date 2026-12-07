{ config, lib, ... }:
let
  cfg = config.services.circus;
  secret = name: config.sops.secrets."circus/${name}".path;
  placeholder = name: config.sops.placeholder."circus/${name}";
  s3 = cfg.s3Upload;

  cacheProxy = s3.enable && s3.readCredentialsFile != null;
  cacheProxyUrl = "http://127.0.0.1:${toString config.services.circus-extras.s3Cache.port}";

  s3KeyIdEnv = lib.optionalString s3.enable ''
    CIRCUS_CACHE_UPLOAD__S3__ACCESS_KEY_ID=${placeholder "s3/access-key-id"}
  '';
in
{
  options.services.circus.s3Upload = {
    enable = lib.mkEnableOption "presigned S3 uploads of build outputs";
    bucket = lib.mkOption {
      type = lib.types.str;
      description = "S3 bucket for Circus build outputs.";
    };
    endpoint = lib.mkOption {
      type = lib.types.str;
      description = "S3 endpoint URL.";
    };
    region = lib.mkOption {
      type = lib.types.str;
      description = "Region used to sign S3 requests.";
    };
    prefix = lib.mkOption {
      type = lib.types.str;
      default = "circus";
      description = "Object key prefix reserved for Circus in the bucket.";
    };
    readCredentialsFile = lib.mkOption {
      type = lib.types.nullOr lib.types.path;
      default = null;
      description = "Read-only AWS shared credentials file for the evaluator cache proxy.";
    };
    readProfile = lib.mkOption {
      type = lib.types.str;
      default = "default";
      description = "Profile in the read-only AWS shared credentials file.";
    };
  };

  config = {
    # The evaluator is not a trusted Nix user: the daemon ignores a substituter
    # it passes unless the daemon lists it here.
    nix.settings.trusted-substituters = lib.mkIf cacheProxy [ cacheProxyUrl ];

    sops = {
      secrets = lib.mkIf s3.enable {
        "circus/s3/access-key-id" = config.sops.mkHostSecret { };
        "circus/s3/secret-access-key" = config.sops.mkHostSecret { };
      };
      templates = {
        "circus-queue-runner.env".content = lib.mkIf s3.enable (lib.mkAfter s3KeyIdEnv);
        # The server presigns S3 GETs for cache downloads.
        "circus-server.env".content = s3KeyIdEnv;
      };
    };

    services = {
      circus.settings = {
        cache_upload = lib.mkIf s3.enable {
          enabled = true;
          # Artifact consumers must not see a successful build whose output
          # never reached the shared cache.
          fail_build_on_upload_error = true;
          # Circus writes under a separate prefix in the shared bucket.
          store_uri = "s3://${s3.bucket}";
          compression = "zstd";
          s3 = {
            inherit (s3) region prefix;
            endpoint_url = s3.endpoint;
            use_path_style = true;
            secret_access_key_file = secret "s3/secret-access-key";
          };
        };
      };
      circus-extras = {
        s3Cache = lib.mkIf cacheProxy {
          enable = true;
          credentialsFile = s3.readCredentialsFile;
          profile = s3.readProfile;
          bucket = lib.removePrefix "s3://" cfg.settings.cache_upload.store_uri;
          endpoint = cfg.settings.cache_upload.s3.endpoint_url;
          inherit (cfg.settings.cache_upload.s3) region;
        };
      };
    };

    systemd.services = {
      circus-server.serviceConfig.EnvironmentFile = config.sops.templates."circus-server.env".path;
      circus-evaluator = {
        after = lib.optional cacheProxy "circus-extras-s3-cache.service";
        wants = lib.optional cacheProxy "circus-extras-s3-cache.service";
        environment = {
          NIX_CONFIG = ''
            pure-eval = true
            ${lib.optionalString cacheProxy ''
              extra-substituters = ${cacheProxyUrl}
            ''}
          '';
        };
      };
    };
  };
}
