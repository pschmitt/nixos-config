# Python test suites on a worker

Workers have no `python3` on `PATH`, and a Python that `uv` downloads itself is
dynamically linked for generic Linux and does not start on NixOS ("Could not
start dynamically linked executable"). Take Python from Nix and let `uv` only
build the venv:

```bash
rworker exec --ttl 1h --topic "project tests" --agent-id ID --sync .:proj -- \
  'cd proj && nix shell nixpkgs#uv nixpkgs#python314 -c sh -c "uv venv -q --python-preference only-system -p \$(command -v python3) /tmp/v && VIRTUAL_ENV=/tmp/v uv pip install -q PACKAGES" && /tmp/v/bin/python -m unittest discover -s tests'
```

Copy the project CI's `PYTHONPATH` and package layout (symlinks, an installed
wheel) exactly. A guessed layout fails on imports, which reads like a test
failure (2026-12-01, homeassistant-hrworks: CI links the library into a
`PYTHONPATH` directory of its own).
