"""Compare both CLIs on an isolated, clock-stable session store."""

import hashlib
import json
import os
from pathlib import Path
import sqlite3
import subprocess
import sys
import tempfile


def write_jsonl(path, *records):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text("\n".join(json.dumps(record) for record in records) + "\n")


def compare(legacy, binary):
    with tempfile.TemporaryDirectory(prefix="resume-parity-") as directory:
        root = Path(directory)
        one = root / "café"
        two = root / "work folder"
        one.mkdir()
        two.mkdir()
        codex_id = "eeffaa14-dead-beef-cafe-4aaabc294abe"
        claude_id = "cafea64c-7ce3-49ec-88cc-e1be19f472df"
        agy_id = "ddca2640-e001-4670-a2cf-a735d8f52139"
        concord_id = "codex:" + hashlib.sha256(codex_id.encode()).hexdigest()[:8]
        codex = root / "codex"
        claude = root / "claude"
        agy = root / "agy"
        agy.mkdir()
        claude_log = claude / "projects" / "test" / "chat.jsonl"
        codex_log = codex / "sessions" / "2024" / "01" / "02" / "rollout.jsonl"
        write_jsonl(
            claude_log,
            {"type": "assistant", "cwd": str(two), "sessionId": claude_id},
            {"type": "user", "message": {"content": "Fix café query"}},
            {"type": "assistant", "message": {"content": "Result contains a body-only needle"}},
        )
        write_jsonl(
            codex_log,
            {"type": "session_meta", "payload": {"cwd": str(one), "id": codex_id}},
            {"type": "event_msg", "payload": {"type": "user_message", "message": "First prompt"}},
        )
        write_jsonl(codex / "session_index.jsonl", {"id": codex_id, "thread_name": "Named conversation"})
        (claude_log.parent / "broken.jsonl").write_text("not JSON")
        for path, stamp in [(codex_log, 1_750_000_000), (claude_log, 1_700_000_000)]:
            os.utime(path, (stamp, stamp))
        with sqlite3.connect(agy / "conversation_summaries.db") as connection:
            connection.execute(
                "CREATE TABLE conversation_summaries (conversation_id, title, preview, last_modified_time, workspace_uris)"
            )
            connection.execute(
                "INSERT INTO conversation_summaries VALUES (?, ?, ?, ?, ?)",
                (agy_id, None, "Fallback summary", "2024-06-01T08:00:00Z", json.dumps([two.as_uri()])),
            )

        resume_args = ["-c", "import os, sys; print(os.getcwd()); print(*sys.argv[1:])", "resume"]
        settings = {}
        for name, kind, config_dir in [
            ("agy", "agy", agy),
            ("claude", "claude", claude),
            ("claude-work", "claude", claude),
            ("codex", "codex", codex),
        ]:
            settings[name] = dict(
                kind=kind, configDir=str(config_dir), program=sys.executable, resumeArgs=resume_args,
            )
        config = root / "agents.json"
        config.write_text(json.dumps(settings))
        bin_dir = root / "bin"
        bin_dir.mkdir()
        concord = bin_dir / "concord"
        concord.write_text(
            f"#!{sys.executable}\n"
            f"print('Active work\\n  Example active v1 {concord_id} now touches: scope:parity')\n"
        )
        concord.chmod(0o755)
        env = os.environ | {
            "PATH": str(bin_dir) + os.pathsep + os.environ["PATH"],
            "RESUME_AGENTS_CONFIG": str(config),
        }
        cases = [
            ["--list"],
            ["--list", "--limit", "2"],
            ["--list", "--agent", "agy"],
            ["--list", "--agent", "claude-work"],
            ["--list", "--cwd", str(one)],
            ["--list", "--cwd", "WORK FOLDER"],
            ["1"],
            ["2"],
            ["3"],
            [codex_id],
            [codex_id[:12].upper()],
            [claude_id],
            [agy_id],
            [concord_id],
            ["scope:parity"],
        ]
        for args in cases:
            results = [
                subprocess.run(command + args, env=env, text=True, capture_output=True, check=True).stdout
                for command in ([sys.executable, legacy], [binary])
            ]
            assert results[0] == results[1], (args, results)
        two.rmdir()
        failure_cases = [[claude_id], ["--list", "--agent", "unknown"]]
        for args in failure_cases:
            for command in ([sys.executable, legacy], [binary]):
                result = subprocess.run(command + args, env=env, text=True, capture_output=True)
                assert result.returncode and not result.stdout, (args, result)
        print(f"{len(cases)} matching CLI outputs and {len(failure_cases)} matching failure cases")


if __name__ == "__main__":
    compare(*sys.argv[1:])
