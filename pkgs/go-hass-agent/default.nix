# Based off of:
# https://github.com/nix-community/nur-combined/blob/main/repos/sebrut/pkgs/go-hass-agent/default.nix

{
  lib,
  pkgs,
  buildGo127Module,
  ...
}:

# go.mod requires Go >= 1.27.3.
buildGo127Module rec {
  pname = "go-hass-agent";
  version = "14.19.1";

  src = pkgs.fetchFromGitHub {
    owner = "joshuar";
    repo = "go-hass-agent";
    rev = "v${version}";
    hash = "sha256-P9GBeVkxEmZmF0V38zAry/jytUGOI67GIdzGCApR6zc=";
  };

  vendorHash = "sha256-pFpOQP9lIVtAQzcQFRJxQkT+f8EEROa1I/+/TYBjNxw=";

  ldflags = [
    "-s"
    "-w"
    "-X github.com/joshuar/go-hass-agent/config.AppVersion=${version}"
  ];

  doCheck = false;

  meta = {
    description = "A Home Assistant, native app for desktop/laptop devices.";
    homepage = "https://github.com/joshuar/go-hass-agent";
    changelog = "https://github.com/joshuar/go-hass-agent/blob/${src.rev}/CHANGELOG.md";
    license = lib.licenses.mit;
    maintainers = with lib.maintainers; [ pschmitt ];
    mainProgram = "go-hass-agent";
  };
}
