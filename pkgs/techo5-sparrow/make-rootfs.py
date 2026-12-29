"""Make the Smart Clock's root filesystem tarball from the release's.

Works on the archive itself, so owners, modes and device files stay as they are
in the release without being root.
"""

import argparse
import gzip
import io
import tarfile
from pathlib import Path

DAEMON = "usr/local/bin/techo5"
RELEASE = "etc/techo5-release"
# One set for each of Lenovo's kernels, device.conf picks.
MODULES = "lib/modules/4.4.95+"
MODULE_SETS = ("2020", "2021")
APPLETS = "etc/busybox-paths.d/busybox-extras"


def norm(name):
    return name.removeprefix("./").strip("/")


class Image:
    def __init__(self, tar, mtime):
        self.tar = tar
        self.mtime = mtime
        self.names = set()

    def copy(self, info, data=None):
        self.names.add(norm(info.name))
        self.tar.addfile(info, data)

    def _info(self, name, kind, mode):
        info = tarfile.TarInfo("./" + name)
        info.type, info.mode, info.mtime = kind, mode, self.mtime
        return info

    def parents(self, name):
        for parent in reversed(Path(name).parents):
            path = str(parent)
            if path != "." and path not in self.names:
                self.copy(self._info(path, tarfile.DIRTYPE, 0o755))

    def add(self, name, data, mode=0o644):
        if name in self.names:
            raise SystemExit(f"{name} is in the image already")
        self.parents(name)
        info = self._info(name, tarfile.REGTYPE, mode)
        info.size = len(data)
        self.copy(info, io.BytesIO(data))

    def link(self, name, target):
        if name in self.names:
            return
        self.parents(name)
        info = self._info(name, tarfile.SYMTYPE, 0o777)
        info.linkname = target
        self.copy(info)


def main():
    parser = argparse.ArgumentParser()
    for name in (
        "release",
        "apk",
        "overlay",
        "modules",
        "daemon",
        "daemon-version",
        "out",
    ):
        parser.add_argument("--" + name, required=True)
    args = parser.parse_args()

    with (
        open(args.out, "wb") as raw,
        gzip.GzipFile(filename="", fileobj=raw, mode="wb", mtime=0) as packed,
        tarfile.open(
            fileobj=packed, mode="w", format=tarfile.GNU_FORMAT
        ) as out,
        tarfile.open(args.release) as release,
    ):
        built = release.getmember("./" + RELEASE)
        image = Image(out, built.mtime)
        replaced = set()
        for info in release:
            name = norm(info.name)
            data = release.extractfile(info) if info.isreg() else None
            if name == "etc/techo5/device.conf":
                raise SystemExit("the release's image is another board's")
            if name == DAEMON:
                data = Path(args.daemon).read_bytes()
            elif name == RELEASE:
                line = data.read().decode().split(", daemon ")[0].strip()
                version = args.daemon_version
                data = f"{line}, daemon echod version {version}\n".encode()
            if isinstance(data, bytes):
                if not info.isreg():
                    raise SystemExit(f"{name} is not a plain file")
                replaced.add(name)
                info.size = len(data)
                data = io.BytesIO(data)
            image.copy(info, data)
        if replaced != {DAEMON, RELEASE}:
            raise SystemExit(f"replaced only {sorted(replaced)}")

        # An apk is gzipped tar segments in a row: signature, control, data.
        # Dotfiles at its root are the package's metadata. Alpine's install
        # script makes the applet links, from the list the package brings.
        applets = []
        with tarfile.open(args.apk, "r:gz", ignore_zeros=True) as apk:
            for info in apk:
                name = norm(info.name)
                if name.startswith(".") or name in image.names:
                    continue
                data = apk.extractfile(info) if info.isreg() else None
                if name == APPLETS:
                    text = data.read()
                    applets = text.decode().split()
                    data = io.BytesIO(text)
                info.name = "./" + name
                info.pax_headers = {}
                image.parents(name)
                image.copy(info, data)
        if "usr/sbin/udhcpd" not in applets:
            raise SystemExit("busybox-extras brings no udhcpd")
        for applet in applets:
            image.link(applet, "/bin/busybox-extras")

        overlay = Path(args.overlay)
        for path in sorted(p for p in overlay.rglob("*") if p.is_file()):
            text = path.read_bytes().replace(b"\r\n", b"\n")
            image.add(str(path.relative_to(overlay)), text)
        for kernel in MODULE_SETS:
            for module in ("bluetooth", "hci_vhci", "rfcomm"):
                file = module + ".ko"
                data = Path(args.modules, kernel, file).read_bytes()
                image.add(f"{MODULES}/{kernel}/extra/{file}", data)


main()
