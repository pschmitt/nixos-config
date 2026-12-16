{
  autoPatchelfHook,
  fetchurl,
  lib,
  stdenv,
  versionCheckHook,
}:

stdenv.mkDerivation (finalAttrs: {
  pname = "ccmux";
  # renovate: datasource=github-releases depName=epilande/ccmux
  version = "1.4.8";

  src = fetchurl {
    url = "https://github.com/epilande/ccmux/releases/download/v${finalAttrs.version}/ccmux-linux-x64";
    hash = "sha256-/ow2qU40dqsrHBhS5XuG8kDsztuHT7V1Vr/nDX53W2g=";
  };

  dontUnpack = true;
  # Bun appends the application to the executable, stripping would drop it.
  dontStrip = true;

  nativeBuildInputs = [ autoPatchelfHook ];
  buildInputs = [ stdenv.cc.cc.lib ];

  installPhase = ''
    runHook preInstall

    install -Dm755 $src $out/bin/ccmux

    runHook postInstall
  '';

  # Fails the build if patchelf broke the binary.
  doInstallCheck = true;
  nativeInstallCheckInputs = [ versionCheckHook ];

  meta = {
    description = "Picker for AI coding agents running in tmux panes";
    homepage = "https://github.com/epilande/ccmux";
    license = lib.licenses.mit;
    mainProgram = "ccmux";
    maintainers = with lib.maintainers; [ pschmitt ];
    platforms = [ "x86_64-linux" ];
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
  };
})
