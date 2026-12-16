# Paseo plugin "Mux": chat with agents running in tmux panes. Paseo loads it
# from this directory (a "directory" plugin source), so nothing is built.
{
  fetchFromGitHub,
  lib,
  stdenvNoCC,
}:
stdenvNoCC.mkDerivation (finalAttrs: {
  pname = "paseo-mux";
  version = "0.5.0";

  src = fetchFromGitHub {
    owner = "evilgaoshu";
    repo = "paseo-mux";
    tag = "v${finalAttrs.version}";
    hash = "sha256-GlGs/XetjtE3sptQXQfQnMp+MRv6kmO+b7fQWg2qOkk=";
  };

  # Parallel tool calls with hooks or a Skill froze the chat as
  # "conversation_branched". Drop once upstream fixes it.
  patches = [ ./claude-side-leaves.patch ];

  dontBuild = true;

  installPhase = ''
    runHook preInstall

    cp -r plugin "$out"

    runHook postInstall
  '';

  meta = {
    description = "Paseo plugin for agents running in tmux, herdr-core and Rex panes";
    homepage = "https://github.com/evilgaoshu/paseo-mux";
    license = lib.licenses.mit;
    maintainers = with lib.maintainers; [ pschmitt ];
    platforms = lib.platforms.unix;
  };
})
