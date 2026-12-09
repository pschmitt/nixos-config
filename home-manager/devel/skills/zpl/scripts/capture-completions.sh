#!/usr/bin/env bash
# Print the completion candidates a real interactive zsh offers for buffers.
#
#   capture-completions.sh 'k::pod-logs ' 'kubectl::pod-env -n kube-system '
#
# Starts `zsh -i` (full user config, local plugins loaded synchronously) in a
# private tmux server, binds a widget that records every compadd while
# completing, types each buffer and triggers it. zpty does not work here:
# CORRECT_ALL prompts and vi-mode rebinding eat the input.
# Env: N (candidates shown per buffer, default 12), WAIT (startup seconds).

usage() {
  cat <<EOF
Usage: $(basename "$0") BUFFER [BUFFER...]
EOF
}

main() {
  case "${1:-}" in
    -h|--help)
      usage
      return 0
      ;;
    "")
      usage >&2
      return 2
      ;;
  esac

  local dir
  dir="$(mktemp -d)" || return 1
  local -a tmux_cmd=(tmux -S "$dir/tmux.sock")
  trap '"${tmux_cmd[@]}" kill-server 2>/dev/null; rm -rf "$dir"' EXIT

  cat > "$dir/init.zsh" <<'EOF'
unsetopt correct correct_all
ZSH_AUTOSUGGEST_DISABLE=1
__cc_widget() {
  : >| $__OUT
  compadd() {
    local -a __a
    builtin compadd -O __a "$@"
    print -rl -- $__a >>| $__OUT
    builtin compadd "$@"
  }
  zle __cc_complete
  unfunction compadd
  : >| $__OUT.done
  zle kill-whole-line
}
zle -C __cc_complete list-choices _main_complete
zle -N __cc_widget
for m in viins vicmd emacs main
do
  bindkey -M $m '^[[42~' __cc_widget
done
EOF

  "${tmux_cmd[@]}" new-session -d -x 200 -y 50 "ZSH_SYNC_LOCAL_PLUGINS=1 zsh -i"
  sleep "${WAIT:-5}"
  "${tmux_cmd[@]}" send-keys -l "__OUT=$dir/out; source $dir/init.zsh"
  "${tmux_cmd[@]}" send-keys Enter
  sleep 0.5

  local buf
  local -a res
  for buf in "$@"
  do
    rm -f "$dir/out.done" "$dir/out"
    "${tmux_cmd[@]}" send-keys -l "$buf"
    "${tmux_cmd[@]}" send-keys -l $'\e[42~'
    for _ in $(seq 150)
    do
      [[ -e "$dir/out.done" ]] && break
      sleep 0.1
    done
    if [[ ! -e "$dir/out.done" ]]
    then
      echo "!! [$buf] the capture widget did not run" >&2
      continue
    fi
    mapfile -t res < <(awk 'NF && !seen[$0]++' "$dir/out")
    echo "=== [$buf] ${#res[@]} candidates"
    printf '  %s\n' "${res[@]:0:${N:-12}}"
  done
}

if [[ "${BASH_SOURCE[0]}" == "${0}" ]]
then
  main "$@"
fi

# vim: set ft=sh et ts=2 sw=2 :
