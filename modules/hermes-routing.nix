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

    profileEnvironment = lib.mkOption {
      type = lib.types.lines;
      default = "";
      description = ''
        Lines appended to each restricted profile's `.env`, for credentials the
        routing needs: profiles do not see the gateway's environment.
      '';
    };
  };
}
