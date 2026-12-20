{
  lib,
  buildDotnetModule,
  dotnetCorePackages,
  fetchFromGitHub,
}:

buildDotnetModule rec {
  pname = "immich-mcp";
  version = "3.3.5";

  src = fetchFromGitHub {
    owner = "barryw";
    repo = "ImmichMCP";
    tag = "v${version}";
    hash = "sha256-bQMlqlAttqC0KInFARiJiF/O3qNPH+HrsbkdIyu4XZE=";
  };

  projectFile = "ImmichMCP/ImmichMCP.csproj";
  nugetDeps = ./deps.json;
  # Binary SDK and runtime: the source-built (VMR) .NET 10 fails on
  # aarch64-linux, and the binaries spare the long source build.
  dotnet-sdk = dotnetCorePackages.sdk_10_0-bin;
  dotnet-runtime = dotnetCorePackages.aspnetcore_10_0-bin;
  executables = [ "ImmichMCP" ];

  meta = {
    description = "MCP server for Immich photo management";
    homepage = "https://github.com/barryw/ImmichMCP";
    license = lib.licenses.mit;
    mainProgram = "ImmichMCP";
    platforms = lib.platforms.unix;
  };
}
