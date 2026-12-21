{
  lib,
  stdenvNoCC,
  fetchurl,
  makeWrapper,
  nodejs,
}:

# The npm tarball ships a self-contained bundle (dist/index.js, no runtime
# dependencies), so there is nothing to build.
stdenvNoCC.mkDerivation (finalAttrs: {
  pname = "tailscale-mcp";
  version = "0.29.1";

  src = fetchurl {
    url = "https://registry.npmjs.org/@yawlabs/tailscale-mcp/-/tailscale-mcp-${finalAttrs.version}.tgz";
    hash = "sha256-ye/LZXkw+pWZSNmFZr+HX2UwvOD6681WbqzENDa7y0c=";
  };

  nativeBuildInputs = [ makeWrapper ];

  sourceRoot = "package";

  dontBuild = true;

  installPhase = ''
    runHook preInstall

    mkdir -p "$out/lib/node_modules/@yawlabs/tailscale-mcp"
    cp -r bin dist package.json "$out/lib/node_modules/@yawlabs/tailscale-mcp/"
    makeWrapper ${lib.getExe nodejs} "$out/bin/tailscale-mcp" \
      --add-flags "$out/lib/node_modules/@yawlabs/tailscale-mcp/bin/tailscale-mcp.mjs"

    runHook postInstall
  '';

  meta = {
    description = "Model Context Protocol (MCP) server for the Tailscale admin API";
    homepage = "https://github.com/YawLabs/tailscale-mcp";
    license = lib.licenses.mit;
    maintainers = [ lib.maintainers.pschmitt ];
    mainProgram = "tailscale-mcp";
  };
})
