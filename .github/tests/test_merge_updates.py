"""What the merge job may let into main without a review."""

import importlib.util
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
spec = importlib.util.spec_from_file_location(
    "merge", ROOT / ".github/workflows/scripts/merge-checked-updates.py"
)
merge = importlib.util.module_from_spec(spec)
spec.loader.exec_module(merge)

HASHES = ["sha256-" + letter * 43 + "=" for letter in "AB"]
SOURCE = f"""{{ lib }}:
{{
  pname = "a";
  version = "1.2.3";
  src = fetchFromGitHub {{
    owner = "o";
    hash = "{HASHES[0]}";
  }};
  npmDepsHash = "{HASHES[0]}";
  postInstall = "true";
  passthru.updatePolicy.autoMerge = "patch";
}}
"""


def checks(**overrides):
    runs = [
        {
            "app": {"id": app},
            "name": name,
            "status": "completed",
            "conclusion": overrides.get(name, "success"),
        }
        for app, name in merge.REQUIRED
    ]
    return runs


class PinTests(unittest.TestCase):
    def changed(self, *replacements):
        after = SOURCE
        for old, new in replacements:
            self.assertIn(old, after)
            after = after.replace(old, new, 1)
        return merge.pin_changes(SOURCE, after)

    def test_version_and_hashes_are_pins(self):
        changes = self.changed(
            ("1.2.3", "1.2.4"),
            (f'npmDepsHash = "{HASHES[0]}"', f'npmDepsHash = "{HASHES[1]}"'),
        )
        self.assertEqual(
            changes,
            [("version", "1.2.3", "1.2.4"), ("npmDepsHash", HASHES[0], HASHES[1])],
        )

    def test_anything_else_is_refused(self):
        for old, new in [
            ('owner = "o"', 'owner = "evil"'),
            ('postInstall = "true"', 'postInstall = "curl evil"'),
            ('version = "1.2.3";', 'version = "1.2.4"; postPatch = "x";'),
            ('version = "1.2.3";', 'version = "1.2.4";\n  postPatch = "x";'),
            ('version = "1.2.3"', 'version = "1.2.4${builtins.storeDir}"'),
            ('version = "1.2.3"', 'version = "../../evil"'),
            (f'hash = "{HASHES[0]}"', 'hash = ""'),
            ('  version = "1.2.3"', '  rev = "1.2.3"'),
        ]:
            with self.subTest(new=new):
                self.assertIsNone(self.changed((old, new)))

    def test_policy(self):
        self.assertTrue(merge.version_allowed(SOURCE, "1.2.3", "1.2.4"))
        self.assertFalse(merge.version_allowed(SOURCE, "1.2.3", "1.3.0"))
        self.assertFalse(merge.version_allowed(SOURCE, "1.2.3", "1.2.2"))
        self.assertFalse(merge.version_allowed("", "1.2.3", "1.2.4"))
        everything = SOURCE.replace('"patch"', '"all"')
        self.assertTrue(merge.version_allowed(everything, "1.2.3", "2.0.0"))
        self.assertFalse(merge.version_allowed(everything, "2.0.0", "1.9.9"))


class CheckTests(unittest.TestCase):
    def test_all_required_checks(self):
        self.assertEqual(merge.checks_state(checks(), []), "pass")
        self.assertEqual(merge.checks_state(checks()[1:], []), "pending")
        failed = checks(**{"circus / homelab": "failure"})
        self.assertEqual(merge.checks_state(failed, []), "fail")

    def test_a_required_name_from_another_app_does_not_count(self):
        runs = checks()
        for run in runs:
            if run["name"] == "circus / homelab":
                run["app"]["id"] = 1
        self.assertEqual(merge.checks_state(runs, []), "pending")

    def test_statuses_only_block(self):
        good = {"context": "circus / homelab", "state": "success"}
        bad = {"context": "circus/packages.x86_64-linux.a", "state": "failure"}
        self.assertEqual(merge.checks_state(checks()[1:], [good]), "pending")
        self.assertEqual(merge.checks_state(checks(), [bad]), "fail")

    def test_other_circus_results_must_not_fail(self):
        extra = {"app": {"id": merge.CIRCUS}, "name": "circus / android"}
        for conclusion, state in [("failure", "fail"), ("skipped", "pass")]:
            run = {**extra, "status": "completed", "conclusion": conclusion}
            self.assertEqual(merge.checks_state([*checks(), run], []), state)


if __name__ == "__main__":
    unittest.main()
