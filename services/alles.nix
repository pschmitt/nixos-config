# alles (alles.brkn.lol): the server behind the alles Android app, via the
# upstream NixOS module (nix/module.nix of the `alles` flake input).
#
# Connectors are named credential sets; the users file (SOPS) maps each
# OIDC user to the sets they use and holds their names and person
# entities, so neither lands in this repository or the Nix store.
{
  config,
  inputs,
  ...
}:
let
  host = "alles.${config.domains.main}";
  secret = name: config.sops.secrets.${name}.path;
  owned = {
    owner = "alles";
    group = "alles";
  };
in
{
  imports = [ inputs.alles.nixosModules.default ];

  sops.secrets = {
    "alles/oidc/clientSecret" = config.sops.mkHostSecret owned;
    "alles/serviceToken" = config.sops.mkHostSecret owned;
    "alles/users" = config.sops.mkHostSecret (owned // { restartUnits = [ "alles.service" ]; });
    "alles/groceriesProjectId" = config.sops.mkHostSecret (
      owned // { restartUnits = [ "alles.service" ]; }
    );
    # Anika's own Home Assistant token: her service calls run as her HA user
    # (`home_assistant_token_file` in the users file).
    "alles/haToken/abergmann" = config.sops.mkHostSecret (
      owned // { restartUnits = [ "alles.service" ]; }
    );
    # Philipp's own token ("alles (pschmitt)"), also what his devices use to
    # call Home Assistant directly.
    "alles/haToken/pschmitt" = config.sops.mkHostSecret (
      owned // { restartUnits = [ "alles.service" ]; }
    );
    # Each user's own Nextcloud app password ("alles"), for the Files tab
    # (`nextcloud_password_file` in the users file).
    "alles/nextcloudPassword/abergmann" = config.sops.mkHostSecret (
      owned // { restartUnits = [ "alles.service" ]; }
    );
    "alles/nextcloudPassword/pschmitt" = config.sops.mkHostSecret (
      owned // { restartUnits = [ "alles.service" ]; }
    );
    # Same value as Hermes's API server key (services/hermes.nix).
    "alles/hermesApiKey" = config.sops.mkHostSecret (owned // { key = "hermes/apiServer/key"; });
    # The restricted `anika` Hermes profile's key (services/hermes.nix).
    "alles/hermesAnikaKey" = config.sops.mkHostSecret (owned // { key = "hermes/apiServer/anikaKey"; });
    # Shared Home Assistant and Todoist tokens (default SOPS file).
    "alles/homeAssistantToken" = owned // {
      key = "home-assistant/token";
    };
    "alles/todoistToken" = owned // {
      key = "todoist/api_token";
    };
  };

  systemd.services.alles.serviceConfig.LoadCredential = [
    "sentry-server:/var/lib/alles/sentry/server.dsn"
    "sentry-web:/var/lib/alles/sentry/web.dsn"
    "sentry-android:/var/lib/alles/sentry/android.dsn"
  ];

  # Hermes reads the originals by path. Its process needs the upload group
  # after activation, even if the account was already running.
  systemd.services.hermes-agent.serviceConfig.SupplementaryGroups = [ "alles-hermes-uploads" ];

  services.alles = {
    enable = true;
    hermesUploadReader = config.services.hermes-agent.user;
    nginx = {
      enable = true;
      hostName = host;
    };
    settings = {
      public_url = "https://${host}";
      timezone = "Europe/Berlin";
      users_file = secret "alles/users";
      # Temporary: the agent test account, Home Assistant only, to test the app
      # on a phone. Remove it together with its tile and its alles-users
      # membership (services/kanidm).
      users.agent = {
        display_name = "AI Agent";
        home_assistant = "home";
      };

      sentry = {
        server_dsn_file = "/run/credentials/alles.service/sentry-server";
        web_dsn_file = "/run/credentials/alles.service/sentry-web";
        android_dsn_file = "/run/credentials/alles.service/sentry-android";
      };

      oidc = {
        issuer = "${config.services.kanidm.server.settings.origin}/oauth2/openid/alles";
        client_id = "alles";
        client_secret_file = secret "alles/oidc/clientSecret";
      };

      home_assistant.home = {
        url = "https://ha.${config.domains.main}";
        token_file = secret "alles/homeAssistantToken";
      };
      todoist.main = {
        token_file = secret "alles/todoistToken";
        groceries_project_id_file = secret "alles/groceriesProjectId";
      };
      # The main Hermes (every tool), and the restricted `anika` profile
      # (services/hermes.nix). The users file maps each user to one.
      hermes = {
        hermes = {
          base_url = "http://127.0.0.1:8642/v1";
          api_key_file = secret "alles/hermesApiKey";
          model = "hermes-agent";
          attachment_directory = "/var/lib/alles-hermes-uploads";
          briefing = true;
        };
        anika = {
          base_url = "http://127.0.0.1:8642/p/anika/v1";
          api_key_file = secret "alles/hermesAnikaKey";
          model = "hermes-agent";
          attachment_directory = "/var/lib/alles-hermes-uploads";
          briefing = true;
        };
      };

      # The Files tab: users sign in with their own app passwords.
      nextcloud.home.url = "https://nextcloud.${config.domains.main}";

      # The TV tab (media connectors) comes from the private repo.

      push = {
        subject = "https://github.com/pschmitt/alles";
        # UnifiedPush distributors and browser Web Push services.
        allowed_hosts = [
          "ntfy.sh"
          "fcm.googleapis.com"
          "push.services.mozilla.com"
          "push.apple.com"
        ];
        service_token_file = secret "alles/serviceToken";
      };

      shortcuts = [
        {
          id = "agent-test-light";
          title = "Test light";
          icon = "bulb";
          color = "lime";
          pinned = true;
          users = [ "agent" ];
          action = {
            kind = "toggle";
            entity_id = "light.elgato_key_light_mini";
          };
        }
        {
          id = "bedtime";
          title = "Bedtime";
          subtitle = "Bedroom lights down";
          icon = "moon";
          color = "coral";
          pinned = true;
          action = {
            kind = "script";
            entity_id = "script.bedtime";
          };
        }
        {
          id = "all-off";
          title = "All off";
          icon = "bolt";
          color = "sun";
          pinned = true;
          action = {
            kind = "script";
            entity_id = "script.all_off";
          };
        }
        {
          id = "feierabend";
          title = "Feierabend";
          icon = "coffee";
          color = "sky";
          pinned = true;
          action = {
            kind = "script";
            entity_id = "script.feierabend";
          };
        }
        {
          id = "living-room";
          title = "Living room";
          icon = "bulb";
          color = "surface";
          action = {
            kind = "toggle";
            entity_id = "light.hue_living_room_light";
          };
        }
        {
          id = "couch";
          title = "Couch";
          icon = "bulb";
          color = "surface";
          action = {
            kind = "toggle";
            entity_id = "light.hue_couch_light";
          };
        }
        {
          id = "kitchen";
          title = "Kitchen";
          icon = "bulb";
          color = "surface";
          action = {
            kind = "toggle";
            entity_id = "light.ikea_kitchen_ceiling_light";
          };
        }
        {
          id = "buzz-open";
          title = "Buzz open";
          subtitle = "Front door buzzer";
          icon = "lock";
          color = "surface";
          action = {
            kind = "script";
            entity_id = "script.buzz_open";
          };
        }
      ];
    };
  };

  services.nginx.virtualHosts.${host} = {
    enableACME = false;
    useACMEHost = "wildcard.${config.domains.main}";
  };
}
