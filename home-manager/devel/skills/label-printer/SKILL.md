---
name: label-printer
description: Design and print labels on the Brother P-touch Cube (PT-P300BT, 12 mm tape) with printlabel - text labels, cable flag labels, labels with a logo or icon, QR codes and NetBox asset labels. Use whenever the user asks for a label, sticker, cable tag or "print a label", or when printlabel cannot find or reach the printer.
---

# Label printer (P-touch Cube)

The printer is a Brother P-touch Cube on Bluetooth, normally loaded with
12 mm tape. [printlabel](https://github.com/pschmitt/printlabel) drives it
(source: `~/devel/private/pschmitt/printlabel.git`; `printlabel --help`
and its `docs/` list all flags). `printlabel tui` is an interactive history
browser and label composer for the user; agents use the CLI. Hosts get BlueZ and printlabel from
`profiles/features/label-printer.nix` (every desktop, and fnuc).

Pairing is not needed: printlabel opens an RFCOMM connection to an unpaired
printer (verified on fnuc, 2026-12-09). The printer is `98:6E:E8:47:C9:A3`
(`PT-P300BT4590` once awake); pass `--printer <MAC>` when discovery finds
nothing. `Host is down` or `ConnectionAttemptFailed` means it is off, asleep
or connected to another device (one connection at a time): ask the user to
switch it on, then check with `bluetoothctl --timeout 15 scan on` that it
shows up by name before retrying.

Any host with the label-printer feature can print: fnuc, ge2, gk4 and the
other desktops. If the signal from the current host is weak (scan RSSI below
about -85 dBm) or it cannot reach the printer, scan from the others over SSH
and print from the one with the best RSSI. Copy the PNG over first
(`scp`), and never SSH into the host you are on. Laptops may be asleep or
away; skip the ones that do not answer.

printlabel's status output names the loaded tape (`Tape width`, `Tape
background`, `Tape foreground`); trust it over memory. Ask which tape is
loaded only if the printer is not reachable yet. On black tape the printer prints white: keep the
image black on white (inked pixels come out white), do not `--invert`. Only
QR codes need `--black`, so the modules stay dark for scanners.

On hosts with a private zsh wrapper, `printlabel` is a function that adds the
NetBox token; use `command printlabel` or the plain binary when NetBox is not
needed.

## History and reprints

printlabel keeps every label it prints (`PRINTLABEL_HISTORY_DIR`, set to
`~/Pictures/printlabel` on our hosts; one PNG plus `.meta` per label, per
host). To print an earlier label again, do not redraw it:

```sh
printlabel history                    # most recent first, numbered
printlabel history show 1             # details and image
printlabel reprint mp4 --count 2      # name contains "mp4"; a number picks the Nth
```

Look on the other label-printer hosts too when the label was printed from
there. Give new labels a findable name: the history names a label after its
text (a cable label `TEXT cable`) or an `--image` after its file name; pass
`--name` otherwise.

## Shorthand and defaults

- "cable label for X": a cable flag label, `[logo] TEXT  <wrap zone>  [logo] TEXT`,
  with a simple matching icon (USB trident, network, power, ...) in front of
  the text: `printlabel --cable --icon <icon> TEXT` (below).
- "netbox label for X": vertical by default, `printlabel --netbox <query> --vertical`
  (simple layout: QR code and asset tag). Add `--long` only when asked for
  name and serial too.

## Simple labels

```sh
printlabel 'USB HUB'                 # text, uppercase gets the bigger font
printlabel --count 3 'USB HUB'
printlabel --qr 'https://…' 'text'
printlabel --netbox <query> --vertical  # asset label, see the netbox skill
printlabel --preview …               # show it first, then ask
printlabel -o <scratch>/x.png …      # render only, to Read and check
printlabel status                    # model, loaded tape, errors
```

`--font` takes a font file or a fontconfig name (`'Fira Sans:bold'`);
`printlabel fonts QUERY` lists installed families.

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

## Cable labels

```sh
printlabel --cable --icon usb 'USB HUB' -o <scratch>/usb-hub.png   # check it
printlabel --cable --icon usb 'USB HUB' --count 3
```

Icons: `usb`, `network`, `power`, `mi` (Xiaomi logo: filled rounded square
with a knocked-out "mi"), `none`; add more in printlabel's `src/icons.rs`
(drawn in a 20 x 10 box). `--wrap MM` sets the wrap zone (default 16 mm,
enough for USB cables), `--font-size MM` the text height (default 8).

Layout: `[icon] TEXT  <wrap zone>  [icon] TEXT`. Wrap the blank middle
(between the tick marks) around the cable and stick the halves back to back;
a plain repetition reads correctly from both sides. Rendered previews go to
the scratch space, not to the home directory.
