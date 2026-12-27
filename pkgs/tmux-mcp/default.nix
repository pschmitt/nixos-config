{
  lib,
  rustPlatform,
  fetchFromGitHub,
}:

rustPlatform.buildRustPackage (finalAttrs: {
  pname = "tmux-mcp-rs";
  version = "1.0.0";

  src = fetchFromGitHub {
    owner = "bnomei";
    repo = "tmux-mcp";
    rev = "v${finalAttrs.version}";
    hash = "sha256-H5RzCFrG2WoPeIts1IAKO0VOwBSy6RWl/UJOdBhclZc=";
  };

  cargoHash = "sha256-Aja4G8154daafJGiob8RjaCGsQ1o1Kx090ErkOoE3Fg=";

  # The TmuxStub tests mutate process-wide environment variables. nixpkgs'
  # cargoCheckHook has a dedicated switch to serialize their test harness.
  dontUseCargoParallelTests = true;

  meta = {
    description = "MCP server for tmux — lets AI assistants create sessions, split panes, run commands, and capture output";
    homepage = "https://github.com/bnomei/tmux-mcp";
    license = lib.licenses.mit;
    maintainers = with lib.maintainers; [ pschmitt ];
    mainProgram = "tmux-mcp-rs";
    platforms = [ "x86_64-linux" ];
  };
})
