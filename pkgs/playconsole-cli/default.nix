{
  lib,
  buildGoModule,
  fetchFromGitHub,
}:

buildGoModule rec {
  pname = "playconsole-cli";
  version = "0.5.20";

  src = fetchFromGitHub {
    owner = "AndroidPoet";
    repo = "playconsole-cli";
    rev = "v${version}";
    hash = "sha256-QhrdJ4cXZewc4j6GBEfpfmt2YTSFaTVEwo4en5+zho4=";
  };

  vendorHash = "sha256-oH/xfbGlqiHP/0a3DCM4CEUrcj/LZLB2treQrNVOQtM=";

  subPackages = [ "cmd/playconsole-cli" ];

  ldflags = [
    "-s"
    "-w"
    "-X main.version=${version}"
    "-X main.commit=${src.rev}"
  ];

  postInstall = ''
    mv "$out/bin/playconsole-cli" "$out/bin/gpc"
  '';

  meta = {
    description = "Fast, lightweight, scriptable CLI for Google Play Console";
    homepage = "https://github.com/AndroidPoet/playconsole-cli";
    license = lib.licenses.mit;
    maintainers = with lib.maintainers; [ pschmitt ];
    mainProgram = "gpc";
  };
}
