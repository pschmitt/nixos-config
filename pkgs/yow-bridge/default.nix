{
  lib,
  python3,
  fetchFromGitHub,
}:

python3.pkgs.buildPythonApplication rec {
  pname = "yow-bridge";
  version = "0.5.0";
  pyproject = true;

  src = fetchFromGitHub {
    owner = "TomAnthony";
    repo = "YourOwnWeigh";
    tag = "v${version}";
    hash = "sha256-yN45ceAajoT8Z0J76eVINZZrt9EM0Nfv6rvSSHAlvwo=";
  };

  sourceRoot = "${src.name}/bridge";

  build-system = [ python3.pkgs.setuptools ];

  dependencies = with python3.pkgs; [
    bleak
    dbus-fast
    websockets
  ];

  nativeCheckInputs = [ python3.pkgs.pytestCheckHook ];

  pythonImportsCheck = [ "yow_bridge" ];

  meta = {
    description = "Local Bluetooth and firmware bridge for YourOwnWeigh";
    homepage = "https://github.com/TomAnthony/YourOwnWeigh";
    license = lib.licenses.mit;
    maintainers = with lib.maintainers; [ pschmitt ];
    mainProgram = "yow-bridge";
    platforms = lib.platforms.linux;
  };
}
