{
  lib,
  rustPlatform,
  fetchFromGitHub,
}:

rustPlatform.buildRustPackage (finalAttrs: {
  pname = "tmux-mcp-rs";
  version = "0.8.0";

  src = fetchFromGitHub {
    owner = "bnomei";
    repo = "tmux-mcp";
    rev = "v${finalAttrs.version}";
    hash = "sha256-jVuV2bafBzTA0iX9/PMu24imbKw6Jrq0yo/w735iQwk=";
  };

  cargoHash = "sha256-9u9gVVhkvFUeomB1Qouk4z3bXMD+rkmEEkfClhiaKcw=";

  # When tmux exits before reading its input, the write fails with a broken pipe
  # and hides tmux's own error; two tests hit that race. Local fix, not reported
  # upstream yet.
  patches = [ ./ignore-broken-pipe.patch ];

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
