# Make several Claude Code config dirs share one projects/ tree.
#
# Usage: claude-share-projects TARGET CONFIG_DIR...
#
# Each CONFIG_DIR/projects becomes a symlink to TARGET. A real projects/
# directory is merged into TARGET first: transcripts and memory files are
# moved (rename, so open files keep their inode), memory/MEMORY.md indexes
# are merged line by line, and a transcript that reappeared on both sides
# while moving is joined in order. Anything that still clashes stays in
# CONFIG_DIR/projects.unmerged-* with a warning. Safe to re-run.

target="$(realpath -m "$1")"
shift
mkdir -p "$target"

merge_file() {
  local src="$1" dst="$2"

  if [[ ! -e "$dst" && ! -L "$dst" ]]
  then
    mkdir -p "$(dirname "$dst")"
    mv -n "$src" "$dst"
    return
  fi

  case "$src" in
    */memory/MEMORY.md)
      # Index of one line per memory: keep the target's, add the others.
      local new
      new="$(awk 'NR == FNR { seen[$0] = 1; next } !($0 in seen)' "$dst" "$src")"
      if [[ -n "$new" ]]
      then
        printf '%s\n' "$new" >> "$dst"
      fi
      rm -f "$src"
      ;;
    *.jsonl)
      # Claude Code appended to the new path while the old file was being
      # moved: the old file holds the start of the transcript.
      cat "$dst" >> "$src"
      mv -f "$src" "$dst"
      ;;
    *)
      if cmp -s "$src" "$dst"
      then
        rm -f "$src"
      fi
      ;;
  esac
}

merge_tree() {
  local src="$1" rel

  while IFS= read -r -d '' rel
  do
    merge_file "$src/$rel" "$target/$rel"
  done < <(cd "$src" && find . \( -type f -o -type l \) -printf '%P\0')

  find "$src" -depth -type d -empty -delete
  if [[ -e "$src" ]]
  then
    echo "claude-share-projects: left unmerged files in $src" >&2
  fi
}

for config_dir in "$@"
do
  link="$config_dir/projects"

  if [[ -L "$link" ]]
  then
    if [[ "$(realpath "$link")" != "$target" ]]
    then
      echo "claude-share-projects: $link points elsewhere, leaving it" >&2
    fi
    continue
  fi

  mkdir -p "$config_dir"
  # A running Claude Code may recreate projects/ between the move and the
  # symlink, so retry a few times.
  for attempt in 1 2 3 4 5
  do
    if [[ -e "$link" ]]
    then
      staging="$config_dir/projects.unmerged-$(date +%s)-$attempt"
      mv "$link" "$staging"
    else
      staging=""
    fi

    if ln -sT "$target" "$link" 2>/dev/null
    then
      [[ -n "$staging" ]] && merge_tree "$staging"
      break
    fi

    [[ -n "$staging" ]] && merge_tree "$staging"
    if [[ "$attempt" == 5 ]]
    then
      echo "claude-share-projects: could not replace $link" >&2
    fi
  done
done
