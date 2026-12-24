#!/usr/bin/env python3
"""Merge the bot's package updates once their checks passed.

Hosts install main as root, and the bot's token can write to the branches this
script merges. So nothing on the branch is trusted: the merge result may differ
from main only in version and hash pins of one package, and the checks must come
from GitHub Actions and Circus, not from anyone who can set a commit status.
"""

import json
import os
import re
import subprocess
import tempfile
import time
from pathlib import Path

LABEL = "nix-update-patch"
PREFIX = "chore/nix-update/"
GITHUB_ACTIONS = 15368
CIRCUS = 5854817
BOT = {
    "NAME": "github-actions[bot]",
    "EMAIL": "41898282+github-actions[bot]@users.noreply.github.com",
}
REQUIRED = {
    (GITHUB_ACTIONS, "nix / nixfmt"),
    (GITHUB_ACTIONS, "nix / statix"),
    (GITHUB_ACTIONS, "nix / deadnix"),
    (GITHUB_ACTIONS, "pr-systempackages-diff"),
    # homelab holds the x86_64 packages, aarch64-pkgs the others.
    (CIRCUS, "circus / homelab"),
    (CIRCUS, "circus / aarch64-pkgs"),
}
SHARED_FILES = {
    name: f"pkgs/zsh-tools/{name}.nix"
    for name in (
        "tesmart-cli",
        "kubectl-ksh",
        "kubectl-socks5-proxy",
        "kubectl-watch",
        "netbird-cli",
    )
}

PIN = re.compile(r'(\s*)(version|rev|hash|sha256|[a-z]\w*Hash)(\s*=\s*)"([^"]*)"(;\s*)')
HASH = r"sha256-[A-Za-z0-9+/]{43}=|sha512-[A-Za-z0-9+/]{86}==|[0-9a-z]{52}"
VALUES = {
    "version": r"[0-9A-Za-z][0-9A-Za-z._+-]*",
    "rev": r"[0-9a-f]{40}",
}


def pin_changes(before, after):
    """[(name, old, new)] when only pins changed, else None."""
    old_lines, new_lines = before.split("\n"), after.split("\n")
    if len(old_lines) != len(new_lines):
        return None
    changes = []
    for old_line, new_line in zip(old_lines, new_lines):
        if old_line == new_line:
            continue
        old, new = PIN.fullmatch(old_line), PIN.fullmatch(new_line)
        if not old or not new or old.group(1, 2, 3, 5) != new.group(1, 2, 3, 5):
            return None
        name = new[2]
        if not re.fullmatch(VALUES.get(name, HASH), new[4]):
            return None
        changes.append((name, old[4], new[4]))
    return changes


def ordered_version(version):
    numeric = re.fullmatch(r"\d+(?:\.\d+){0,2}", version)
    date = re.fullmatch(r"(?:0-)?unstable-(\d{4})-(\d{2})-(\d{2})", version)
    if numeric:
        parts = tuple(map(int, version.split(".")))
        return "numeric", parts + (0,) * (3 - len(parts))
    if date:
        return "date", tuple(map(int, date.groups()))
    return None


def version_allowed(source, before, after):
    """Whether the package's policy on main lets this bump merge unreviewed."""
    policy = re.search(r'updatePolicy\.autoMerge\s*=\s*"(patch|all)"', source)
    if re.search(r"\bmaintainers\s*=.*?\bpschmitt\b", source, re.DOTALL):
        policy = "all"
    elif policy:
        policy = policy[1]
    else:
        return False
    if policy == "patch":
        semver = r"(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)"
        old, new = re.fullmatch(semver, before), re.fullmatch(semver, after)
        if not old or not new or old.group(1, 2) != new.group(1, 2):
            return False
        return int(new[3]) > int(old[3])
    old, new = ordered_version(before), ordered_version(after)
    return bool(old and new and old[0] == new[0] and new[1] > old[1])


def checks_state(check_runs, statuses):
    """pass, fail or pending. Statuses can block a merge, never allow it."""
    seen = {}
    for run in check_runs:
        result = run["conclusion"] if run["status"] == "completed" else "pending"
        seen.setdefault((run["app"]["id"], run["name"]), []).append(result)
    states = ["pending" for check in REQUIRED if check not in seen]
    for (app, name), results in seen.items():
        for result in results:
            if result == "pending":
                if app == CIRCUS or (app, name) in REQUIRED:
                    states.append("pending")
            elif result == "success":
                pass
            elif (app, name) in REQUIRED:
                states.append("fail")
            elif app == CIRCUS and result not in ("neutral", "skipped"):
                states.append("fail")
    for status in statuses:
        if status["context"].startswith("circus") and status["state"] != "success":
            states.append("pending" if status["state"] == "pending" else "fail")
    for state in ("fail", "pending"):
        if state in states:
            return state
    return "pass"


def run(*args, **kwargs):
    return subprocess.run(args, check=True, text=True, stdout=subprocess.PIPE, **kwargs)


def git(*args, **kwargs):
    return run("git", *args, **kwargs).stdout.strip()


def gh(*args):
    return json.loads(run("gh", "api", *args).stdout or "null")


def gh_pages(path, key):
    pages = gh("--paginate", "--slurp", f"{path}?per_page=100")
    return [item for page in pages for item in page[key]]


def on_default_branch(source, rev):
    """GitHub serves commits of forks under the upstream name, so a commit pin
    only counts when the upstream's default branch contains it."""
    owners = set(re.findall(r'^\s*owner\s*=\s*"([\w.-]+)";', source, re.M))
    repos = set(re.findall(r'^\s*repo\s*=\s*"([\w.-]+)";', source, re.M))
    if len(owners) != 1 or len(repos) != 1:
        return False
    upstream = f"repos/{owners.pop()}/{repos.pop()}"
    try:
        branch = gh(upstream)["default_branch"]
        return gh(f"{upstream}/compare/{branch}...{rev}")["status"] in (
            "behind",
            "identical",
        )
    except subprocess.CalledProcessError:
        return False


def review(package, main, merged):
    """The version change when `merged` is an acceptable bump, else a reason."""
    allowed = {
        f"pkgs/{package}/default.nix",
        f"pkgs/local/{package}/default.nix",
        f"pkgs/fonts/{package}/default.nix",
        f"pkgs/oci/{package}/default.nix",
        SHARED_FILES.get(package),
    }
    raw = git("diff-tree", "-r", "--raw", "--no-renames", main, merged).splitlines()
    if len(raw) != 1:
        return None, f"changes {len(raw)} files"
    meta, name = raw[0].split("\t", 1)
    modes = meta.lstrip(":").split()
    if name not in allowed or modes[4] != "M" or modes[0] != modes[1]:
        return None, f"changes {name}"
    before, after = (
        run("git", "cat-file", "blob", f"{ref}:{name}").stdout for ref in (main, merged)
    )
    changes = pin_changes(before, after)
    if changes is None:
        return None, "changes more than version and hash pins"
    versions = [change[1:] for change in changes if change[0] == "version"]
    if len(versions) != 1:
        return None, "does not change exactly one version"
    if not version_allowed(before, *versions[0]):
        return None, "is not an update its policy merges unreviewed"
    for kind, _, rev in changes:
        if kind == "rev" and not on_default_branch(after, rev):
            return None, f"pins {rev}, which is not on the upstream default branch"
    return versions[0], None


def merged_tree(main, head):
    """The tree of the merge, or None on a conflict. Checks nothing out."""
    result = subprocess.run(
        ["git", "merge-tree", "--write-tree", main, head],
        text=True,
        stdout=subprocess.PIPE,
    )
    # Other errors can exit with 1 too, but print no tree.
    if result.returncode == 1 and result.stdout:
        return None
    result.check_returncode()
    return result.stdout.strip()


def merge_commit(main, head, tree, title):
    # Runners have no Git identity.
    identity = {
        f"GIT_{role}_{key}": value
        for role in ("AUTHOR", "COMMITTER")
        for key, value in BOT.items()
    }
    return git(
        *("commit-tree", "-p", main, "-p", head, "-m", title, tree),
        env={**os.environ, **identity},
    )


def push(commit, repo):
    with tempfile.TemporaryDirectory() as directory:
        key, hosts = Path(directory, "key"), Path(directory, "known_hosts")
        key.touch(mode=0o600)
        key.write_text(os.environ["MERGE_DEPLOY_KEY"].strip() + "\n")
        hosts.write_text(
            "".join(f"github.com {line}\n" for line in gh("meta")["ssh_keys"])
        )
        ssh = (
            f"ssh -i {key} -o IdentitiesOnly=yes -o BatchMode=yes"
            f" -o StrictHostKeyChecking=yes -o UserKnownHostsFile={hosts}"
        )
        # Not forced: if main moved meanwhile, a later run tries again.
        git(
            "push",
            f"git@github.com:{repo}.git",
            f"{commit}:refs/heads/main",
            env={**os.environ, "GIT_SSH_COMMAND": ssh},
        )


def merge(pr, repo):
    number, head, branch = pr["number"], pr["head"]["sha"], pr["head"]["ref"]
    package = branch.removeprefix(PREFIX)
    commits = f"repos/{repo}/commits/{head}"
    state = checks_state(
        gh_pages(f"{commits}/check-runs", "check_runs"),
        gh_pages(f"{commits}/status", "statuses"),
    )
    if state != "pass":
        return f"checks: {state}"

    git("fetch", "--quiet", "origin", "+refs/heads/main:refs/remotes/origin/main", head)
    main = git("rev-parse", "origin/main")
    tree = merged_tree(main, head)
    if tree is None:
        return "conflicts with main"
    versions, reason = review(package, main, tree)
    if reason:
        return reason

    # The text is ours; the pull request's title is not checked.
    title = f"chore: update {package} from {versions[0]} to {versions[1]} (#{number})"
    commit = merge_commit(main, head, tree, title)
    try:
        push(commit, repo)
    except subprocess.CalledProcessError:
        return "push failed (main moved?); a later run retries"

    # Deleting the branch before GitHub noticed the merge would mark the pull
    # request as closed instead of merged.
    for _ in range(12):
        if gh(f"repos/{repo}/pulls/{number}")["merged"]:
            gh("-X", "DELETE", f"repos/{repo}/git/refs/heads/{branch}")
            break
        time.sleep(5)
    return f"merged as {commit}"


def main():
    repo = os.environ["GITHUB_REPOSITORY"]
    pages = gh(
        "--paginate", "--slurp", f"repos/{repo}/pulls?state=open&base=main&per_page=100"
    )
    for pr in (pr for page in pages for pr in page):
        branch = pr["head"]["ref"]
        if (
            pr["draft"]
            or LABEL not in [label["name"] for label in pr["labels"]]
            or (pr["head"]["repo"] or {}).get("full_name") != repo
            or not re.fullmatch(re.escape(PREFIX) + r"[A-Za-z0-9._+-]+", branch)
        ):
            continue
        print(f"#{pr['number']} {branch}: {merge(pr, repo)}", flush=True)


if __name__ == "__main__":
    main()
