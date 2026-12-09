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
| A program, or a function a plugin creates at runtime in a loop | The entry above plus `external = true;` (skips the name check) |
| A function whose argument cannot be completed (a remote name, free text) | Its name in `programs.zsh.localConfig.noCompletion` |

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

- `.missing`: the coverage report (see below).

The build fails when:

- a declared command, a `::` name in a `#compdef` line or the first word of
  an `as` is defined by no function file, plugin or prefix alias (renamed or
  removed). The names come from `files/prefix-aliases.py --names` over every
  topic, excluded ones too, so a host without a topic still builds. Mark
  programs and names a plugin creates in a loop (`sc-*-with-logs`, the
  `yadm::` copies of `git::` functions) with `external = true`;
- a command is both declared and claimed by a `#compdef` line;
- an entry sets none, or more than one, of `as`/`using`/`values`;
- any generated or linked file does not parse (`zsh -n`);
- a completion test fails (below).

## Coverage report

`zsh::completions-missing [PATTERN]` lists the functions whose usage line
(`usage: $0 [--opts] POD`) names an argument a completion could offer values
for (POD, HOST, UNIT, CONTEXT, ENTITY, CMD, ...; the list is `COMPLETABLE` in
`build-completions.py`) but that have none. Give each one a declaration, or
put it in `noCompletion` when there is nothing to offer. Free-text and FILE
arguments are not reported (files are zsh's default).

## Tests

`programs.zsh.localConfig.completionTests` maps a command line, as typed
before TAB, to the candidates it must (`expect`) and must not (`reject`)
offer:

```nix
completionTests."kubectl::pod-env ".expect = [ "pod-alpha" ];
completionTests."cgroup-run -" = { expect = [ "--cpu" ]; reject = [ "-vi-cmd-mode" ]; };
```

`test-completions.zsh` runs them at build time: a `zsh -f -i` on a
pseudo-terminal (zpty) with the generated directory, the function digest and
`completionTestFpath` (the packages' completion dirs the tests need, such
as kubectl's `_kubectl`) on fpath, types each line and records every `compadd`. The
completion directory links the results (`.tests`), so a failing test fails
every host build. Candidates are recorded with their prefix (`-HUP`, not
`HUP`).

Completers that ask a live system (kubectl, rbw) get a stand-in from
`completionTestStubs.<command>` (a script on PATH); real programs they call
go in `completionTestPackages` (`fzf` for `kubectl::context-guess`). The
sandbox has only the build tools (coreutils, grep, sed, ...) otherwise.
Completers that read local files take their path from a variable
(`IPMI_CONFIG_DIR`, `ANSIBLE_ROFL_INVENTORY`); `completionTestEnv` sets it
to fixtures in the test shell. The private kubectl stub
also returns `context=<--context value>` as a candidate, so a test can check
that a context with spaces or an emoji reaches kubectl as one word.

Add a test with every fix of a completion bug.

## compinit and the prebuilt dump

`completions/default.nix` also builds compinit's dump (`compdump`,
`build-compdump.zsh`) from the fpath the shell has when it runs compinit:
`programs.zsh.localConfig.fpath` (put in front by `.zshenv`, in `mkOrder`
order), then the three dirs `/etc/zshenv` and Home Manager add for each of
`$NIX_PROFILES` (`~/.nix-profile`, `home.path` for
`/etc/profiles/per-user/$USER`, `host.systemPath` for
`/run/current-system/sw`, ...). Only dirs that hold completion files (`_*`)
count, resolved (`${dir:A}`) and deduplicated; the result is the dump's
`key`. So a plugin that puts its widget dir on fpath before compinit
(vi-quote) does not matter, but one that brings completions does: declare
its dir in `localConfig.fpath`.

`config/completions.nix` resolves its runtime fpath the same way and loads
the prebuilt dump (`compinit -C`, zcompiled, ~5 ms instead of a ~300 ms
scan after every switch) when the keys are equal. Otherwise (an extra
profile, a host without `host.systemPath`) it builds its own in
`$ZSH_COMPDUMP`, reused while fpath does not change. `$ZSH_COMPDUMP_USED`
says which one the shell loaded.

So: **add fpath dirs through `programs.zsh.localConfig.fpath`**, never with
`fpath=(...)` in `initContent` before compinit. A dir the build does not
know only costs the prebuilt dump (the shell falls back), it breaks nothing.

## kubectl

- Use `k …`, not `kubectl …`, in `as`. `_k` (private) quotes the emoji
  context names as one word, matches them on a substring, and works around
  cobra's unterminated-quote bug. Its `k __complete` path lists every context
  whatever was typed.
- `_kubectl_contexts` (`#autoload`) lists contexts. Use it for any argument
  that is a context name.
- `_kubectl_in_context` resolves the fuzzy first argument of `kcc`/`kw::in-context`
  with `kubectl::context-guess` before completing the rest.

## Writing `_arguments` completers

- An action that calls a function with arguments (`1:cluster:_edge_inventory
  clusters`) gets compadd options inserted *before* those arguments
  (`_edge_inventory -J -default- clusters`). Take the mode from the last
  argument (`${@[-1]}`), not from `$1`.
- After a `'*:: :->rest'` state, `words` starts at the first positional
  argument, so it still holds the ones declared before (`1:cluster:...`).
  To complete the rest as another command, `_zpl_complete_as CMD` (it
  replaces `words[1]`); for a command line of its own, `shift words;
  (( CURRENT-- )); _normal`.

## Checking by hand

After a switch, open a new shell (or `exec zsh`) and try `<TAB>`. To see
what a buffer completes with your full config, use the capture harness in
the `zpl` skill (`scripts/capture-completions.sh 'k::pod-logs '`): it drives
a real interactive zsh in a private tmux server. For a quick run of the
build-time tests against a local tree, `zsh test-completions.zsh INIT CASES`
works outside Nix too (see its header).

`whence -v _zpl_complete_as`, `print $_comps[kubectl::pod-env]` and
`print $ZSH_COMPDUMP_USED` show what is registered and loaded.
