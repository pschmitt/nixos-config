"""Pick a Kubernetes context or an OpenStack cloud in a TUI (for `kc`, `osp`).

  ctxpick MODE pick [QUERY]     pick one in a TUI, print its name
  ctxpick MODE preview NAME     what is in one (cached)
  ctxpick MODE list             the names, one per line: NAME<TAB>GROUP
  ctxpick MODE warm             fetch every entry whose cache is stale

MODE is kubernetes (k8s, kube) or openstack (os). What an entry holds
(nodes and broken pods of a cluster; servers, DNS zones and buckets of a
cloud) is cached for --max-age seconds, so a preview is instant once `warm`
(which `pick` starts in the background) has run.
"""

import argparse
import concurrent.futures as cf
import json
import os
import pathlib
import re
import subprocess
import sys
import threading
import time

MAX_AGE = 600

# The look of the other TUIs (rworker, browser-daemon, resume): the terminal's
# own palette, cyan accent, a gray selection bar, and a key
# bar of cyan keys with dim descriptions.
# The palette of resume (tmux-harness): a dark slate base, panels a shade
# lighter, violet for what is in charge, mint for counts, gold for warnings.
BASE = "#13161f"
PANEL = "#1a1e2b"
PICK = "#343950"
TEXT = "#dce2f5"
DIM = "#919bb7"
BORDER = "#414965"
VIOLET = "#bea4fa"
MINT = "#9ce0bf"
GOLD = "#fad998"
ACCENT = VIOLET
SELECTED = PICK
# Below this, preview rows take two lines: the name, then the rest.
STACK = 60
# Below these, the panels stack (NARROW columns) and lose spare rows (SHORT).
NARROW = 110
SHORT = 24
# Phones and tiny windows keep the boxes, with less around them: below PHONE
# columns no padding, below TINY rows the filter box shrinks to its line.
PHONE = 60
TINY = 16
# The other tool's mark: a cluster for openstack, a cloud for kubernetes.
LINK = "#f5a5d0"
# One per group, in config order (cyan and magenta are taken).
GROUP_COLORS = ("blue", "green", "yellow", "red", "bright_blue", "bright_green")


# ------------------------------------------------------------------ helpers


def ago(seconds):
    seconds = int(seconds)
    if seconds < 60:
        return "just now"
    if seconds < 3600:
        return f"{seconds // 60}m ago"
    return f"{seconds // 3600}h ago"


def duration(seconds):
    """An age as kubectl shows it: 45s, 12m, 5h, 3d, 2y."""
    seconds = max(0, int(seconds))
    for unit, length, limit in (("s", 1, 60), ("m", 60, 3600), ("h", 3600, 48 * 3600), ("d", 86400, 365 * 86400)):
        if seconds < limit:
            return f"{seconds // length}{unit}"
    return f"{seconds // (365 * 86400)}y"


def timestamp(value):
    """Seconds since the epoch of an RFC 3339 time (Kubernetes'), or None."""
    import datetime

    try:
        return datetime.datetime.fromisoformat(value.replace("Z", "+00:00")).timestamp()
    except (AttributeError, ValueError):
        return None


def size(n):
    if n is None:
        return ""
    for unit in ("B", "KiB", "MiB", "GiB", "TiB"):
        if n < 1024 or unit == "TiB":
            return f"{n:.0f} {unit}" if unit == "B" else f"{n:.1f} {unit}"
        n /= 1024
    return ""


def short_error(error):
    text = str(error).strip().splitlines()
    text = text[0] if text else type(error).__name__
    if "not present in the service catalog" in text:
        return "not offered by this cloud"
    return text[:120]


def typos(a, b, limit):
    """The edits between A and B (a swap of two neighbours is one), or
    LIMIT + 1 as soon as there are more than LIMIT."""
    if abs(len(a) - len(b)) > limit:
        return limit + 1
    prev2, prev = None, list(range(len(b) + 1))
    for i, x in enumerate(a, 1):
        row = [i] + [0] * len(b)
        for j, y in enumerate(b, 1):
            row[j] = min(prev[j] + 1, row[j - 1] + 1, prev[j - 1] + (x != y))
            if i > 1 and j > 1 and x == b[j - 2] and a[i - 2] == y:
                row[j] = min(row[j], prev2[j - 2] + 1)
        if min(row) > limit:
            return limit + 1
        prev2, prev = prev, row
    return prev[-1]


def match_word(word, text):
    """How well WORD matches TEXT (both lower case), as (score, spans), or
    None. Like fzf, and then some: a substring is best (more at the start of
    a word), then the letters in order with gaps (fzf's fuzzy match), then a
    word of TEXT within one or two typos of WORD (rnacher: rancher), which
    ranks above letters with gaps."""
    start = text.find(word)
    if start >= 0:
        at_word = start == 0 or not text[start - 1].isalnum()
        return 100 + 10 * at_word, [(start, start + len(word))]
    # The letters in order: the shortest window that has them, as fzf.
    best = None
    for first in (i for i, c in enumerate(text) if c == word[0]):
        positions, at = [first], first + 1
        for c in word[1:]:
            at = text.find(c, at)
            if at < 0:
                break
            positions.append(at)
            at += 1
        else:
            if best is None or positions[-1] - positions[0] < best[-1] - best[0]:
                best = positions
    # Only a compact one: letters strewn over a long name match anything.
    if best is not None and len(word) > 1 and best[-1] - best[0] + 1 <= 2 * len(word) + 2:
        gaps = best[-1] - best[0] + 1 - len(word)
        return 60 - 5 * gaps, [(i, i + 1) for i in best]
    # A typo or two, in a word of TEXT (or its start, for a prefix).
    limit = 2 if len(word) >= 8 else 1 if len(word) >= 4 else 0
    if limit:
        for token in re.finditer(r"[a-z0-9]+", text):
            for size in sorted({len(token[0]), *range(len(word) - limit, len(word) + limit + 1)}):
                part = token[0][:size]
                if size < 1 or size > len(token[0]):
                    continue
                edits = typos(word, part, limit)
                if edits <= limit:
                    # A word with a typo beats letters with gaps.
                    return 50 - 15 * edits, [(token.start(), token.start() + size)]
    return None


def match(query, name, extra=""):
    """(score, spans of NAME) for QUERY, or None when a word matches neither
    NAME nor EXTRA (a group, a stage, ...). Higher scores are better."""
    score, spans = 0, []
    lower, extra = name.lower(), extra.lower()
    for word in query.lower().split():
        found = match_word(word, lower)
        if found is None:
            found = match_word(word, extra)
            if found is None:
                return None
            score += found[0] // 2
            continue
        score += found[0]
        spans += found[1]
    return score, spans


def matches(query, name, extra=""):
    """The spans of NAME that the words of QUERY match exactly, or None when
    a word is in neither NAME nor EXTRA (a group, say)."""
    spans = []
    lower, extra = name.lower(), extra.lower()
    for word in query.lower().split():
        start = lower.find(word)
        if start >= 0:
            spans.append((start, start + len(word)))
        elif word not in extra:
            return None
    return spans


def k8s_key(context):
    """What a context is called without decoration: "<icon> site (direct)"
    -> "site", "name-admin@name" -> "name"."""
    key = re.sub(r"^[^\w]+", "", context or "")
    key = re.sub(r"\s*\(.*\)\s*$", "", key).strip()
    if "@" in key:
        key = key.rsplit("@", 1)[1]
    return key


def related(cloud, key):
    """Whether the OpenStack CLOUD belongs to the Kubernetes cluster KEY."""
    return bool(cloud and key) and (cloud == key or cloud.endswith("-" + key))


def heading(out, title, items, color):
    """A section title with its count; False when there is nothing below."""
    out.append(f"\n{title}", style=f"bold {color}")
    if isinstance(items, dict):
        out.append("\n")
        out.append(f"  unavailable: {items.get('error')}\n", style="italic bright_black")
        return False
    out.append(f" {len(items)}\n", style="bright_black")
    if not items:
        out.append("  none\n", style="italic bright_black")
        return False
    return True


def stacked(out, style, name, width, details):
    """A row for a narrow preview (a phone): the name on a line of its own,
    the other columns below it as "a · b · c". DETAILS are (text, style)."""
    out.append("  ● ", style=style)
    out.append(f"{cut(name, width - 4)}\n")
    # The details wrap between items, not within one.
    used = None
    for text, detail_style in details:
        if not text:
            continue
        text = cut(str(text), width - 4)
        if used is None or used + 3 + len(text) > width:
            if used is not None:
                out.append("\n")
            out.append("    ")
            used = 4
        else:
            out.append(" · ", style="bright_black")
            used += 3
        out.append(text, style=detail_style)
        used += len(text)
    out.append("\n")


def cut(text, width):
    text = text or ""
    return text if len(text) <= width else text[: width - 1] + "…"


def cut_middle(text, width):
    """TEXT cut in the middle: node names share their cluster's prefix and
    differ at the end, so both ends stay."""
    text = text or ""
    if len(text) <= width:
        return text
    if width < 2:
        return text[:width]
    tail = (width - 1) // 2
    return text[: width - 1 - tail] + "…" + (text[-tail:] if tail else "")


# Node roles as a preview shows them: a Nerd Font icon each (Material
# Design), the name of a role without one. Several names mean the same role.
ROLE_ICONS = {
    "control-plane": "\U000f01a5",  # md-crown
    "controlplane": "\U000f01a5",
    "master": "\U000f01a5",
    "etcd": "\U000f01bc",  # md-database
    "worker": "\U000f05b5",  # md-account_hard_hat
    "compute": "\U000f05b5",
    "storage-controller": "\U000f02ca",  # md-harddisk
    "storage": "\U000f02ca",
    "loadbalancer": "\U000f05d1",  # md-scale_balance
    "lb": "\U000f05d1",
    "infrastructure": "\U000f05b7",  # md-wrench
    "infra": "\U000f05b7",
    "ingress": "\U000f01e7",  # md-earth
    "edge": "\U000f01e7",
}
ROLES_W = 16
WARNING = "\U000f0026"  # md-alert


def short_roles(roles):
    icons = []
    for role in (roles or "").split(","):
        icon = ROLE_ICONS.get(role, role)
        if icon and icon not in icons:
            icons.append(icon)
    return cut(" ".join(icons), ROLES_W)


CONTROL_ROLES = {"control-plane", "controlplane", "master", "etcd"}


def node_rank(node):
    """Control plane nodes first, then the others, each by name."""
    roles = set((node.get("roles") or "").split(","))
    return (0 if roles & CONTROL_ROLES else 1, node["name"])


def quantity(value):
    """16303476Ki as 15.5 GiB; CPUs and counts as they are."""
    m = re.fullmatch(r"(\d+)(Ki|Mi|Gi|Ti)", value or "")
    if not m:
        return value
    size = int(m.group(1)) * 1024 ** ("KMGT".index(m.group(2)[0]) + 1)
    return f"{size / 1024 ** 3:.1f} GiB"


def info_text():
    """(Text, field): a dialog body and how to add a "key  value" line."""
    from rich.text import Text

    out = Text(no_wrap=False)

    def field(key, value, style=""):
        if value not in (None, "", [], {}):
            out.append(f"{key:<11}", style="bright_black")
            out.append(f"{value}\n", style=style)
    return out, field


def server_rank(server):
    """Active servers first, then the others, each by name."""
    return (server.get("status") != "ACTIVE", server.get("name") or "")


def version_core(version):
    """v1.24.17 of v1.24.17+rke2r1, to compare a kubelet with the API."""
    m = re.match(r"v?(\d+\.\d+\.\d+)", version or "")
    return m.group(1) if m else version


# ---------------------------------------------------------------- providers


class Provider:
    mode = ""
    noun = ""

    def __init__(self, group_order=()):
        self.entries = self.load()
        groups = list(dict.fromkeys(self.group(n) for n in self.entries))
        wanted = [g for g in group_order if g in groups]
        groups = wanted + [g for g in groups if g not in wanted]
        self.order = {g: i for i, g in enumerate(groups)}
        self.names = sorted(self.entries, key=lambda n: (self.order[self.group(n)], self.sort_key(n)))
        self.group_color = {g: GROUP_COLORS[i % len(GROUP_COLORS)] for g, i in self.order.items()}

    # What a provider defines.
    def load(self):
        """{name: conf}, in config order."""
        raise NotImplementedError

    def group(self, name):
        raise NotImplementedError

    def sort_key(self, name):
        return name

    def keywords(self, name):
        """What the filter matches besides NAME: its group by default."""
        return self.group(name)

    def facets(self, name):
        """{facet: value} of NAME, for the facet dialog (^t); None when it
        has none. In display order."""
        return {"group": self.group(name)}

    def current(self):
        raise NotImplementedError

    def describe(self, name):
        """A few words about NAME, for shell completion."""
        return self.keywords(name)

    def row_info(self, line):
        """(title, rich Text) about what is on preview line LINE (a node...),
        for a double click; None when there is nothing more to say."""
        return None

    def link(self):
        """(icon, the other tool's current entry, the names related to it)."""
        return None, None, []

    def link_exact(self, name, other):
        """Whether NAME is exactly the one OTHER (the other tool's current
        entry) names, not only related to it."""
        return False

    def fetch(self, name):
        raise NotImplementedError

    def auto_fetch(self, name):
        """Whether NAME may be fetched without being asked (no login)."""
        return True

    def label(self, name, style):
        """The list row of NAME (without its marker), as textual Content."""
        from textual.content import Content

        return Content.styled(name, style) if style else Content(name)

    def preview(self, name, data, width):
        raise NotImplementedError

    # Shared: the cache.
    def cache_dir(self):
        base = os.environ.get("XDG_CACHE_HOME") or os.path.expanduser("~/.cache")
        path = pathlib.Path(base) / "ctxpick" / self.mode
        path.mkdir(mode=0o700, parents=True, exist_ok=True)
        return path

    def cache_file(self, name):
        return self.cache_dir() / (re.sub(r"[^A-Za-z0-9._@-]", "_", name) + ".json")

    def cached(self, name, max_age):
        try:
            data = json.loads(self.cache_file(name).read_text())
        except (OSError, ValueError):
            return None
        if data.get("name") != name or time.time() - data.get("fetched", 0) > max_age:
            return None
        return data

    def store(self, data):
        path = self.cache_file(data["name"])
        # Per process: the picker and a background warm may write the same.
        tmp = path.with_suffix(f".{os.getpid()}.tmp")
        fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
        with os.fdopen(fd, "w") as f:
            json.dump(data, f)
        tmp.replace(path)

    def refresh(self, name):
        data = self.fetch(name)
        data.update(name=name, fetched=time.time())
        self.store(data)
        return data

    def header(self, out, name, details, extra=None, data=None, width=0):
        """The preview's first lines: NAME, the colored DETAILS (text, style)
        pairs, the dim EXTRA (an endpoint) and the age of DATA. EXTRA and the
        age go to the right of the first two lines when WIDTH leaves room,
        on lines of their own when it does not."""
        from rich.text import Text

        top = Text(name, style=f"bold {ACCENT}")
        second = Text()
        for text, style in details:
            if not text:
                continue
            if second:
                second.append(" · ", style="bright_black")
            second.append(str(text), style=style)
        rights = [
            Text(str(extra), style="bright_black") if extra else None,
            Text(f"updated {ago(time.time() - data['fetched'])}", style="italic bright_black") if data else None,
        ]
        below = []
        for line, right in zip((top, second), rights):
            if right is not None:
                gap = width - line.cell_len - right.cell_len
                if gap >= 2:
                    line.append(" " * gap)
                    line.append_text(right)
                else:
                    below.append(right)
            out.append_text(line)
            out.append("\n")
        for right in below:
            out.append_text(right)
            out.append("\n")


class OpenStack(Provider):
    mode = "openstack"
    noun = "Clouds"
    STATUS = {
        "ACTIVE": "green",
        "SHUTOFF": "bright_black",
        "ERROR": "bold red",
        "PAUSED": "yellow",
        "SUSPENDED": "yellow",
    }

    @staticmethod
    def wlc_dir():
        """Where the clouds.yaml of a workload cluster goes once fetched:
        the runtime directory (memory, 0700, gone at logout)."""
        base = os.environ.get("XDG_RUNTIME_DIR") or os.path.expanduser("~/.cache")
        return pathlib.Path(base) / "ctxpick" / "wlc"

    def wlc_file(self, name):
        return self.wlc_dir() / f"{name}.yaml"

    def load(self):
        import yaml

        # Not a workload cluster's file osp pointed OS_CLIENT_CONFIG_FILE at.
        path = os.environ.get("OS_CLIENT_CONFIG_FILE") or ""
        if not path or pathlib.Path(path).parent == self.wlc_dir():
            path = os.path.expanduser("~/.config/openstack/clouds.yaml")
        with open(path) as f:
            entries = {n: c or {} for n, c in ((yaml.safe_load(f) or {}).get("clouds") or {}).items()}
        entries.update({n: c for n, c in self.workload_clouds().items() if n not in entries})
        return entries

    @staticmethod
    def workload_clouds():
        """A cloud per workload cluster of the kubeconfigs (their source
        extension, set by the kubeconfig collector): its credentials are in
        <cluster>-cloud-config on the management cluster, fetched when osp
        switches to it (ctxpick openstack credentials)."""
        try:
            out = subprocess.run(["kubectl", "config", "view", "-o", "json"],
                                 capture_output=True, text=True, timeout=10, check=True).stdout
        except (OSError, subprocess.SubprocessError):
            return {}
        clouds = {}
        for c in json.loads(out or "{}").get("contexts") or []:
            ext = {e.get("name"): e.get("extension") or {} for e in (c.get("context") or {}).get("extensions") or []}
            src, team = ext.get("pschmitt.dev/source") or {}, ext.get("cks.wiit-cloud.io/cluster") or {}
            cluster = src.get("clusterName")
            if src.get("source") != "wlc" or not cluster or not src.get("managementContext"):
                continue
            clouds[f"wlc-{cluster}"] = {
                "group": "wlc",
                "region_name": team.get("region"),
                "auth": {"project_name": cluster},
                "wlc": {
                    "management": src["managementContext"],
                    "namespace": f"{src.get('projectShortcut') or 'wlc'}-{src.get('workloadClusterObject')}",
                    "secret": f"{cluster}-cloud-config",
                    "context": c.get("name"),
                },
            }
        return clouds

    def credentials(self, name, refresh=False):
        """The clouds.yaml of workload cluster NAME, fetched from its
        management cluster (secret <cluster>-cloud-config, CAPO's identity)
        with the cloud renamed to NAME; its path. Nothing is printed."""
        import base64
        import yaml

        wlc = self.entries[name]["wlc"]
        target = self.wlc_file(name)
        if target.exists() and not refresh:
            return target
        contexts = subprocess.run(["kubectl", "config", "get-contexts", "-o", "name"],
                                  capture_output=True, text=True, timeout=10, check=True).stdout.split("\n")
        management = next((c for c in contexts if re.sub(r"^[^\w]+", "", c).strip() == wlc["management"]), None)
        if not management:
            raise ValueError(f"no kubeconfig context for the management cluster {wlc['management']}")
        out = subprocess.run(
            ["kubectl", "--context", management, "--request-timeout=20s", "--namespace", wlc["namespace"],
             "get", "secret", wlc["secret"], "-o", "json"],
            capture_output=True, text=True, timeout=120, check=False,
        )
        if out.returncode:
            raise ValueError(f"cannot read {wlc['secret']} on {wlc['management']}: {short_error(out.stderr)}")
        data = json.loads(out.stdout).get("data") or {}
        clouds = (yaml.safe_load(base64.b64decode(data.get("clouds.yaml") or "")) or {}).get("clouds") or {}
        if len(clouds) != 1:
            raise ValueError(f"{wlc['secret']} has {len(clouds)} clouds, not one")
        cloud = next(iter(clouds.values()))
        directory = self.wlc_dir()
        directory.mkdir(mode=0o700, parents=True, exist_ok=True)
        os.chmod(directory, 0o700)
        if data.get("cacert"):
            pem = base64.b64decode(data["cacert"])
            # CAPO's cacert is base64 once more (LS0t... is "---").
            if pem.startswith(b"LS0t"):
                pem = base64.b64decode(pem)
            if b"BEGIN CERTIFICATE" in pem:
                cacert = directory / f"{name}.crt"
                cacert.write_bytes(pem)
                cloud["cacert"] = str(cacert)
        temporary = directory / f".{name}.yaml.tmp"
        fd = os.open(temporary, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
        with os.fdopen(fd, "w") as f:
            yaml.safe_dump({"clouds": {name: cloud}}, f)
        os.replace(temporary, target)
        return target

    def group(self, name):
        conf = self.entries[name]
        group = conf.get("group") or ((conf.get("auth") or {}).get("user_domain_name") or "").lower()
        return str(group or "other")

    def site(self, name):
        """The OpenStack installation a cloud signs in to, from its identity
        endpoint: identity.openstack.de-west-01.wiit-cloud.io -> de-west-01,
        keystone-api.btu-001.gecgo.net -> btu-001."""
        if "wlc" in self.entries[name]:
            return self.entries[name].get("region_name")
        url = (self.entries[name].get("auth") or {}).get("auth_url") or ""
        host = re.sub(r"^[a-z]+://", "", url).split("/")[0].split(":")[0]
        labels = [x for x in host.split(".") if x not in ("identity", "openstack", "keystone", "keystone-api")]
        return labels[0] if labels else None

    def auto_fetch(self, name):
        # A workload cluster's credentials come with the switch (osp).
        return "wlc" not in self.entries[name] or self.wlc_file(name).exists()

    def facets(self, name):
        return {
            "group": self.group(name),
            "site": self.site(name),
            "region": self.entries[name].get("region_name"),
        }

    def keywords(self, name):
        conf = self.entries[name]
        words = [self.group(name), self.site(name), conf.get("region_name"),
                 (conf.get("auth") or {}).get("project_name")]
        return " ".join(w for w in words if w)

    def describe(self, name):
        conf = self.entries[name]
        words = [self.site(name), conf.get("region_name"), (conf.get("auth") or {}).get("project_name")]
        if "wlc" in conf:
            words.append(f"via {conf['wlc'].get('management')}")
        return " · ".join(dict.fromkeys(w for w in words if w))

    def current(self):
        return os.environ.get("OS_CLOUD")

    def link(self):
        try:
            out = subprocess.run(
                ["kubectl", "config", "current-context"],
                capture_output=True, text=True, timeout=5, check=True,
            ).stdout.strip()
        except (OSError, subprocess.SubprocessError):
            return "⎈", None, []
        key = k8s_key(out)
        return "⎈", key or None, [n for n in self.names if related(n, key)]

    def link_exact(self, name, other):
        return name == other

    def label(self, name, style):
        from textual.content import Content

        # The region prefix most names share says nothing: dim it.
        region = self.entries[name].get("region_name") or ""
        if not style and region and name.startswith(region + "-"):
            return Content.assemble((region + "-", "dim"), name[len(region) + 1:])
        return super().label(name, style)

    def fetch(self, name):
        import openstack  # slow to import: only when something is fetched

        data = {}
        try:
            if "wlc" in self.entries[name]:
                from openstack.config import OpenStackConfig

                self.credentials(name)  # ^r: fetched now if not yet
                config = OpenStackConfig(config_files=[str(self.wlc_file(name))]).get_one(cloud=name)
                conn = openstack.connection.Connection(config=config)
            else:
                conn = openstack.connect(cloud=name)
            conn.authorize()
        except Exception as error:  # noqa: BLE001 - shown to the user
            return {"error": short_error(error)}

        def listed_servers():
            # Every project's where the login may (a site's admin), else its own.
            try:
                return list(conn.compute.servers(all_projects=True))
            except Exception:  # noqa: BLE001 - forbidden for most logins
                return list(conn.compute.servers())

        def servers():
            result = []
            for s in listed_servers():
                addresses = []
                for net in (s.addresses or {}).values():
                    for a in net:
                        floating = a.get("OS-EXT-IPS:type") == "floating"
                        addresses.append((not floating, a.get("addr")))
                flavor = s.flavor or {}
                flavor = getattr(flavor, "original_name", None) or (
                    flavor.get("original_name") or flavor.get("name")
                    if isinstance(flavor, dict)
                    else None
                )
                raw = s.flavor if isinstance(s.flavor, dict) else (s.flavor.to_dict() if s.flavor else {})
                image = s.image if isinstance(s.image, dict) else (s.image.to_dict() if s.image else {})
                fault = s.fault if isinstance(s.fault, dict) else None
                result.append(
                    {
                        "name": s.name,
                        "status": s.status,
                        "flavor": flavor,
                        "addresses": [a for _, a in sorted(addresses) if a],
                        # For the server dialog (a double click on it).
                        "id": s.id,
                        "project": s.project_id,
                        "networks": {
                            net: [f"{a.get('addr')} ({a.get('OS-EXT-IPS:type', 'fixed')})" for a in addrs]
                            for net, addrs in (s.addresses or {}).items()
                        },
                        "size": {k: raw.get(k) for k in ("vcpus", "ram", "disk") if raw.get(k) is not None},
                        "image": image.get("name") or image.get("id"),
                        "volumes": [v.get("id") for v in s.attached_volumes or []],
                        "key": s.key_name,
                        "zone": s.availability_zone,
                        "host": s.hypervisor_hostname or s.compute_host,
                        "power": s.power_state,
                        "task": s.task_state,
                        "groups": sorted({g.get("name") for g in s.security_groups or [] if g.get("name")}),
                        "created": timestamp(s.created_at),
                        "updated": timestamp(s.updated_at),
                        "locked": s.is_locked,
                        # Keys only: values may be credentials (admin_pass...),
                        # and the cache is plain JSON on disk.
                        "metadata": sorted(s.metadata or {}),
                        "fault": fault and " ".join(str(fault.get(k)) for k in ("code", "message") if fault.get(k)),
                    }
                )
            return sorted(result, key=server_rank)

        def zones():
            return sorted(
                ({"name": z.name, "status": z.status} for z in conn.dns.zones()),
                key=lambda z: z["name"],
            )

        def buckets():
            return sorted(
                (
                    {
                        "name": c.name,
                        "objects": getattr(c, "count", None),
                        "bytes": getattr(c, "bytes", None),
                    }
                    for c in conn.object_store.containers()
                ),
                key=lambda b: b["name"],
            )

        parts = {"servers": servers, "zones": zones, "buckets": buckets}
        with cf.ThreadPoolExecutor(len(parts)) as pool:
            futures = {key: pool.submit(fn) for key, fn in parts.items()}
            for key, future in futures.items():
                try:
                    data[key] = future.result()
                except Exception as error:  # noqa: BLE001 - shown to the user
                    data[key] = {"error": short_error(error)}
        return data

    def server_row(self, out, x, width, name_w, status_w, flavor_w, inline):
        style = self.STATUS.get(x["status"], "yellow")
        ips = ", ".join(x["addresses"][:2])
        if width < STACK:
            stacked(out, style, x["name"], width, [
                ((x["status"] or "").lower(), style),
                (x["flavor"], "bright_black"), (ips, "")])
            return
        out.append("  ● ", style=style)
        out.append(f"{cut(x['name'], name_w):<{name_w}}  ")
        out.append(f"{(x['status'] or '').lower():<{status_w}}  ", style=style)
        out.append(f"{x['flavor'] or '':<{flavor_w}}", style="bright_black")
        if inline:
            out.append(f"  {ips}\n")
        else:
            out.append(f"\n    {ips}\n", style="bright_black")

    def row_info(self, line):
        x = getattr(self, "rows", {}).get(line)
        if not x:
            return None
        out, field = info_text()
        style = self.STATUS.get(x.get("status"), "yellow")
        state = (x.get("status") or "").lower()
        if x.get("task"):
            state += f" ({x['task']})"
        field("state", state, style)
        field("fault", x.get("fault"), "red")
        field("id", x.get("id"), "bright_black")
        field("project", x.get("project"), "bright_black")
        size = x.get("size") or {}
        parts = [f"{size['vcpus']} vCPU" if "vcpus" in size else None,
                 f"{size['ram'] / 1024:g} GiB" if "ram" in size else None,
                 f"{size['disk']} GB disk" if size.get("disk") else None]
        field("flavor", " · ".join(p for p in [x.get("flavor"), *parts] if p))
        field("image", x.get("image"))
        field("key", x.get("key"))
        field("zone", x.get("zone"))
        field("host", x.get("host"))
        field("locked", "yes" if x.get("locked") else None, "yellow")
        for key in ("created", "updated"):
            if x.get(key):
                field(key, f"{duration(time.time() - x[key])} ago ({time.strftime('%Y-%m-%d %H:%M', time.localtime(x[key]))})")
        if x.get("networks"):
            out.append("\nnetworks\n", style="bold")
            for net, addrs in x["networks"].items():
                out.append(f"  {net}  ", style="bright_black")
                out.append(", ".join(addrs) + "\n")
        elif x.get("addresses"):
            field("addresses", ", ".join(x["addresses"]))
        if x.get("groups"):
            field("sec groups", ", ".join(x["groups"]))
        if x.get("volumes"):
            out.append("\nvolumes\n", style="bold")
            for v in x["volumes"]:
                out.append(f"  {v}\n", style="bright_black")
        if isinstance(x.get("metadata"), list) and x["metadata"]:
            field("metadata", ", ".join(x["metadata"]), "bright_black")
        if "id" not in x:
            out.append("\n^r refreshes for more about the server\n", style="italic bright_black")
        out.rstrip()
        return f"{x.get('name')}", out

    def preview(self, name, data, width):
        from rich.text import Text

        # Preview line -> server, for a double click.
        self.rows = {}
        conf = self.entries.get(name) or {}
        auth = conf.get("auth") or {}
        group = self.group(name)
        color = self.group_color.get(group, "blue")
        out = Text(no_wrap=True, overflow="ellipsis")
        self.header(
            out, name,
            [(group, f"bold {color}"), (auth.get("user_domain_name"), color),
             (conf.get("region_name"), f"dim {color}")],
            auth.get("project_id"), data, width,
        )
        if data is None:
            wlc = self.entries[name].get("wlc")
            if wlc and not self.auto_fetch(name):
                out.append(f"\ncredentials from {wlc['management']} on switch; ^r fetches them now",
                           style="italic bright_black")
            else:
                out.append("\nloading…", style="italic bright_black")
            return out
        if "error" in data:
            out.append(f"\n✗ {data['error']}\n", style="red")
            return out

        servers = data.get("servers", [])
        if isinstance(servers, list):
            servers = sorted(servers, key=server_rank)
        if heading(out, "Servers", servers, "green"):
            status_w = max(len(x["status"] or "") for x in servers)
            flavor_w = max(len(x["flavor"] or "") for x in servers)
            # The name gets what the other columns leave, cut with "…".
            room = width - (4 + 2 + status_w + 2 + flavor_w)
            name_w = max(12, min(max(len(x["name"] or "") for x in servers), 32, room))
            # The IPs go on a line of their own when the row would not fit.
            inline = 2 + 2 + name_w + 2 + status_w + 2 + flavor_w + 2 + 15 <= width
            for x in servers:
                first = out.plain.count("\n")
                self.server_row(out, x, width, name_w, status_w, flavor_w, inline)
                for line in range(first, out.plain.count("\n")):
                    self.rows[line] = x

        zones = data.get("zones", [])
        if heading(out, "DNS zones", zones, "yellow"):
            for z in zones:
                out.append(f"  {z['name']}")
                if z["status"] != "ACTIVE":
                    out.append(f"  {z['status'].lower()}", style="yellow")
                out.append("\n")

        buckets = data.get("buckets", [])
        if heading(out, "Buckets", buckets, "blue"):
            name_w = max(len(b["name"]) for b in buckets)
            for b in buckets:
                objects = "" if b["objects"] is None else f"{b['objects']} objects"
                out.append(f"  {b['name']:<{name_w}}  ")
                out.append(f"{objects:>14}  {size(b['bytes']):>10}\n", style="bright_black")
        out.rstrip()
        return out


class Kubernetes(Provider):
    mode = "kubernetes"
    noun = "Contexts"
    APPEARANCE = "pschmitt.dev/appearance"
    # Set by the kubeconfig collector (hm/kubeconfig in nixos-config-private):
    # the platform team's view of the cluster, and where the config came from.
    TEAM = "cks.wiit-cloud.io/cluster"
    SOURCE = "pschmitt.dev/source"

    def load(self):
        out = subprocess.run(
            ["kubectl", "config", "view", "-o", "json"],
            capture_output=True, text=True, check=True,
        ).stdout
        config = json.loads(out or "{}")
        self._current = config.get("current-context")
        clusters = {c["name"]: c.get("cluster") or {} for c in config.get("clusters") or []}
        # Only whether a user logs in through a program: nothing else of it.
        exec_users = {u["name"] for u in config.get("users") or [] if "exec" in (u.get("user") or {})}
        entries = {}
        for c in config.get("contexts") or []:
            ctx = c.get("context") or {}
            ext = {
                e.get("name"): e.get("extension") for e in ctx.get("extensions") or []
                if isinstance(e, dict) and isinstance(e.get("extension"), dict)
            }
            look = ext.get(self.APPEARANCE) or {}
            entries[c["name"]] = {
                "cluster": ctx.get("cluster"),
                "namespace": ctx.get("namespace"),
                "server": (clusters.get(ctx.get("cluster")) or {}).get("server"),
                "exec": ctx.get("user") in exec_users,
                "type": look.get("type"),
                "color": look.get("color"),
                "background": look.get("background"),
                "stage_color": look.get("stageColor"),
                "team": ext.get(self.TEAM) or {},
                "source": ext.get(self.SOURCE) or {},
            }
        return entries

    def meta(self, out, name, width):
        """The team's role/stage/region and the provenance: one line when
        they fit, two when not; nothing without the extensions."""
        from rich.text import Text

        line = Text()
        for text, style in self.team_line(name):
            if not text:
                continue
            if line:
                line.append(" · ", style="bright_black")
            line.append(str(text), style=style)
        origin = self.provenance(name)
        origin = Text(origin, style="italic bright_black") if origin else None
        if line and origin and line.cell_len + 3 + origin.cell_len <= width:
            line.append(" · ", style="bright_black")
            line.append_text(origin)
            origin = None
        for part in (line, origin):
            if part:
                part.truncate(max(1, width), overflow="ellipsis")
                out.append_text(part)
                out.append("\n")

    def row_info(self, line):
        n = getattr(self, "rows", {}).get(line)
        if not n:
            return None
        out, field = info_text()

        state, style = ("ready", "green") if n.get("ready") else ("not ready", "bold red")
        if n.get("cordoned"):
            state, style = state + ", cordoned", "yellow"
        field("state", state, style)
        field("roles", n.get("roles"))
        age = duration(time.time() - n["created"]) if n.get("created") else None
        field("age", age and f"{age} ({time.strftime('%Y-%m-%d %H:%M', time.localtime(n['created']))})")
        field("kubelet", n.get("version"))
        for key, value in (n.get("system") or {}).items():
            field(key, value)
        resources = n.get("resources") or {}
        for key, (cap, alloc) in resources.items():
            if cap:
                field(key, f"{quantity(cap)}" + (f" ({quantity(alloc)} allocatable)" if alloc and alloc != cap else ""))
        field("zone", n.get("zone"))
        field("type", n.get("instanceType"))
        field("pod CIDR", n.get("podCIDR"))
        field("provider", n.get("provider"), "bright_black")
        addresses = n.get("addresses") or ([f"InternalIP {n['ip']}"] if n.get("ip") else [])
        if addresses:
            out.append("\naddresses\n", style="bold")
            for a in addresses:
                kind, _, addr = a.partition(" ")
                out.append(f"  {kind:<12}", style="bright_black")
                out.append(f"{addr}\n")
        if n.get("taints"):
            out.append("\ntaints\n", style="bold")
            for t in n["taints"]:
                out.append(f"  {t}\n", style="yellow")
        if n.get("conditions"):
            out.append("\nconditions\n", style="bold red")
            for c in n["conditions"]:
                out.append(f"  {c.get('type')}={c.get('status')}", style="red")
                text = " ".join(x for x in (c.get("reason"), c.get("message")) if x)
                out.append(f"  {text}\n" if text else "\n", style="bright_black")
        if "system" not in n:
            out.append("\n^r refreshes for more about the node\n", style="italic bright_black")
        out.rstrip()
        return f"{short_roles(n.get('roles', ''))} {n['name']}", out

    def facets(self, name):
        conf = self.entries[name]
        team, source = conf.get("team") or {}, conf.get("source") or {}
        return {
            "group": self.group(name),
            "stage": team.get("stage"),
            "role": team.get("role"),
            "region": team.get("region"),
            "legacy": "legacy" if team.get("legacy") else None,
            "management": source.get("managementContext"),
        }

    def keywords(self, name):
        conf = self.entries[name]
        team, source = conf.get("team") or {}, conf.get("source") or {}
        words = [self.group(name), team.get("role"), team.get("stage"), team.get("region"),
                 "legacy" if team.get("legacy") else None, conf.get("cluster")]
        words += [str(v) for k, v in source.items() if isinstance(v, str) and k != "itemId"]
        return " ".join(w for w in words if w)

    def team_line(self, name):
        """Role, stage, region of the platform team's extension, as (text,
        style) pairs."""
        conf = self.entries[name]
        team = conf.get("team") or {}
        # The stage's color comes with the context (pschmitt.dev/appearance).
        stage_color = self.hex_color(conf.get("stage_color"))
        return [
            (team.get("role"), "bold"),
            (team.get("stage"), f"bold {stage_color}" if stage_color else ""),
            (team.get("region"), ""),
            ("legacy", "yellow") if team.get("legacy") else (None, ""),
        ]

    def describe(self, name):
        words = [text for text, _ in self.team_line(name) if text]
        return " · ".join(words) or self.provenance(name) or self.entries[name].get("cluster") or ""

    def provenance(self, name):
        """Where the kubeconfig came from, in a few words."""
        src = self.entries[name].get("source") or {}
        kind = src.get("source")
        if kind == "wlc":
            mgmt = src.get("managementContext")
            text = f"wlc {src.get('clusterName') or src.get('workloadClusterObject') or ''}"
            if src.get("namespace"):
                text += f" · {src['namespace']}"
            if mgmt:
                text += f" via {mgmt}"
            if src.get("nat64Rewrite"):
                text += " · NAT64"
            return text
        if kind == "rancher":
            return " · ".join(filter(None, [src.get("serverName"), src.get("clusterId")]))
        if kind == "cks-mgmt":
            repo = (src.get("repo") or "").rstrip("/").rsplit("/", 1)[-1].removesuffix(".git")
            commit = (src.get("commit") or "")[:7]
            return f"{repo or 'cks-mgmt'}{' @' + commit if commit else ''}"
        if kind == "vault":
            return "vault " + "/".join(filter(None, [src.get("vaultPath"), src.get("vaultKey")]))
        if kind == "bitwarden":
            return f"bitwarden “{src.get('itemName')}”" if src.get("itemName") else "bitwarden"
        return None

    def group(self, name):
        return self.entries[name].get("type") or "other"

    def sort_key(self, name):
        # Without the leading icon.
        return re.sub(r"^[^\w]+", "", name).lower()

    def current(self):
        return self._current

    def link(self):
        cloud = os.environ.get("OS_CLOUD")
        return "☁", cloud, [n for n in self.names if related(cloud, k8s_key(n))]

    def link_exact(self, name, other):
        return k8s_key(name) == other

    @staticmethod
    def hex_color(value):
        return value if isinstance(value, str) and re.fullmatch(r"#[0-9a-fA-F]{6}", value) else None

    def label(self, name, style):
        from textual.content import Content

        conf = self.entries[name]
        icon, rest = "", name
        if name and not name[0].isalnum():
            icon, rest = name.split(" ", 1) if " " in name else (name[0], name[1:])
            icon += " "
        color = self.hex_color(conf.get("color"))
        background = self.hex_color(conf.get("background"))
        icon_style = " ".join(filter(None, [color, background and f"on {background}"]))
        # The decoration after the cluster's name says little: dim it.
        m = re.match(r"^(.*?)(\s*\(.*\)|-admin@.*)$", rest)
        main, tail = (m.group(1), m.group(2)) if m else (rest, "")
        parts = [(icon, icon_style), (main, style)]
        if tail:
            parts.append((tail, style or "dim"))
        return Content.assemble(*parts)

    def auto_fetch(self, name):
        # An exec login may open a browser: only when asked (^r).
        return not self.entries.get(name, {}).get("exec")

    def fetch(self, name):
        def kubectl(*args, output="json"):
            out = subprocess.run(
                ["kubectl", "--context", name, "--request-timeout=8s", *args, "-o", output],
                capture_output=True, text=True, timeout=30, stdin=subprocess.DEVNULL,
            )
            if out.returncode:
                raise RuntimeError(re.sub(r"^error:\s*", "", out.stderr.strip()) or "kubectl failed")
            return json.loads(out.stdout) if output == "json" else out.stdout

        def version():
            return (kubectl("version").get("serverVersion") or {}).get("gitVersion")

        def nodes():
            result = []
            for n in kubectl("get", "nodes").get("items", []):
                meta, spec, status = n["metadata"], n.get("spec") or {}, n.get("status") or {}
                ready = next(
                    (c.get("status") == "True" for c in status.get("conditions") or [] if c.get("type") == "Ready"),
                    False,
                )
                roles = sorted(
                    k.split("/", 1)[1]
                    for k in (meta.get("labels") or {})
                    if k.startswith("node-role.kubernetes.io/")
                )
                ip = next(
                    (a["address"] for a in status.get("addresses") or [] if a.get("type") == "InternalIP"),
                    "",
                )
                info, labels = status.get("nodeInfo") or {}, meta.get("labels") or {}
                capacity, allocatable = status.get("capacity") or {}, status.get("allocatable") or {}
                result.append(
                    {
                        "name": meta["name"],
                        "ready": ready,
                        "cordoned": bool(spec.get("unschedulable")),
                        "roles": ",".join(roles) or "worker",
                        "version": info.get("kubeletVersion"),
                        "ip": ip,
                        "created": timestamp(meta.get("creationTimestamp")),
                        # For the node dialog (a double click on the node).
                        "addresses": [f"{a.get('type')} {a.get('address')}" for a in status.get("addresses") or []],
                        "system": {k: info.get(f) for k, f in (
                            ("os", "osImage"), ("kernel", "kernelVersion"),
                            ("runtime", "containerRuntimeVersion"), ("arch", "architecture"))},
                        "resources": {k: [capacity.get(k), allocatable.get(k)] for k in ("cpu", "memory", "pods")},
                        "conditions": [
                            {k: c.get(k) for k in ("type", "status", "reason", "message")}
                            for c in status.get("conditions") or []
                            if (c.get("type") == "Ready") != (c.get("status") == "True")
                        ],
                        "taints": [
                            f"{t.get('key')}{'=' + t['value'] if t.get('value') else ''}:{t.get('effect')}"
                            for t in spec.get("taints") or []
                        ],
                        "zone": labels.get("topology.kubernetes.io/zone"),
                        "instanceType": labels.get("node.kubernetes.io/instance-type"),
                        "provider": spec.get("providerID"),
                        "podCIDR": spec.get("podCIDR"),
                    }
                )
            return sorted(result, key=node_rank)

        def pods():
            """Counts per state, and the pods that are not well: a jsonpath
            of a few fields, as full pod JSON is large on a big cluster."""
            fields = "\t".join(
                "{%s}" % f for f in (
                    ".metadata.namespace", ".metadata.name", ".status.phase",
                    ".status.reason",
                    ".status.containerStatuses[*].state.waiting.reason",
                    ".status.containerStatuses[*].state.terminated.reason",
                    ".status.containerStatuses[*].ready",
                    ".status.containerStatuses[*].restartCount",
                )
            )
            text = kubectl("get", "pods", "--all-namespaces",
                           output="jsonpath={range .items[*]}" + fields + "{\"\\n\"}{end}")
            counts = {"running": 0, "succeeded": 0, "pending": 0, "failing": 0}
            bad = []
            for line in text.splitlines():
                cols = (line.split("\t") + [""] * 8)[:8]
                ns, pod, phase, reason, waiting, terminated, ready, restarts = cols
                ready = ready.split()
                waiting = [w for w in waiting.split() if w not in STARTING]
                restarts = sum(int(r) for r in restarts.split() if r.isdigit())
                if phase == "Succeeded":
                    counts["succeeded"] += 1
                    continue
                if phase == "Running" and ready and all(r == "true" for r in ready):
                    counts["running"] += 1
                    continue
                state = reason or (waiting[0] if waiting else "")
                if not state and phase == "Running":
                    state = f"{ready.count('true')}/{len(ready)} ready"
                    if terminated.split():
                        state += f", {terminated.split()[0]}"
                if phase == "Pending" and not state:
                    counts["pending"] += 1
                    state = "pending"
                else:
                    counts["failing"] += 1
                bad.append({
                    "namespace": ns,
                    "name": pod,
                    "state": state or phase.lower(),
                    "restarts": restarts,
                })
            bad.sort(key=lambda p: (-p["restarts"], p["namespace"], p["name"]))
            return {"counts": counts, "bad": bad[:50], "more": max(0, len(bad) - 50)}

        data = {}
        parts = {"version": version, "nodes": nodes, "pods": pods}
        with cf.ThreadPoolExecutor(len(parts)) as pool:
            futures = {key: pool.submit(fn) for key, fn in parts.items()}
            errors = []
            for key, future in futures.items():
                try:
                    data[key] = future.result()
                except Exception as error:  # noqa: BLE001 - shown to the user
                    errors.append(short_error(error))
                    data[key] = {"error": errors[-1]}
        # Unreachable or no login: one error instead of one per section.
        if len(errors) == len(parts):
            return {"error": errors[0]}
        return data

    def preview(self, name, data, width):
        from rich.text import Text

        # Preview line -> node, for a double click.
        self.rows = {}
        conf = self.entries.get(name) or {}
        group = self.group(name)
        color = self.group_color.get(group, "blue")
        version = (data or {}).get("version")
        out = Text(no_wrap=True, overflow="ellipsis")
        self.header(
            out, name,
            [(group, f"bold {color}"), (conf.get("cluster"), color),
             (conf.get("namespace"), f"dim {color}"),
             (version if isinstance(version, str) else None, "bright_black")],
            conf.get("server"), data, width,
        )
        self.meta(out, name, width)
        if data is None:
            if self.auto_fetch(name):
                out.append("\nloading…", style="italic bright_black")
            else:
                out.append("\nexec login: ^r to fetch", style="italic bright_black")
            return out
        if "error" in data:
            out.append(f"\n✗ {data['error']}\n", style="red")
            return out

        nodes = data.get("nodes", [])
        if isinstance(nodes, list):
            nodes = sorted(nodes, key=node_rank)
        if heading(out, "Nodes", nodes, "green"):
            now = time.time()
            ages = {n["name"]: duration(now - n["created"]) if n.get("created") else "" for n in nodes}
            age_w = max(len(a) for a in ages.values())
            roles = {n["name"]: short_roles(n["roles"]) for n in nodes}
            roles_w = max(len(r) for r in roles.values())
            # The kubelet version once, above the nodes; a node's own only
            # when it is not the usual one.
            import collections

            versions = collections.Counter(n["version"] or "?" for n in nodes)
            usual = versions.most_common(1)[0][0]
            api = data.get("version") if isinstance(data.get("version"), str) else None
            if len(versions) > 1:
                out.append(f"  {WARNING} kubelet versions differ: ", style="bold yellow")
                out.append(" · ".join(f"{v} ×{c}" for v, c in versions.most_common()), style="yellow")
                out.append("\n")
            elif api and version_core(usual) != version_core(api):
                out.append(f"  {WARNING} kubelet {usual}, API server {api}\n", style="bold yellow")
            else:
                out.append(f"  kubelet {usual}\n", style="italic bright_black")
            odd = {n["name"] for n in nodes if (n["version"] or "?") != usual}
            version_w = max((len(n["version"] or "?") for n in nodes if n["name"] in odd), default=0)
            ip_w = max(len(n["ip"] or "") for n in nodes)
            # One line per node: the name gets what the other columns leave,
            # and when that is too little the IP goes, then the version,
            # then the roles, rather than a second line.
            longest = min(max(len(n["name"]) for n in nodes), 56)
            columns = [("roles", roles_w), ("version", version_w), ("ip", ip_w)]
            columns = [(c, w) for c, w in columns if w]
            while True:
                room = width - 4 - (age_w + 2 if age_w else 0) - sum(w + 2 for _, w in columns)
                # The roles matter more than a longer name: a middle-cut name
                # still tells the nodes apart.
                need = 14 if columns[-1:] == [("roles", roles_w)] else 20
                if room >= min(longest, need) or not columns:
                    break
                columns.pop()
            shown = {c for c, _ in columns}
            name_w = max(8, min(longest, room))
            for n in nodes:
                # The dot says it: green ready, red not ready, yellow cordoned.
                style = "green" if n["ready"] else "bold red"
                if n["cordoned"]:
                    style = "yellow"
                cells = [(f"{cut_middle(n['name'], name_w):<{name_w}}", "")]
                if age_w:
                    cells.append((f"{ages[n['name']]:>{age_w}}", ""))
                if "roles" in shown:
                    cells.append((f"{roles[n['name']]:<{roles_w}}", "bright_black"))
                if "version" in shown:
                    odd_version = n["version"] or "?" if n["name"] in odd else ""
                    cells.append((f"{odd_version:<{version_w}}", "yellow"))
                if "ip" in shown:
                    cells.append((n["ip"], ""))
                self.rows[out.plain.count("\n")] = n
                out.append("  ● ", style=style)
                for i, (text, cell_style) in enumerate(cells):
                    # No padding after the last column.
                    text = text.rstrip() if i == len(cells) - 1 else text
                    out.append(("  " if i else "") + text, style=cell_style)
                out.append("\n")

        pods = data.get("pods", {})
        if isinstance(pods, dict) and "counts" in pods:
            counts = pods["counts"]
            out.append("\nPods", style="bold magenta")
            out.append(f" {sum(counts.values())}\n  ", style="bright_black")
            first = True
            for what, style in (("running", "green"), ("succeeded", "bright_black"),
                                ("pending", "yellow"), ("failing", "bold red")):
                if not counts.get(what):
                    continue
                if not first:
                    out.append(" · ", style="bright_black")
                out.append(f"{counts[what]} {what}", style=style)
                first = False
            out.append("\n")
            # The pods that are not well, one line each, worst first.
            bad = pods.get("bad") or []
            total = len(bad) + (pods.get("more") or 0)
            out.append("\nBroken pods", style="bold red" if total else "bold green")
            out.append(f" {total}\n", style="bright_black")
            if not bad:
                out.append("  none\n", style="italic bright_black")
            else:
                state_w = min(24, max(len(p["state"]) for p in bad))
                restarts_w = max((len(f"↻{p['restarts']}") for p in bad if p["restarts"]), default=0)
                longest = max(len(p["namespace"]) + 1 + len(p["name"]) for p in bad)
                fixed = 4 + 2 + state_w + (2 + restarts_w if restarts_w else 0)
                if width - fixed < 16:
                    # Narrow: the state is cut before the name.
                    state_w = max(8, width - 4 - 16 - 2 - (2 + restarts_w if restarts_w else 0))
                    fixed = 4 + 2 + state_w + (2 + restarts_w if restarts_w else 0)
                name_w = max(12, min(longest, width - fixed))
                for p in bad:
                    style = "yellow" if p["state"] == "pending" else "red"
                    # The namespace gives way first: the pod's name says more.
                    ns, pod = p["namespace"], p["name"]
                    if len(ns) + 1 + len(pod) > name_w:
                        ns = cut(ns, max(6, name_w - 1 - len(pod)))
                        pod = cut_middle(pod, name_w - 1 - len(ns))
                    out.append("  ● ", style=style)
                    out.append(f"{ns}/", style="bright_black")
                    out.append(pod)
                    out.append(" " * (name_w - len(ns) - 1 - len(pod) + 2))
                    state = cut(p["state"], state_w)
                    if p["restarts"]:
                        out.append(f"{state:<{state_w}}", style=style)
                        out.append(f"  ↻{p['restarts']}", style="bright_black")
                    else:
                        out.append(state, style=style)
                    out.append("\n")
                if pods.get("more"):
                    out.append(f"  … {pods['more']} more\n", style="italic bright_black")
        elif pods:
            heading(out, "Pods", pods, "magenta")

        out.rstrip()
        return out


# Waiting reasons of a pod that is only starting.
STARTING = {"ContainerCreating", "PodInitializing"}

PROVIDERS = {
    "kubernetes": Kubernetes,
    "k8s": Kubernetes,
    "kube": Kubernetes,
    "openstack": OpenStack,
    "os": OpenStack,
}


# ----------------------------------------------------------------- commands


def cmd_list(provider, _args):
    for name in provider.names:
        print(f"{name}\t{provider.group(name)}")


def plain_name(name):
    """NAME without the icon in front (as kubeconfigs name contexts)."""
    return re.sub(r"^[^\w]+", "", name).strip()


def cmd_complete(provider, args):
    """For the shell's completion (kc/osp): tab-separated lines.
    Entries: GROUP NAME CURRENT DESCRIPTION LABEL (NAME without its icon,
    LABEL with it), those WORD matches as the picker
    ranks them (fuzzy), within the --only facets. --facets: FACET VALUE
    COUNT of every facet value (for --FACET VALUE and --VALUE)."""
    def clean(text):
        return " ".join(str(text or "").split())

    try:
        only = resolve_only(provider, args.only or [])
    except ValueError:
        only = {}
    wanted = facet_wanted(provider, only)
    if args.facets:
        # Counted within the filters already given (--prod --role <TAB>).
        counts = {}
        for name in provider.names:
            if wanted and not wanted(name):
                continue
            for facet, value in provider.facets(name).items():
                if value:
                    counts.setdefault(facet, {}).setdefault(value, 0)
                    counts[facet][value] += 1
        for facet, values in counts.items():
            for value, count in sorted(values.items()):
                print(f"{facet}\t{clean(value)}\t{count}")
        return 0
    current = provider.current()
    word = args.word or ""
    found = [n for n, _ in ranked(provider, word, wanted)]
    # The words as typed when they match somewhere; fuzzy only without.
    exact = [n for n in found if matches(word, n, provider.keywords(n)) is not None]
    for name in exact or found:
        print(f"{provider.group(name)}\t{plain_name(name)}\t{'1' if name == current else ''}\t{clean(provider.describe(name))}\t{name}")
    return 0


def cmd_preview(provider, args):
    from rich.console import Console

    if args.name not in provider.entries:
        print(f"no {provider.mode} entry {args.name!r}", file=sys.stderr)
        return 1
    data = provider.refresh(args.name) if args.refresh else provider.cached(args.name, args.max_age)
    if data is None:
        data = provider.refresh(args.name)
    color = (sys.stdout.isatty() or os.environ.get("FZF_PREVIEW_COLUMNS")) and not os.environ.get("NO_COLOR")
    console = Console(force_terminal=bool(color), no_color=not color, highlight=False)
    console.print(provider.preview(args.name, data, console.width))
    return 0


def cmd_warm(provider, args):
    import fcntl

    # One at a time: each pick would otherwise start another.
    lock = open(provider.cache_dir() / "warm.lock", "w")
    try:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except OSError:
        return 0
    stale = [n for n in provider.names if provider.auto_fetch(n) and provider.cached(n, args.max_age) is None]
    with cf.ThreadPoolExecutor(args.jobs) as pool:
        list(pool.map(provider.refresh, stale))
    return 0


def choose(provider, chosen, args):
    if args.output:
        pathlib.Path(args.output).write_text(chosen + "\n")
    else:
        print(chosen, flush=True)


def facet_values(provider):
    """{facet: {values}} over all entries, in display order."""
    values = {}
    for name in provider.names:
        for facet, value in provider.facets(name).items():
            if value:
                values.setdefault(facet, set()).add(value)
    return values


def resolve_only(provider, terms):
    """The facet filter that --only TERMS ask for ({facet: {values}}). A
    term is FACET=VALUE or a bare VALUE of any facet (the first that has it:
    "prod" is a stage, "rancher" a group). Values of one facet are or'ed,
    facets and'ed. Raises ValueError on a value no entry has."""
    values = facet_values(provider)
    chosen = {}
    for term in terms:
        for word in term.split(","):
            facet, _, value = word.rpartition("=")
            found = None
            for f, vals in values.items():
                if facet and f != facet:
                    continue
                hit = next((v for v in vals if v.lower() == value.lower()), None)
                if hit:
                    found = (f, hit)
                    break
            if not found:
                raise ValueError(word)
            chosen.setdefault(found[0], set()).add(found[1])
    return chosen


def facet_wanted(provider, chosen):
    """A predicate: whether a name passes the facet filter CHOSEN."""
    if not chosen:
        return None

    def wanted(name):
        facets = provider.facets(name)
        return all(facets.get(f) in vals for f, vals in chosen.items() if vals)
    return wanted


def ranked(provider, query, wanted=None):
    """[(name, spans)] of the entries QUERY matches, in the order the picker
    lists them: by group, the best matches first within one (as fzf)."""
    found = []
    for index, name in enumerate(provider.names):
        if wanted and not wanted(name):
            continue
        result = match(query, name, provider.keywords(name)) if query.strip() else (0, [])
        if result is not None:
            found.append((provider.order[provider.group(name)], -result[0], index, name, result[1]))
    return [(name, spans) for _, _, _, name, spans in sorted(found)]


def cmd_linked(provider, args):
    """No TUI: the entry linked to the other tool's current one (kc --auto,
    osp --auto). Of several, the one with exactly its name, then one of the
    current entry's group (direct stays direct), then the first in order."""
    _icon, other, near = provider.link()
    if not near:
        print(f"ctxpick: nothing linked to {other or 'the other tool (none current)'}", file=sys.stderr)
        return 1
    current = provider.current()
    group = provider.group(current) if current in provider.entries else None
    chosen = min(near, key=lambda n: (not provider.link_exact(n, other), provider.group(n) != group,
                                      provider.names.index(n)))
    choose(provider, chosen, args)
    return 0


def cmd_credentials(provider, args):
    """osp: the clouds.yaml to use for NAME, when it is a workload cluster
    (fetched from its management cluster): its path; nothing otherwise."""
    if args.name not in provider.entries:
        print(f"ctxpick: no cloud {args.name}", file=sys.stderr)
        return 1
    if "wlc" not in provider.entries.get(args.name, {}):
        return 0
    try:
        print(provider.credentials(args.name, refresh=args.refresh))
    except (OSError, subprocess.SubprocessError, ValueError) as error:
        print(f"ctxpick: {args.name}: {short_error(error)}", file=sys.stderr)
        return 1
    return 0


def cmd_pick(provider, args):
    if args.linked:
        return cmd_linked(provider, args)
    query = args.query or ""
    try:
        only = resolve_only(provider, args.only or [])
    except ValueError as err:
        print(f"ctxpick: no facet has the value {err}; there are:", file=sys.stderr)
        for facet, vals in facet_values(provider).items():
            print(f"  {facet}: {' '.join(sorted(vals))}", file=sys.stderr)
        return 2
    wanted = facet_wanted(provider, only)
    # A whole name, as completion inserts it (its icon may be left out):
    # that one, without the TUI.
    if args.select_1 or args.first:
        exact = [n for n in provider.names if query.strip() in (n, plain_name(n))]
        if len(exact) == 1:
            choose(provider, exact[0], args)
            return 0
    # kc -1 / osp -1: the first match, as the picker would highlight it.
    if args.first:
        if not query.strip() and not only:
            print("ctxpick: --first needs a query (or --only)", file=sys.stderr)
            return 2
        found = ranked(provider, query, wanted)
        if not found:
            print(f"ctxpick: nothing matches {query!r}", file=sys.stderr)
            return 1
        choose(provider, found[0][0], args)
        return 0
    # As fzf's --select-1: a query that leaves one entry needs no TUI.
    if args.select_1 and query.strip():
        # Exact matches first; only without any, the fuzzy ones.
        pool = [n for n in provider.names if not wanted or wanted(n)]
        found = [n for n in pool if matches(query, n, provider.keywords(n)) is not None]
        if not found:
            found = [n for n in pool if match(query, n, provider.keywords(n)) is not None]
        if len(found) == 1:
            choose(provider, found[0], args)
            return 0

    from rich.text import Text
    from textual.app import App
    from textual.binding import Binding
    from textual.containers import Container, Horizontal, Vertical, VerticalScroll
    from textual.screen import ModalScreen
    from textual.content import Content
    from textual.widgets import Input, OptionList, SelectionList, Static
    from textual.widgets.option_list import Option

    names = provider.names
    current = provider.current()
    link_icon, link_name, near = provider.link()

    def ansi(color):
        """A color as textual's markup names it: the terminal's palette,
        where rich's names would become fixed RGB in the option list."""
        return f"ansi_{color}"

    def keybar(*keys, bar=None, spans=None):
        """KEY what pairs; (key, what, action) ones are tapped too: their
        cells go to SPANS (start, end, action)."""
        bar = bar if bar is not None else Text()
        for key, what, *action in keys:
            start = bar.cell_len
            bar.append(f"  {key}", style=f"bold {VIOLET}")
            bar.append(f" {what}", style=DIM)
            if action and spans is not None:
                spans.append((start + 2, bar.cell_len, action[0]))
        return bar

    split_file = provider.cache_dir().parent / "split.json"

    def load_split():
        try:
            data = json.loads(split_file.read_text())
            split = {k: v for k, v in data.items() if k in ("wide", "narrow") and isinstance(v, (int, float))}
            # ^o hid the details pane (not in one-pane layouts).
            if data.get("preview") is False:
                split["preview"] = False
            return split
        except (OSError, ValueError, AttributeError):
            return {}

    FILTER_ICON = "\U000f0232"  # md-filter

    class Checklist(SelectionList):
        """A SelectionList whose boxes say it: a tick when chosen, empty when
        not (textual draws an X in every box and only colors it)."""

        def render_line(self, y):
            from rich.segment import Segment
            from textual.strip import Strip

            strip = super().render_line(y)
            segments, done = [], False
            for segment in strip:
                meta = segment.style.meta if segment.style else {}
                if not done and segment.text == "X" and "option" in meta:
                    chosen = self.get_option_at_index(meta["option"]).value in self._selected
                    segment = Segment("✓" if chosen else " ", segment.style, segment.control)
                    done = True
                segments.append(segment)
            return Strip(segments, strip.cell_length)

    class Facets(ModalScreen):
        """^t: narrow the list by facets (group, stage, role, ...): a list of
        choices per facet, any of them within a facet, all facets at once."""

        CSS = f"""
        Facets {{ align: center middle; background: {BASE} 60%; }}
        #dialog {{
            width: 64; max-width: 100%; height: auto; max-height: 100%;
            border: round {VIOLET}; background: {PANEL}; padding: 0 1;
            border-title-color: {VIOLET}; border-title-style: bold;
        }}
        #dialog .facet {{ height: 1; color: {MINT}; text-style: bold; margin-top: 1; }}
        #dialog SelectionList {{
            height: auto; max-height: 8; border: none; padding: 0;
            background: {PANEL};
        }}
        #dialog SelectionList > .selection-list--button {{ background: {PANEL}; color: {DIM}; }}
        #dialog SelectionList > .selection-list--button-selected {{ background: {PANEL}; color: {MINT}; }}
        #dialog SelectionList > .option-list--option-highlighted {{ background: {PICK}; }}
        #dialog SelectionList:focus {{ background-tint: transparent; }}
        #dialog-keys {{ height: 1; margin-top: 1; }}
        """
        BINDINGS = [
            Binding("enter", "apply", priority=True),
            Binding("ctrl+t", "apply", priority=True),
            Binding("escape", "dismiss(None)"),
            Binding("ctrl+x", "clear", priority=True),
        ]

        def __init__(self, counts, chosen):
            super().__init__()
            self.counts, self.chosen = counts, chosen

        def compose(self):
            with Vertical(id="dialog"):
                yield Static(Text(f"{FILTER_ICON} Filter by", style=f"bold {ACCENT}"))
                for facet, values in self.counts.items():
                    yield Static(facet, classes="facet")
                    yield Checklist(
                        *((f"{value}  ({count})", value, value in self.chosen.get(facet, ()))
                          for value, count in sorted(values.items())),
                        id=f"facet-{facet}",
                    )
                yield Static(keybar(("space", "toggle"), ("tab", "next"), ("⏎", "apply"),
                                    ("^x", "clear"), ("esc", "cancel")), id="dialog-keys")

        def on_mount(self):
            self.query(SelectionList).first().focus()

        def action_apply(self):
            self.dismiss({
                facet: set(self.query_one(f"#facet-{facet}", SelectionList).selected)
                for facet in self.counts
            })

        def action_clear(self):
            for selection in self.query(SelectionList):
                selection.deselect_all()

    class RowInfo(ModalScreen):
        """A double click on a preview line (a node): more about it."""

        CSS = f"""
        RowInfo {{ align: center middle; background: {BASE} 60%; }}
        #row-dialog {{
            width: 90; max-width: 100%; height: auto; max-height: 100%;
            border: round {VIOLET}; background: {PANEL}; padding: 0 1;
            border-title-color: {VIOLET}; border-title-style: bold;
        }}
        #row-body {{ height: auto; max-height: 30; }}
        #row-keys {{ height: 1; margin-top: 1; }}
        """
        BINDINGS = [
            Binding("escape", "dismiss(None)"),
            Binding("enter", "dismiss(None)", priority=True),
            Binding("q", "dismiss(None)"),
        ]

        def __init__(self, title, body):
            super().__init__()
            self.title_text, self.body = title, body

        def compose(self):
            with Vertical(id="row-dialog"):
                yield Static(Text(self.title_text, style=f"bold {ACCENT}"))
                with VerticalScroll(id="row-body"):
                    yield Static(self.body)
                yield Static(keybar(("esc", "close")), id="row-keys")

        def on_click(self, event):
            # A click beside the dialog closes it.
            if event.widget is self:
                self.dismiss(None)

    class Preview(Static):
        """The details: a double click on a line (a node) opens a dialog."""

        def on_click(self, event):
            if event.chain >= 2:
                info = provider.row_info(event.y)
                if info:
                    self.app.push_screen(RowInfo(*info))

    class Choices(OptionList):
        """A click highlights an entry; a double click, or a tap on the one
        already highlighted (phones), switches to it."""

        async def _on_click(self, event):
            # Not OptionList's own handler too: it selects on any click.
            event.prevent_default()
            option = event.style.meta.get("option")
            if option is None or self._options[option].disabled:
                return
            again = option == self.highlighted
            self.highlighted = option
            if event.chain >= 2 or again:
                self.action_select()

    class Filter(Input):
        """The filter: "?" in an empty one is help (bindings never see
        printable keys while an input has the focus)."""

        async def _on_key(self, event):
            if event.key == "question_mark" and not self.value:
                event.stop()
                event.prevent_default()
                self.app.action_help()
                return
            await super()._on_key(event)

    class Bar(Static):
        """A line of hints whose keys can be tapped (no keyboard on a
        phone): update_bar(text, [(start, end, action)])."""

        ALLOW_SELECT = False
        spans = ()

        def update_bar(self, text, spans):
            self.spans = spans
            self.update(text)

        def on_click(self, event):
            for start, end, action in self.spans:
                if start <= event.x < end:
                    event.stop()
                    self.app.call_later(self.app.run_action, action)
                    return

    class Divider(Static):
        """The rule between the list and the details: a vertical line side
        by side, a horizontal one stacked. Dragging it resizes the panes."""

        # A drag here resizes: it must not start a text selection too.
        ALLOW_SELECT = False

        def render(self):
            if self.screen.has_class("-narrow"):
                return "─" * self.size.width
            return "\n".join("│" * self.size.height)

        def on_mouse_down(self, event):
            self.capture_mouse()
            self.add_class("-dragging")
            event.stop()

        def on_mouse_move(self, event):
            if self.has_class("-dragging"):
                self.app.drag_split(event.screen_x, event.screen_y)

        def on_mouse_up(self, event):
            if self.has_class("-dragging"):
                self.release_mouse()
                self.remove_class("-dragging")
                self.app.save_split()
                event.stop()

    class Picker(App):
        ENABLE_COMMAND_PALETTE = False
        HORIZONTAL_BREAKPOINTS = [(0, "-narrow"), (NARROW, "-wide")]
        VERTICAL_BREAKPOINTS = [(0, "-short"), (SHORT, "-tall")]
        CSS = f"""
        /* As resume: a breadcrumb, the filter in a box, two rounded
           panels titled with what they hold, a status line, the keys. */
        * {{ scrollbar-size: 0 0; }}
        Screen {{ background: {BASE}; color: {TEXT}; layout: vertical; }}
        #title {{ height: 1; text-wrap: nowrap; text-overflow: ellipsis; }}
        #prompt {{
            height: 3; layout: horizontal; border: round {VIOLET};
            background: {PANEL}; padding: 0 1;
        }}
        #facets {{ width: auto; max-width: 60%; margin-right: 1; display: none; text-wrap: nowrap; text-overflow: ellipsis; }}
        #caret {{ width: 2; color: {MINT}; text-style: bold; }}
        Input {{
            border: none; height: 1; padding: 0; width: 1fr;
            background: {PANEL}; color: {TEXT};
        }}
        Input:focus {{ border: none; background: {PANEL}; }}
        Input > .input--placeholder {{ color: {DIM}; }}
        Input > .input--cursor {{ background: {MINT}; color: {BASE}; }}
        #body {{ height: 1fr; layout: horizontal; }}
        .panel {{
            border: round {BORDER}; background: {PANEL};
            border-title-color: {VIOLET}; border-title-style: bold; border-title-align: left;
            border-subtitle-color: {DIM}; border-subtitle-align: right;
        }}
        #left {{ width: 45%; min-width: 30; layout: vertical; border: round {VIOLET}; }}
        #right {{ width: 1fr; layout: vertical; padding: 0 1; }}
        /* The gap between the panels: drag it with the mouse. */
        Divider {{ width: 1; height: 1fr; background: {BASE}; color: {BASE}; }}
        Divider:hover, Divider.-dragging {{ color: {VIOLET}; }}
        OptionList {{
            border: none; padding: 0; height: 1fr; background: {PANEL}; color: {TEXT};
            text-wrap: nowrap; text-overflow: ellipsis;
        }}
        OptionList:focus {{ border: none; background-tint: transparent; }}
        OptionList > .option-list--option {{ padding: 0; }}
        OptionList > .option-list--option-highlighted {{
            background: {PICK}; color: {TEXT}; text-style: bold;
        }}
        OptionList:focus > .option-list--option-highlighted {{
            background: {PICK}; color: {TEXT}; text-style: bold;
        }}
        OptionList > .option-list--option-disabled {{ color: {TEXT}; }}
        OptionList > .option-list--option-hover {{ background: {PANEL}; }}
        #preview-box {{ height: 1fr; background: {PANEL}; }}
        #preview {{ text-wrap: nowrap; text-overflow: ellipsis; }}
        #status {{ height: 1; text-wrap: nowrap; text-overflow: ellipsis; }}
        #keys {{ height: 1; text-wrap: nowrap; text-overflow: ellipsis; }}
        Screen.-narrow #body {{ layout: vertical; }}
        Screen.-narrow #left {{ width: 100%; height: 40%; min-height: 6; }}
        Screen.-narrow #right {{ width: 100%; height: 1fr; }}
        Screen.-narrow Divider {{ width: 100%; height: 1; }}
        /* Short: no key bar. Tiny: the filter on one line (still a
           panel), no title. Short and narrow: one pane at a time, ^o flips
           between the list and the details. Phone: no padding. The boxes
           stay at every size. */
        Screen.-short #keys {{ display: none; }}
        Screen.-nopreview #right {{ display: none; }}
        Screen.-nopreview Divider {{ display: none; }}
        Screen.-short.-narrow.-nopreview.-details #right {{ display: block; }}
        Screen.-tiny #prompt {{ height: 1; border: none; }}
        Screen.-tiny #title {{ display: none; }}
        Screen.-phone #prompt {{ padding: 0; }}
        Screen.-phone #right {{ padding: 0; }}
        Screen.-phone #left {{ min-width: 0; }}
        Screen.-short.-narrow #left {{ height: 1fr; min-height: 0; }}
        Screen.-short.-narrow #right {{ display: none; }}
        Screen.-short.-narrow Divider {{ display: none; }}
        Screen.-short.-narrow.-details #left {{ display: none; }}
        Screen.-short.-narrow.-details #right {{ display: block; }}
        """
        BINDINGS = [
            Binding("enter", "choose", priority=True),
            Binding("escape", "cancel"),
            Binding("ctrl+c", "cancel", priority=True),
            Binding("ctrl+r", "refresh"),
            Binding("ctrl+o", "details", priority=True),
            Binding("f1", "help", priority=True),
            Binding("ctrl+l", "link", priority=True),
            Binding("ctrl+t", "facets", priority=True),
            Binding("down", "move(1)", priority=True),
            Binding("up", "move(-1)", priority=True),
            Binding("ctrl+n", "move(1)", priority=True),
            Binding("ctrl+p", "move(-1)", priority=True),
            Binding("pagedown", "move(10)", priority=True),
            Binding("pageup", "move(-10)", priority=True),
        ]

        def __init__(self):
            # The terminal's own palette, as the other TUIs use.
            super().__init__(ansi_color=True)
            self.shown = []
            self.shown_at = {}
            self.current_preview = None

        def compose(self):
            yield Static(id="title")
            with Horizontal(id="prompt"):
                yield Static(id="facets")
                yield Static("›", id="caret")
                yield Filter(value=query, placeholder=f"Find a {provider.noun.lower().rstrip('s')}")
            with Container(id="body"):
                with Container(id="left", classes="panel"):
                    yield Choices()
                yield Divider()
                with Container(id="right", classes="panel"):
                    with VerticalScroll(id="preview-box"):
                        yield Preview(id="preview")
            yield Bar(id="status")
            yield Bar(id="keys")

        # ------------------------------------------------------- pane split

        split = load_split()
        # ^t: {facet: {values}}, nothing chosen: no filter; --only presets it.
        facet_filter = only

        def check_action(self, action, parameters):
            # The picker's keys (priority ones too) are not the dialog's;
            # textual's own (tab) stay.
            own = {"choose", "cancel", "refresh", "details", "link", "move", "facets", "help"}
            return not (action in own and isinstance(self.screen, ModalScreen))

        def wanted(self, name):
            return facet_wanted(provider, self.facet_filter)(name)

        def action_facets(self):
            counts = {}
            for name in names:
                for facet, value in provider.facets(name).items():
                    if value:
                        counts.setdefault(facet, {}).setdefault(value, 0)
                        counts[facet][value] += 1
            # A facet with one value only filters nothing.
            counts = {f: v for f, v in counts.items() if len(v) > 1}
            self.push_screen(Facets(counts, self.facet_filter), self.facets_chosen)

        def facets_chosen(self, chosen):
            if chosen is None:
                return
            self.facet_filter = {f: v for f, v in chosen.items() if v}
            self.facet_bar()
            self.key_bar()
            self.fill(keep=self.selected())

        def facet_bar(self):
            """The facets in use, left of the filter: unmissable."""
            bar = self.query_one("#facets", Static)
            if not self.facet_filter:
                bar.display = False
                return
            text = Text(f" {FILTER_ICON} ", style=f"bold {BASE} on {GOLD}")
            text.append(" · ".join(f"{f}:{','.join(sorted(v))}" for f, v in self.facet_filter.items()),
                        style=f"bold {BASE} on {GOLD}")
            text.append(" ", style=f"on {GOLD}")
            bar.update(text)
            bar.display = True

        def apply_split(self):
            """The list's share of the body, as last dragged (in percent),
            per layout; the CSS default until then."""
            left = self.query_one("#left")
            if self.screen.has_class("-nopreview") and not self.one_panel():
                left.styles.width = "100%"
                left.styles.height = "1fr"
                self.query_one(Divider).refresh()
                return
            narrow = self.screen.has_class("-narrow")
            value = self.split.get("narrow" if narrow else "wide")
            if narrow:
                left.styles.width = None
                left.styles.height = f"{value:.2f}%" if value and not self.one_panel() else None
            else:
                left.styles.height = None
                left.styles.width = f"{value:.2f}%" if value else None
            self.query_one(Divider).refresh()

        def drag_split(self, x, y):
            body = self.query_one("#body").region
            if not body.width or not body.height:
                return
            if self.screen.has_class("-narrow"):
                rows = min(max(y - body.y, 4), body.height - 4)
                self.split["narrow"] = 100 * rows / body.height
            else:
                cols = min(max(x - body.x, 20), body.width - 20)
                self.split["wide"] = 100 * cols / body.width
            self.apply_split()
            self.call_after_refresh(self.rerender)

        def save_split(self):
            try:
                split_file.write_text(json.dumps(self.split))
            except OSError:
                pass

        def on_mount(self):
            self.screen.set_class(self.split.get("preview") is False, "-nopreview")
            self.size_classes()
            self.details_head()
            self.query_one(OptionList).can_focus = False
            self.facet_bar()
            self.fill()
            self.key_bar()
            self.query_one(Input).focus()
            self.call_after_refresh(self.apply_split)
            self.warm()

        def key_bar(self):
            """The keys that fit: less said the narrower it gets."""
            keys = [("↑↓", "move"), ("⏎", "switch", "choose")]
            if near:
                keys.append(("^l", "linked", "link"))
            keys.append(("^t", "filter ●" if self.facet_filter else "filter", "facets"))
            keys.append(("^o", "details" if self.screen.has_class("-nopreview") else "no details", "details"))
            keys += [("^r", "refresh", "refresh"), ("?", "help", "help"), ("esc", "cancel", "cancel")]
            width = self.size.width
            spans = []
            bar = keybar(*keys, spans=spans)
            for drop in ("↑↓", "esc", "^r", "^o", "^t"):
                if bar.cell_len <= width:
                    break
                keys = [k for k in keys if k[0] != drop]
                spans = []
                bar = keybar(*keys, spans=spans)
            self.query_one("#keys", Bar).update_bar(bar, spans)

        def title_bar(self):
            bar = Text()
            narrow = self.size.width < STACK
            tool = {"kubernetes": "Kubernetes", "openstack": "OpenStack"}.get(provider.mode, provider.mode)
            bar.append(f"  {tool}", style=f"bold {VIOLET}")
            if not narrow:
                bar.append("  /  ", style=DIM)
                bar.append(provider.noun, style=f"bold {TEXT}")
            if current:
                bar.append("  ·  ", style=DIM)
                bar.append("● ", style=MINT)
                bar.append(current, style=f"bold {MINT}")
            # On a phone the current entry matters more than the linked one.
            if link_name and not narrow:
                bar.append("  ·  ", style=DIM)
                bar.append(f"{link_icon} ", style=LINK)
                bar.append(link_name, style=LINK if near else DIM)
            self.query_one("#title", Static).update(bar)

        # ---------------------------------------------------------- the list

        def short(self):
            return self.size.height < SHORT

        def one_panel(self):
            return self.short() and self.size.width < NARROW

        def fill(self, keep=None):
            self.title_bar()
            self.compact = self.short()
            text = self.query_one(Input).value
            options = []
            self.shown = []
            group = None
            # The best matches first within each group, as fzf ranks them.
            for name, spans in ranked(provider, text, self.wanted if self.facet_filter else None):
                tag = provider.group(name)
                if tag != group:
                    group = tag
                    if options and not self.compact:
                        options.append(Option(Content(""), disabled=True))
                    color = ansi(provider.group_color[tag])
                    options.append(Option(Content.styled(f"  {tag}", f"bold {color}"), disabled=True))
                if name == current:
                    marker, style = Content.styled("● ", MINT), MINT
                elif name in near:
                    marker, style = Content.styled(f"{link_icon} ", LINK), LINK
                else:
                    marker, style = Content("  "), ""
                label = provider.label(name, style)
                for start, end in spans:
                    label = label.stylize(f"bold {GOLD}", start, end)
                options.append(Option(marker + label, id=name))
                self.shown.append(name)
            listing = self.query_one(OptionList)
            listing.clear_options()
            listing.add_options(options)
            self.counter()
            if self.shown:
                # The current entry first, else the one linked to the other
                # tool's: switching to it is the likely reason to be here.
                first = keep if keep in self.shown else self.shown[0]
                if not text.strip() and keep not in self.shown:
                    for wanted in [current, *near]:
                        if wanted in self.shown:
                            first = wanted
                            break
                self.highlight(first)
            else:
                self.current_preview = None
                self.query_one("#preview", Static).update(Text("no match", style="italic bright_black"))

        def on_input_changed(self, _event):
            self.fill()

        def action_move(self, by):
            if not self.shown:
                return
            name = self.selected()
            index = self.shown.index(name) if name in self.shown else 0
            self.highlight(self.shown[max(0, min(len(self.shown) - 1, index + by))], centre=False)

        def counter(self):
            """Where the selection is, right of the filter."""
            name = self.selected()
            total = len(self.shown)
            at = self.shown.index(name) + 1 if name in self.shown else 0
            status = Text(f"  {total} / {len(names)}", style=f"bold {MINT}")
            spans = []
            start = status.cell_len
            if self.facet_filter:
                status.append("  ·  ", style=DIM)
                status.append(" · ".join(f"{f} {','.join(sorted(v))}" for f, v in self.facet_filter.items()),
                              style=GOLD)
            elif not self.short():
                status.append(f"  ·  all {provider.noun.lower()}", style=DIM)
            # A tap on the filters opens the filter dialog.
            spans.append((start, status.cell_len, "facets"))
            # Short: no key bar, the essential keys here, tappable.
            if self.short():
                keys = [("⏎", "switch", "choose")]
                if self.one_panel():
                    details = self.screen.has_class("-details")
                    keys.append(("^o", "list" if details else "details", "details"))
                keys += [("^t", "filter", "facets"), ("?", "help", "help")]
                keybar(*keys, bar=status, spans=spans)
            self.query_one("#status", Bar).update_bar(status, spans)
            left = self.query_one("#left")
            left.border_title = f" {provider.noun} "
            left.border_subtitle = f" {at} of {total} " if total else None

        def details_head(self):
            """The preview's header, with "↓ more" while it overflows."""
            box = self.query_one("#preview-box")
            right = self.query_one("#right")
            right.border_title = " Details "
            hints = []
            if box.max_scroll_y - box.scroll_y > 0:
                hints.append("↓ more")
            if self.screen.has_class("-details"):
                hints.append("^o list")
            right.border_subtitle = f" {'  '.join(hints)} " if hints else None

        def more(self):
            self.details_head()

        def on_mouse_scroll_down(self, _event):
            self.call_after_refresh(self.more)

        def on_mouse_scroll_up(self, _event):
            self.call_after_refresh(self.more)

        def highlight(self, name, centre=True):
            listing = self.query_one(OptionList)
            listing.highlighted = listing.get_option_index(name)
            # A jump lands in the middle, not at the edge: what is around it
            # shows too. Moving step by step scrolls only as needed.
            # Again once laid out: right after start the list has no size yet.
            scroll = self.centre if centre else listing.scroll_to_highlight
            scroll()
            self.call_after_refresh(scroll)
            self.show(name)
            self.counter()

        def centre(self):
            listing = self.query_one(OptionList)
            if listing.highlighted is None:
                return
            # One line per option (no wrapping).
            room = listing.scrollable_content_region.height
            listing.scroll_to(y=max(0, listing.highlighted - room // 2), animate=False)

        def selected(self):
            listing = self.query_one(OptionList)
            if listing.highlighted is None:
                return None
            return listing.get_option_at_index(listing.highlighted).id

        def on_option_list_option_highlighted(self, event):
            if event.option.id and event.option.id != self.current_preview:
                self.show(event.option.id)

        def on_option_list_option_selected(self, event):
            if event.option.id:
                self.exit(event.option.id)

        # ------------------------------------------------------- the preview

        def show(self, name, refresh=False):
            self.current_preview = name
            data = None if refresh else provider.cached(name, args.max_age)
            if data is None:
                data = None if refresh else provider.cached(name, 10**9)
                if refresh or provider.auto_fetch(name):
                    # A daemon thread, not a textual thread worker: those run
                    # in asyncio's default executor, and run() waits for it
                    # on exit, so a pick would hang until a slow fetch ends.
                    threading.Thread(target=self.load, args=(name,), daemon=True).start()
            self.render_preview(name, data)
            self.query_one("#preview-box").scroll_home(animate=False)
            # The pane's width is only known once laid out.
            self.call_after_refresh(self.rerender)

        def render_preview(self, name, data):
            box = self.query_one("#preview-box")
            if data is not None:
                self.shown_at[name] = data["fetched"]
            # The content's width (no border, no padding).
            width = max(20, box.size.width)
            self.query_one("#preview", Static).update(provider.preview(name, data, width))
            self.call_after_refresh(self.more)

        def rerender(self):
            if self.current_preview:
                self.render_preview(self.current_preview, provider.cached(self.current_preview, 10**9))

        def size_classes(self):
            """The finer tiers the breakpoints do not cover."""
            self.screen.set_class(self.size.height < TINY, "-tiny")
            self.screen.set_class(self.size.width < PHONE, "-phone")

        def on_resize(self, _event):
            self.size_classes()
            # The group spacers come and go with the height.
            if getattr(self, "compact", None) is not None and self.compact != self.short():
                self.fill(keep=self.selected())
            if not self.one_panel():
                self.details(False)
            self.counter()
            self.title_bar()
            self.key_bar()
            # The breakpoint classes are set by now: narrow or wide split.
            self.call_after_refresh(self.apply_split)
            # After the new layout has been applied.
            self.set_timer(0.1, self.rerender)

        def load(self, name):
            provider.refresh(name)
            try:
                self.call_from_thread(self.loaded, name)
            except RuntimeError:
                # The app is gone: the pick is done.
                pass

        def loaded(self, name):
            if self.current_preview == name:
                self.render_preview(name, provider.cached(name, 10**9))

        def warm(self):
            """Fill the cache of every entry in a process of its own: it goes
            on after the pick, and nothing waits for it."""
            if all(provider.cached(n, args.max_age) is not None for n in names if provider.auto_fetch(n)):
                return
            try:
                subprocess.Popen(
                    [sys.executable, os.path.abspath(sys.argv[0]),
                     "--max-age", str(args.max_age), provider.mode, "warm"],
                    stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                    stderr=subprocess.DEVNULL, start_new_session=True,
                )
            except OSError:
                pass
            # What it fetches shows up when the selection gets there; and
            # the selected entry now, as soon as its file is written.
            self.set_interval(2, self.poll)

        def poll(self):
            name = self.current_preview
            if not name:
                return
            data = provider.cached(name, 10**9)
            if data and self.shown_at.get(name, 0) < data["fetched"]:
                self.render_preview(name, data)

        # ------------------------------------------------------------ actions

        def action_choose(self):
            name = self.selected()
            if name:
                self.exit(name)

        def action_link(self):
            shown = [n for n in near if n in self.shown]
            if not shown:
                return
            name = self.selected()
            # Again: the next one, when several match.
            index = (shown.index(name) + 1) % len(shown) if name in shown else 0
            self.highlight(shown[index])

        def details(self, on):
            self.screen.set_class(on, "-details")
            self.details_head()
            self.counter()
            if on:
                self.call_after_refresh(self.rerender)
            else:
                self.query_one(Input).focus()

        def action_details(self):
            """^o: one pane at a time flips between list and details; else
            the details pane comes and goes (remembered)."""
            if self.one_panel():
                self.details(not self.screen.has_class("-details"))
                return
            hide = not self.screen.has_class("-nopreview")
            self.screen.set_class(hide, "-nopreview")
            if hide:
                self.split["preview"] = False
            else:
                self.split.pop("preview", None)
            self.save_split()
            self.apply_split()
            self.key_bar()
            if not hide:
                self.call_after_refresh(self.rerender)

        def action_help(self):
            """?/F1: the keys, the taps and the shell's side."""
            out = Text()

            def section(title):
                out.append(f"\n{title}\n" if out.plain else f"{title}\n", style=f"bold {MINT}")

            def row(key, what):
                out.append(f"  {key:<14}", style=f"bold {VIOLET}")
                out.append(f"{what}\n", style=TEXT)

            section("Keys")
            row("type", "filter, fuzzy (typos are fine)")
            row("↑ ↓ ^p ^n", "move; PgUp/PgDn by ten")
            row("⏎", f"switch to the {provider.noun.lower().rstrip('s')}")
            row("^l", "jump to the one linked to the other tool's (kc ⇄ osp)")
            row("^t", "filter by group, stage, role, region...")
            row("^o", "details pane on/off (one pane: list ⇄ details)")
            row("^r", "refresh the details now")
            row("? F1", "this help (? once the filter is empty)")
            row("esc ^c", "cancel")
            section("Mouse and touch")
            row("tap", "select; tap it again (or double tap) to switch")
            row("double tap", "on a node or server: more about it")
            row("drag", "the gap between the panes resizes them")
            row("tap a hint", "in the bottom lines: does what it says")
            section("Shell")
            tool = "kc" if provider.mode == "kubernetes" else "osp"
            row(f"{tool} QUERY", "picker on QUERY; straight there if only one fits")
            row(f"{tool} -1 QUERY", "the first match, no picker")
            row(f"{tool} --prod", "any facet value as a flag: --rancher, --wlc...")
            row(f"{tool} --region X", "a facet and its value (also --region=X)")
            row(f"{tool} -a / -b", "the linked one / and switch the other tool too")
            row("<TAB>", "completes names (fuzzy), flags and values")
            out.rstrip()
            self.push_screen(RowInfo(f"{provider.mode} · help", out))

        def action_cancel(self):
            if self.screen.has_class("-details"):
                self.details(False)
                return
            self.exit(None)

        def action_refresh(self):
            if self.current_preview:
                self.show(self.current_preview, refresh=True)

    chosen = Picker().run()
    if chosen:
        choose(provider, chosen, args)
    # Without waiting for a preview still being fetched: its cache file is
    # written atomically, an abandoned fetch leaves nothing behind.
    os._exit(0 if chosen else 1)


def set_title(args):
    """Name the process as the command that ran it (kc, osp), not
    python3.14: tmux names windows after it."""
    title = "ctxpick"
    if getattr(args, "fn", None) is cmd_pick:
        title = {"kubernetes": "kc", "openstack": "osp"}.get(args.mode, title)
    try:
        import setproctitle
    except ImportError:
        return
    setproctitle.setproctitle(title)


def main():
    parser = argparse.ArgumentParser(
        description=__doc__.splitlines()[0],
        epilog="\n".join(__doc__.splitlines()[2:]),
        formatter_class=argparse.RawDescriptionHelpFormatter,
    )
    parser.add_argument("--max-age", type=int, default=MAX_AGE)
    parser.add_argument(
        "--group-order", default="",
        help="comma-separated groups to list first (default: config order)",
    )
    parser.add_argument("mode", choices=sorted(PROVIDERS))
    sub = parser.add_subparsers(dest="command", required=True)
    sub.add_parser("list").set_defaults(fn=cmd_list)
    preview = sub.add_parser("preview")
    preview.add_argument("name")
    preview.add_argument("--refresh", action="store_true")
    preview.set_defaults(fn=cmd_preview)
    warm = sub.add_parser("warm")
    warm.add_argument("--jobs", type=int, default=8)
    warm.set_defaults(fn=cmd_warm)
    pick = sub.add_parser("pick")
    pick.add_argument("query", nargs="?")
    pick.add_argument("--output", help="write the choice here, not to stdout")
    pick.add_argument("-1", "--select-1", action="store_true", help="no TUI when the query leaves one entry")
    pick.add_argument("--first", action="store_true",
                      help="no TUI: the first match of the query, as the picker lists it")
    pick.add_argument("--only", action="append", metavar="[FACET=]VALUE",
                      help="preset the ^t filter: a value of any facet (prod, rancher, a region...); repeatable, comma-separated")
    pick.add_argument("--linked", action="store_true",
                      help="no TUI: the entry linked to the other tool's current one")
    pick.set_defaults(fn=cmd_pick)
    complete = sub.add_parser("complete", help="for shell completion")
    complete.add_argument("word", nargs="?")
    complete.add_argument("--only", action="append")
    complete.add_argument("--facets", action="store_true")
    complete.set_defaults(fn=cmd_complete)
    credentials = sub.add_parser("credentials", help="openstack: the clouds.yaml of a workload cluster")
    credentials.add_argument("name")
    credentials.add_argument("--refresh", action="store_true")
    credentials.set_defaults(fn=cmd_credentials)
    args = parser.parse_args()
    set_title(args)
    try:
        provider = PROVIDERS[args.mode]([g for g in args.group_order.split(",") if g])
    except (OSError, subprocess.SubprocessError, ValueError) as error:
        print(f"ctxpick: {args.mode}: {short_error(error)}", file=sys.stderr)
        return 1
    try:
        return args.fn(provider, args) or 0
    except BrokenPipeError:
        return 0


if __name__ == "__main__":
    sys.exit(main())
