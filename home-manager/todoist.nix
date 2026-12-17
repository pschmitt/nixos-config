{
  config,
  inputs,
  pkgs,
  ...
}:
{
  sops = {
    secrets = {
      "todoist/api_token" = {
        sopsFile = config.host.sopsDefaultFile;
      };
      "todoist/user_id" = {
        sopsFile = config.host.sopsDefaultFile;
      };
      "todoist/email" = {
        sopsFile = config.host.sopsDefaultFile;
      };
    };

    templates."todoist-cli-config" = {
      path = "${config.xdg.configHome}/todoist-cli/config.json";
      mode = "0600";
      content = ''
        {
          "config_version": 2,
          "users": [
            {
              "id": "${config.sops.placeholder."todoist/user_id"}",
              "email": "${config.sops.placeholder."todoist/email"}",
              "auth_mode": "unknown",
              "api_token": "${config.sops.placeholder."todoist/api_token"}"
            }
          ],
          "user": {
            "defaultUser": "${config.sops.placeholder."todoist/user_id"}"
          }
        }
      '';
    };
  };

  home.packages = with pkgs; [
    inputs.tdc.packages.${pkgs.stdenv.hostPlatform.system}.tdc
    todoist-cli
    # Product photos for the shopping list.
    (writeShellApplication {
      name = "grocery-item-photo";
      runtimeInputs = [
        coreutils
        curl
        jq
        timg
      ];
      text = builtins.readFile ./scripts/grocery-item-photo.sh;
    })
  ];
}
