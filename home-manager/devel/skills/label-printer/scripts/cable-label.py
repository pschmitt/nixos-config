#!/usr/bin/env python3
"""Render a cable flag label for the P-touch Cube (12 mm tape, 180 dpi).

Layout: [icon] TEXT  <wrap zone>  [icon] TEXT, 70 px high, ink inside the
64 px safe zone. Writes OUT.svg and OUT.png; print the PNG with
`printlabel --image OUT.png --count N`.

Needs ImageMagick (`magick`) and the DejaVu fonts.
"""

import argparse
import shutil
import subprocess
import sys
from pathlib import Path

DPI = 180
HEIGHT_MM = 9.9  # 70 px
MARGIN_MM = 2.0
ICON_GAP_MM = 1.2

# Icons are drawn in a 20 x 10 box and scaled down.
ICONS = {
    "usb": """
      <circle cx="1.6" cy="5" r="1.6" stroke="none"/>
      <path d="M1.6 5 H16.5" fill="none"/>
      <path d="M20 5 L16 2.9 L16 7.1 Z" stroke="none"/>
      <path d="M5.5 5 L8.5 2 H12.5" fill="none"/>
      <circle cx="13.2" cy="2" r="1.25" stroke="none"/>
      <path d="M8 5 L11 8 H13.2" fill="none"/>
      <rect x="12.8" y="6.8" width="2.4" height="2.4" stroke="none"/>""",
    "power": """
      <path d="M6.6 2.4 A4.2 4.2 0 1 0 13.4 2.4" fill="none"/>
      <path d="M10 0.6 V5" fill="none"/>""",
    "network": """
      <rect x="4" y="1" width="12" height="8" rx="0.6" fill="none"/>
      <path d="M7 9 V6.5 H8.5 V4.5 H11.5 V6.5 H13 V9" fill="none"/>""",
    "mi": """
      <rect x="10" y="0" width="10" height="10" rx="3.2" stroke="none"/>
      <path d="M12.4 7.5 V3.3 H16 Q17.1 3.3 17.1 4.4 V7.5 M14.75 5.3 V7.5 M18.5 3.3 V7.5"
            fill="none" stroke="#fff" stroke-width="1.2" stroke-linecap="butt"
            stroke-linejoin="round"/>""",
    "none": "",
}


def text_size_mm(text: str, font_size_mm: float) -> tuple[float, float]:
    pointsize = font_size_mm / 0.3528
    out = subprocess.run(
        [
            "magick", "-density", str(DPI), "-font", "DejaVu-Sans-Condensed-Bold",
            "-pointsize", f"{pointsize:.2f}", f"label:{text}",
            "-trim", "-format", "%w %h", "info:",
        ],
        capture_output=True, text=True, check=True,
    ).stdout.split()
    return int(out[0]) / DPI * 25.4, int(out[1]) / DPI * 25.4


def build_svg(text: str, icon: str, font_size: float, wrap: float) -> str:
    tw, th = text_size_mm(text, font_size)
    scale = 0.5
    iw, ih = (20 * scale, 10 * scale) if ICONS[icon] else (0.0, 0.0)
    tx = iw + ICON_GAP_MM if iw else 0.0
    half = tx + tw
    width = MARGIN_MM + half + wrap + half + MARGIN_MM
    x2 = MARGIN_MM + half + wrap
    base = HEIGHT_MM / 2 + th / 2

    def ticks(x: float) -> str:
        return f"M{x:.2f} 0.3 V1.4 M{x:.2f} 8.5 V9.6"

    text_xml = (text.replace("&", "&amp;").replace("<", "&lt;")
                .replace(">", "&gt;"))
    return f"""<?xml version="1.0" encoding="UTF-8"?>
<!-- Cable flag label, P-touch Cube 12 mm tape. Wrap the blank middle
     (between the tick marks) around the cable, stick the halves together. -->
<svg xmlns="http://www.w3.org/2000/svg" width="{width:.2f}mm" height="{HEIGHT_MM}mm" viewBox="0 0 {width:.2f} {HEIGHT_MM}">
  <defs>
    <g id="icon" fill="#000" stroke="#000" stroke-width="0.9" stroke-linecap="round" stroke-linejoin="round">{ICONS[icon]}
    </g>
    <g id="half">
      <use href="#icon" transform="translate(0 {(HEIGHT_MM - ih) / 2:.2f}) scale({scale})"/>
      <text x="{tx:.2f}" y="{base:.2f}" font-family="DejaVu Sans Condensed" font-weight="bold" font-size="{font_size}">{text_xml}</text>
    </g>
  </defs>
  <use href="#half" x="{MARGIN_MM}"/>
  <use href="#half" x="{x2:.2f}"/>
  <path d="{ticks(MARGIN_MM + half + 2)} {ticks(x2 - 1)}" stroke="#000" stroke-width="0.25"/>
</svg>
"""


def main() -> int:
    p = argparse.ArgumentParser(description=__doc__,
                                formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("text", help="label text, e.g. 'USB HUB'")
    p.add_argument("-o", "--out", required=True,
                   help="output path without extension (writes .svg and .png)")
    p.add_argument("-i", "--icon", choices=sorted(ICONS), default="usb")
    p.add_argument("-s", "--font-size", type=float, default=8.0,
                   help="font size in mm (default 8, about 43 px cap height)")
    p.add_argument("-w", "--wrap", type=float, default=16.0,
                   help="blank wrap zone in mm (default 16, fits USB cables)")
    p.add_argument("-p", "--preview", action="store_true",
                   help="also write OUT-preview.png, scaled 250%% with a border")
    args = p.parse_args()

    if not shutil.which("magick"):
        print("magick (ImageMagick) not found", file=sys.stderr)
        return 1

    out = Path(args.out)
    out.parent.mkdir(parents=True, exist_ok=True)
    svg, png = out.with_suffix(".svg"), out.with_suffix(".png")
    svg.write_text(build_svg(args.text, args.icon, args.font_size, args.wrap))
    subprocess.run(["magick", "-density", str(DPI), "-background", "white", str(svg),
                    "-flatten", "-alpha", "off", "-threshold", "50%", str(png)], check=True)
    if args.preview:
        subprocess.run(["magick", str(png), "-bordercolor", "gray", "-border", "1",
                        "-scale", "250%", str(out.parent / f"{out.name}-preview.png")],
                       check=True)
    size = subprocess.run(["magick", "identify", "-format", "%wx%h", str(png)],
                          capture_output=True, text=True, check=True).stdout
    print(f"{png} ({size} px, {int(size.split('x')[0]) / DPI * 25.4:.0f} mm long)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
