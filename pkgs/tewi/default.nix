{
  lib,
  python3,
  fetchFromGitHub,
  fetchPypi,
}:

let
  # Tewi requires shtab >= 1.12.1, while the pinned nixpkgs revision carries
  # 1.9.2. Keep the package buildable until nixpkgs updates it.
  shtab = python3.pkgs.shtab.overridePythonAttrs (_: {
    version = "1.12.1";
    src = fetchPypi {
      pname = "shtab";
      version = "1.12.1";
      hash = "sha256-BjczhyOo/AjtHC/YJthDIimSRknCbjJHu0jFPWDKO/k=";
    };
    nativeCheckInputs = [ python3.pkgs.click ];
  });
  geoip2fast = python3.pkgs.buildPythonPackage rec {
    pname = "geoip2fast";
    version = "1.2.2";
    pyproject = true;

    src = fetchPypi {
      inherit pname version;
      hash = "sha256-OIFXAM7f6xl9UbS4czsNT3lls23hUUfBJVJxJPi0XWs=";
    };

    build-system = [
      python3.pkgs.setuptools
    ];

    pythonImportsCheck = [
      "geoip2fast"
    ];
  };
in
python3.pkgs.buildPythonApplication rec {
  # The project name in pyproject.toml, which nixpkgs checks it against.
  pname = "tewi-torrent";
  version = "6.0.0";
  pyproject = true;

  src = fetchFromGitHub {
    owner = "anlar";
    repo = "tewi";
    rev = "v${version}";
    hash = "sha256-5wQ8WkOk/4JQ7h//0GWC2DCHjPHL35xVsqkbFnmWAJQ=";
  };

  # The upstream release references a shell completion that is absent from
  # the source archive, so setuptools fails while installing data files.
  postPatch = ''
    substituteInPlace pyproject.toml \
      --replace-fail '"share/bash-completion/completions" = ["completions/bash/tewi"]' ""
  '';

  build-system = [
    python3.pkgs.setuptools
  ];

  nativeBuildInputs = [
    python3.pkgs.pythonRelaxDepsHook
  ];

  pythonRelaxDeps = [ "transmission-rpc" ];

  dependencies = with python3.pkgs; [
    geoip2fast
    platformdirs
    pyperclip
    qbittorrent-api
    shtab
    textual
    transmission-rpc
  ];

  optional-dependencies = with python3.pkgs; {
    dev = [
      pytest
      ruff
    ];
  };

  pythonImportsCheck = [
    "tewi"
  ];

  meta = {
    description = "Text-based interface for BitTorrent clients (Transmission, qBittorrent, Deluge)";
    homepage = "https://github.com/anlar/tewi";
    changelog = "https://github.com/anlar/tewi/blob/v${version}/CHANGELOG.md";
    license = lib.licenses.gpl3Only;
    maintainers = with lib.maintainers; [ pschmitt ];
    mainProgram = "tewi";
  };
}
