"""Merge declarative icon choices into Luciole's writable session state."""

import fcntl
import ctypes
import json
import os
from pathlib import Path
import stat
import sys
import tempfile

import tomlkit


def lock_file(path):
    fd = os.open(path, os.O_CREAT | os.O_RDWR | os.O_CLOEXEC | os.O_NOFOLLOW, 0o600)
    info = os.fstat(fd)
    if not stat.S_ISREG(info.st_mode) or info.st_uid != os.getuid() or info.st_nlink != 1:
        os.close(fd)
        raise ValueError(f"Unsafe Luciole lock file: {path}")
    os.fchmod(fd, 0o600)
    fcntl.flock(fd, fcntl.LOCK_EX)
    return fd


def apply(state_path, bookmarks_path, desired, glib_path):
    state_path.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
    locks = [lock_file(state_path.with_name(f".{state_path.name}.lock"))]
    try:
        runtime = Path(os.environ.get("XDG_RUNTIME_DIR", f"/run/user/{os.getuid()}"))
        if runtime.is_absolute() and runtime.is_dir() and runtime.stat().st_uid == os.getuid():
            lock_dir = runtime / "luciole" / "locks"
            lock_dir.mkdir(mode=0o700, parents=True, exist_ok=True)
            parent = state_path.parent.stat()
            locks.append(lock_file(lock_dir / f"{parent.st_dev:x}-{parent.st_ino:x}-{state_path.name}.lock"))

        if state_path.is_symlink():
            raise ValueError(f"Refusing to overwrite symlink: {state_path}")
        original = state_path.read_text() if state_path.exists() else ""
        state = tomlkit.parse(original)
        if not original:
            state["schema_version"] = 1
            state["places_customized"] = False
            state["bookmarks"] = tomlkit.array()
            state["windows"] = tomlkit.array()
        if "bookmarks" not in state:
            state["bookmarks"] = tomlkit.array()
        entries = state["bookmarks"]
        by_uri = {entry["uri"]: entry for entry in entries}
        changed = not original
        for bookmark in desired:
            entry = by_uri.get(bookmark["uri"])
            if entry is None:
                entries.append({key: value for key, value in bookmark.items() if key != "heading"})
                by_uri[bookmark["uri"]] = entries[-1]
                changed = True
            elif entry.get("icon") != bookmark["icon"]:
                entry["icon"] = bookmark["icon"]
                changed = True
        layout = list(entries)
        if not state.get("places_customized", False):
            glib = ctypes.CDLL(glib_path)
            glib.g_get_user_special_dir.argtypes = [ctypes.c_int]
            glib.g_get_user_special_dir.restype = ctypes.c_char_p
            uris = [Path.home().as_uri()]
            for directory in (0, 1, 2, 3, 4, 7, 5, 6):
                path = glib.g_get_user_special_dir(directory)
                if path and os.path.isabs(os.fsdecode(path)):
                    uri = Path(os.fsdecode(path)).as_uri()
                    if uri not in uris:
                        uris.append(uri)
            uris.append("trash:///")
            layout = [by_uri.get(uri, {"uri": uri}) for uri in uris]
            layout.extend(entry for entry in entries if entry["uri"] not in uris)
        for bookmark in desired:
            if "heading" not in bookmark:
                continue
            row = next(i for i, entry in enumerate(layout) if entry["uri"] == bookmark["uri"])
            if row == 0:
                continue
            separators = state.setdefault("place_separators", tomlkit.array())
            headings = state.setdefault("place_separator_headings", tomlkit.table())
            for old_row, heading in list(headings.items()):
                if heading == bookmark["heading"] and old_row != str(row):
                    del headings[old_row]
                    if int(old_row) in separators:
                        separators.remove(int(old_row))
                    changed = True
            if row not in separators:
                separators.append(row)
                separators.sort()
                changed = True
            if headings.get(str(row)) != bookmark["heading"]:
                headings[str(row)] = bookmark["heading"]
                changed = True
        if not changed:
            return
        contents = tomlkit.dumps(state)
        fd, temporary = tempfile.mkstemp(prefix=".state.", dir=state_path.parent)
        try:
            with os.fdopen(fd, "w") as output:
                output.write(contents)
                output.flush()
                os.fsync(output.fileno())
            os.replace(temporary, state_path)
        finally:
            if os.path.exists(temporary):
                os.unlink(temporary)

        # Luciole watches GTK bookmarks, not its own state file. Notify a
        # running instance after updating state without changing the target.
        if bookmarks_path.is_symlink():
            temporary_link = bookmarks_path.with_name(f".bookmarks-refresh-{os.getpid()}")
            try:
                os.symlink(os.readlink(bookmarks_path), temporary_link)
                os.replace(temporary_link, bookmarks_path)
            finally:
                temporary_link.unlink(missing_ok=True)
    finally:
        for fd in reversed(locks):
            os.close(fd)


def main():
    state_path, bookmarks_path, data_path = map(Path, sys.argv[1:4])
    apply(state_path, bookmarks_path, json.loads(data_path.read_text()), sys.argv[4])


if __name__ == "__main__":
    main()
