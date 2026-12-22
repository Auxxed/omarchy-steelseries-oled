# SteelSeries Apex OLED for Linux

**Open-source Linux driver & bar panel for the 128×40 OLED on SteelSeries Apex Pro, Apex 7, and Apex 5 keyboards (full-size & TKL) — no SteelSeries GG or Windows required.**

Website: **https://auxxed.github.io/omarchy-steelseries-oled/**

Works on **any Linux distro** (Arch, Ubuntu, Fedora, Hyprland, Sway, GNOME, KDE) as a standalone CLI + optional systemd user service (`install-standalone.sh`), AND as a full interactive bar widget & pixel-exact preview panel for [Omarchy](https://omarchy.org/).

### Key Use Cases
- **Replace SteelSeries GG on Linux** — Drive your Apex OLED directly over `hidraw` with Python's standard library, auto-reconnecting cleanly when you unplug/replug or wake from suspend.
- **Glanceable Live Info on Your Keyboard** — Stream a live clock & date, CPU/RAM/temperature meters, or MPRIS Now Playing track titles (`--watch --info clock|system|media`).
- **Custom GIFs, Text & 37 Screensaver Effects** — Import any GIF/PNG/JPG with contrast & speed controls, render typed banners in **Omarchy Block**, sketch custom 1-bit pixel art, or pipe live frames from your own scripts (`--live -`).

### Standalone Linux Quick Start (No Omarchy Needed)

```bash
git clone https://github.com/Auxxed/omarchy-steelseries-oled.git
cd omarchy-steelseries-oled
sudo ./install-udev.sh              # one-time udev rule for non-root HID access
./install-standalone.sh             # installs ~/.local/bin/steelseries-oled

steelseries-oled --watch --info clock   # or: system | media
./install-standalone.sh --service clock # optional always-on systemd user service
```

---

Omarchy plugin for the OLED on a SteelSeries Apex keyboard: the official
**OMARCHY** wordmark by default, or a 3D spin/waves/static cycle of it, the
Omarchy screensaver's text effects, a
custom GIF or still image, a random pull from a bundled or online gif
library, your own typed text — rendered in
**Omarchy Block**, a companion display font built for this plugin from the
wordmark's own letterforms — a drawing of your own, or a live info screen:
the clock, CPU/RAM/temperature, or what is playing.

A keyboard icon in the bar shows whether the GIF is looping. Click it for
status and a one-time udev install (polkit prompt). The service keeps
streaming after you unplug and replug.

![Omarchy wordmark on a 128×40 Apex OLED](preview.png)

The Apex OLED has no onboard animation storage — frames are streamed over
HID — so the onboard OLED menus will lose the fight while the service is
running. Turning Display off (or `apply.py --release`) blanks the panel.

## Gallery

The bar panel: a live, pixel-exact copy of the keyboard's screen up top, then
Logo · Effects · GIFs · Text · Info · Create tabs. Here **Surprise me** hops through
screensaver effects, with a quick flip of **Invert** in the middle
([MP4](media/panel-demo.mp4)):

<img src="media/panel-demo.gif" width="440" alt="The SteelSeries OLED panel: pressing Surprise me cycles the live OLED preview through Decrypt, Rain, Highlight, Scattered, Random Sequence and Burn, with Invert toggled on and off">

<table>
<tr>
<td align="center" width="50%"><b>Logo</b><br><img src="media/panel-logo.png" width="300" alt="Logo tab: Typewriter, Still, Spin, Waves and Screensaver (all) chips, with the wordmark spinning in the preview"></td>
<td align="center" width="50%"><b>Effects</b><br><img src="media/panel-effects.png" width="300" alt="Effects tab: a searchable grid of all 37 screensaver effects, with Fireworks playing"></td>
</tr>
<tr>
<td align="center" width="50%"><b>GIFs</b><br><img src="media/panel-images.png" width="300" alt="GIFs tab: the searchable GIF library as a three-column grid, Choose image, Last image and the Contrast slider, with Night Runner playing inverted"></td>
<td align="center" width="50%"><b>Text</b><br><img src="media/panel-text.png" width="300" alt="Text tab: the text box and style chips, with OMARCHY spinning in Omarchy Block"></td>
</tr>
<tr>
<td align="center" width="50%"><b>Info</b><br><img src="media/panel-info.png" width="300" alt="Info tab: Clock, System and Now playing chips, with the clock showing 14:06 and MON 19 OCT"></td>
<td align="center" width="50%"></td>
</tr>
</table>

### Screensaver effects

All 37 effects from Omarchy's idle screensaver, recorded from `ttfx` and
rendered pixel-for-pixel as they appear on the 128×40 OLED
([MP4](media/oled-effects.mp4)):

<img src="media/oled-effects.gif" width="560" alt="Decrypt, Fireworks, Matrix, Black Hole, Rain and Synth Grid playing on the OLED, each resolving into the Omarchy logo">

<details>
<summary>Every effect, mid-animation</summary>

<img src="media/oled-effects-gallery.png" alt="A grid of all 37 screensaver effects on the OLED, from Beams to Wipe">

</details>

### Bundled art

<table>
<tr>
<td align="center" width="50%">

**Waves**: one step of the bundled wordmark cycle

<img src="assets/omarchy-oled-waves.gif" width="320" alt="Omarchy wordmark rippling across the OLED in the waves style">

</td>
<td align="center" width="50%">

**Night Runner**: one of the two GIFs that ship with the plugin

<img src="assets/nightrunner.gif" width="320" alt="Night Runner pixel-art animation looping on the OLED">

</td>
</tr>
</table>

## Supported keyboards

Same 128×40 legacy OLED protocol:

- Apex 7 and Apex 7 TKL (`1038:1612`, `1038:1618`)
- Apex Pro and Apex Pro TKL (`1038:1610`, `1038:1614`)
- Apex 5 (`1038:161c`)

## Install

One line clones the plugin, enables it, and grants keyboard access, with no
interactive prompts:

```sh
omarchy plugin add https://github.com/Auxxed/omarchy-steelseries-oled.git --enable --yes && \
sudo ~/.config/omarchy/plugins/io.github.auxxed.steelseries-oled/install-udev.sh
```

The widget lands on the right of the bar by default. Move it with:

```sh
omarchy bar move io.github.auxxed.steelseries-oled --section center
```

Drop `--yes` if you'd rather review the plugin and pick a bar section
interactively, and drop the `sudo` line if you'd rather grant keyboard
access later from the panel (**Allow access**, one polkit prompt) instead
of the command line — see [Keyboard access](#keyboard-access) below.

Runtime is `python3` (stdlib) for HID. Importing a custom GIF or still,
typed text and the info screens need ImageMagick (`/usr/bin/magick`), and
screensaver effects on typed text need `ttfx` (`/usr/bin/ttfx`, the engine
behind Omarchy's screensaver). Omarchy ships both.

### Keyboard access

The OLED is `/dev/hidraw*` on USB vendor `1038`, interface 1. A one-time udev
rule lets the seated session write it without root. The panel can install that
rule through a polkit prompt (fixed bytes, not a copy of the plugin tree). By
hand:

```sh
sudo ~/.config/omarchy/plugins/io.github.auxxed.steelseries-oled/install-udev.sh
```

The rule is named `71-steelseries-apex-oled.rules` so `TAG+="uaccess"` is
applied before systemd seat ACLs. It sets `MODE=0660` plus `uaccess` for the
listed Apex PIDs. It does not run any program. Unplug and replug if the ACL
does not land immediately.

## Usage

Left click the bar icon to open the panel.

- **Header switch** (or right-click the bar icon, or Space): turn the OLED on
  or off. Off blanks the panel.
- **Preview**: a live copy of what the keyboard shows. The badge reads LIVE
  while streaming, IDLE while following the screensaver.
- **◐ Invert** (or I): flip black and white. The preview follows.
- **Surprise me** (or R): a random pick from the tab you're on (a logo
  style, a screensaver effect, a library GIF, or a style for your text).
- **Logo** tab: Typewriter, Still, Spin, Waves, or **Screensaver (all)**,
  which plays all 37 effects shuffled, like the real screensaver.
- **Effects** tab: a searchable grid of every screensaver effect; click one
  to loop it on its own.
- **GIFs** tab: search the library, laid out as a grid (Stick Fight and
  Night Runner ship with the plugin, the rest are fetched on demand from
  nlog.us; **Surprise me** picks one at random), **Choose image** to import
  your own GIF or still
  (png/jpg/webp/bmp, resized to 128×40 1-bit), or bring back your **Last
  image**. **Contrast** sets the 1-bit threshold for custom images.
- **Text** tab: type your own text (rendered in Omarchy Block, caps only)
  and pick a **style** (typewriter/static/spin/waves) or any of the 37
  **screensaver effects**, which run on your text the way the screensaver
  runs them on the logo. **All** plays every effect back to back in a random
  order (about 15 seconds to render). **Show** switches the OLED to it.
- **Info** tab: screens drawn live in Omarchy Block. **Clock**: the time and
  the date, nudged a pixel or two every minute so nothing burns in.
  **System**: CPU load, memory in use and the CPU temperature, as bars.
  **Now playing**: title and artist of the active MPRIS player (Spotify, a
  browser, mpv...), a long title scrolls, with a progress bar and a pause
  mark; with nothing playing it shows the clock.
- **Create** tab: draw your own 128×40 screen right on the preview. **Pen**,
  **Erase**, **Line** and **Box** tools, 1–5 px brushes (scroll on the screen
  to change size), right-click to erase, **Undo** (or Z), **Clear**, **Fill**,
  **Flip**, and **Copy screen** to start from the wordmark, your text or an
  image. Give it the logo's treatments: **Still** (updates the keyboard as
  you draw), **Typewriter**, **Spin** or **Waves**. Separate shapes animate
  like the logo's letters. Animated styles re-render a moment after you
  stop drawing; hover the screen to edit, move away to watch the loop.
  **Save** keeps a named copy (up to 16). Saving the same name updates that
  copy, and clicking a name loads it back, style included. **Delete** removes
  the selected save and leaves the canvas alone.
- **Follow screensaver**: while Omarchy's idle screensaver is up, the OLED
  plays the screensaver effects too, then goes back to whatever it was showing.
- **Sleep when idle**: Never, 5, 10 (default), 30 or 60 minutes. After that
  long without input the OLED goes dark to spare it from burn-in, and wakes on
  the next keypress. Idle inhibitors (a playing video, stay-awake) keep it lit.
- **Speed**: frame delay (also shown as fps); hidden for info screens,
  which keep their own pace.
- **Allow keyboard access** (or U) appears only when the keyboard is present
  but not writable.
- `omarchy-shell io.github.auxxed.steelseries-oled power` toggles the OLED;
  `... sleepAfter 30` sets the idle timeout (0 turns it off); `... preset
  info:clock` (or `omarchy`, `spin`, `screensaver:fireworks`, `info:system`,
  `info:media`, `custom`...) switches what it shows; `... text HELLO`
  renders and shows text; `... textStyle screensaver:matrix` (or `spin`,
  `screensaver` for all effects...) re-renders it in another style;
  `... peak on` / `peak off` runs the Peak takeover (below).

## Peak takeover

With [QuickPuff](https://github.com/Auxxed/quickpuff) running, the OLED
can follow a Puffco Peak's heat cycle:

```sh
omarchy-shell io.github.auxxed.steelseries-oled peak on    # take the OLED over
omarchy-shell io.github.auxxed.steelseries-oled peak off   # hand it back
```

It shows the chamber temperature (in QuickPuff's °F or °C), HEATING, READY
(reversed out) or COOLING, the seconds left in that phase, the heat
profile's name and a bar for the phase. The countdown ticks every second
between QuickPuff's updates.

- `off` puts back exactly what was showing. The takeover is never saved, so
  a shell restart also comes back on your own screen.
- It ends by itself once the Peak has been out of a heat cycle for about
  20 seconds, or QuickPuff has been out of reach that long, so it can't get
  stuck on a stale screen if `off` never comes.
- Picking a screen in the panel, turning the OLED off, or the OLED falling
  asleep also ends it. It plays over **Follow screensaver**.
- `peak on` answers `ok`, or why nothing happened: `oled is off`,
  `oled is asleep`, `already on`. `peak off` answers `ok` or `not on`.

`quickpuff demo` plays a pretend heat cycle through the daemon, so you can
try it without heating anything.

## Remove

```sh
omarchy plugin remove io.github.auxxed.steelseries-oled
```

If the plugin directory is already gone, delete the rule by hand:

```sh
sudo rm -f /etc/udev/rules.d/71-steelseries-apex-oled.rules
sudo udevadm control --reload-rules
```

Removal does not factory-reset the OLED. Unplug the keyboard (or open its
onboard menu) to leave the firmware logo showing again. The udev rule, if you
installed it, stays until you remove that file yourself. Saved drawings, the
current canvas, and the rest of the plugin's state stay in
`~/.local/state/omarchy/steelseries-oled.json` and
`~/.local/state/omarchy/steelseries-oled/` until you delete those yourself.

## Manual apply

```sh
# Loop the GIF in the foreground (Ctrl-C blanks the panel)
python3 ~/.config/omarchy/plugins/io.github.auxxed.steelseries-oled/apply.py

# Still wordmark only
python3 ~/.config/omarchy/plugins/io.github.auxxed.steelseries-oled/apply.py --once
python3 ~/.config/omarchy/plugins/io.github.auxxed.steelseries-oled/apply.py --invert

# Blank the panel
python3 ~/.config/omarchy/plugins/io.github.auxxed.steelseries-oled/apply.py --release

# Animate a 128x40 bitmap given as 1280 hex chars (row-major, MSB first)
python3 ~/.config/omarchy/plugins/io.github.auxxed.steelseries-oled/apply.py \
  --render-drawing "$(cat drawing.hex)" --style spin

# Render typed text (style: typewriter/static/spin/waves, screensaver:<effect>,
# or screensaver for every effect back to back; the effects need ttfx)
python3 ~/.config/omarchy/plugins/io.github.auxxed.steelseries-oled/apply.py \
  --render-text "HYPR" --style spin \
  --out-dir ~/.local/state/omarchy/steelseries-oled

# An info screen in the foreground (clock, system or media, or peak for
# the Peak takeover, which stops by itself ~20 s after the heat cycle)
python3 -I ~/.config/omarchy/plugins/io.github.auxxed.steelseries-oled/apply.py \
  --watch --info clock
```

`assets/omarchy-oled-128x40.gif` is the looping idle animation, with
`omarchy-oled-static.frames` and `omarchy-oled-spin.frames` and
`omarchy-oled-waves.frames` alongside it for the other bundled cycle steps.
Regenerate all of them from the still wordmark with `python3 make_gif.py`
(needs ImageMagick). `assets/screensaver/<effect>.frames` (one per effect,
with a `.gif` preview) come from `python3 make_screensaver.py [effect ...]`,
which records `ttfx` playing
`~/.config/omarchy/branding/screensaver.txt` on a canvas the size of the
logo and rasterises each character cell onto the 128×40 panel (needs `ttfx`
and ImageMagick). The `.png` is the same still, sized for SteelSeries GG
if you ever set a static idle screen from Windows.

Plugin files: `manifest.json`, `Service.qml`, `OledBarWidget.qml`, `OledPanel.qml`,
`invert.frag`, `apply.py`, `make_gif.py`, `make_screensaver.py`, `udev/71-steelseries-apex-oled.rules`,
`tests/`.

## How it works

A headless `service` starts `apply.py --watch`. That process finds USB vendor
`1038` on HID interface 1, then streams 642-byte feature reports (`0x61` + 640
packed pixels) at 10 fps — the same payload Linux Apex 7 tools have used for
years. JSON status lines drive the bar widget. A still is re-sent only twice a
second, and the helper exits by itself if the shell that started it goes away,
so a shell restart never leaves a second stream fighting over the panel.

The idle image lives in keyboard RAM. Firmware restores its own logo after a
power cycle unless this service is running.

Info screens are drawn by `apply.py --watch --info MODE` itself: ImageMagick
rasterizes each string once in Omarchy Block and the result is cached, so
the clock costs one render a minute and the stats draw from a small set of
numbers. CPU load comes from `/proc/stat`, memory from `/proc/meminfo`, the
temperature from the CPU's hwmon sensor (`coretemp`, `k10temp`...). The
shell sends what is playing as one JSON line on the helper's stdin; while
the panel is open the helper sends each frame back for the preview.

The Peak takeover is `apply.py --watch --info peak`. It reads QuickPuff
itself, since it already owns the frame clock, the per-second countdown and
the give-up timer. Its numbers change every second, so it rasterizes each
character once (one magick run per size) and builds strings from those,
with tabular digits that don't shift as they count. When the Peak has been
idle or QuickPuff silent for ~20 s, it prints `{"type":"peak","state":"over"}`
and the shell restarts the stream on your own preset. If the shell doesn't,
the helper exits a few seconds later and the shell restores it then.

Typed text goes through the same pipeline as a custom image: ImageMagick
rasterizes it in the chosen font, thresholds it to 1-bit at 128×40, and
`make_gif.py` turns that bitmap into an animation using the same per-letter
segmentation and spin/wave math it uses for the bundled wordmark — just
parameterized over however many letters were actually typed instead of a
fixed "OMARCHY".
A screensaver effect instead turns the bitmap into half-block art, one
character cell per pixel column and two pixel rows, and runs `ttfx` on it
with the same code that records the logo's loops (`make_screensaver.py`).
Effects timed in frames run uncapped and take well under a second; Matrix
and Thunderstorm are timed in seconds and take about ten. When an effect
finishes, the text itself is held, since many effects settle on a gradient
whose dark end is too dim for a 1-bit pixel.

## Files and safety

All state lives in `~/.local/state/omarchy/steelseries-oled.json` and the
0700 folder `~/.local/state/omarchy/steelseries-oled/`. Every read goes
through one descriptor opened without following links and checked to be a
small regular file of yours; every write is a fresh 0600 temporary renamed
into place, so a link planted at a state path is replaced, never written
through. The shell never touches those files itself: it asks `apply.py`
(`--read-settings`, `--write-settings`, `--read-drawing`, `--write-drawing`,
`--have`), always run as `/usr/bin/python3 -I` with absolute program paths,
and collects helper output a chunk at a time up to a cap. A still drawing
streams to the keyboard through the helper's stdin rather than a file. The
only network fetch is the GIF library: HTTPS to `www.nlog.us` only (a
redirect is followed only when it stays there), 40 MB at most. The Peak takeover reads QuickPuff's local socket
(`$XDG_RUNTIME_DIR/quickpuff.sock`, or `$QUICKPUFF_SOCKET`) and only ever
asks it for `status`. The socket file and the process behind it must both be
yours. A line over 1 MiB, or anything that isn't a JSON reply or event,
drops the connection, which is retried with backoff.

## Development

```sh
python3 -I tests/test_apply.py      # state files, frames, info screens, Peak, streaming
python3 -I tests/test_hardening.py  # plain-text QML, argv-only processes
```

No keyboard needed: the device is a recorder, `/proc` and `/sys` are fake
files, QuickPuff is a fake socket and the state goes to a throwaway folder. CI runs both, plus the
shader and udev-rule checks.

## Marketplace

Category **Hardware**. Tags: `bar`, `quickshell`, `system`.

## License

MIT. See [LICENSE](LICENSE).

The wordmark is the official Omarchy mark from `logo.svg` (MIT), rasterized to
the Apex OLED's 128×40 1-bit panel. Omarchy and SteelSeries names are used to
describe the hardware and desktop this plugin talks to.

`assets/fonts/OmarchyBlock-Regular.ttf` ("Omarchy Block") is a companion
display font built for this plugin: it traces the real wordmark's 15-unit
grid letterforms from `logo.svg` for O/M/A/R/C/H/Y, then extends that same
chamfered-block, staircase-diagonal construction to the rest of A–Z and
0–9, so short custom-text lockups can match the logo's style. It's a
caps-only display face — lowercase maps to the same outlines, and it has no
extended punctuation, so typed text shows in capitals and characters it
doesn't cover are skipped.

`assets/stickfight.gif` is SteelSeries' own "Stick Fight" OLED gif from their
[OLED customization blog post](https://steelseries.com/blog/steelseries-oled-gifs-and-customization-137).
`assets/nightrunner.gif` is the "Night Runner" gif from
[this r/steelseries post](https://www.reddit.com/r/steelseries/comments/zou9mm/heres_a_gif_for_the_oled_screen_featuring_michiru/).
Both ship as bundled picks in the "grab a gif" cycle; the rest come from
[nlog.us's SteelSeries OLED gif page](https://www.nlog.us/ps/steelseries_oled_gifs.html)
and are fetched on demand rather than bundled.
