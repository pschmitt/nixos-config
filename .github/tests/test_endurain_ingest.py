#!/usr/bin/env python3
"""Exercise the ingester against the Endurain v0.22 API contract."""

import os
import subprocess
import tempfile
import unittest
from pathlib import Path

SCRIPT = Path(__file__).resolve().parents[2] / "services" / "endurain-ingest.sh"
FAKE_CURL = r"""#!/usr/bin/env python3
import hashlib, json, os, pathlib, sys
args = sys.argv[1:]
url = args[-1]
out = pathlib.Path(args[args.index('-o') + 1])
state = pathlib.Path(os.environ['FAKE_STATE'])
scenario = os.environ['FAKE_SCENARIO']
with (state / 'calls').open('a') as log:
    log.write(url + '\n')
status = 200
headers = [args[i + 1] for i, a in enumerate(args) if a == '-H']
sent = [pathlib.Path(h[1:]).read_text() if h.startswith('@') else h for h in headers]
assert 'X-API-Key: test-key\n' in sent, 'request without the API key'
if url.endswith('/activities/upload'):
    upload = next(a for a in args if a.startswith('file=@'))
    content = pathlib.Path(upload[6:].split(';')[0]).read_bytes()
    assert 'Idempotency-Key: "%s"' % hashlib.sha256(content).hexdigest() in sent
    if scenario == 'bad-key':
        status, body = 400, {'type': 'urn:endurain:error:idempotency-key-invalid'}
    else:
        status = 202
        body = {'id': '22222222-2222-4222-8222-222222222222'}
elif '/jobs/' in url:
    if scenario == 'invalid':
        body = {'status': 'failed', 'error_code': 'invalid_file'}
    elif scenario == 'failed':
        body = {'status': 'failed', 'error_code': 'processing_failed'}
    else:
        counter = state / 'polls'
        count = int(counter.read_text()) if counter.exists() else 0
        counter.write_text(str(count + 1))
        body = {'status': ['queued', 'running', 'succeeded'][min(count, 2)]}
elif '/activities?' in url:
    body = {'items': [{'start_time': '2026-01-01T12:00:00Z'}] if scenario == 'duplicate' else []}
else:
    raise AssertionError(url)
out.write_text(json.dumps(body))
print(status, end='')
"""


class IngestTest(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.bin = self.root / "bin"
        self.bin.mkdir()
        curl = self.bin / "curl"
        curl.write_text(FAKE_CURL)
        curl.chmod(0o755)
        (self.root / "state").mkdir()
        self.env = dict(
            os.environ,
            PATH=f"{self.bin}:{os.environ['PATH']}",
            FAKE_STATE=str(self.root),
            ENDURAIN_STATE_DIR=str(self.root / "state"),
            ENDURAIN_API_KEY="test-key",
        )

    def run_bash(self, scenario, command):
        env = dict(self.env, FAKE_SCENARIO=scenario)
        return subprocess.run(
            [
                "bash",
                "-euo",
                "pipefail",
                "-c",
                'source "$1"; sleep() { :; }; ' + command,
                "test",
                str(SCRIPT),
            ],
            env=env,
            text=True,
            capture_output=True,
        )

    def test_new_job_states(self):
        result = self.run_bash(
            "ok",
            'poll_upload example.invalid job file "$ENDURAIN_STATE_DIR/marker"; [[ "$upload_outcome" == uploaded ]]',
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertTrue((self.root / "state/marker").exists())
        self.assertEqual((self.root / "polls").read_text(), "3")

    def test_transient_failure_is_not_marked_handled(self):
        result = self.run_bash(
            "failed",
            'poll_upload example.invalid job file "$ENDURAIN_STATE_DIR/marker"; [[ "$upload_outcome" == transient ]]',
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertFalse((self.root / "state/marker").exists())

    def test_full_upload_and_repeat_is_deduplicated(self):
        watch = self.root / "watch"
        watch.mkdir()
        (watch / "activity.fit").write_bytes(b"synthetic activity")
        self.env.update(ENDURAIN_HOST="example.invalid", ENDURAIN_WATCH_DIR=str(watch))
        first = self.run_bash("ok", "main")
        self.assertEqual(first.returncode, 0, first.stderr)
        self.assertIn("uploaded=1", first.stdout)
        calls = (self.root / "calls").read_text()
        self.assertIn("/activities/upload", calls)
        self.assertIn("/jobs/", calls)
        second = self.run_bash("ok", "main")
        self.assertEqual(second.returncode, 0, second.stderr)
        self.assertIn("nothing new", second.stdout)
        self.assertEqual((self.root / "calls").read_text(), calls)

    def test_existing_activity_is_not_uploaded(self):
        watch = self.root / "watch"
        watch.mkdir()
        (watch / "activity.gpx").write_text(
            "<gpx><trkpt><time>2026-01-01T12:01:00Z</time></trkpt></gpx>"
        )
        self.env.update(ENDURAIN_HOST="example.invalid", ENDURAIN_WATCH_DIR=str(watch))
        result = self.run_bash("duplicate", "main")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("duplicate=1", result.stdout)
        self.assertNotIn("/activities/upload", (self.root / "calls").read_text())

    def test_rejected_header_does_not_discard_the_file(self):
        watch = self.root / "watch"
        watch.mkdir()
        (watch / "activity.fit").write_bytes(b"synthetic activity")
        self.env.update(ENDURAIN_HOST="example.invalid", ENDURAIN_WATCH_DIR=str(watch))
        result = self.run_bash("bad-key", "main")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("transient=1", result.stdout)
        self.assertEqual(list((self.root / "state").iterdir()), [])

    def test_small_jump_in_a_run_is_dropped(self):
        def point(second, lat):
            return f'<trkpt lat="{lat}" lon="10"><time>2026-01-01T12:00:{second:02}Z</time></trkpt>'

        # 2 m steps with a single fix 15 m off at the 31st second.
        points = [
            point(i, 50 + i * 0.000018 + (0.000135 if i == 30 else 0))
            for i in range(60)
        ]
        gpx = self.root / "run.gpx"
        gpx.write_text(
            "<gpx><trk><type>running</type><trkseg>"
            + "".join(points)
            + "</trkseg></trk></gpx>"
        )
        out = self.root / "out.gpx"
        script = SCRIPT.with_name("fix-gpx-spikes.py")
        result = subprocess.run(
            ["python3", str(script), str(gpx), str(out)], text=True, capture_output=True
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout.strip(), "1")
        self.assertEqual(out.read_text().count("<trkpt"), 59)


if __name__ == "__main__":
    unittest.main()
