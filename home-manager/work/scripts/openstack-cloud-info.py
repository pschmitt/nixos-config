"""List the clouds of clouds.yaml and show what is in one (for `osp`).

  openstack-cloud-info list            the clouds, one per line: NAME<TAB>pretty
  openstack-cloud-info preview CLOUD   servers, DNS zones and buckets of CLOUD
  openstack-cloud-info warm            fetch every cloud whose cache is stale
  openstack-cloud-info pick [QUERY]    pick a cloud in a TUI (for `osp`)

What a cloud holds is cached for --max-age seconds, so a preview is instant
once `warm` (which `osp` starts in the background) has run. One process
authenticates once per cloud and asks the services in parallel.
"""

import argparse
import concurrent.futures as cf
import json
import os
import pathlib
import re
import sys
import time

import yaml

MAX_AGE = 600


def cache_dir():
    base = os.environ.get("XDG_CACHE_HOME") or os.path.expanduser("~/.cache")
    path = pathlib.Path(base) / "openstack-cloud-info"
    path.mkdir(mode=0o700, parents=True, exist_ok=True)
    return path


def cache_file(cloud):
    return cache_dir() / (re.sub(r"[^A-Za-z0-9._@-]", "_", cloud) + ".json")


def clouds():
    path = os.environ.get("OS_CLIENT_CONFIG_FILE") or os.path.expanduser(
        "~/.config/openstack/clouds.yaml"
    )
    with open(path) as f:
        return (yaml.safe_load(f) or {}).get("clouds") or {}


class Style:
    def __init__(self, on=None):
        if on is None:
            on = sys.stdout.isatty() or os.environ.get("FZF_PREVIEW_COLUMNS")
            on = on and not os.environ.get("NO_COLOR")

        def code(n):
            return f"\033[{n}m" if on else ""

        self.reset = code(0)
        self.bold = code(1)
        self.dim = code(2)
        self.red = code(31)
        self.green = code(32)
        self.yellow = code(33)
        self.blue = code(34)
        self.magenta = code(35)
        self.cyan = code(36)


S = Style()


def short_error(error):
    text = str(error).strip().splitlines()
    text = text[0] if text else type(error).__name__
    if "not present in the service catalog" in text:
        return "not offered by this cloud"
    return text[:120]


def fetch(cloud):
    """Everything worth showing about CLOUD, as JSON-able data."""
    import openstack  # slow to import: only when something is fetched

    data = {"cloud": cloud, "fetched": time.time()}
    try:
        conn = openstack.connect(cloud=cloud)
        conn.authorize()
    except Exception as error:  # noqa: BLE001 - shown to the user
        data["error"] = short_error(error)
        return data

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
            result.append(
                {
                    "name": s.name,
                    "status": s.status,
                    "flavor": flavor,
                    "addresses": [a for _, a in sorted(addresses) if a],
                }
            )
        return sorted(result, key=lambda s: s["name"] or "")

    def zones():
        return sorted(
            ({"name": z.name, "status": z.status} for z in conn.dns.zones()),
            key=lambda z: z["name"],
        )

    def buckets():
        result = []
        for c in conn.object_store.containers():
            result.append(
                {
                    "name": c.name,
                    "objects": getattr(c, "count", None),
                    "bytes": getattr(c, "bytes", None),
                }
            )
        return sorted(result, key=lambda b: b["name"])

    parts = {"servers": servers, "zones": zones, "buckets": buckets}
    with cf.ThreadPoolExecutor(len(parts)) as pool:
        futures = {key: pool.submit(fn) for key, fn in parts.items()}
        for key, future in futures.items():
            try:
                data[key] = future.result()
            except Exception as error:  # noqa: BLE001 - shown to the user
                data[key] = {"error": short_error(error)}
    return data


def cached(cloud, max_age):
    try:
        data = json.loads(cache_file(cloud).read_text())
    except (OSError, ValueError):
        return None
    if time.time() - data.get("fetched", 0) > max_age:
        return None
    return data


def store(data):
    path = cache_file(data["cloud"])
    # Per process: the picker and a background warm may write the same cloud.
    tmp = path.with_suffix(f".{os.getpid()}.tmp")
    fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, "w") as f:
        json.dump(data, f)
    tmp.replace(path)


def get(cloud, max_age):
    data = cached(cloud, max_age)
    if data is None:
        data = fetch(cloud)
        store(data)
    return data


def ago(seconds):
    seconds = int(seconds)
    if seconds < 60:
        return "just now"
    if seconds < 3600:
        return f"{seconds // 60}m ago"
    return f"{seconds // 3600}h ago"


def size(n):
    if n is None:
        return ""
    for unit in ("B", "KiB", "MiB", "GiB", "TiB"):
        if n < 1024 or unit == "TiB":
            return f"{n:.0f} {unit}" if unit == "B" else f"{n:.1f} {unit}"
        n /= 1024
    return ""


STATUS = {
    "ACTIVE": "green",
    "SHUTOFF": "dim",
    "PAUSED": "yellow",
    "SUSPENDED": "yellow",
    "BUILD": "cyan",
    "REBOOT": "cyan",
    "HARD_REBOOT": "cyan",
    "RESIZE": "cyan",
    "ERROR": "red",
}


def section(title, items):
    count = "" if isinstance(items, dict) else f" {S.dim}({len(items)}){S.reset}"
    print(f"\n{S.bold}{S.blue}{title}{S.reset}{count}")
    if isinstance(items, dict):
        print(f"  {S.dim}unavailable: {items.get('error')}{S.reset}")
        return False
    if not items:
        print(f"  {S.dim}none{S.reset}")
        return False
    return True


def render(cloud, data, conf):
    auth = conf.get("auth") or {}
    print(f"{S.bold}{S.yellow}{cloud}{S.reset}")
    details = [
        auth.get("user_domain_name"),
        conf.get("region_name"),
        auth.get("project_id"),
    ]
    print(f"{S.dim}{' · '.join(d for d in details if d)}{S.reset}")
    print(f"{S.dim}updated {ago(time.time() - data['fetched'])}{S.reset}")

    if "error" in data:
        print(f"\n{S.red}✗ {data['error']}{S.reset}")
        return

    servers = data.get("servers", [])
    if section("Servers", servers):
        # Fixed-width columns first, the IPs (of any length) last.
        width = min(max(len(s["name"] or "") for s in servers), 40)
        status_width = max(len(s["status"] or "") for s in servers)
        flavor_width = max(len(s["flavor"] or "") for s in servers)
        for s in servers:
            color = getattr(S, STATUS.get(s["status"], "magenta"))
            ips = ", ".join(s["addresses"][:2])
            print(
                f"  {color}●{S.reset} {(s['name'] or '')[:40]:<{width}}  "
                f"{color}{(s['status'] or '').lower():<{status_width}}{S.reset}  "
                f"{S.dim}{s['flavor'] or '':<{flavor_width}}{S.reset}  "
                f"{S.cyan}{ips}{S.reset}"
            )

    zones = data.get("zones", [])
    if section("DNS zones", zones):
        for z in zones:
            mark = "" if z["status"] == "ACTIVE" else f" {S.yellow}{z['status']}{S.reset}"
            print(f"  {z['name']}{mark}")

    buckets = data.get("buckets", [])
    if section("Buckets", buckets):
        width = max(len(b["name"]) for b in buckets)
        for b in buckets:
            objects = "" if b["objects"] is None else f"{b['objects']} objects"
            print(
                f"  {b['name']:<{width}}  {S.dim}{objects:>14}  "
                f"{size(b['bytes']):>10}{S.reset}"
            )


def domain_tag(domain):
    """A short label for a domain, when clouds.yaml has no "group"."""
    return (domain or "").lower()


TAG_COLORS = ("blue", "magenta", "cyan", "green", "yellow", "red")


def preview_text(cloud, conf, data):
    """render() as ANSI text, whatever stdout is."""
    import contextlib
    import io

    global S
    saved, S = S, Style(on=True)
    buf = io.StringIO()
    try:
        with contextlib.redirect_stdout(buf):
            render(cloud, data, conf)
    finally:
        S = saved
    return buf.getvalue().rstrip("\n")


def cmd_list(_args):
    """NAME<TAB>label lines, kept short so that fzf never scrolls them."""
    current = os.environ.get("OS_CLOUD")
    all_clouds = clouds()
    tags = sorted(
        {domain_tag(((c or {}).get("auth") or {}).get("user_domain_name")) for c in all_clouds.values()}
    )
    width = max((len(t) for t in tags), default=0)
    colors = {t: TAG_COLORS[i % len(TAG_COLORS)] for i, t in enumerate(tags)}

    def tag_of(name):
        auth = (all_clouds[name] or {}).get("auth") or {}
        return domain_tag(auth.get("user_domain_name"))

    # Grouped by domain, in clouds.yaml order (the logins' priority).
    order = {t: i for i, t in enumerate(dict.fromkeys(tag_of(n) for n in all_clouds))}
    for name in sorted(all_clouds, key=lambda n: (order[tag_of(n)], n)):
        conf = all_clouds[name] or {}
        tag = tag_of(name)
        region = conf.get("region_name") or ""
        # The region prefix most names share says nothing: dim it.
        shown = name
        if region and name.startswith(region + "-"):
            shown = f"{S.dim}{region}-{S.reset}{name[len(region) + 1:]}"
        mark = f"{S.yellow}●{S.reset}" if name == current else " "
        if name == current:
            shown = f"{S.bold}{S.yellow}{name}{S.reset}"
        color = getattr(S, colors.get(tag, "dim"))
        print(f"{name}\t{mark} {color}{tag:<{width}}{S.reset} {shown}")


def cmd_preview(args):
    all_clouds = clouds()
    if args.cloud not in all_clouds:
        print(f"{S.red}no cloud {args.cloud!r} in clouds.yaml{S.reset}")
        return 1
    data = get(args.cloud, 0 if args.refresh else args.max_age)
    render(args.cloud, data, all_clouds[args.cloud] or {})
    return 0


def cmd_warm(args):
    import fcntl

    # One at a time: each osp start would otherwise add another.
    lock = open(cache_dir() / "warm.lock", "w")
    try:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except OSError:
        return 0
    stale = [c for c in clouds() if cached(c, args.max_age) is None]
    with cf.ThreadPoolExecutor(args.jobs) as pool:
        for data in pool.map(fetch, stale):
            store(data)
    return 0


def matches(query, name):
    """The spans of NAME that the words of QUERY match (all must), or None."""
    spans = []
    lower = name.lower()
    for word in query.lower().split():
        start = lower.find(word)
        if start < 0:
            return None
        spans.append((start, start + len(word)))
    return spans


# The look of the other TUIs (rworker, browser-daemon, resume): the terminal's
# own palette, cyan accent, rounded panels, a gray selection bar, and a key
# bar of cyan keys with dim descriptions.
ACCENT = "cyan"
SELECTED = "#303030"
STATUS_STYLE = {
    "ACTIVE": "green",
    "SHUTOFF": "bright_black",
    "ERROR": "bold red",
    "PAUSED": "yellow",
    "SUSPENDED": "yellow",
}


K8S = "magenta"
# One per group, in clouds.yaml order (cyan and magenta are taken).
GROUP_COLORS = ("blue", "green", "yellow", "red", "bright_blue", "bright_green")


def ansi(color):
    """A color as textual's markup names it: the terminal's palette, where
    rich's names would become fixed RGB in the option list."""
    return f"ansi_{color}"


SECTION_COLORS = {"Servers": "green", "DNS zones": "yellow", "Buckets": "blue"}


def k8s_context():
    """The current kubectl context, or None."""
    import subprocess

    try:
        out = subprocess.run(
            ["kubectl", "config", "current-context"],
            capture_output=True, text=True, timeout=5, check=True,
        )
    except (OSError, subprocess.SubprocessError):
        return None
    return out.stdout.strip() or None


def k8s_key(context):
    """What a context is called without decoration: "<icon> site (direct)"
    -> "site", "name-admin@name" -> "name"."""
    key = re.sub(r"^[^\w]+", "", context or "")
    key = re.sub(r"\s*\(.*\)\s*$", "", key).strip()
    if "@" in key:
        key = key.rsplit("@", 1)[1]
    return key


def related(cloud, key):
    """Whether CLOUD belongs to the Kubernetes cluster KEY."""
    return bool(key) and (cloud == key or cloud.endswith("-" + key))


def rich_preview(cloud, conf, data, width, color="blue", group=None):
    """The preview as rich Text, laid out for WIDTH columns (no wrapping).
    COLOR is the cloud's group's."""
    from rich.text import Text

    auth = conf.get("auth") or {}
    out = Text(no_wrap=True, overflow="ellipsis")
    out.append(f"{cloud}\n", style=f"bold {ACCENT}")
    parts = [
        (group or conf.get("group"), f"bold {color}"),
        (auth.get("user_domain_name"), color),
        (conf.get("region_name"), f"dim {color}"),
    ]
    first = True
    for text, style in parts:
        if not text:
            continue
        if not first:
            out.append(" · ", style="bright_black")
        out.append(str(text), style=style)
        first = False
    out.append("\n")
    if auth.get("project_id"):
        out.append(f"{auth['project_id']}\n", style="bright_black")
    out.append(f"updated {ago(time.time() - data['fetched'])}\n", style="bright_black")

    if "error" in data:
        out.append(f"\n✗ {data['error']}\n", style="red")
        return out

    def heading(title, items):
        out.append(f"\n{title}", style=f"bold {SECTION_COLORS.get(title, ACCENT)}")
        if isinstance(items, dict):
            out.append("\n")
            out.append(f"  unavailable: {items.get('error')}\n", style="bright_black")
            return False
        out.append(f" {len(items)}\n", style="bright_black")
        if not items:
            out.append("  none\n", style="bright_black")
            return False
        return True

    servers = data.get("servers", [])
    if heading("Servers", servers):
        status_w = max(len(x["status"] or "") for x in servers)
        flavor_w = max(len(x["flavor"] or "") for x in servers)
        # The name gets what the other columns leave, cut with "…".
        room = width - (4 + 2 + status_w + 2 + flavor_w)
        name_w = max(12, min(max(len(x["name"] or "") for x in servers), 32, room))
        # The IPs go on a line of their own when the row would not fit.
        inline = 2 + 2 + name_w + 2 + status_w + 2 + flavor_w + 2 + 15 <= width
        for x in servers:
            style = STATUS_STYLE.get(x["status"], "yellow")
            ips = ", ".join(x["addresses"][:2])
            out.append("  ● ", style=style)
            name = x["name"] or ""
            if len(name) > name_w:
                name = name[: name_w - 1] + "…"
            out.append(f"{name:<{name_w}}  ")
            out.append(f"{(x['status'] or '').lower():<{status_w}}  ", style=style)
            out.append(f"{x['flavor'] or '':<{flavor_w}}", style="bright_black")
            if inline:
                out.append(f"  {ips}\n")
            else:
                out.append(f"\n    {ips}\n", style="bright_black")

    zones = data.get("zones", [])
    if heading("DNS zones", zones):
        for z in zones:
            out.append(f"  {z['name']}")
            if z["status"] != "ACTIVE":
                out.append(f"  {z['status'].lower()}", style="yellow")
            out.append("\n")

    buckets = data.get("buckets", [])
    if heading("Buckets", buckets):
        name_w = max(len(b["name"]) for b in buckets)
        for b in buckets:
            objects = "" if b["objects"] is None else f"{b['objects']} objects"
            out.append(f"  {b['name']:<{name_w}}  ")
            out.append(f"{objects:>14}  {size(b['bytes']):>10}\n", style="bright_black")
    out.rstrip()
    return out


def cmd_pick(args):
    from rich.text import Text
    from textual.app import App
    from textual.binding import Binding
    from textual.containers import Container, Horizontal, VerticalScroll
    from textual.content import Content
    from textual.widgets import Input, OptionList, Static
    from textual.widgets.option_list import Option

    all_clouds = clouds()
    current = os.environ.get("OS_CLOUD")
    context = k8s_context()
    key = k8s_key(context)
    near = [n for n in all_clouds if related(n, key)]

    def tag_of(name):
        conf = all_clouds[name] or {}
        group = conf.get("group")
        if group:
            return str(group)
        return domain_tag((conf.get("auth") or {}).get("user_domain_name")) or "other"

    # Grouped (clouds.yaml "group", else the domain), in clouds.yaml order.
    order = {t: i for i, t in enumerate(dict.fromkeys(tag_of(n) for n in all_clouds))}
    names = sorted(all_clouds, key=lambda n: (order[tag_of(n)], n))
    group_color = {t: GROUP_COLORS[i % len(GROUP_COLORS)] for t, i in order.items()}

    def keybar(*keys):
        bar = Text(" ")
        for i, (key, what) in enumerate(keys):
            if i:
                bar.append(" · ", style="bright_black")
            bar.append(key, style=f"bold {ACCENT}")
            bar.append(f" {what}", style="bright_black")
        return bar

    class Picker(App):
        ENABLE_COMMAND_PALETTE = False
        HORIZONTAL_BREAKPOINTS = [(0, "-narrow"), (110, "-wide")]
        CSS = f"""
        /* No scrollbars: the borders say where you are instead. */
        * {{ scrollbar-size: 0 0; }}
        Screen {{ background: ansi_default; layout: vertical; }}
        #title {{ height: 1; }}
        #body {{ height: 1fr; layout: horizontal; }}
        .panel {{
            background: ansi_default;
            border: round ansi_bright_black;
            border-title-color: ansi_default;
            border-title-style: bold;
            border-subtitle-color: ansi_bright_black;
            padding: 0 1;
        }}
        #left {{ width: 40%; min-width: 30; layout: vertical; border: round ansi_{ACCENT}; }}
        #prompt {{ height: 1; layout: horizontal; margin-bottom: 1; }}
        #caret {{ width: 2; color: ansi_{ACCENT}; text-style: bold; }}
        Input {{
            border: none; height: 1; padding: 0; width: 1fr;
            background: ansi_default; color: ansi_default;
        }}
        Input:focus {{ border: none; background: ansi_default; }}
        Input > .input--placeholder {{ color: ansi_bright_black; }}
        Input > .input--cursor {{ background: ansi_{ACCENT}; color: ansi_black; }}
        OptionList {{
            border: none; padding: 0; height: 1fr; background: ansi_default;
            text-wrap: nowrap; text-overflow: ellipsis;
        }}
        OptionList:focus {{ border: none; background-tint: transparent; }}
        OptionList > .option-list--option {{ padding: 0; }}
        OptionList > .option-list--option-highlighted {{
            background: {SELECTED}; color: ansi_default; text-style: bold;
        }}
        OptionList:focus > .option-list--option-highlighted {{
            background: {SELECTED}; color: ansi_default; text-style: bold;
        }}
        OptionList > .option-list--option-disabled {{ color: ansi_default; }}
        OptionList > .option-list--option-hover {{ background: ansi_default; }}
        #preview-box {{ width: 1fr; }}
        #preview {{ text-wrap: nowrap; text-overflow: ellipsis; }}
        #title {{ text-wrap: nowrap; text-overflow: ellipsis; }}
        #keys {{ height: 1; }}
        Screen.-narrow #body {{ layout: vertical; }}
        Screen.-narrow #left {{ width: 100%; height: 45%; min-height: 8; }}
        Screen.-narrow #preview-box {{ width: 100%; height: 1fr; }}
        """
        BINDINGS = [
            Binding("enter", "choose", priority=True),
            Binding("escape", "cancel"),
            Binding("ctrl+c", "cancel", priority=True),
            Binding("ctrl+r", "refresh"),
            Binding("ctrl+k", "k8s", priority=True),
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
            with Container(id="body"):
                with Container(id="left", classes="panel"):
                    with Horizontal(id="prompt"):
                        yield Static("›", id="caret")
                        yield Input(value=args.query or "", placeholder="filter")
                    yield OptionList()
                with VerticalScroll(id="preview-box", classes="panel"):
                    yield Static(id="preview")
            keys = [("↑↓", "move"), ("⏎", "switch")]
            if near:
                keys.append(("^k", "k8s"))
            keys += [("^r", "refresh"), ("esc", "cancel")]
            yield Static(keybar(*keys), id="keys")

        def on_mount(self):
            self.query_one("#left").border_title = " Clouds "
            self.query_one("#preview-box").border_title = " Details "
            self.query_one(OptionList).can_focus = False
            self.fill()
            self.query_one(Input).focus()
            self.warm()

        def title_bar(self):
            bar = Text()
            bar.append(" osp ", style=f"bold black on {ACCENT}")
            if key:
                bar.append("  ⎈ ", style=K8S)
                bar.append(key, style=K8S if near else "bright_black")
            if current:
                bar.append("  ● ", style=ACCENT)
                bar.append(current, style=ACCENT)
            self.query_one("#title", Static).update(bar)

        # ---------------------------------------------------------- the list

        def fill(self):
            self.title_bar()
            query = self.query_one(Input).value
            options = []
            self.shown = []
            group = None
            for name in names:
                spans = matches(query, name) if query.strip() else []
                if spans is None:
                    continue
                tag = tag_of(name)
                if tag != group:
                    group = tag
                    if options:
                        options.append(Option(Content(""), disabled=True))
                    options.append(Option(Content.styled(f"  {tag}", f"bold {ansi(group_color[tag])}"), disabled=True))
                if name == current:
                    marker, style = Content.styled("● ", ansi(ACCENT)), ansi(ACCENT)
                elif name in near:
                    marker, style = Content.styled("⎈ ", ansi(K8S)), ansi(K8S)
                else:
                    marker, style = Content("  "), ""
                text = Content.styled(name, style) if style else Content(name)
                for start, end in spans:
                    text = text.stylize(f"bold {ansi(ACCENT)}", start, end)
                options.append(Option(marker + text, id=name))
                self.shown.append(name)
            listing = self.query_one(OptionList)
            listing.clear_options()
            listing.add_options(options)
            self.counter()
            if self.shown:
                # The cloud of the kubectl context first: switching to it is
                # the likely reason to be here.
                first = self.shown[0]
                if not query.strip():
                    for wanted in [*near, current]:
                        if wanted in self.shown:
                            first = wanted
                            break
                self.highlight(first)
            else:
                self.current_preview = None
                self.query_one("#preview", Static).update(Text("no match", style="bright_black"))

        def on_input_changed(self, _event):
            self.fill()

        def action_move(self, by):
            if not self.shown:
                return
            cloud = self.selected()
            index = self.shown.index(cloud) if cloud in self.shown else 0
            self.highlight(self.shown[max(0, min(len(self.shown) - 1, index + by))])

        def counter(self):
            """Where the selection is, in the list's bottom border."""
            cloud = self.selected()
            total = len(self.shown)
            at = self.shown.index(cloud) + 1 if cloud in self.shown else 0
            filtered = "" if total == len(names) else f" of {len(names)}"
            self.query_one("#left").border_subtitle = f" {at}/{total}{filtered} "

        def more(self):
            """"↓ more" in the preview's bottom border while it overflows."""
            box = self.query_one("#preview-box")
            below = box.max_scroll_y - box.scroll_y > 0
            box.border_subtitle = " ↓ more " if below else ""

        def on_mouse_scroll_down(self, _event):
            self.call_after_refresh(self.more)

        def on_mouse_scroll_up(self, _event):
            self.call_after_refresh(self.more)

        def highlight(self, cloud):
            listing = self.query_one(OptionList)
            listing.highlighted = listing.get_option_index(cloud)
            # Again once laid out: right after start the list has no size yet.
            listing.scroll_to_highlight()
            self.call_after_refresh(listing.scroll_to_highlight)
            self.show(cloud)
            self.counter()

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

        def show(self, cloud, refresh=False):
            self.current_preview = cloud
            data = None if refresh else cached(cloud, args.max_age)
            if data is None:
                data = None if refresh else cached(cloud, 10**9)
                self.run_worker(lambda: self.load(cloud), thread=True, group=cloud)
            self.render_preview(cloud, data)
            self.query_one("#preview-box").scroll_home(animate=False)
            # The pane's width is only known once laid out.
            self.call_after_refresh(self.rerender)

        def render_preview(self, cloud, data):
            box = self.query_one("#preview-box")
            preview = self.query_one("#preview", Static)
            if data is None:
                preview.update(Text.assemble((cloud, f"bold {ACCENT}"), ("\n\nloading…", "bright_black")))
                return
            self.shown_at[cloud] = data["fetched"]
            width = max(20, box.size.width - 4)
            tag = tag_of(cloud)
            preview.update(
                rich_preview(cloud, all_clouds.get(cloud) or {}, data, width, group_color[tag], tag)
            )
            self.call_after_refresh(self.more)

        def rerender(self):
            if self.current_preview:
                self.render_preview(self.current_preview, cached(self.current_preview, 10**9))

        def on_resize(self, _event):
            # After the new layout has been applied.
            self.set_timer(0.1, self.rerender)

        def load(self, cloud):
            data = fetch(cloud)
            store(data)
            self.call_from_thread(self.loaded, cloud)

        def loaded(self, cloud):
            if self.current_preview == cloud:
                self.render_preview(cloud, cached(cloud, 10**9))

        def warm(self):
            """Fill the cache of every cloud in a process of its own: it goes
            on after the pick, and nothing waits for it."""
            import subprocess

            if all(cached(c, args.max_age) is not None for c in names):
                return
            try:
                subprocess.Popen(
                    [sys.executable, os.path.abspath(sys.argv[0]),
                     "--max-age", str(args.max_age), "warm"],
                    stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                    stderr=subprocess.DEVNULL, start_new_session=True,
                )
            except OSError:
                pass
            # What it fetches shows up when the selection gets there; and
            # the selected cloud now, as soon as its file is written.
            self.set_interval(2, self.poll)

        def poll(self):
            cloud = self.current_preview
            if cloud and self.shown_at.get(cloud, 0) < self.fetched_at(cloud):
                self.render_preview(cloud, cached(cloud, 10**9))

        def fetched_at(self, cloud):
            data = cached(cloud, 10**9)
            return data["fetched"] if data else 0

        # ------------------------------------------------------------ actions

        def action_choose(self):
            cloud = self.selected()
            if cloud:
                self.exit(cloud)

        def action_k8s(self):
            shown = [n for n in near if n in self.shown]
            if not shown:
                return
            cloud = self.selected()
            # Again: the next one, when several clouds match.
            index = (shown.index(cloud) + 1) % len(shown) if cloud in shown else 0
            self.highlight(shown[index])

        def action_cancel(self):
            self.exit(None)

        def action_refresh(self):
            if self.current_preview:
                self.show(self.current_preview, refresh=True)

    chosen = Picker().run()
    if chosen:
        if args.output:
            pathlib.Path(args.output).write_text(chosen + "\n")
        else:
            print(chosen, flush=True)
    # Without waiting for a preview still being fetched: its cache file is
    # written atomically, an abandoned fetch leaves nothing behind.
    os._exit(0 if chosen else 1)


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--max-age", type=int, default=MAX_AGE)
    sub = parser.add_subparsers(dest="command", required=True)
    sub.add_parser("list").set_defaults(fn=cmd_list)
    preview = sub.add_parser("preview")
    preview.add_argument("cloud")
    preview.add_argument("--refresh", action="store_true")
    preview.set_defaults(fn=cmd_preview)
    warm = sub.add_parser("warm")
    warm.add_argument("--jobs", type=int, default=4)
    warm.set_defaults(fn=cmd_warm)
    pick = sub.add_parser("pick")
    pick.add_argument("query", nargs="?")
    pick.add_argument("--output", help="write the chosen cloud here, not to stdout")
    pick.set_defaults(fn=cmd_pick)
    args = parser.parse_args()
    try:
        return args.fn(args) or 0
    except BrokenPipeError:
        return 0


if __name__ == "__main__":
    sys.exit(main())
