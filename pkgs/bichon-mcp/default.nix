{
  lib,
  python3Packages,
  fetchFromGitHub,
}:

python3Packages.buildPythonApplication {
  pname = "bichon-mcp";
  # Upstream has no releases or tags: an unstable version makes the updater
  # follow the default branch.
  version = "0.1.0-unstable-2026-12-14";
  pyproject = true;

  src = fetchFromGitHub {
    owner = "pras-labs";
    repo = "bichon-mcp";
    rev = "f2be88670e041d786f11f5687499195faf5d37c3";
    hash = "sha256-e+ORWAc71LzixndfXeMzPsljz2CwrIT6c94iSvkmKno=";
  };

  build-system = [ python3Packages.hatchling ];

  dependencies = with python3Packages; [
    html2text
    httpx
    mcp
  ];

  # html2text is pinned to an exact release upstream; nixpkgs ships another.
  pythonRelaxDeps = [ "html2text" ];

  pythonImportsCheck = [ "bichon_mcp" ];

  meta = {
    description = "MCP server for searching and reading emails archived by Bichon";
    homepage = "https://github.com/pras-labs/bichon-mcp";
    license = lib.licenses.agpl3Only;
    mainProgram = "bichon-mcp";
  };
}
