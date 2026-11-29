# Resume CLI parity

The boundary is a process invocation. The Nix module still provides the same agent JSON and configured executables. The standalone Rust binary owns discovery, filtering, search, preview, and resume.

Compare chronological `--list` rows, directory and agent filters, numeric and partial IDs, exact and Concord IDs, claim resolution, missing working directory failures, and the arguments and working directory of the resumed process. Data covers Claude, Codex and Antigravity, including named sessions, duplicate roots, malformed records, Unicode, and missing transcripts. Run `python3 tests/compare.py /path/to/resume.py /path/to/resume` with the former Python implementation and the built binary.

The Ratatui layout, fuzzy scoring, status copy, timing, error wording, and numeric failure codes may differ. The picker retains search scopes, the query on scope switches, sort selection, directory and agent filters, paging, preview, and live tmux jumps. The old fzf preview and message-search subprocess arguments were implementation details.
