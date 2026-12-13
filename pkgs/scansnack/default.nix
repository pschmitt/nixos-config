{
  lib,
  buildPythonApplication,
  fetchFromGitHub,
  hatchling,
  pillow,
  zeroconf,
}:

buildPythonApplication rec {
  # The project name (pyproject.toml); the repository is called scansnack.
  pname = "scansnap-bridge";
  version = "0.6.2";

  src = fetchFromGitHub {
    owner = "elte0";
    repo = "scansnack";
    rev = "v${version}";
    hash = "sha256-DO7VQvP3D/fXjhRm1dGZAdz4GFWLk/Yqi86Q7FbO+eY=";
  };

  pyproject = true;

  patches = [ ./password-from-env.patch ];

  build-system = [ hatchling ];

  dependencies = [
    pillow
    zeroconf
  ];

  pythonImportsCheck = [ "scansnap" ];

  # The test suite replays captures from a fake scanner; not needed here.
  doCheck = false;

  meta = {
    description = "Wi-Fi client for the ScanSnap iX500 and iX1500, without ScanSnap Home";
    homepage = "https://github.com/elte0/scansnack";
    changelog = "https://github.com/elte0/scansnack/blob/v${version}/CHANGELOG.md";
    license = lib.licenses.mit;
    maintainers = with lib.maintainers; [ pschmitt ];
    mainProgram = "scansnap";
  };
}
