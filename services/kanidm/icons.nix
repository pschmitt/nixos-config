{ lib, pkgs, ... }:
let
  # Pin the upstream artwork independently of the running applications.
  icons = {
    alles = {
      url = "https://raw.githubusercontent.com/pschmitt/alles/56fe468a4089c8aeb11130982e5d857ca879c003/web/icons/apple-touch-icon.png";
      hash = "sha256-6bomrUI0RyCM8ZsSOBSoy0uQvo4JUow0WffDyGv8L1I=";
    };
    dawarich = {
      url = "https://raw.githubusercontent.com/Freika/dawarich/32ee5dbf06ceb401ad49b1b0854f6cf0d7e56165/app/assets/images/favicon/apple-touch-icon.png";
      hash = "sha256-cFrrjmmZ6ayy3/MrlL9k/HHWHH3xiIOya5rWkwIH26E=";
    };
    endurain = {
      url = "https://raw.githubusercontent.com/endurain-project/endurain/v0.21.2/frontend/public/apple-touch-icon.png";
      hash = "sha256-tNxm18ORWju8eGA3+kuqwp+mX1AkVmDzr1ySleIdCbM=";
    };
    filebrowser-quantum = {
      url = "https://raw.githubusercontent.com/gtsteffaniak/filebrowser/27e618070dea6984690833905e7b35188b5309d7/frontend/public/img/icons/favicon.svg";
      hash = "sha256-BPyW1T3qQsqWUfLIR30bxPxZo0fpTYdYHoC8/NUuBWk=";
    };
    hermes = {
      url = "https://raw.githubusercontent.com/NousResearch/hermes-agent/0e8f424dc84a3403e8fff81c1d7e8a52c2fdc204/apps/docs/public/img/apple-touch-icon.png";
      hash = "sha256-/cmlS0BE4xsJXXQlN5fXonIDRaqCjILwHgwcrjcZ1D4=";
    };
    nextcloud = {
      url = "https://raw.githubusercontent.com/nextcloud/server/v35.0.3/core/img/favicon-touch.png";
      hash = "sha256-iO4OxeaxypcXcuCQQpcljjHb+qXdPVQK7vwgCas3t/0=";
    };
    opentodo = {
      url = "https://raw.githubusercontent.com/OpenTodoApp/OpenTodo/d7d46dcfac423f43acce8ed7cc0421d5f45e7d15/web/public/favicon.svg";
      hash = "sha256-/nQlxYhjZ17f50G5SDUiEoev7jpARFOdoTJqRSA5bv0=";
    };
    trek = {
      url = "https://raw.githubusercontent.com/mauriceboe/trek/b97d3b49042e5c031209817565166ecee6ff2e6d/client/public/icons/icon.svg";
      hash = "sha256-DWXxUmn4RNFgi9sx4BYhG29cQs6ndd+ZVhG0P83CxxQ=";
    };
    wallos = {
      url = "https://raw.githubusercontent.com/ellite/Wallos/8119df430006d8e62f87a06dd3380578135803a2/images/icon/apple-touch-icon.png";
      hash = "sha256-EZZf3+XED1/ku7CwRw9EGFFpp8coS0HRo+Dnx7sY318=";
    };
  };
in
{
  services.kanidm.provision.systems.oauth2 = lib.mapAttrs (_name: source: {
    imageFile = pkgs.fetchurl source;
  }) icons;
}
