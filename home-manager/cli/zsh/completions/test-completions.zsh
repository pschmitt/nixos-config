#!/usr/bin/env zsh
# Test completions in a real zle: test-completions.zsh INIT CASES
#
# INIT is sourced in a `zsh -f -i` on a pseudo-terminal (zpty): it sets up
# fpath, compinit and the stub commands (default.nix writes it). CASES is a
# zsh file that fills the arrays `lines`, `expects` and `rejects`: case i
# types lines[i] and presses the capture key; every word of expects[i] must
# be among the candidates, no word of rejects[i] (both split like the shell
# does, so quote words with spaces). Prints each case, exits 1 on a failure.

emulate -L zsh
zmodload zsh/zpty zsh/zselect || exit 1

local init=$1 cases=$2
local dir=${TMPDIR:-/tmp}/zpl-completion-tests.$$
mkdir -p $dir || exit 1
local -a lines expects rejects
source $cases || exit 1

# Every compadd while completing goes to $__T_OUT, then the line is cleared
# and $__T_OUT.done tells the runner it may read it. Nothing is listed or
# inserted: a "do you wish to see all N possibilities?" prompt would eat the
# next line.
cat > $dir/widget.zsh <<'EOF'
__t_quiet() {
  compstate[list]=''
  compstate[insert]=''
}
__t_widget() {
  : >| $__T_OUT
  comppostfuncs=(__t_quiet)
  compadd() {
    local -a __t_added
    builtin compadd -O __t_added "$@"
    (( $#__t_added )) && print -rl -- $__t_added >>| $__T_OUT
    builtin compadd "$@"
  }
  zle __t_complete
  unfunction compadd
  : >| $__T_OUT.done
  zle kill-whole-line
}
zle -C __t_complete list-choices _main_complete
zle -N __t_widget
bindkey '^[[42~' __t_widget
EOF

# Wait up to $2 seconds for file $1.
await() {
  local -i tries=$(( $2 * 10 ))
  while (( tries-- > 0 ))
  do
    [[ -e $1 ]] && return 0
    zselect -t 10
  done
  return 1
}

zpty t 'zsh -f -i' || exit 1
zpty -w t "source ${(q)init}; source ${(q)dir}/widget.zsh; : >| ${(q)dir}/ready"
if ! await $dir/ready 60
then
  print -u2 "test-completions: the test shell did not start"
  zpty -rt t output && print -u2 -r -- $output
  exit 1
fi

local -i i failed=0
local word
local -a got want deny bad
for (( i = 1; i <= $#lines; i++ ))
do
  zpty -w t "__T_OUT=${(q)dir}/out.$i"
  zpty -w -n t "$lines[i]"$'\e[42~'
  if ! await $dir/out.$i.done 20
  then
    print -r -- "FAIL [$lines[i]]: no completion ran"
    (( failed++ ))
    continue
  fi
  got=("${(@f)$(<$dir/out.$i)}")
  want=("${(@Q)${(z)expects[i]}}")
  deny=("${(@Q)${(z)rejects[i]}}")
  bad=()
  for word in $want
  do
    (( $got[(Ie)$word] )) || bad+=("missing ${(qq)word}")
  done
  for word in $deny
  do
    (( $got[(Ie)$word] )) && bad+=("unexpected ${(qq)word}")
  done
  if (( $#bad ))
  then
    print -r -- "FAIL [$lines[i]]: ${(j:, :)bad}; got: ${(j: :)${(@qq)got[1,15]}}"
    (( failed++ ))
  else
    print -r -- "ok   [$lines[i]] ($#got candidates)"
  fi
done
zpty -d t
rm -rf $dir
(( failed )) && print -r -- "test-completions: $failed of $#lines failed"
(( ! failed ))

# vim: set ft=zsh et ts=2 sw=2 :
