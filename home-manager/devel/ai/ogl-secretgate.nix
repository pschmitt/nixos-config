# Claude Code and Codex behind two secret filters before anything reaches
# the provider: og-local (ML detector, placeholders for PII and shapeless
# secrets) and Secretgate (regexes for key and token formats). Opt-in: plain
# `claude` and `codex` are unchanged. See the secret-hygiene skill.
{ pkgs, ... }:
pkgs.writeShellApplication {
  name = "ogl-secretgate";
  runtimeInputs = [
    pkgs.coreutils
    pkgs.gnugrep
    pkgs.iproute2
    pkgs.og-local
    pkgs.secretgate
  ];
  text = builtins.readFile ../scripts/ogl-secretgate.sh;
}
