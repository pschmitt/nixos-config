---
name: label-printer
description: Design and print labels on the Brother P-touch Cube (PT-P300BT, 12 mm tape) with printlabel - text labels, cable flag labels, labels with a logo or icon, QR codes and NetBox asset labels. Use whenever the user asks for a label, sticker, cable tag or "print a label", or when printlabel cannot find or reach the printer.
---

# Label printer (P-touch Cube)

The printer is a Brother P-touch Cube on Bluetooth, normally loaded with
12 mm tape. [printlabel](https://github.com/pschmitt/printlabel) drives it
(source: `~/devel/private/pschmitt/printlabel.git`, read its README for
all flags). Hosts get BlueZ and printlabel from
`profiles/features/label-printer.nix` (every desktop, and fnuc).

Before printing, ask the user to switch the printer on: printlabel can wake a
sleeping printer, not a powered-off one. Pair it once per host
(`bluetoothctl`, then `scan on`, `pair <MAC>`, `trust <MAC>`); after that
printlabel finds it by itself. It shows up in a scan without a name as
`98:6E:E8:47:C9:A3`. `pair` failing with `ConnectionAttemptFailed` means the
printer is asleep, off, or still connected to another host (it takes one
connection at a time). Pipe `bluetoothctl` with a pause
(`{ echo 'pair <MAC>'; sleep 20; echo quit; } | bluetoothctl`); a bare
`printf 'pair …' | bluetoothctl` exits before pairing finishes.

printlabel's status output names the loaded tape (`Tape width`, `Tape
background`, `Tape foreground`); trust it over memory. Ask which tape is
loaded only if the printer is not reachable yet. On black tape the printer prints white: keep the
image black on white (inked pixels come out white), do not `--invert`. Only
QR codes need `--black`, so the modules stay dark for scanners.

On hosts with a private zsh wrapper, `printlabel` is a function that adds the
NetBox token; use `command printlabel` or the plain binary when NetBox is not
needed.

## Simple labels

```sh
printlabel 'USB HUB'                 # text, uppercase gets the bigger font
printlabel --count 3 'USB HUB'
printlabel --qr 'https://…' 'text'
printlabel --netbox <query>          # asset label, see the netbox skill
printlabel --preview …               # show it first, then ask
```

## Custom images (logos, flag labels)

`printlabel --image file.png` prints the PNG as is: no scaling, centered
across the 128-dot head, 180 dpi (1 mm ≈ 7.09 px). The image height is the
tape axis, the width is the label length.

- Make the image 70 px high and keep the ink inside the middle 64 px (the
  safe zone for 12 mm tape, same as printlabel's QR default). Text cap height
  of about 6 mm (43 px) reads well.
- Draw an SVG in mm (`viewBox` in mm, height 9.9 mm) and render it with
  `magick -density 180 -background white x.svg -flatten -alpha off -threshold 50% x.png`.
  Thresholding avoids the encoder's dithering grey edges.
- XML comments must not contain `--`: magick then fails with
  `unable to read image data`.
- Measure text before laying it out; bold DejaVu Sans `USB HUB` at 8 mm font
  size is about 35 mm long, much wider than a guess.
- Look at a scaled-up preview (`magick x.png -scale 300% preview.png`, then
  Read it) before printing.

Cable flag label: `[logo] TEXT  <wrap zone>  [logo] TEXT`. The wrap zone is
the blank middle that goes around the cable (about 16 mm for USB cables;
small tick marks at its edges help). The two halves are stuck back to back,
and a plain repetition reads correctly from both sides.

Keep label sources under `~/Documents/labels/<topic>/` (SVG, PNG, PDF) so
they can be reprinted. Example: `~/Documents/labels/acasis-usb-hub/`.
