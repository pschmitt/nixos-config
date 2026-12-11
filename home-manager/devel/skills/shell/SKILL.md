---
name: shell
description: Use when writing, editing, reviewing, or generating shell code in bash, sh, or zsh. Applies to scripts, sourced shell files, functions, and shell snippets, including one-off commands an agent runs in its zsh shell (loops over lists, word splitting, globs). Enforces the repo shell style and safe entrypoint/error-handling patterns.
---

# Shell

Use this skill for bash, sh, and zsh work.

## Scope

- Apply to executable scripts, sourced shell files, plugin files, shell functions, and inline shell snippets.
- Prefer bash unless the target file is explicitly zsh-specific or already uses another shell.

## Core rules

- Use `#!/usr/bin/env bash` for executable bash scripts.
- Ensure shell code passes `shellcheck`.
- Add a vim modeline at the bottom for 2-space indentation.
- Use 2-space indentation. Do not mix tabs and spaces.
- Put `then`, `do`, `elif`, `else`, and similar control-structure keywords on their own lines.
- Do not use semicolon-packed conditionals or loops.
- Use `[[ ... ]]` instead of `[ ... ]`.
- Define functions as `name() { ... }`.
- Keep functions focused on one responsibility.
- Do not `exit` from functions. Use `return`; only the main block should `exit`.
- Prefer functions plus a `main()` entrypoint guarded with `[[ "${BASH_SOURCE[0]}" == "${0}" ]]` so scripts can be sourced safely.
- Put every statement on its own line.

## Arguments and usage

- Put `usage()` first in interactive scripts.
- Support `-h|--help`.
- Do not hardcode the script name in help text; use `$(basename "$0")`.
- For invalid arguments, print usage to stderr.
- Prefer a simple `while`/`case` argument parser over `getopts` unless a more specific local convention overrides this.

## Errors and booleans

- Print error messages to stderr.
- Return or exit with code `2` when required parameters are missing.
- Do not use `"true"` or `"false"` string booleans.
- Use `1` for true and unset or empty for false.

## Data flow

- Avoid useless `echo` pipelines. Prefer redirections and here-strings such as `bar <<< "foo"`.

## Error handling

- Standalone scripts: check each command that can fail (`cmd || return 1`) rather than relying on `set -e` alone.
- Scripts wrapped in Nix: follow the repo `AGENTS.md` ("Shell scripts in Nix"); `pkgs.writeShellApplication` adds `set -euo pipefail` and build-time shellcheck.

## Autoloaded zsh functions

The functions under `home-manager/cli/zsh/files/functions` and the private
`hm/zsh/files/functions` run inside the user's interactive shell and inherit
its options, which are not zsh's defaults (`noclobber`, `extendedglob`,
`pushdminus`, `rcquotes`, ...). A function must not depend on them.

- Start every function file with `emulate -L zsh -o extended_glob` (after
  its leading comment block). Plain `emulate -L zsh` resets `noclobber`,
  `extendedglob`, `pushdminus` and `rcquotes`, keeps `autopushd`, and scopes
  options, traps and patterns to the function, so a `setopt`, or an INT/TERM
  trap, no longer leaks into the user's shell after the function returns.
  Set further options after it (`setopt nullglob pipefail`).
- Exceptions: completion functions (`_*` using `compadd`, `_arguments`,
  `_describe`, ...) already run under `_comp_options`, and `zdbg`, which
  must run commands under the user's real options.
- Still write `>|` to overwrite a file that exists, such as one from
  `mktemp`: code outside such a function (plugins, one-off commands) runs
  under `noclobber`. On 2026-12-01 `wifi::tail` failed on its own `mktemp`
  file because the test ran in a bare `zsh -c` without the user's options.
- Test functions under the user's options, not in a bare `zsh -f`:
  `setopt noclobber extendedglob rcquotes pushdminus` first, or compare old
  and new output with the function digest loaded in such a shell.
- A background job (`cmd &`) in a function ignores Ctrl-C and outlives the
  pipeline. Kill it by PID in a trap (`pid=$!`,
  `trap "kill $pid 2>/dev/null" EXIT INT TERM HUP`); `kill %1` from a
  subshell is unreliable.

## One-off commands in zsh

An agent's command line runs in zsh, which differs from bash where loops over
lists usually go wrong. The failures are silent: the command runs with wrong
arguments and reports nothing useful.

- Unquoted `$x` is **not** split into words. `x="node id"; set -- $x` leaves one
  argument, so `$1` is the whole string and `$2` is empty; a URL built from them
  is malformed and `curl` answers `000` (2026-11-25). Split on purpose with
  `${=x}`, or loop over pairs with an array or `while read -r node id`.
- The same applies to options kept in a variable: `o="-o ConnectTimeout=8 -o
  ControlPath=none"; ssh $o host cmd` passes one malformed argument, ssh exits
  at once, and with `2>/dev/null` a polling loop never notices (2026-12-11).
  Keep options in an array (`o=(-o ConnectTimeout=8); ssh "${o[@]}" host`),
  wrap the call in a function, or write them out.
- Unquoted `*` is expanded by the shell that sees it, before `sudo` runs. In
  `ssh host 'sudo du -sh /root-only/*'` the remote zsh cannot read the directory
  and fails with `no matches found`. Let the privileged shell expand it:
  `ssh host 'sudo sh -c "du -sh /root-only/*"'`.
- A glob that matches nothing is an error in zsh, not the literal pattern. Use
  `(N)` (`for f in dir/*(N)`) or quote the pattern when it is meant for another
  program.
- When a command must behave like bash, run it as `bash -c '...'` instead of
  rewriting it for zsh.

## Reference pattern

```bash
#!/usr/bin/env bash

usage() {
  cat <<EOF
Usage: $(basename "$0") ACTION [OPTIONS]
EOF
}

run_action() {
  if [[ -n "${DEBUG:-}" ]]
  then
    printf 'Running %s\n' "$*" >&2
  fi
}

main() {
  while [[ -n "${1:-}" ]]
  do
    case "$1" in
      -h|--help)
        usage
        return 0
        ;;
      --debug)
        DEBUG=1
        shift
        ;;
      --trace)
        set -x
        shift
        ;;
      *)
        break
        ;;
    esac
  done

  if [[ -z "${1:-}" ]]
  then
    printf 'Missing action\n' >&2
    usage >&2
    return 2
  fi

  run_action "$@"
}

if [[ "${BASH_SOURCE[0]}" == "${0}" ]]
then
  main "$@"
fi

# vim: set ft=sh et ts=2 sw=2 :
```
