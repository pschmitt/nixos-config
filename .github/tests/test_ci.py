"""Fast regression checks; never invoke Nix or access upstream services."""

import importlib.util
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]


def load(name, path):
    spec = importlib.util.spec_from_file_location(name, ROOT / path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


notes = load("notes", "scripts/nix-update-release-notes.py")
impact = load("impact", ".github/workflows/scripts/pr-impact.py")
merge = load("merge", ".github/workflows/scripts/merge-checked-updates.py")


def lock(rbw_rev="a", rbw_modified=1, nixpkgs_rev="n", rbw_owner="pschmitt"):
    return {
        "version": 7,
        "root": "root",
        "nodes": {
            "root": {
                "inputs": {
                    "rbw": "rbw",
                    "nixpkgs": "nixpkgs",
                    "nixos-config-private": "private",
                }
            },
            "rbw": {
                "original": {"type": "github", "owner": "pschmitt", "repo": "rbw"},
                "locked": {
                    "type": "github",
                    "owner": rbw_owner,
                    "repo": "rbw",
                    "rev": rbw_rev,
                    "lastModified": rbw_modified,
                },
                "inputs": {"nixpkgs": ["nixpkgs"]},
            },
            "nixpkgs": {
                "original": {"type": "github", "owner": "NixOS", "repo": "nixpkgs"},
                "locked": {"type": "github", "rev": nixpkgs_rev},
            },
            "private": {
                "original": {
                    "type": "github",
                    "owner": "pschmitt",
                    "repo": "nixos-config-private",
                },
                "locked": {"type": "github", "rev": "p"},
            },
        },
    }


class ReportTests(unittest.TestCase):
    def test_impact_summary_highlights_kernels_and_counts_hosts(self):
        old = {
            "packages": [{"name": "foo", "scope": "system", "version": "1"}],
            "kernel": {"version": "6", "modDirVersion": "6"},
            "containers": {},
        }
        new = {
            "packages": [{"name": "foo", "scope": "system", "version": "2"}],
            "kernel": {"version": "7", "modDirVersion": "7"},
            "containers": {},
        }
        other = {
            **new,
            "packages": new["packages"]
            + [{"name": "bar", "scope": "system", "version": "1"}],
        }
        targets = ["nixos:a", "nixos:b", "nixos:c"]
        result = impact.render(
            "base",
            "head",
            targets,
            {"nixos:a": (old, new), "nixos:b": (old, other), "nixos:c": (old, old)},
            {},
            80,
            "",
        )
        summary = result.split("<details>")[0]
        self.assertIn("> [!WARNING]", summary)
        self.assertIn("🐧 **Kernel changes:**", summary)
        self.assertIn("<code>6</code> → <code>7</code> (x2)", summary)
        self.assertIn("| <code>foo</code> | <code>1</code> → <code>2</code> |", summary)
        self.assertIn("| <code>bar</code> | + <code>1</code> |", summary)
        self.assertIn("2 changed · 1 unchanged · 0 failed", summary)
        self.assertIn("### Details by configuration", result)
        self.assertIn("- Kernel: 6\n+ Kernel: 7", result)
        self.assertNotIn("—", result)
        self.assertNotIn("<del>", result)
        self.assertIn("---\n\n*Covers package names/versions", result)
        self.assertIn("transitive dependencies are not shown.*", result)

    def test_impact_summary_bounds_output_and_escapes_markup(self):
        groups = {(f"~ pkg{number}<x>: 1 → 2",): ["nixos:a"] for number in range(20)}
        summary = "\n".join(impact.summarize_changes(groups))
        self.assertIn("&lt;x&gt;", summary)
        self.assertIn("*5 more distinct changes in the full report.*", summary)
        self.assertEqual(summary.count("<code>"), 45)

    def test_kernel_alert_uses_compact_consecutive_lines(self):
        groups = {
            ("Kernel: 6 → 7",): ["nixos:a"],
            ("Kernel: 8 → 9",): ["nixos:b"],
        }
        report = "\n".join(impact.summarize_changes(groups))
        self.assertIn("> 🐧 **Kernel changes:**\n> <code>6</code>", report)
        self.assertIn("(<code>nixos:a</code>)\n> <code>8</code>", report)
        self.assertNotIn("<br>", report)

    def test_summary_escapes_table_delimiters_and_only_warns_on_kernels(self):
        summary = "\n".join(
            impact.summarize_changes({("~ foo|bar: 1 → 2",): ["nixos:a|b"]})
        )
        self.assertIn("foo&#124;bar", summary)
        self.assertNotIn("[!WARNING]", summary)

    def test_summary_marks_all_only_when_every_configuration_is_affected(self):
        shared = {("Kernel: 1 → 2",): ["nixos:a", "nixos:b"]}
        self.assertIn(
            "**ALL**",
            "\n".join(
                impact.summarize_changes(shared, all_targets={"nixos:a", "nixos:b"})
            ),
        )
        self.assertNotIn(
            "**ALL**",
            "\n".join(
                impact.summarize_changes(
                    shared, all_targets={"nixos:a", "nixos:b", "nixos:c"}
                )
            ),
        )
        self.assertIn(
            "x2",
            "\n".join(
                impact.summarize_changes(
                    shared, all_targets={"nixos:a", "nixos:b", "nixos:c"}
                )
            ),
        )
        self.assertIn(
            "nixos:a",
            "\n".join(
                impact.summarize_changes(
                    {("Kernel: 1 → 2",): ["nixos:a"]}, all_targets={"nixos:a"}
                )
            ),
        )

    def test_summary_does_not_call_skipped_hosts_all(self):
        before = {"packages": [], "kernel": None, "containers": {}}
        after = {
            "packages": [],
            "kernel": {"version": "1", "modDirVersion": "1"},
            "containers": {},
        }
        targets = ["nixos:a", "nixos:b"]
        results = {target: (before, after) for target in targets}
        report = impact.render(
            "base", "head", targets, results, {}, 80, "", unreachable=["nixos:c"]
        )
        self.assertIn("x2", report)
        self.assertNotIn("**ALL**", report)

    def test_summary_pairs_unambiguous_dated_packages(self):
        old = "- rust-nightly-2026-10-01 [home] (unversioned)"
        new = "+ rust-nightly-2026-11-01 [home] (unversioned)"
        report = "\n".join(
            impact.summarize_changes({(old, new): ["nixos:a", "nixos:b"]})
        )
        self.assertIn(
            "| <code>rust-nightly [home]</code> | <code>2026-10-01</code> → <code>2026-11-01</code> |",
            report,
        )
        self.assertNotIn("(unversioned)", report)

    def test_summary_keeps_ambiguous_dated_packages_separate(self):
        old = "- rust-nightly-2026-10-01 [home] (unversioned)"
        new = "+ rust-nightly-2026-11-01 [home] (unversioned)"
        extra = "+ rust-nightly-2026-12-01 [home] (unversioned)"
        report = "\n".join(impact.summarize_changes({(old, new, extra): ["nixos:a"]}))
        self.assertIn("rust-nightly-2026-10-01 [home]", report)
        self.assertIn("rust-nightly-2026-11-01 [home]", report)
        self.assertIn("rust-nightly-2026-12-01 [home]", report)

    def test_table_separates_added_and_removed_versions(self):
        groups = {
            ("- old-package 1", "+ new-package 2"): ["nixos:a"],
        }
        report = "\n".join(impact.summarize_changes(groups))
        self.assertIn(
            "| <code>old-package</code> | - <code>1</code> |",
            report,
        )
        self.assertIn(
            "| <code>new-package</code> | + <code>2</code> |",
            report,
        )

    def test_other_changes_are_sorted_by_name(self):
        groups = {
            ("~ zebra: 1 → 2", "~ Alpha: 1 → 2"): ["nixos:a", "nixos:b"],
            ("~ beta: 1 → 2",): ["nixos:c"],
        }
        report = "\n".join(impact.summarize_changes(groups))
        self.assertLess(
            report.index("<code>Alpha</code>"), report.index("<code>beta</code>")
        )
        self.assertLess(
            report.index("<code>beta</code>"), report.index("<code>zebra</code>")
        )
        self.assertNotIn("| Hosts |", report)

    def test_summary_retains_widespread_changes_when_limited(self):
        groups = {(f"~ app{number:02}: 1 → 2",): ["nixos:a"] for number in range(20)}
        groups[("~ xfsprogs: 1 → 2",)] = ["nixos:a", "nixos:b"]
        report = "\n".join(impact.summarize_changes(groups))
        self.assertIn("<code>xfsprogs</code>", report)
        self.assertLess(
            report.index("<code>app00</code>"), report.index("<code>xfsprogs</code>")
        )
        self.assertIn("*6 more distinct changes in the full report.*", report)

    def test_oversized_impact_report_keeps_summary(self):
        before = {
            "packages": [],
            "kernel": {"version": "6", "modDirVersion": "6"},
            "containers": {},
        }
        after = {
            "packages": [
                {"scope": "system", "name": f"pkg-{i}-" + "x" * 800, "version": "1"}
                for i in range(100)
            ],
            "kernel": {"version": "7", "modDirVersion": "7"},
            "containers": {},
        }
        report = impact.render(
            "base",
            "head",
            ["nixos:a"],
            {"nixos:a": (before, after)},
            {},
            100,
            "https://example.org/run",
        )
        self.assertIn("### TL;DR", report)
        self.assertIn("<code>6</code> → <code>7</code>", report)
        self.assertIn("Report exceeds the comment limit", report)
        self.assertLess(len(report.encode()), 58000)

    def test_impact_summary_without_changes_does_not_hide_failures(self):
        snapshot = {"packages": [], "kernel": None, "containers": {}}
        report = impact.render(
            "base",
            "head",
            ["nixos:a", "nixos:b"],
            {"nixos:a": (snapshot, snapshot)},
            {"nixos:b": ["head"]},
            80,
            "",
        )
        self.assertIn(
            "No detected changes in successfully evaluated configurations", report
        )
        self.assertIn("`nixos:b`: head evaluation failed", report)

    def test_shared_change_takes_precedence_over_host_only(self):
        targets = {"nixos:fnuc": "fnuc", "nixos:rofl-10": "rofl-10"}
        self.assertEqual(
            impact.select_targets(
                targets, ["hosts/fnuc/default.nix", "modules/a.nix"], [], False
            ),
            sorted(targets),
        )

    def test_release_notes_normalize_links_and_line_endings(self):
        result = notes.normalize_notes(
            "## Changes\r\n[Docs](docs/guide.md)",
            "owner/repo",
            "v1.2.3",
            "https://github.com/owner/repo/releases/tag/v1.2.3",
        )
        self.assertNotIn("\r", result)
        self.assertIn("https://github.com/owner/repo/blob/v1.2.3/docs/guide.md", result)

    def test_release_notes_close_unterminated_fence(self):
        result = notes.normalize_notes(
            "```sh\necho hello", "owner/repo", "v1", "https://example.org"
        )
        self.assertTrue(result.rstrip().endswith("```"))


class OwnInputsTests(unittest.TestCase):
    def test_own_input_moving_forward_is_accepted(self):
        self.assertTrue(merge.only_own_inputs_changed(lock(), lock("b", 2)))

    def test_unchanged_lock_is_rejected(self):
        self.assertFalse(merge.only_own_inputs_changed(lock(), lock()))

    def test_third_party_change_is_rejected(self):
        head = lock("b", 2, nixpkgs_rev="m")
        self.assertFalse(merge.only_own_inputs_changed(lock(), head))

    def test_downgrade_is_rejected(self):
        self.assertFalse(merge.only_own_inputs_changed(lock("b", 2), lock("a", 1)))

    def test_other_owner_is_rejected(self):
        head = lock("b", 2, rbw_owner="someone")
        self.assertFalse(merge.only_own_inputs_changed(lock(), head))

    def test_private_input_is_rejected(self):
        head = lock("b", 2)
        head["nodes"]["private"]["locked"]["rev"] = "q"
        self.assertFalse(merge.only_own_inputs_changed(lock(), head))

    def test_new_sub_input_of_own_input_is_accepted(self):
        head = lock("b", 2)
        head["nodes"]["rbw"]["inputs"]["crane"] = "crane"
        head["nodes"]["crane"] = {"original": {}, "locked": {"rev": "c"}}
        self.assertTrue(merge.only_own_inputs_changed(lock(), head))

    def test_redirected_follows_is_rejected(self):
        head = lock("b", 2)
        head["nodes"]["root"]["inputs"]["nixpkgs"] = ["rbw", "nixpkgs"]
        self.assertFalse(merge.only_own_inputs_changed(lock(), head))


if __name__ == "__main__":
    unittest.main()
