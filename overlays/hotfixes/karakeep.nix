{ final, prev }:
{
  # Our pin builds karakeep with pnpm 11.27.0, which is marked insecure
  # (CVE-2026-151531, CVE-2026-151532), so it does not evaluate. Build it with
  # the fixed pnpm_11 like nixpkgs does since 0805e591dce043f5967781f882e7b30bb22160b4.
  # Remove when our pin includes that commit.
  # Last reviewed 2026-12-29 against nixpkgs 08188e72276848880a783b2a36619fe3766f3173.
  karakeep = (prev.karakeep.override { pnpm_11_27_0 = final.pnpm_11; }).overrideAttrs (
    finalAttrs: _old: {
      pnpmDeps = final.fetchPnpmDeps {
        inherit (finalAttrs)
          pname
          version
          src
          patches
          ;
        pnpm = final.pnpm_11;
        fetcherVersion = 4;
        hash = "sha256-B66ta91nInnrmR9OIzdx2gPsb0gMvaMkKtXa9PcDWWw=";
      };
    }
  );
}
