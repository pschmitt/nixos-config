{
  bash,
  bun,
  coreutils,
  fetchFromGitHub,
  findutils,
  git,
  installShellFiles,
  lib,
  makeWrapper,
  stdenvNoCC,
  tmux,
  versionCheckHook,
  writableTmpDirAsHomeHook,
}:

stdenvNoCC.mkDerivation (finalAttrs: {
  pname = "ccmux";
  # renovate: datasource=github-releases depName=epilande/ccmux
  version = "1.4.8";

  src = fetchFromGitHub {
    owner = "epilande";
    repo = "ccmux";
    tag = "v${finalAttrs.version}";
    hash = "sha256-auQHMpsUmZtHEZjkVYiBAWfWVivNm4gpCUJMdvbVkQc=";
  };

  # Nerd Font agent icons and colors as in `resume`, variants from the @agent
  # pane option, icon-only status, tmux-agentbar's done glyph.
  patches = [ ./agent-icons-colors.patch ];

  nodeModules = stdenvNoCC.mkDerivation {
    pname = "ccmux-node-modules";
    inherit (finalAttrs) version src;

    nativeBuildInputs = [
      bun
      writableTmpDirAsHomeHook
    ];

    dontConfigure = true;
    # Fixed output: no store references may creep in through patched shebangs.
    dontFixup = true;

    buildPhase = ''
      runHook preBuild

      bun install --frozen-lockfile --production --ignore-scripts --no-progress

      runHook postBuild
    '';

    installPhase = ''
      runHook preInstall

      cp -r node_modules $out

      runHook postInstall
    '';

    outputHashMode = "recursive";
    outputHash = "sha256-aG/hQ0IHtGfOVdgJB/D4nn+QoU47lMx3okONtiNP39o=";
  };

  nativeBuildInputs = [
    bun
    installShellFiles
    makeWrapper
    writableTmpDirAsHomeHook
  ];

  buildPhase = ''
    runHook preBuild

    cp -r ${finalAttrs.nodeModules} node_modules
    bun run build.ts

    runHook postBuild
  '';

  # `bun build --compile` output breaks when patched, so ship the bundle and
  # upstream's launcher, which runs it with bun.
  installPhase = ''
    runHook preInstall

    mkdir -p $out/lib/ccmux $out/bin
    cp -r bin build.ts bun.lock bunfig.toml dist node_modules package.json src tsconfig.json $out/lib/ccmux/
    patchShebangs $out/lib/ccmux/bin
    makeWrapper $out/lib/ccmux/bin/ccmux $out/bin/ccmux \
      --prefix PATH : ${
        lib.makeBinPath [
          bash
          bun
          coreutils
          findutils
        ]
      } \
      --suffix PATH : ${
        lib.makeBinPath [
          git
          tmux
        ]
      }

    runHook postInstall
  '';

  postInstall = ''
    installShellCompletion --cmd ccmux \
      --bash <($out/bin/ccmux completion bash) \
      --fish <($out/bin/ccmux completion fish) \
      --zsh <($out/bin/ccmux completion zsh)
  '';

  doInstallCheck = true;
  nativeInstallCheckInputs = [ versionCheckHook ];

  meta = {
    description = "Picker for AI coding agents running in tmux panes";
    homepage = "https://github.com/epilande/ccmux";
    license = lib.licenses.mit;
    mainProgram = "ccmux";
    maintainers = with lib.maintainers; [ pschmitt ];
    platforms = [ "x86_64-linux" ];
  };
})
