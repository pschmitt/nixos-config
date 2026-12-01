{ lib, ... }:
{
  options.services.hermes-agent.modelRouting = {
    settings = lib.mkOption {
      type = lib.types.attrsOf lib.types.anything;
      default = {
        model = {
          provider = "openai-codex";
          default = "gpt-6-luna";
        };
      };
      description = ''
        Model routing part of Hermes' config (`model`, `providers`,
        `fallback_providers`), shared by the main profile and every restricted
        profile. A definition replaces the default as a whole.
      '';
    };

    profiles = lib.mkOption {
      type = lib.types.attrsOf (
        lib.types.submodule {
          options = {
            settings = lib.mkOption {
              type = lib.types.attrsOf lib.types.anything;
              default = { };
              description = "Overrides merged recursively into the shared routing settings.";
            };
            environment = lib.mkOption {
              type = lib.types.lines;
              default = "";
              description = ''
                Lines appended to the profile's `.env`, for credentials the
                routing needs: profiles do not see the gateway's environment.
              '';
            };
          };
        }
      );
      default = { };
      description = "Per restricted profile routing differences.";
    };
  };
}
