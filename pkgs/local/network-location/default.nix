{ lib, buildGoModule }:
buildGoModule {
  pname = "network-location";
  version = "0.1.0";
  src = ./.;
  vendorHash = null;
  env.CGO_ENABLED = 0;
  ldflags = [
    "-s"
    "-w"
  ];
  meta = {
    description = "Tell whether this machine is at home, fast enough for ssh Match exec";
    license = lib.licenses.mit;
    maintainers = with lib.maintainers; [ pschmitt ];
    mainProgram = "network-location";
    platforms = lib.platforms.linux;
  };
}
