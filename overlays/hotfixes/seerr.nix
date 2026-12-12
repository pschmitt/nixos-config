{ final, prev }:
let
  version = "0.1.0-unstable-2026-12-05";
  src = final.fetchFromGitHub {
    owner = "seerr-team";
    repo = "seerr";
    rev = "a60e1da63d94d28c417141ce49eeb25faaaf4b5a";
    hash = "sha256-hy78gs4wrCATAgNNt4ZoDM17uIG0Mf7fp6xZzDOYe80=";
  };
in
{
  # Match the deployed develop image to preserve its database migration history.
  # Remove when the deployed revision is included in a packaged release.
  # Reviewed 2026-12-12 against f13cc2263db2091fb4650f8029eb334455cbde33.
  seerr = prev.seerr.overrideAttrs {
    inherit src version;
    pnpmDeps = final.fetchPnpmDeps {
      pname = "seerr-develop";
      inherit src version;
      pnpm = final.pnpm_10.override { nodejs-slim = final.nodejs-slim_22; };
      fetcherVersion = 3;
      hash = "sha256-t4HoEFBWXEITNWo2KSYC8OU9VUxY3vg398mjzlHP/f8=";
    };
  };
}
