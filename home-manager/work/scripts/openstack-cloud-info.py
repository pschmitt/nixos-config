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

    def servers():
        result = []
        for s in conn.compute.servers():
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
    tmp = path.with_suffix(".tmp")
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


def cmd_pick(args):
    from rich.text import Text
    from textual.app import App
    from textual.binding import Binding
    from textual.containers import Container, VerticalScroll
    from textual.widgets import Footer, Input, OptionList, Static
    from textual.widgets.option_list import Option

    all_clouds = clouds()
    current = os.environ.get("OS_CLOUD")

    def tag_of(name):
        conf = all_clouds[name] or {}
        group = conf.get("group")
        if group:
            return str(group)
        return domain_tag((conf.get("auth") or {}).get("user_domain_name")) or "other"

    # Grouped (clouds.yaml "group", else the domain), in clouds.yaml order (the logins' priority).
    order = {t: i for i, t in enumerate(dict.fromkeys(tag_of(n) for n in all_clouds))}
    names = sorted(all_clouds, key=lambda n: (order[tag_of(n)], n))
    colors = {t: TAG_COLORS[i % len(TAG_COLORS)] for i, t in enumerate(order)}

    class Picker(App):
        TITLE = "OpenStack clouds"
        CSS = """
        Screen { layout: vertical; }
        #query { margin: 0 1; border: round $accent; height: 3; }
        #body { layout: horizontal; height: 1fr; }
        #clouds {
            width: 40%; min-width: 30; height: 1fr;
            border: round $panel-lighten-2; border-title-color: $text-muted;
        }
        #preview-box {
            width: 1fr; height: 1fr; padding: 0 1;
            border: round $panel-lighten-2; border-title-color: $text-muted;
        }
        #clouds > .option-list--option-highlighted {
            background: $accent 35%; text-style: bold;
        }
        #clouds > .option-list--option-disabled { color: $text; }
        Screen.-narrow #body { layout: vertical; }
        Screen.-narrow #clouds { width: 100%; height: 45%; min-height: 6; }
        Screen.-narrow #preview-box { width: 100%; height: 1fr; }
        """
        BINDINGS = [
            Binding("enter", "choose", "switch", priority=True),
            Binding("escape", "cancel", "cancel"),
            Binding("ctrl+c", "cancel", "cancel", show=False, priority=True),
            Binding("ctrl+r", "refresh", "refresh preview"),
            Binding("down", "move(1)", "down", show=False, priority=True),
            Binding("up", "move(-1)", "up", show=False, priority=True),
            Binding("pagedown", "move(10)", show=False, priority=True),
            Binding("pageup", "move(-10)", show=False, priority=True),
        ]

        HORIZONTAL_BREAKPOINTS = [(0, "-narrow"), (110, "-wide")]

        def __init__(self):
            super().__init__()
            self.shown = []
            self.chosen = None
            self.current_preview = None

        def compose(self):
            yield Input(value=args.query or "", placeholder="search clouds", id="query")
            with Container(id="body"):
                yield OptionList(id="clouds")
                with VerticalScroll(id="preview-box"):
                    yield Static(id="preview")
            yield Footer()

        def on_mount(self):
            self.query_one("#clouds").border_title = "Clouds"
            self.query_one("#preview-box").border_title = "Contents"
            self.query_one("#clouds").can_focus = False
            self.fill()
            self.query_one(Input).focus()
            self.run_worker(self.warm, thread=True, exclusive=False)

        # ---------------------------------------------------------- the list

        def fill(self):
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
                    header = Text(f" {tag}", style=f"bold {colors[tag]}")
                    options.append(Option(header, disabled=True))
                label = Text()
                label.append("● " if name == current else "  ", style="bold yellow")
                text = Text(name, style="bold yellow" if name == current else "")
                for start, end in spans:
                    text.stylize("bold green underline", start, end)
                label.append_text(text)
                options.append(Option(label, id=name))
                self.shown.append(name)
            listing = self.query_one(OptionList)
            listing.clear_options()
            listing.add_options(options)
            listing.border_subtitle = f"{len(self.shown)}/{len(names)}"
            if self.shown:
                first = current if current in self.shown and not query.strip() else self.shown[0]
                self.highlight(first)
            else:
                self.show_text(Text("no match", style="dim"))

        def on_input_changed(self, _event):
            self.fill()

        def action_move(self, by):
            if not self.shown:
                return
            selected = self.selected()
            index = self.shown.index(selected) if selected in self.shown else 0
            index = max(0, min(len(self.shown) - 1, index + by))
            self.highlight(self.shown[index])

        def highlight(self, cloud):
            listing = self.query_one(OptionList)
            listing.highlighted = listing.get_option_index(cloud)
            listing.scroll_to_highlight()
            self.show(cloud)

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
                self.chosen = event.option.id
                self.exit(self.chosen)

        # ------------------------------------------------------- the preview

        def show_text(self, text):
            self.query_one("#preview", Static).update(text)

        def show(self, cloud, refresh=False):
            self.current_preview = cloud
            conf = all_clouds.get(cloud) or {}
            data = None if refresh else cached(cloud, args.max_age)
            if data is None:
                data = None if refresh else cached(cloud, 10**9)
                self.run_worker(lambda: self.load(cloud), thread=True, group=cloud)
            if data is not None:
                self.show_text(Text.from_ansi(preview_text(cloud, conf, data)))
                self.query_one("#preview-box").scroll_home(animate=False)
            else:
                self.show_text(
                    Text.assemble((cloud, "bold yellow"), ("\n\nloading…", "dim"))
                )

        def load(self, cloud):
            data = fetch(cloud)
            store(data)
            self.call_from_thread(self.loaded, cloud)

        def loaded(self, cloud):
            if self.selected() == cloud:
                self.show(cloud)

        def warm(self):
            stale = [c for c in names if cached(c, args.max_age) is None]
            with cf.ThreadPoolExecutor(4) as pool:
                for data in pool.map(fetch, stale):
                    store(data)
                    self.call_from_thread(self.loaded, data["cloud"])

        # ------------------------------------------------------------ actions

        def action_choose(self):
            cloud = self.selected()
            if cloud:
                self.chosen = cloud
                self.exit(cloud)

        def action_cancel(self):
            self.exit(None)

        def action_refresh(self):
            cloud = self.selected()
            if cloud:
                self.show(cloud, refresh=True)

    chosen = Picker().run()
    if not chosen:
        return 1
    if args.output:
        pathlib.Path(args.output).write_text(chosen + "\n")
    else:
        print(chosen)
    return 0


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
