{
  lib,
  buildPythonApplication,
  fetchurl,
  hatchling,
  hyprland,
  makeWrapper,
  mcp,
  grim,
  systemd,
  wl-clipboard,
  wtype,
}:

buildPythonApplication rec {
  pname = "hypruse";
  version = "0.17.1";

  src = fetchurl {
    url = "https://github.com/IlyasKhallouki/hypruse/archive/refs/tags/v${version}.tar.gz";
    hash = "sha256-e4UPvffIh2exgh8t0cRMhgK9NeLsLWjqd6Ly5OySywc=";
  };

  pyproject = true;
  nativeBuildInputs = [
    hatchling
    makeWrapper
  ];
  propagatedBuildInputs = [ mcp ];

  postFixup = ''
    wrapProgram $out/bin/hypruse \
      --prefix PATH : ${
        lib.makeBinPath [
          grim
          hyprland
          systemd
          wl-clipboard
          wtype
        ]
      }
  '';

  meta = {
    description = "Computer-use MCP server for Hyprland";
    homepage = "https://github.com/IlyasKhallouki/hypruse";
    license = lib.licenses.mit;
    mainProgram = "hypruse";
    platforms = lib.platforms.linux;
  };
}
