{ config, lib, ... }:
let
  cfg = config.services.circus;
  secret = name: config.sops.secrets."circus/${name}".path;
  placeholder = name: config.sops.placeholder."circus/${name}";
  s3ReadCredentials = config.sops.templates.niks3-client-credentials.path or null;

  s3KeyIdEnv = lib.optionalString cfg.s3Upload.enable ''
    CIRCUS_CACHE_UPLOAD__S3__ACCESS_KEY_ID=${placeholder "s3/access-key-id"}
  '';
in
{
  options.services.circus = {
    s3Upload.enable = lib.mkEnableOption ''
      presigned S3 upload of build outputs (bucket from the private
      tofu/circus-cache.tf, keys in the host secrets circus/s3/*)
    '';
  };

  config = {
    sops = {
      secrets = lib.mkIf cfg.s3Upload.enable {
        "circus/s3/access-key-id" = config.sops.mkHostSecret { };
        "circus/s3/secret-access-key" = config.sops.mkHostSecret { };
      };
      templates = {
        "circus-queue-runner.env".content = lib.mkIf cfg.s3Upload.enable (lib.mkAfter s3KeyIdEnv);
        # The server presigns S3 GETs for cache downloads.
        "circus-server.env".content = s3KeyIdEnv;
      };
    };

    services = {
      circus.settings = {
        cache_upload = lib.mkIf cfg.s3Upload.enable {
          enabled = true;
          # Artifact consumers must not see a successful build whose output
          # never reached the shared cache.
          fail_build_on_upload_error = true;
          # niks3's bucket, under its own prefix: Circus never writes the
          # bucket root niks3 serves, and both garbage collectors only
          # delete keys from their own database, never by listing.
          store_uri = "s3://nix-cache-brkn-lol";
          compression = "zstd";
          s3 = {
            # Same OpenStack RGW as niks3 (region as its S3 location API says).
            region = "default";
            prefix = "circus";
            endpoint_url = "https://s3.openstack.de-west-01.wiit-cloud.io";
            use_path_style = true;
            secret_access_key_file = secret "s3/secret-access-key";
          };
        };
      };
      circus-extras = {
        s3Cache = lib.mkIf (cfg.s3Upload.enable && s3ReadCredentials != null) {
          enable = true;
          credentialsFile = s3ReadCredentials;
          profile = "niks3";
          bucket = lib.removePrefix "s3://" cfg.settings.cache_upload.store_uri;
          endpoint = cfg.settings.cache_upload.s3.endpoint_url;
          inherit (cfg.settings.cache_upload.s3) region;
        };
      };
    };

    systemd.services = {
      circus-server.serviceConfig.EnvironmentFile = config.sops.templates."circus-server.env".path;
      circus-evaluator = {
        after = lib.optional (
          cfg.s3Upload.enable && s3ReadCredentials != null
        ) "circus-extras-s3-cache.service";
        wants = lib.optional (
          cfg.s3Upload.enable && s3ReadCredentials != null
        ) "circus-extras-s3-cache.service";
        environment = {
          NIX_CONFIG = ''
            pure-eval = true
            ${lib.optionalString (cfg.s3Upload.enable && s3ReadCredentials != null) ''
              extra-substituters = http://127.0.0.1:${toString config.services.circus-extras.s3Cache.port}
            ''}
          '';
        };
      };
    };
  };
}
