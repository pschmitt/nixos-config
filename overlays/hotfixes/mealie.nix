{ final, prev }:
{
  # Keep the native package at the deployed container's version for the cutover.
  # Local version bump. Remove when Nixpkgs ships 3.32.0 or newer.
  # Reviewed 2026-12-12 against f13cc2263db2091fb4650f8029eb334455cbde33.
  mealie = prev.mealie.overridePythonAttrs (
    finalAttrs: old: {
      version = "3.32.0";
      src = final.fetchFromGitHub {
        owner = "mealie-recipes";
        repo = "mealie";
        tag = "v${finalAttrs.version}";
        hash = "sha256-l/VNrNqp3hTjSOX0655ZX+pzdP4o6wiB8CqSbGJJv2E=";
      };
      passthru = old.passthru // {
        frontend = old.passthru.frontend.overrideAttrs (frontend: {
          inherit (finalAttrs) src version;
          pnpmDeps = final.fetchPnpmDeps {
            pname = "mealie-frontend";
            pnpm = final.pnpm_12;
            inherit (finalAttrs) src version;
            inherit (frontend) sourceRoot;
            fetcherVersion = 5;
            hash = "sha256-skeL21EEklyx/B3/3NmA/iFCGo2K0ndcC3YMP9JYcJo=";
          };
        });
      };
      dependencies = old.dependencies ++ [
        final.python3Packages.odfpy
        final.python3Packages.pypdf
        final.python3Packages.python-docx
        final.python3Packages.striprtf
      ];
      # The 3.32.0 release added proxy regression tests without the matching
      # transport settings. Keep the tests enabled for the local fix.
      patches = (old.patches or [ ]) ++ [ ./mealie-safehttp-proxy.patch ];
      postPatch =
        builtins.replaceStrings [ "v${old.version}" ] [ "v${finalAttrs.version}" ]
          old.postPatch;
    }
  );
}
