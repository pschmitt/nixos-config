{
  lib,
  stdenvNoCC,
  fetchurl,
}:

let
  # Versions: https://cdn.getmoshi.app/hook/latest/version.txt, hashes:
  # https://cdn.getmoshi.app/hook/v<version>/checksums.txt
  version = "0.4.85";
  sources = {
    x86_64-linux = {
      arch = "x86_64";
      hash = "sha256-n1Fkfv2bE3X0jSU8aPLRWI3NOqcDijnT2p7ztmo2DDU=";
    };
    aarch64-linux = {
      arch = "arm64";
      hash = "sha256-ARHxrZPNlwYBJPpdryoiypNoGyM9nbRFwibtMZ2jYo8=";
    };
  };
  source =
    sources.${stdenvNoCC.hostPlatform.system}
      or (throw "moshi-hook: unsupported system ${stdenvNoCC.hostPlatform.system}");
in
stdenvNoCC.mkDerivation {
  pname = "moshi-hook";
  inherit version;

  src = fetchurl {
    url = "https://cdn.getmoshi.app/hook/v${version}/moshi-hook_Linux_${source.arch}.tar.gz";
    inherit (source) hash;
  };

  sourceRoot = ".";
  dontBuild = true;
  # Static Go binaries, shipped stripped.
  dontStrip = true;

  installPhase = ''
    runHook preInstall
    install -Dm755 -t $out/bin moshi-hook moshi-tunnel
    ln -s moshi-hook $out/bin/moshi
    runHook postInstall
  '';

  meta = {
    description = "Host daemon and CLI of the Moshi mobile terminal";
    homepage = "https://getmoshi.app";
    license = lib.licenses.unfree;
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
    maintainers = with lib.maintainers; [ pschmitt ];
    mainProgram = "moshi-hook";
    platforms = builtins.attrNames sources;
  };
}
