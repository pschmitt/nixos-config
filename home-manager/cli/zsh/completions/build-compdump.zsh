#!/usr/bin/env zsh
# build-compdump.zsh OUT DIR...: build compinit's dump for an fpath at build
# time (default.nix, compdump).
#
# DIRs are the fpath of the interactive shell when it runs compinit, in
# order. Only dirs with completion files (_*) count (a plugin's widget dir
# cannot change the dump); they are resolved (${dir:A}) and deduplicated, as
# config/completions.nix does with the runtime fpath:
# OUT/key holds that list (one line, `:`-separated). The shell loads
# OUT/zcompdump (zcompiled next to it) only when its own key is the same;
# any other fpath (an extra profile, a dir that exists at runtime only)
# gets a dump of its own.

emulate -L zsh
local out=$1
shift
local dir
local -aU resolved
local -a files
for dir in "$@"
do
  files=($dir/_*(N[1]))
  (( $#files )) && resolved+=(${dir:A})
done
mkdir -p $out || exit 1
fpath=($resolved)
autoload -Uz compinit
compinit -u -d $out/zcompdump || exit 1
[[ -s $out/zcompdump ]] || { print -u2 "build-compdump: no dump written"; exit 1; }
print -r -- ${(j.:.)resolved} > $out/key
zcompile -U $out/zcompdump || exit 1
print -r -- "build-compdump: ${#${(k)_comps}} commands from ${#resolved} directories"

# vim: set ft=zsh et ts=2 sw=2 :
