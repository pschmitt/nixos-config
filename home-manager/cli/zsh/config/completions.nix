{ config, lib, ... }:
let
  inherit (config.programs.zsh.localConfig) compdump;
in
{
  programs.zsh = {
    setOptions = [
      "ALWAYS_TO_END"
      "AUTO_MENU"
      "COMPLETE_IN_WORD"
      "CORRECT"
      "CORRECT_ALL"
    ];

    initContent = lib.mkOrder 1000 ''
      WORDCHARS=
      zmodload zsh/complist
      autoload -Uz bashcompinit
      bashcompinit

      if [[ -z "$NO_COMPLETIONS" && ! -o nointeractive && -z "''${_comps+x}" ]]
      then
        autoload -Uz compaudit compinit
        () {
          ${lib.optionalString (compdump != null) ''
            # The dump built with the config (../completions, compdump), for
            # the fpath it was built from: no scan after a switch either.
            # Only dirs with completion files (_*) count, resolved and
            # deduplicated as build-compdump.zsh does: a plugin's widget dir
            # cannot change the dump. ZSH_COMPDUMP_USED says which dump
            # this shell loaded.
            local -aU prebuilt_dirs
            local prebuilt_dir prebuilt_key
            local -a prebuilt_files
            for prebuilt_dir in $fpath
            do
              prebuilt_files=("$prebuilt_dir"/_*(N[1]))
              (( $#prebuilt_files )) && prebuilt_dirs+=("''${prebuilt_dir:A}")
            done
            if IFS= read -r prebuilt_key < ${compdump}/key &&
              [[ "$prebuilt_key" == "''${(j.:.)prebuilt_dirs}" ]]
            then
              compinit -C -d ${compdump}/zcompdump
              typeset -g ZSH_COMPDUMP_USED=${compdump}/zcompdump
              return
            fi
          ''}
          typeset -g ZSH_COMPDUMP_USED="$ZSH_COMPDUMP"
          # Reuse the dump (compinit -C skips compaudit and the function scan)
          # while fpath is unchanged -- store paths change on every rebuild --
          # and no writable fpath dir is newer than the dump.
          local dump="$ZSH_COMPDUMP" key="''${(j.:.)fpath}" saved dir fresh=0
          if [[ -s "$dump" && -r "$dump.fpath" ]] && IFS= read -r saved < "$dump.fpath" && [[ "$saved" == "$key" ]]
          then
            fresh=1
            for dir in $fpath
            do
              [[ "$dir" == /nix/store/* || ! "$dir" -nt "$dump" ]] && continue
              fresh=0
              break
            done
          fi
          if (( fresh ))
          then
            compinit -C -d "$dump"
            return
          fi

          # compinit only rebuilds an existing dump when the number of
          # completion files changed; a rename (_adb -> _adb.sh) kept the
          # stale one. fpath or a writable dir changed: start from scratch.
          [[ -e "$dump" ]] && command rm -f -- "$dump" "$dump.zwc"

          local audit_output audit_dir
          local -a insecure_paths
          audit_output="$(compaudit 2>/dev/null || true)"
          for audit_dir in "''${(@f)audit_output}"
          do
            [[ -d "$audit_dir" && "$audit_dir" != /nix/store ]] && insecure_paths+=("$audit_dir")
          done

          if (( ''${#insecure_paths} == 0 ))
          then
            # Nix store entries are immutable even though /nix/store is group-writable.
            compinit -u -d "$ZSH_COMPDUMP"
          else
            compinit -d "$ZSH_COMPDUMP"
          fi
          print -r -- "$key" >| "$dump.fpath"
        }
      fi

      zstyle ':completion:*' completer _complete _expand _prefix _ignored _correct _approximate
      zstyle ':completion:*' use-cache on
      zstyle ':completion:*:cache-path' "''${XDG_CACHE_HOME}/zsh"
      zstyle ':completion:*' menu select=2
      zstyle ':completion:*' matcher-list "" 'm:{[:lower:][:upper:]}={[:upper:][:lower:]}' '+l:|=* r:|=*'
      zstyle ':completion:*:approximate:*' max-errors 2 numeric
      zstyle ':completion:*' verbose yes
      zstyle ':completion:*:parameters' extra-verbose yes
      zstyle ':completion:*' special-dirs true
      zstyle ':completion:*' squeeze-slashes true
      zstyle '*' single-ignored show
      zstyle -e ':completion:*:warnings' format autocomplete:config:format:warnings
      autocomplete:config:format:warnings() {
        [[ $CURRENT == 1 && -z $PREFIX$SUFFIX ]] ||
          reply=( $'%{\e[0;2m%}'"no matching %d completions"$'%{\e[0m%}' )
      }
      zstyle ':completion:*:messages' format '%F{9}%d%f'
      zstyle ':completion:*:descriptions' format $'%{\e[0;1;2m%}%d%{\e[0m%}'
      zstyle ':completion:*:*:*:*:corrections' format '%F{yellow}%d (errors: %e)%f'
      zstyle ':completion:*:default' select-prompt '%F{black}%K{12}line %l %p%f%k'
      zstyle ':completion:*:processes' command 'ps -ax'
      zstyle ':completion:*:processes-names' command 'ps -aeo comm='
      zstyle ':completion:*:*:kill:*' menu yes select
      zstyle ':completion:*:*:kill:*:processes' list-colors '=(#b) #([0-9]#)*=0=01;31'
      zstyle ':completion:*:*:killall:*' menu yes select
      zstyle ':completion:*:*:killall:*:processes-names' list-colors '=(#b) #([0-9]#)*=0=01;31'
      zstyle ':completion:*:functions' ignored-patterns '_*'
      zstyle ':completion:*' rehash true
      zstyle ':completion:*:manuals' separate-sections true
      zstyle ':completion:*:manuals.*' insert-sections true
      zstyle ':completion:*:man:*' menu yes select

      # Completions for local functions are not registered here: they are
      # #compdef files in the generated completion dir (../completions).
    '';
  };
}
