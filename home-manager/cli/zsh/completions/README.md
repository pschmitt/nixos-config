# Zsh completions

**Read this before you touch completions.** Every completion is built at
evaluation/build time into a single store directory. That directory is the
first `fpath` entry (`config/core.nix`), and `compinit` reads the `#compdef`
lines from it into its dump. Nothing is registered at shell startup. Do not
call `compdef`, `compctl` or `complete` in plugins, and do not add files under
`~/.config/zsh/completions`: an assertion in `default.nix` rejects
`xdg.configFile."zsh/completions/..."`.

## Where a completion goes

| You have | Put it in |
|---|---|
| A function that takes the same arguments as an existing command (`kubectl::pod-env POD` is like `kubectl get pod POD`) | `programs.zsh.localConfig.completions.<name>.as = "k get pod";` |
| A function whose arguments an existing completer covers | `….<name>.using = "_kubectl_contexts";` |
| A fixed list of words | `….<name>.values = [ "start" "stop" ];` |
| Anything smarter (`_arguments`, per-subcommand logic) | A `_name` file with `#compdef name...` in a completion dir |
| A whole family dispatching on `$service` | `#compdef -P 'adb::*'` in one file (`-P`: fallback for every match) |
| A tool from nixpkgs | Nothing: its `share/zsh/site-functions` is on fpath through the profile |
| An alias | Nothing: zsh expands aliases before completing (`k::pod-logs` → `kubectl::pod-logs`) |
| A wrapper from `prefixAliases` (`kind = "function"`) | Nothing: generated (see below) |

Declarations live next to their code:

- Public: `completions/commands.nix`; hand-written files in `completions/functions/`.
- Private (nixos-config-private): `hm/zsh/completions.nix`; hand-written files in
  `hm/zsh/files/completions/`.
- Other modules: `programs.zsh.localConfig.completionDirs = [ dir-or-package ];`
  (for example `plugins/extract.nix`, `tools/teams-messages.nix`).

## How it is built

`default.nix` runs `build-completions.py`, which writes one directory:

- every `_*` file of `completionDirs` and `./functions`, as a symlink. A name
  found in two directories fails the build.
- `_zpl_as_*`: one file per distinct `as` command line. It holds
  `#compdef <every command declared with it>` and calls
  `_zpl_complete_as WORDS...`. That helper replaces the command word with
  `WORDS` and runs `_normal`, so every flag, `--context` or `-n` typed so far
  reaches the real completer (`kubectl::pod-env -n kube-system <TAB>`
  completes like `k get pod -n kube-system <TAB>`).
- `_zpl_using_*`, `_zpl_values_*`: the same for `using` and `values`.
- `_zpl_prefix_*`: one `#compdef -p 'TO*'` file per `prefixAliases` entry of
  `kind = "function"` (`openstack-fec::`, `rbw-wiit::`, `cdio::`). It renames
  the command word back to `FROM…` and dispatches again.

The build fails when:

- a command is both declared and claimed by a `#compdef` line;
- an entry sets none, or more than one, of `as`/`using`/`values`;
- any generated or linked file does not parse (`zsh -n`).

The `fpath` string changes with every rebuild (it is a store path), which
makes `compinit` in `config/completions.nix` rebuild its dump. Within one
generation it reuses the dump (`compinit -C`).

## kubectl

- Use `k …`, not `kubectl …`, in `as`. `_k` (private) quotes the emoji
  context names as one word, matches them on a substring, and works around
  cobra's unterminated-quote bug. Its `k __complete` path lists every context
  whatever was typed.
- `_kubectl_contexts` (`#autoload`) lists contexts. Use it for any argument
  that is a context name.
- `_kubectl_in_context` resolves the fuzzy first argument of `kcc`/`kw::in-context`
  with `kubectl::context-guess` before completing the rest.

## Testing

After a switch, open a new shell (or `exec zsh`) and try `<TAB>`. To check
what a buffer completes without a terminal, use the capture harness in the
`zpl` skill (`scripts/capture-completions.sh 'k::pod-logs '`). It drives
a real interactive zsh in a private tmux server and prints the candidates.

`whence -v _zpl_complete_as` and `print $_comps[kubectl::pod-env]` show what
is registered. A stale dump only happens if `fpath` did not change. In that
case, `rm "$ZSH_COMPDUMP"*` and start a new shell.
