# Small, colorful personal projects that should follow the rooted sign devices.
# This import is intentionally selected by mp4.nix and px5.nix only.
_: {
  apps = {
    "dev.pschmitt.augh" = {
      name = "AUGH!";
      store = "github";
      repo = "pschmitt/augh";
      asset = "^augh-.*-app-release\\.apk$";
    };
  };
}
