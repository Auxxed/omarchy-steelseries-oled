import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland
import Quickshell.Services.Mpris
import Quickshell.Wayland

// Headless service: stream the Omarchy GIF to a SteelSeries Apex OLED.
// apply.py watches hidraw. The bar widget reads status from this singleton.
Item {
  id: root

  property var manifest: null
  property var shell: null
  property bool stopping: false
  property bool enabled: true
  property bool settingsLoaded: false
  property string preset: "omarchy"
  property bool hasCustom: false
  readonly property bool isCustom: preset === "custom"
  readonly property bool isStatic: preset === "static"
  readonly property bool isSpin: preset === "spin"
  readonly property bool isWaves: preset === "waves"
  // "screensaver" plays every effect in a fresh random order (like the real
  // screensaver); "screensaver:<effect>" loops just that one.
  readonly property bool isScreensaver: isScreensaverPreset(preset)
  readonly property bool isText: preset === "text"
  readonly property bool isDraw: preset === "draw"
  // Info screens apply.py draws itself: "info:clock", "info:system" (CPU,
  // RAM and temperature) and "info:media" (what is playing, from MPRIS).
  readonly property bool isInfo: isInfoPreset(preset)
  readonly property string infoMode: isInfo ? preset.slice(5) : ""
  readonly property var infoModes: ["clock", "system", "media"]
  readonly property var infoLabels: ({ "clock": "Clock", "system": "System", "media": "Now playing" })
  // The frame an info screen shows, sent back by apply.py while a panel
  // is open (previewWanted), for the panel's live copy.
  property var infoPixels: blankPixels()
  property int infoRev: 0
  property bool previewWanted: false
  onPreviewWantedChanged: sendInfo({ preview: previewWanted })

  // Peak takeover (IPC `peak on|off`): apply.py --info peak shows a Puffco
  // Peak's heat cycle, read from the QuickPuff daemon, over whatever is
  // showing. Nothing else changes and this is never saved, so ending it
  // (or a shell restart) brings back exactly the user's own screen. It
  // ends on "off", on any change of screen, when the OLED is switched off
  // or falls asleep, and by itself when apply.py says the Peak has been
  // out of a heat cycle (or QuickPuff out of reach) for ~20 s.
  property bool peakActive: false
  // The stream reads JSON on stdin: an info screen, or the Peak.
  readonly property bool streamReadsJson: peakActive || (!guestActive && isInfo && !idleSyncActive)
  readonly property string showingLabel: peakActive ? "Puffco Peak" : (guestActive ? guestLabel : sourceLabel)

  // Guest takeover (IPC `guest on NAME` / `guest off`): another program
  // draws the screen. It writes whole 128x40 frames, as 1280 hex digits (the
  // Create tab's format), to $XDG_RUNTIME_DIR/oled-guest/NAME.hex, and
  // apply.py --guest NAME shows the newest one. Like the Peak it is never
  // saved. The Peak outranks it; sleep and the off switch pause it; picking a
  // screen here ends it and leaves guestDismissed set, which `guest status`
  // reports so the guest knows it was sent away. apply.py ends it by itself
  // when the file has not been written for ten seconds.
  property bool guestActive: false
  property string guestName: ""
  property bool guestDismissed: false
  readonly property string guestLabel: guestName.charAt(0).toUpperCase() + guestName.slice(1)

  function startGuest(name) {
    if (!settingsLoaded || pluginDir === "") return "not ready"
    name = String(name || "")
    if (!/^[a-z0-9][a-z0-9-]{0,23}$/.test(name)) return "name is 1 to 24 of a-z, 0-9 and -"
    guestDismissed = false
    if (guestActive && guestName === name) return "already on"
    guestName = name
    guestActive = true
    if (enabled && !sleeping && !peakActive) startWatch()
    return "ok"
  }

  function endGuest() {
    if (!guestActive) return false
    guestActive = false
    if (!peakActive) startWatch()
    return true
  }

  function dismissGuest() {
    if (!guestActive) return
    guestActive = false
    guestDismissed = true
  }

  // Create tab: a 128x40 1-bit drawing, painted in the panel and streamed
  // live. Pixels live here (not in the panel) so the drawing survives the
  // panel closing; drawRev bumps on every change since in-place array edits
  // don't notify bindings. A still drawing streams live: each edit goes to
  // apply.py --watch --live - as one hex line on its stdin, and the canvas is
  // saved (drawing.hex) once you pause.
  readonly property int oledW: 128
  readonly property int oledH: 40
  property var drawPixels: blankPixels()
  property int drawRev: 0
  property bool hasDrawing: false
  property var drawUndoStack: []
  property var strokeBase: null
  property bool drawFromBusy: false
  // Same treatments as the wordmark/text. "static" streams the canvas live;
  // the others are rendered to draw.frames a moment after you stop drawing.
  property string drawStyle: "typewriter"
  readonly property var drawStyleOrder: ["static", "typewriter", "spin", "waves"]
  readonly property bool drawAnimated: drawStyle !== "static"
  // Named copies of the canvas. The live drawing stays in drawing.hex; these
  // are the ones the Create tab can load back. Capped so settings stay small.
  property var savedDrawings: []
  property int drawSaveSeq: 1
  property string activeDrawSave: ""
  readonly property int maxDrawSaves: 16
  property int drawDelayMs: 100
  property int drawPreviewRev: 0
  property int pendingDrawRev: 0
  property bool drawPreviewStale: true
  property bool drawRenderBusy: false
  property bool drawRenderQueued: false

  // Custom typed text, rendered with the same typewriter/static/spin/waves
  // styles as the bundled Omarchy wordmark (see apply.py's render_text()),
  // or with the logo's screensaver effects: textStyle "screensaver:<effect>"
  // for one, "screensaver" for all of them back to back.
  property string customText: ""
  property string textStyle: "typewriter"
  // The style a text render in flight is producing, for the panel.
  property string renderingTextStyle: ""
  property string textFont: "omarchy"
  property int textDelayMs: 100
  property bool hasText: false
  readonly property var textStyleOrder: ["typewriter", "static", "spin", "waves"]
  readonly property var textFontOrder: ["omarchy"]
  readonly property var textFontLabels: ({ "omarchy": "Omarchy Block" })
  // Set when the saved text was rendered in a font that no longer exists
  // (JetBrains Mono); it gets re-rendered in Omarchy Block before it's shown.
  property bool textStale: false
  // Which kind of result importProcess is currently producing, so its single
  // onExited handler knows whether to land on the "custom" or "text" preset.
  property string pendingKind: "custom"

  // Idle sync: while Omarchy's screensaver window is up, play the screensaver
  // loop regardless of preset, then drop back. Tracked from Hyprland's window
  // events the same way the shell's idle service does.
  property bool idleSync: true
  property var screensaverWindows: ({})
  property int screensaverWindowCount: 0
  readonly property string screensaverClass: "org.omarchy.screensaver"
  readonly property bool idleSyncActive: idleSync && screensaverWindowCount > 0
  onIdleSyncActiveChanged: if (settingsLoaded && enabled) startWatch()

  // Burn-in guard: after this many idle minutes (0 = never) the OLED goes
  // dark until the next input. Uses the same ext-idle-notify monitor as the
  // shell's idle service, so idle inhibitors (video, stay-awake) keep it lit.
  property int sleepMinutes: 10
  readonly property var sleepOptions: [0, 5, 10, 30, 60]
  readonly property bool sleeping: sleepMinutes > 0 && idleMonitor.isIdle
  onSleepingChanged: {
    if (!settingsLoaded || !enabled) return
    if (sleeping) {
      peakActive = false
      stopWatch()
    } else {
      startWatch()
    }
  }

  // Restarts are sequenced: the old helper must exit before the new one
  // starts, and only an exit nobody asked for arms the crash-retry timer.
  // (Re-arming it on every intentional kill restarted the stream every 5 s.)
  property bool restartQueued: false
  property bool releaseQueued: false

  property bool invert: false
  property int threshold: 50
  property int delayMs: 100
  // The imported gif's speed, which the other screens' speeds must not
  // replace: as last set, and (before that was saved) as its file says.
  property int customDelayMs: 0
  property int customFileDelayMs: 0
  property string sourceLabel: "Omarchy"
  // The last import's name, kept apart from sourceLabel (which follows the
  // preset), so going back to the custom GIF shows its name again.
  property string customLabel: ""
  property string sourceFile: ""
  // Per-kind preview revision, bumped only when that kind is actually
  // (re)rendered — not on a plain preset switch, since the file for the
  // current revision is still perfectly valid then. See preview_paths() in
  // apply.py and customPreview/textPreview below.
  property int customPreviewRev: 0
  property int textPreviewRev: 0
  property int pendingPreviewSuffix: 0
  property bool importBusy: false
  property bool pickBusy: false
  property int webGifIndex: -1
  // Gifs on nlog.us's SteelSeries OLED gif page (../content/steelseries/<file>),
  // named by what they actually show and sorted alphabetically for the cycle.
  // Delete any entry here to drop it from the "grab a gif" cycle. Entries with
  // `path` instead of `file` are imported straight from a bundled asset file
  // (ships with the plugin) rather than fetched from nlog.us.
  readonly property var webGifs: [
    { path: pluginDir + "/assets/stickfight.gif", name: 'Stick Fight' },
    { path: pluginDir + "/assets/nightrunner.gif", name: 'Night Runner' },
    { file: "2TP0MFR.gif", name: "Bad & Boujee" },
    { file: "vaNQK2n.gif", name: "Bar Wave" },
    { file: "t8IJvJi.gif", name: "Be Free!" },
    { file: "dIjeOFq.gif", name: "Bongo Cat" },
    { file: "eoimUey.gif", name: "Boom Headshot" },
    { file: "WnHOHQG.gif", name: "Butterfly Bloom" },
    { file: "8Vhseur.gif", name: "Cheshire Grin" },
    { file: "3pdYDmI.gif", name: "Chevron Swipe" },
    { file: "U8V5hMB.gif", name: "Crescent Orbit" },
    { file: "JQxBkTD.gif", name: "Dot People" },
    { file: "SjK1UNF.gif", name: "Error Glitch" },
    { file: "62LWpGW.gif", name: "Fish Chase" },
    { file: "OrHjqAB.gif", name: "Gone" },
    { file: "2XENnwN.gif", name: "Google It" },
    { file: "bJPgpEm.gif", name: "Heart Gun" },
    { file: "uuuX9AD.gif", name: "Heart Ripple" },
    { file: "kMu9kfg.gif", name: "Heartbeat" },
    { file: "eCqylDb.gif", name: "Hero Faces", delayScale: 2 },
    { file: "lpUt5va.gif", name: "Hypno Spiral" },
    { file: "KkzXklj.gif", name: "I Don't…", delayScale: 2 },
    { file: "Kc954CN.gif", name: "I Love You" },
    { file: "87SFGzU.gif", name: "Infinite Love" },
    { file: "bAgUQ6E.gif", name: "Kaleidoscope" },
    { file: "V338gWl.gif", name: "Labs Glitch" },
    { file: "XtEnXuP.gif", name: "Leg Raises" },
    { file: "CQjFPee.gif", name: "Line Art Figure" },
    { file: "hQ0YH0C.gif", name: "Mesh Sphere" },
    { file: "RPUf7R8.gif", name: "Morphing Orb" },
    { file: "tzgjo4a.gif", name: "One-Line Drawing" },
    { file: "qh7IJt7.gif", name: "PC Master Race" },
    { file: "8AlisMe.gif", name: "Pixel Ghost" },
    { file: "5yZGqLK.gif", name: "Polka Dot Melt" },
    { file: "AGFUdgz.gif", name: "Press Start" },
    { file: "FvJiQKE.gif", name: "Ripple Rings" },
    { file: "pKFkBUl.gif", name: "Rolling Ball" },
    { file: "c0BnYJc.gif", name: "Running Cat" },
    { file: "NKuoo8B.gif", name: "Say Hi" },
    { file: "A4pFWMK.gif", name: "Scribble Out" },
    { file: "Wp9kcdN.gif", name: "Sloshing Orb" },
    { file: "9Mf0FTR.gif", name: "Space Shooter" },
    { file: "8mtMros.gif", name: "Spinning Polygons" },
    { file: "0qklJOz.gif", name: "Sticker Bomb" },
    { file: "FQmwbkd.gif", name: "Sunbather" },
    { file: "eTQFQ30.gif", name: "The Darkness" },
    { file: "MkxpfgN.gif", name: "The End" },
    { file: "vrvbSoS.gif", name: "Vortex" },
    { file: "yaMRvBI.gif", name: "Walk the Dog" },
    { file: "qLb6Dg0.gif", name: "Warp Pulse" },
    { file: "xKCwq7P.gif", name: "Warped Stripes" },
    { file: "Lkc25Tp.gif", name: "Watching Eye" }
  ]
  property bool keepDelayOnImport: false
  // Contrast moved again while an import was running: apply it afterwards.
  property bool reimportQueued: false

  readonly property string home: Quickshell.env("HOME") || ""
  readonly property string stateHome: Quickshell.env("XDG_STATE_HOME") || (home + "/.local/state")
  readonly property string settingsPath: stateHome + "/omarchy/steelseries-oled.json"
  readonly property string customDir: stateHome + "/omarchy/steelseries-oled"
  readonly property string customFrames: customDir + "/custom.frames"
  readonly property string customRest: customDir + "/custom.bin"
  // Rev-stamped so every revision is a genuinely new file — Qt's AnimatedImage
  // pixmap cache can serve a stale frame if the same path gets overwritten
  // in place, even with a cache-busting URL fragment (apply.py prunes the
  // previous rev's files when it writes a new one).
  readonly property string customPreview: customDir + "/preview-" + customPreviewRev + ".gif"
  readonly property string customSource: customDir + "/" + (sourceFile !== "" ? sourceFile : "source.gif")
  readonly property string textFrames: customDir + "/text.frames"
  readonly property string textRest: customDir + "/text.bin"
  readonly property string textPreview: customDir + "/text-preview-" + textPreviewRev + ".gif"
  readonly property string drawFramesPath: customDir + "/draw.frames"
  readonly property string drawBinPath: customDir + "/draw.bin"
  readonly property string drawPreview: customDir + "/draw-preview-" + drawPreviewRev + ".gif"

  readonly property string pluginDir: {
    var url = String(Qt.resolvedUrl("."))
    if (url.indexOf("file://") === 0)
      url = url.slice(7)
    if (url.length && url.charAt(url.length - 1) === "/")
      url = url.slice(0, url.length - 1)
    return url
  }
  readonly property string helper: pluginDir + "/apply.py"
  readonly property string udevDest: "/etc/udev/rules.d/71-steelseries-apex-oled.rules"
  // Exact bytes of udev/71-steelseries-apex-oled.rules. pkexec writes these
  // from argv; the plugin tree is never opened as root.
  readonly property string udevRuleHex: "2320537465656c5365726965732041706578204f4c4544202850726f202f2037202f20352c2066756c6c2d73697a6520616e6420544b4c292e0a23205441472b3d227561636365737322206c65747320746865207365617465642075736572207772697465207468652076656e646f7220686964726177206e6f646520776974686f75740a23206265696e6720696e2074686520696e7075742067726f75702e20546869732066696c65206973206e616d65642037312d20736f2037332d736561742d6c6174652e72756c65730a23207374696c6c206170706c696573207468652041434c3b20612039392d2072756c6520697320746f6f206c61746520616e6420616363657373206e65766572206c616e64732e0a2320546869732072756c6520646f6573206e6f742072756e20616e792070726f6772616d2e0a4b45524e454c3d3d226869647261772a222c2053554253595354454d3d3d22686964726177222c2041545452537b696456656e646f727d3d3d2231303338222c2041545452537b696450726f647563747d3d3d22313631307c313631327c313631347c313631387c31363163222c204d4f44453d2230363630222c2047524f55503d22696e707574222c205441472b3d2275616363657373220a"

  property string state: "starting"
  property string devicePath: ""
  property string lastError: ""
  property bool permission: true
  property bool udevBusy: false

  readonly property bool present: state === "looping" || state === "denied"
  readonly property bool looping: enabled && state === "looping"
  readonly property bool needsUdev: enabled && present && !permission
  readonly property string defaultPreview: pluginDir + "/assets/omarchy-oled-128x40.gif"
  readonly property string staticPreview: pluginDir + "/assets/omarchy-oled-128x40.png"
  readonly property string staticFrames: pluginDir + "/assets/omarchy-oled-static.frames"
  readonly property string spinPreview: pluginDir + "/assets/omarchy-oled-spin.gif"
  readonly property string spinFrames: pluginDir + "/assets/omarchy-oled-spin.frames"
  readonly property string wavesPreview: pluginDir + "/assets/omarchy-oled-waves.gif"
  readonly property string wavesFrames: pluginDir + "/assets/omarchy-oled-waves.frames"
  readonly property string screensaverDir: pluginDir + "/assets/screensaver"
  readonly property int screensaverDelayMs: 60
  // Every effect make_screensaver.py records (one assets/screensaver/<name>.frames each).
  readonly property var screensaverEffects: [
    "beams", "binarypath", "blackhole", "bouncyballs", "bubbles", "burn",
    "colorshift", "crumble", "decrypt", "errorcorrect", "expand", "fireworks",
    "highlight", "laseretch", "matrix", "middleout", "orbittingvolley",
    "overflow", "pour", "print", "rain", "randomsequence", "rings", "scattered",
    "slice", "slide", "smoke", "spotlights", "spray", "swarm", "sweep",
    "synthgrid", "thunderstorm", "unstable", "vhstape", "waves", "wipe"
  ]
  readonly property var screensaverEffectLabels: ({
    "binarypath": "Binary Path", "blackhole": "Black Hole", "bouncyballs": "Bouncy Balls",
    "colorshift": "Color Shift", "errorcorrect": "Error Correct", "laseretch": "Laser Etch",
    "middleout": "Middle Out", "orbittingvolley": "Orbiting Volley",
    "randomsequence": "Random Sequence", "synthgrid": "Synth Grid", "vhstape": "VHS Tape"
  })
  readonly property string bundledRest: pluginDir + "/assets/omarchy-oled-128x40.bin"
  readonly property var bundledOrder: ["omarchy", "static", "spin", "waves", "screensaver"]
  readonly property var bundledLabels: ({ "omarchy": "Typewriter", "static": "Still", "spin": "Spin", "waves": "Waves", "screensaver": "Screensaver (all)" })
  // Right-click menu: the cycle above, then each screensaver effect on its own.
  readonly property var bundledMenuItems: {
    var out = []
    for (var i = 0; i < bundledOrder.length; i++)
      out.push({ preset: bundledOrder[i], label: bundledLabels[bundledOrder[i]] })
    for (var j = 0; j < screensaverEffects.length; j++)
      out.push({ preset: "screensaver:" + screensaverEffects[j], label: "Screensaver: " + effectLabel(screensaverEffects[j]) })
    return out
  }

  function isInfoPreset(name) {
    name = String(name || "")
    return name.indexOf("info:") === 0 && infoModes.indexOf(name.slice(5)) !== -1
  }

  function isScreensaverPreset(name) {
    name = String(name || "")
    if (name === "screensaver") return true
    return name.indexOf("screensaver:") === 0 && screensaverEffects.indexOf(name.slice(12)) !== -1
  }

  function effectLabel(effect) {
    return screensaverEffectLabels[effect] || (effect.charAt(0).toUpperCase() + effect.slice(1))
  }

  function screensaverLabel(name) {
    return name === "screensaver" ? "Screensaver" : "Screensaver: " + effectLabel(name.slice(12))
  }

  function isTextStyle(style) {
    return textStyleOrder.indexOf(style) !== -1 || isScreensaverPreset(style)
  }

  function textStyleLabel(style) {
    if (style === "screensaver") return "All effects"
    if (isScreensaverPreset(style)) return effectLabel(style.slice(12))
    return style.charAt(0).toUpperCase() + style.slice(1)
  }

  function shuffledEffects() {
    var out = screensaverEffects.slice()
    for (var i = out.length - 1; i > 0; i--) {
      var j = Math.floor(Math.random() * (i + 1))
      var t = out[i]; out[i] = out[j]; out[j] = t
    }
    return out
  }
  readonly property string previewUrl: {
    var path = defaultPreview
    if (isCustom) path = customPreview
    else if (isStatic) path = staticPreview
    else if (isSpin) path = spinPreview
    else if (isWaves) path = wavesPreview
    else if (isScreensaver) path = screensaverDir + "/" + (preset === "screensaver" ? "decrypt" : preset.slice(12)) + ".gif"
    else if (isText) path = textPreview
    else if (isDraw) return drawAnimated ? "file://" + drawPreview : ""
    else if (isInfo) return ""
    return "file://" + path
  }
  readonly property string statusLabel: {
    if (!enabled) return "Off"
    if (sleeping) return "Asleep"
    if (needsUdev) return "Needs access"
    if (looping) return "On"
    if (state === "disconnected") return "No keyboard"
    if (lastError !== "") return "Error"
    return "…"
  }

  // apply.py always runs isolated (-I): no PYTHON* variables, no user
  // site-packages, nothing imported from the working directory.
  function helperCommand(args) {
    return ["/usr/bin/python3", "-I", "-B", "-u", helper].concat(args)
  }

  function watchCommand() {
    var cmd = helperCommand(["--watch", "--delay-ms", String(idleSyncActive ? screensaverDelayMs : delayMs)])
    if (invert) cmd.push("--invert")
    // The takeover outranks the screensaver too: it was asked for, and
    // it ends by itself.
    if (peakActive) {
      cmd.push("--info", "peak")
    } else if (guestActive) {
      cmd.push("--guest", guestName)
    } else if (isInfo && !idleSyncActive) {
      cmd.push("--info", infoMode)
    } else if (idleSyncActive || preset === "screensaver") {
      var effects = shuffledEffects()
      for (var i = 0; i < effects.length; i++)
        cmd.push("--frames", screensaverDir + "/" + effects[i] + ".frames")
      cmd.push("--rest", bundledRest)
    } else if (isScreensaver) {
      cmd.push("--frames", screensaverDir + "/" + preset.slice(12) + ".frames")
      cmd.push("--rest", bundledRest)
    } else if (isCustom) {
      cmd.push("--frames", customFrames)
      cmd.push("--rest", customRest)
    } else if (isStatic) {
      cmd.push("--frames", staticFrames)
      cmd.push("--rest", bundledRest)
    } else if (isSpin) {
      cmd.push("--frames", spinFrames)
      cmd.push("--rest", bundledRest)
    } else if (isWaves) {
      cmd.push("--frames", wavesFrames)
      cmd.push("--rest", bundledRest)
    } else if (isText) {
      cmd.push("--frames", textFrames)
      cmd.push("--rest", textRest)
    } else if (isDraw && drawAnimated) {
      cmd.push("--frames", drawFramesPath)
      cmd.push("--rest", drawBinPath)
    } else if (isDraw) {
      cmd.push("--live", "-", "--live-hex", pixelsToHex(drawPixels))
    }
    return cmd
  }

  function restCommand() {
    return helperCommand(["--release"])
  }

  // A line for apply.py's stdin (info screens and the live drawing).
  function sendToStream(line) {
    if (watchProcess.running) watchProcess.write(line + "\n")
  }

  function sendInfo(obj) {
    if (streamReadsJson) sendToStream(JSON.stringify(obj))
  }

  // What is playing, for the "Now playing" screen: the first player that
  // is playing, else the first one there is.
  readonly property var mediaPlayer: {
    var list = Mpris.players && Mpris.players.values ? Mpris.players.values : []
    for (var i = 0; i < list.length; i++) if (list[i] && list[i].isPlaying) return list[i]
    return list.length ? list[0] : null
  }
  readonly property string mediaLine: {
    var p = mediaPlayer
    if (!p) return JSON.stringify({ media: {} })
    var progress = p.lengthSupported && p.positionSupported && p.length > 0 ? Math.max(0, Math.min(1, p.position / p.length)) : -1
    return JSON.stringify({ media: {
      title: String(p.trackTitle || "").slice(0, 200),
      artist: String(p.trackArtist || "").slice(0, 200),
      playing: p.isPlaying === true,
      progress: Math.round(progress * 100) / 100
    } })
  }
  onMediaLineChanged: if (infoMode === "media" && !peakActive) sendInfo(JSON.parse(mediaLine))

  // MPRIS positions only move when asked, so the bar along the bottom of
  // the screen is nudged once a second while something plays.
  Timer {
    id: mediaTimer
    interval: 1000
    repeat: true
    running: !root.stopping && root.infoMode === "media" && !!root.mediaPlayer && root.mediaPlayer.isPlaying
    onTriggered: if (root && !root.stopping && root.mediaPlayer) root.mediaPlayer.positionChanged()
  }

  function streamStarted() {
    if (!streamReadsJson) return
    sendInfo({ preview: previewWanted })
    if (infoMode === "media" && !peakActive) sendInfo(JSON.parse(mediaLine))
  }

  function setEnabled(on) {
    on = !!on
    if (enabled === on && settingsLoaded) {
      if (on) startWatch()
      return
    }
    enabled = on
    if (!on) peakActive = false
    lastError = ""
    if (settingsLoaded) scheduleSave()
    if (on) startWatch()
    else stopWatch()
  }

  function toggleEnabled() {
    setEnabled(!enabled)
  }

  // "on" for the IPC: "ok", or why nothing happened.
  function startPeak() {
    if (!settingsLoaded || pluginDir === "") return "not ready"
    if (!enabled) return "oled is off"
    if (sleeping) return "oled is asleep"
    if (peakActive) return "already on"
    peakActive = true
    lastError = ""
    startWatch()
    return "ok"
  }

  // Hand the OLED back: the stream restarts on the user's own preset.
  function endPeak() {
    if (!peakActive) return false
    peakActive = false
    startWatch()
    return true
  }

  function startWatch() {
    if (stopping || !enabled || sleeping || pluginDir === "")
      return
    restartTimer.stop()
    releaseQueued = false
    if (watchProcess.running) {
      restartQueued = true
      watchProcess.running = false
      return
    }
    launchWatch()
  }

  function launchWatch() {
    restartQueued = false
    restartTimer.startedAt = Date.now()
    state = "starting"
    watchProcess.command = watchCommand()
    watchProcess.running = true
  }

  function stopWatch() {
    restartTimer.stop()
    restartQueued = false
    state = "off"
    if (watchProcess.running) {
      // Blank only once the stream has stopped, or its last frame can land
      // after the blank one.
      releaseQueued = true
      watchProcess.running = false
      return
    }
    runRelease()
  }

  function runRelease() {
    releaseQueued = false
    if (pluginDir === "" || restProcess.running)
      return
    restProcess.command = restCommand()
    restProcess.running = true
  }

  function pickImage() {
    if (pickProcess.running || importProcess.running) return
    lastError = ""
    pickBusy = true
    pickProcess.command = [
      "/usr/bin/omarchy", "file", "select",
      "--title", "OLED image",
      "--extensions", "gif png jpg jpeg webp bmp"
    ]
    pickProcess.running = true
  }

  function importImage(path) {
    if (!path || importProcess.running || pluginDir === "") return
    pendingKind = "custom"
    pendingPreviewSuffix = customPreviewRev + 1
    lastError = ""
    importBusy = true
    importProcess.command = helperCommand([
      "--import", path,
      "--out-dir", customDir,
      "--threshold", String(threshold),
      "--preview-suffix", String(pendingPreviewSuffix)
    ])
    importProcess.running = true
  }

  function _startWebGifImport(idx) {
    webGifIndex = idx
    var item = webGifs[idx]
    pendingKind = "custom"
    pendingPreviewSuffix = customPreviewRev + 1
    lastError = ""
    importBusy = true
    var cmd = helperCommand([])
    if (item.path) cmd.push("--import", item.path)
    else cmd.push("--import-url", "https://www.nlog.us/content/steelseries/" + item.file)
    cmd.push("--out-dir", customDir, "--threshold", String(threshold), "--label", item.name)
    cmd.push("--preview-suffix", String(pendingPreviewSuffix))
    if (item.delayScale) cmd.push("--delay-scale", String(item.delayScale))
    importProcess.command = cmd
    importProcess.running = true
  }

  function fetchWebGif() {
    if (pickProcess.running || importProcess.running || webGifs.length === 0) return
    _startWebGifImport((webGifIndex + 1) % webGifs.length)
  }

  function jumpToWebGif(idx) {
    if (pickProcess.running || importProcess.running) return
    if (idx < 0 || idx >= webGifs.length) return
    _startWebGifImport(idx)
  }

  function _renderText(text, style, font) {
    textStale = false
    pendingKind = "text"
    renderingTextStyle = style
    pendingPreviewSuffix = textPreviewRev + 1
    lastError = ""
    importBusy = true
    importProcess.command = helperCommand([
      "--render-text", text,
      "--style", style,
      "--font", font,
      "--out-dir", customDir,
      "--preview-suffix", String(pendingPreviewSuffix)
    ])
    importProcess.running = true
  }

  function setCustomText(text) {
    text = String(text || "").trim()
    if (!text || pickProcess.running || importProcess.running) return
    _renderText(text, textStyle, textFont)
  }

  function cycleTextStyle() {
    if (!hasText || pickProcess.running || importProcess.running) return
    var idx = textStyleOrder.indexOf(textStyle)
    var next = textStyleOrder[(idx + 1) % textStyleOrder.length]
    _renderText(customText, next, textFont)
  }

  function setTextStyle(style) {
    if (!hasText || pickProcess.running || importProcess.running) return
    if (!isTextStyle(style) || style === textStyle) return
    _renderText(customText, style, textFont)
  }

  function cycleTextFont() {
    if (!hasText || pickProcess.running || importProcess.running) return
    var idx = textFontOrder.indexOf(textFont)
    var next = textFontOrder[(idx + 1) % textFontOrder.length]
    _renderText(customText, textStyle, next)
  }

  function setTextFont(font) {
    if (!hasText || pickProcess.running || importProcess.running) return
    if (textFontOrder.indexOf(font) === -1 || font === textFont) return
    _renderText(customText, textStyle, font)
  }

  function useText() {
    if (!hasText) return
    if (textStale) _renderText(customText, textStyle, textFont)
    else setPreset("text")
  }

  function reimportSaved() {
    if (!hasCustom && sourceFile === "") return
    if (importProcess.running) {
      reimportQueued = true
      return
    }
    keepDelayOnImport = true
    importImage(customSource)
  }

  function setPreset(name) {
    if (name !== "omarchy" && name !== "static" && name !== "spin" && name !== "waves" && !isScreensaverPreset(name) && name !== "text" && name !== "custom" && name !== "draw" && !isInfoPreset(name))
      name = "omarchy"
    // Picking a screen ends a Peak takeover: what you chose shows now.
    peakActive = false
    dismissGuest()
    preset = name
    if (name === "spin") {
      sourceLabel = "Spin"
      delayMs = 70
    } else if (name === "waves") {
      sourceLabel = "Waves"
      delayMs = 60
    } else if (isScreensaverPreset(name)) {
      sourceLabel = screensaverLabel(name)
      delayMs = screensaverDelayMs
    } else if (name === "static") {
      sourceLabel = "Static"
      delayMs = 100
    } else if (name === "omarchy") {
      sourceLabel = "Omarchy"
      delayMs = 100
    } else if (name === "text") {
      sourceLabel = customText || "Text"
      delayMs = textDelayMs
    } else if (name === "draw") {
      sourceLabel = drawSaveLabel() || "Your drawing"
      delayMs = drawAnimated ? drawDelayMs : 100
    } else if (isInfoPreset(name)) {
      sourceLabel = infoLabels[name.slice(5)]
    } else if (name === "custom") {
      sourceLabel = customLabel || "Custom"
      delayMs = customDelayMs || customFileDelayMs || 100
    }
    lastError = ""
    if (settingsLoaded) scheduleSave()
    if (enabled) startWatch()
    else setEnabled(true)
  }

  function resetDefault() {
    setPreset("omarchy")
  }

  function useSpin() {
    setPreset("spin")
  }

  // Dice button, scoped to the panel tab it was pressed from: "effects"
  // picks a screensaver effect, "images" a library gif, "text" a text style,
  // anything else a logo style. Never re-picks what's already playing.
  function surpriseMe(scope) {
    function pick(pool) { return pool.length ? pool[Math.floor(Math.random() * pool.length)] : null }
    var pool = []
    var i
    if (scope === "images") {
      if (pickProcess.running || importProcess.running) return
      for (i = 0; i < webGifs.length; i++)
        if (!(isCustom && i === webGifIndex)) pool.push(i)
      var idx = pick(pool)
      if (idx !== null) _startWebGifImport(idx)
    } else if (scope === "text") {
      if (!hasText || pickProcess.running || importProcess.running) return
      var styles = textStyleOrder.concat(screensaverEffects.map(function(e) { return "screensaver:" + e }))
      for (i = 0; i < styles.length; i++)
        if (!(isText && styles[i] === textStyle)) pool.push(styles[i])
      var style = pick(pool)
      if (style === null) return
      if (isText) setTextStyle(style)
      else _renderText(customText, style, textFont)
    } else if (scope === "create") {
      if (!hasDrawing) return
      for (i = 0; i < drawStyleOrder.length; i++)
        if (!(isDraw && drawStyleOrder[i] === drawStyle)) pool.push(drawStyleOrder[i])
      var drawPick = pick(pool)
      if (drawPick === null) return
      if (drawPick === drawStyle) showDrawing()
      else setDrawStyle(drawPick)
    } else if (scope === "info") {
      for (i = 0; i < infoModes.length; i++)
        if (preset !== "info:" + infoModes[i]) pool.push("info:" + infoModes[i])
      var screen = pick(pool)
      if (screen !== null) setPreset(screen)
    } else if (scope === "effects") {
      for (i = 0; i < screensaverEffects.length; i++)
        if (preset !== "screensaver:" + screensaverEffects[i]) pool.push("screensaver:" + screensaverEffects[i])
      var effect = pick(pool)
      if (effect !== null) setPreset(effect)
    } else {
      for (i = 0; i < bundledOrder.length; i++)
        if (bundledOrder[i] !== preset) pool.push(bundledOrder[i])
      var logo = pick(pool)
      if (logo !== null) setPreset(logo)
    }
  }

  function cycleBundled() {
    var i = bundledOrder.indexOf(preset)
    setPreset(bundledOrder[(i + 1) % bundledOrder.length])
  }

  function useCustom() {
    if (!hasCustom) return
    setPreset("custom")
  }

  function blankPixels() {
    var out = new Array(oledW * oledH)
    for (var i = 0; i < out.length; i++) out[i] = 0
    return out
  }

  function pixelsToHex(pix) {
    var digits = "0123456789abcdef"
    var out = ""
    for (var b = 0; b < pix.length; b += 8) {
      var v = 0
      for (var k = 0; k < 8; k++) v = (v << 1) | (pix[b + k] ? 1 : 0)
      out += digits.charAt(v >> 4) + digits.charAt(v & 15)
    }
    return out
  }

  function hexToPixels(hex) {
    hex = String(hex || "").trim()
    if (!/^[0-9a-fA-F]{1280}$/.test(hex)) return null
    var out = blankPixels()
    for (var i = 0; i < 640; i++) {
      var v = parseInt(hex.substr(i * 2, 2), 16)
      for (var k = 0; k < 8; k++) out[i * 8 + k] = (v >> (7 - k)) & 1
    }
    return out
  }

  function plainDrawName(raw) {
    var name = String(raw || "").replace(/[\u0000-\u001f\u007f-\u009f<>&]/g, "").replace(/\s+/g, " ").trim()
    if (name.length > 24) name = name.slice(0, 24).trim()
    return name
  }

  function drawSaveLabel() {
    for (var i = 0; i < savedDrawings.length; i++)
      if (savedDrawings[i].id === activeDrawSave) return savedDrawings[i].name
    return ""
  }

  function acceptSavedDrawing(item, seenIds, seenNames) {
    if (!item || typeof item !== "object") return null
    var id = String(item.id || "")
    if (!/^[a-z0-9]{1,16}$/.test(id) || seenIds[id]) return null
    var name = plainDrawName(item.name)
    if (name === "" || seenNames[name.toLowerCase()]) return null
    if (!hexToPixels(item.hex)) return null
    var style = String(item.style || "")
    if (drawStyleOrder.indexOf(style) === -1) style = "typewriter"
    seenIds[id] = true
    seenNames[name.toLowerCase()] = true
    return { id: id, name: name, hex: pixelsToHex(hexToPixels(item.hex)), style: style }
  }

  // Keep this drawing under a name. The same name (any caps) updates that
  // save; a blank name becomes "Drawing N". Returns the name that was stored.
  function saveDrawing(rawName) {
    if (!hasDrawing) return ""
    var name = plainDrawName(rawName)
    var list = savedDrawings.slice()
    var hex = pixelsToHex(drawPixels)
    var style = drawStyle
    var id = ""
    var i
    if (name !== "") {
      for (i = 0; i < list.length; i++) {
        if (list[i].name.toLowerCase() === name.toLowerCase()) {
          id = list[i].id
          list[i] = { id: id, name: name, hex: hex, style: style }
          break
        }
      }
    }
    if (id === "") {
      if (name === "") {
        var used = {}
        for (i = 0; i < list.length; i++) used[list[i].name.toLowerCase()] = true
        var n = 1
        while (used["drawing " + n]) n++
        name = "Drawing " + n
      }
      id = "d" + drawSaveSeq
      drawSaveSeq = drawSaveSeq + 1
      list.push({ id: id, name: name, hex: hex, style: style })
      if (list.length > maxDrawSaves) list = list.slice(list.length - maxDrawSaves)
    }
    savedDrawings = list
    activeDrawSave = id
    if (isDraw) sourceLabel = name
    if (settingsLoaded) scheduleSave()
    return name
  }

  function loadDrawing(id) {
    var save = null
    for (var i = 0; i < savedDrawings.length; i++)
      if (savedDrawings[i].id === id) save = savedDrawings[i]
    if (!save) return
    var pix = hexToPixels(save.hex)
    if (!pix) return
    var sameStyle = drawStyleOrder.indexOf(save.style) !== -1 && save.style === drawStyle
    if (activeDrawSave === id && sameStyle && pixelsToHex(drawPixels) === save.hex) {
      if (!isDraw) showDrawing()
      return
    }
    pushUndo()
    if (!sameStyle && drawStyleOrder.indexOf(save.style) !== -1) drawStyle = save.style
    drawPixels = pix
    drawChanged()
    activeDrawSave = id
    // A still save shown over an animation never reaches setPreset from
    // drawChanged, so the stream would keep playing the old frames.
    if (!drawAnimated) setPreset("draw")
    else if (isDraw) sourceLabel = save.name
    if (settingsLoaded) scheduleSave()
  }

  function deleteDrawing(id) {
    var list = []
    var removed = false
    for (var i = 0; i < savedDrawings.length; i++) {
      if (savedDrawings[i].id === id) removed = true
      else list.push(savedDrawings[i])
    }
    if (!removed) return
    savedDrawings = list
    if (activeDrawSave === id) {
      activeDrawSave = ""
      if (isDraw) sourceLabel = "Your drawing"
    }
    if (settingsLoaded) scheduleSave()
  }

  // Every edit: repaint, persist (which is also how the live helper hears
  // about it), and make sure the OLED is actually showing the drawing.
  function drawChanged() {
    if (activeDrawSave !== "") {
      activeDrawSave = ""
      if (isDraw) sourceLabel = "Your drawing"
    }
    hasDrawing = true
    drawRev++
    drawSaveTimer.start()
    if (!drawAnimated) {
      // Drawing over a Peak takeover ends it, like picking any screen.
      if (!isDraw || peakActive || guestActive) setPreset("draw")
      return
    }
    drawPreviewStale = true
    drawRenderTimer.restart()
  }

  function renderDrawing() {
    if (!hasDrawing || pluginDir === "") return
    if (drawRenderProcess.running) {
      drawRenderQueued = true
      return
    }
    drawRenderBusy = true
    pendingDrawRev = drawPreviewRev + 1
    drawRenderProcess.command = helperCommand([
      "--render-drawing", pixelsToHex(drawPixels),
      "--style", drawStyle,
      "--out-dir", customDir,
      "--preview-suffix", String(pendingDrawRev)
    ])
    drawRenderProcess.running = true
  }

  function setDrawStyle(style) {
    if (drawStyleOrder.indexOf(style) === -1 || style === drawStyle) return
    drawStyle = style
    activeDrawSave = ""
    if (settingsLoaded) scheduleSave()
    if (!hasDrawing) return
    if (!drawAnimated) {
      setPreset("draw")
      return
    }
    drawPreviewStale = true
    drawRenderTimer.stop()
    renderDrawing()
  }

  function pushUndo() {
    var stack = drawUndoStack
    stack.push(drawPixels.slice())
    if (stack.length > 40) stack.shift()
    drawUndoStack = stack
  }

  // A stroke starts here: snapshot for undo, and as the base a line preview
  // redraws from while it's being dragged.
  function beginStroke() {
    pushUndo()
    strokeBase = drawPixels.slice()
  }

  function endStroke() {
    strokeBase = null
  }

  function stamp(x, y, on, size) {
    var r0 = -Math.floor((size - 1) / 2)
    for (var dy = r0; dy < r0 + size; dy++) {
      var yy = y + dy
      if (yy < 0 || yy >= oledH) continue
      for (var dx = r0; dx < r0 + size; dx++) {
        var xx = x + dx
        if (xx >= 0 && xx < oledW) drawPixels[yy * oledW + xx] = on ? 1 : 0
      }
    }
  }

  function plotLine(x0, y0, x1, y1, on, size) {
    var dx = Math.abs(x1 - x0), sx = x0 < x1 ? 1 : -1
    var dy = -Math.abs(y1 - y0), sy = y0 < y1 ? 1 : -1
    var err = dx + dy
    for (var guard = 0; guard < 512; guard++) {
      stamp(x0, y0, on, size)
      if (x0 === x1 && y0 === y1) break
      var e2 = 2 * err
      if (e2 >= dy) { err += dy; x0 += sx }
      if (e2 <= dx) { err += dx; y0 += sy }
    }
  }

  function paintSegment(x0, y0, x1, y1, on, size) {
    plotLine(x0, y0, x1, y1, on, size)
    drawChanged()
  }

  // Straight line from the stroke's start, redrawn over the stroke base on
  // every drag step so only the final position sticks.
  function previewLine(x0, y0, x1, y1, on, size) {
    if (strokeBase) drawPixels = strokeBase.slice()
    plotLine(x0, y0, x1, y1, on, size)
    drawChanged()
  }

  function previewRect(x0, y0, x1, y1, on, size) {
    if (strokeBase) drawPixels = strokeBase.slice()
    plotLine(x0, y0, x1, y0, on, size)
    plotLine(x1, y0, x1, y1, on, size)
    plotLine(x1, y1, x0, y1, on, size)
    plotLine(x0, y1, x0, y0, on, size)
    drawChanged()
  }

  function drawFillAll(on) {
    pushUndo()
    for (var i = 0; i < drawPixels.length; i++) drawPixels[i] = on ? 1 : 0
    drawChanged()
  }

  function drawFlip() {
    pushUndo()
    for (var i = 0; i < drawPixels.length; i++) drawPixels[i] = drawPixels[i] ? 0 : 1
    drawChanged()
  }

  function drawUndo() {
    if (drawUndoStack.length === 0) return
    var stack = drawUndoStack
    drawPixels = stack.pop()
    drawUndoStack = stack
    drawChanged()
  }

  // Seed the canvas with the first frame of whatever is showing now, so you
  // can draw over the wordmark, your text, or an imported image.
  function drawFromScreen() {
    if (drawFromProcess.running || pluginDir === "") return
    var src = bundledRest
    if (isCustom) src = customRest
    else if (isText) src = textRest
    else if (isDraw) return
    drawFromBusy = true
    drawFromProcess.command = helperCommand(["--hex", src])
    drawFromProcess.running = true
  }

  function showDrawing() {
    if (isDraw) return
    if (drawAnimated && drawPreviewStale) renderDrawing()
    else setPreset("draw")
  }

  function setInvert(on) {
    on = !!on
    if (invert === on) return
    invert = on
    if (settingsLoaded) scheduleSave()
    if (enabled) startWatch()
  }

  function toggleInvert() {
    setInvert(!invert)
  }

  function setIdleSync(on) {
    on = !!on
    if (idleSync === on) return
    idleSync = on
    if (settingsLoaded) scheduleSave()
  }

  function toggleIdleSync() {
    setIdleSync(!idleSync)
  }

  function setSleepMinutes(value) {
    var next = Math.round(Number(value))
    if (sleepOptions.indexOf(next) === -1 || next === sleepMinutes) return
    sleepMinutes = next
    if (settingsLoaded) scheduleSave()
  }

  function eventParts(event, count) {
    try {
      if (event && event.parse) return event.parse(count)
    } catch (e) {}
    return String(event && event.data ? event.data : "").split(",")
  }

  function setScreensaverWindow(address, visible) {
    var key = String(address || "")
    if (!key) return
    var next = {}
    var count = 0
    for (var existing in screensaverWindows) {
      if (existing !== key && screensaverWindows[existing]) {
        next[existing] = true
        count++
      }
    }
    if (visible) {
      next[key] = true
      count++
    }
    screensaverWindows = next
    screensaverWindowCount = count
  }

  function handleHyprlandEvent(event) {
    var name = String(event && event.name ? event.name : "")
    if (name === "openwindow") {
      var open = eventParts(event, 4)
      if (String(open[2] || "") === screensaverClass) setScreensaverWindow(open[0], true)
    } else if (name === "closewindow") {
      var address = String(eventParts(event, 1)[0] || "")
      if (screensaverWindows[address]) setScreensaverWindow(address, false)
    }
  }

  function setThreshold(value) {
    var next = Math.max(5, Math.min(95, Math.round(Number(value))))
    if (next === threshold) return
    threshold = next
    if (settingsLoaded) scheduleSave()
    thresholdTimer.restart()
  }

  function setDelayMs(value) {
    var next = Math.max(50, Math.min(500, Math.round(Number(value))))
    if (next === delayMs) return
    delayMs = next
    if (isCustom) customDelayMs = next
    if (settingsLoaded) scheduleSave()
    if (enabled) startWatch()
  }

  function handleLine(line) {
    if (!line || !enabled || sleeping || line.length > 4096) return
    var msg = null
    try { msg = JSON.parse(line) } catch (e) { return }
    if (!msg || typeof msg !== "object") return
    if (msg.type === "frame") {
      var pix = hexToPixels(msg.hex)
      if (pix) {
        infoPixels = pix
        infoRev++
      }
      return
    }
    if (msg.type === "peak") {
      // The Peak stream's own hand-back: out of a heat cycle, or QuickPuff
      // out of reach, for ~20 s.
      if (msg.state === "over") endPeak()
      return
    }
    if (msg.type === "guest") {
      // The guest stopped writing frames: back to the user's own screen.
      if (msg.state === "over") endGuest()
      return
    }
    if (msg.type === "status") {
      state = String(msg.state || "")
      devicePath = String(msg.path || "")
      permission = state !== "denied"
      if (state !== "error") lastError = ""
      if (state === "error") lastError = String(msg.message || "hid error").slice(0, 200)
    }
  }

  // Writes the rule as root through pkexec, then re-applies udev to the
  // keyboard's own hidraw nodes only. A blanket `udevadm trigger` over every
  // hidraw node re-announces unrelated devices, and a game running under
  // Proton lost its Steam Controller that way. A change event is enough:
  // 73-seat-late.rules grants uaccess on every action but remove. Absolute
  // paths throughout, so nothing on the user's PATH runs as root.
  function installUdev() {
    if (udevProcess.running) return
    udevBusy = true
    lastError = ""
    udevProcess.command = [
      "/usr/bin/pkexec", "/usr/bin/python3", "-I", "-S", "-c", [
        "import glob, os, re, subprocess, tempfile",
        "rule = bytes.fromhex(" + JSON.stringify(udevRuleHex) + ")",
        "rules = '/etc/udev/rules.d'",
        "fd, tmp = tempfile.mkstemp(dir=rules, prefix='.71-steelseries-apex-oled.rules.')",
        "try:",
        "    os.fchmod(fd, 0o644)",
        "    os.write(fd, rule)",
        "    os.fsync(fd)",
        "finally:",
        "    os.close(fd)",
        "os.replace(tmp, rules + '/71-steelseries-apex-oled.rules')",
        "for old in ('99-steelseries-apex-oled.rules', '99-steelseries-apex7-oled.rules'):",
        "    p = os.path.join(rules, old)",
        "    if os.path.lexists(p): os.unlink(p)",
        "subprocess.check_call(['/usr/bin/udevadm', 'control', '--reload-rules'])",
        "ids = {'00001038:0000' + pid for pid in ('1610', '1612', '1614', '1618', '161C')}",
        "for node in sorted(glob.glob('/sys/class/hidraw/hidraw*')):",
        "    try:",
        "        with open(node + '/device/uevent', encoding='ascii', errors='replace') as f:",
        "            uevent = f.read(4096)",
        "    except OSError:",
        "        continue",
        "    m = re.search(r'^HID_ID=[0-9A-F]{4}:([0-9A-F]{8}:[0-9A-F]{8})$', uevent, re.M)",
        "    if m and m.group(1) in ids:",
        "        subprocess.check_call(['/usr/bin/udevadm', 'trigger', '--action=change', '--', node])",
        ""
      ].join("\n")
    ]
    udevProcess.running = true
  }

  function loadSettings(raw) {
    if (settingsLoaded) return
    var on = true
    var nextPreset = "omarchy"
    var label = "Omarchy"
    var inv = false
    var sync = true
    var sleepMin = 10
    var dStyle = "typewriter"
    var dDelay = 100
    var dRev = 0
    var thr = 50
    var delay = 100
    var srcFile = ""
    var txt = ""
    var txtStyle = "typewriter"
    var txtFont = "omarchy"
    var stale = false
    var txtDelay = 100
    var customRev = 0
    var textRev = 0
    var saves = []
    var saveSeq = 1
    var saveId = ""
    var custLabel = ""
    var custDelay = 0
    if (raw && String(raw).trim() !== "") {
      try {
        var obj = JSON.parse(raw)
        if (obj && obj.enabled === false) on = false
        if (obj && obj.source === "custom") nextPreset = "custom"
        else if (obj && obj.source === "static") nextPreset = "static"
        else if (obj && obj.source === "spin") nextPreset = "spin"
        else if (obj && obj.source === "waves") nextPreset = "waves"
        else if (obj && isScreensaverPreset(obj.source)) nextPreset = String(obj.source)
        else if (obj && obj.source === "text") nextPreset = "text"
        else if (obj && obj.source === "draw") nextPreset = "draw"
        else if (obj && isInfoPreset(obj.source)) nextPreset = String(obj.source)
        if (obj && obj.label) label = String(obj.label)
        if (obj && typeof obj.customLabel === "string") custLabel = obj.customLabel.slice(0, 80)
        else if (obj && obj.source === "custom" && obj.label) custLabel = String(obj.label).slice(0, 80)
        if (obj && obj.invert === true) inv = true
        if (obj && obj.idleSync === false) sync = false
        if (obj && obj.drawStyle && drawStyleOrder.indexOf(String(obj.drawStyle)) !== -1) dStyle = String(obj.drawStyle)
        if (obj && obj.drawDelayMs !== undefined) dDelay = Math.max(50, Math.min(500, Math.round(Number(obj.drawDelayMs))))
        if (obj && obj.drawPreviewRev !== undefined) dRev = Math.max(0, Math.round(Number(obj.drawPreviewRev)))
        if (obj && obj.sleepMinutes !== undefined && sleepOptions.indexOf(Math.round(Number(obj.sleepMinutes))) !== -1)
          sleepMin = Math.round(Number(obj.sleepMinutes))
        if (obj && obj.threshold !== undefined) thr = Math.max(5, Math.min(95, Math.round(Number(obj.threshold))))
        if (obj && obj.delayMs !== undefined) delay = Math.max(50, Math.min(500, Math.round(Number(obj.delayMs))))
        if (obj && Number(obj.customDelayMs) > 0) custDelay = Math.max(50, Math.min(500, Math.round(Number(obj.customDelayMs))))
        if (obj && obj.sourceFile) srcFile = String(obj.sourceFile)
        if (obj && obj.text) txt = String(obj.text)
        if (obj && obj.textStyle && isTextStyle(String(obj.textStyle))) txtStyle = String(obj.textStyle)
        if (obj && obj.textFont && textFontOrder.indexOf(String(obj.textFont)) !== -1) txtFont = String(obj.textFont)
        else if (obj && obj.textFont && txt !== "") stale = true
        if (obj && obj.textDelayMs !== undefined) txtDelay = Math.max(50, Math.min(500, Math.round(Number(obj.textDelayMs))))
        if (obj && obj.customPreviewRev !== undefined) customRev = Math.max(0, Math.round(Number(obj.customPreviewRev)))
        if (obj && obj.textPreviewRev !== undefined) textRev = Math.max(0, Math.round(Number(obj.textPreviewRev)))
        if (obj && obj.drawSaveSeq !== undefined) {
          var parsedSeq = Math.round(Number(obj.drawSaveSeq))
          if (parsedSeq >= 1 && parsedSeq <= 1000000) saveSeq = parsedSeq
        }
        var rawSaves = obj && obj.drawings
        if (rawSaves && rawSaves.length !== undefined) {
          var seenIds = {}
          var seenNames = {}
          var saveCount = Math.min(Number(rawSaves.length) || 0, maxDrawSaves)
          for (var s = 0; s < saveCount; s++) {
            var accepted = acceptSavedDrawing(rawSaves[s], seenIds, seenNames)
            if (!accepted) continue
            saves.push(accepted)
            var seqMatch = /^d(\d+)$/.exec(accepted.id)
            if (seqMatch) saveSeq = Math.max(saveSeq, Number(seqMatch[1]) + 1)
          }
        }
        if (obj && typeof obj.drawSaveId === "string" && seenIds && seenIds[obj.drawSaveId])
          saveId = obj.drawSaveId
      } catch (e) {}
    }
    invert = inv
    customLabel = custLabel
    idleSync = sync
    sleepMinutes = sleepMin
    drawStyle = dStyle
    savedDrawings = saves
    drawSaveSeq = saveSeq
    activeDrawSave = saveId
    drawDelayMs = dDelay
    drawPreviewRev = dRev
    drawPreviewStale = dRev === 0
    threshold = thr
    delayMs = delay
    customDelayMs = custDelay || (nextPreset === "custom" ? delay : 0)
    sourceFile = srcFile
    customText = txt
    textStyle = txtStyle
    textFont = txtFont
    textStale = stale
    textDelayMs = txtDelay
    customPreviewRev = customRev
    textPreviewRev = textRev
    preset = nextPreset
    if (nextPreset === "spin") sourceLabel = "Spin"
    else if (nextPreset === "waves") sourceLabel = "Waves"
    else if (isScreensaverPreset(nextPreset)) sourceLabel = screensaverLabel(nextPreset)
    else if (nextPreset === "static") sourceLabel = "Static"
    else if (nextPreset === "custom") sourceLabel = custLabel || label || "Custom"
    else if (nextPreset === "text") sourceLabel = txt || "Text"
    else if (nextPreset === "draw") sourceLabel = drawSaveLabel() || "Your drawing"
    else if (isInfoPreset(nextPreset)) sourceLabel = infoLabels[nextPreset.slice(5)]
    else sourceLabel = "Omarchy"
    settingsLoaded = true
    setEnabled(on)
    if (textStale && nextPreset === "text") _renderText(customText, textStyle, textFont)
  }

  function scheduleSave() {
    if (!settingsLoaded) return
    saveTimer.restart()
  }

  // Settings are saved by apply.py --write-settings: the JSON arrives on its
  // stdin and is written as a 0600 temporary renamed into place. One save
  // runs at a time; a change during a save is saved once it finishes.
  property string pendingSettings: ""
  property bool settingsDirty: false

  function flushSettings() {
    var text = settingsJson()
    if (settingsWriter.running) {
      settingsDirty = true
      return
    }
    pendingSettings = text
    settingsWriter.running = true
  }

  function settingsJson() {
    return JSON.stringify({
      enabled: enabled,
      source: preset,
      label: sourceLabel,
      customLabel: customLabel,
      invert: invert,
      idleSync: idleSync,
      sleepMinutes: sleepMinutes,
      drawStyle: drawStyle,
      drawings: savedDrawings,
      drawSaveSeq: drawSaveSeq,
      drawSaveId: activeDrawSave,
      drawDelayMs: drawDelayMs,
      drawPreviewRev: drawPreviewRev,
      threshold: threshold,
      delayMs: delayMs,
      customDelayMs: customDelayMs,
      sourceFile: sourceFile,
      text: customText,
      textStyle: textStyle,
      textFont: textFont,
      textDelayMs: textDelayMs,
      customPreviewRev: customPreviewRev,
      textPreviewRev: textPreviewRev
    }, null, 2) + "\n"
  }

  onPluginDirChanged: if (settingsLoaded && enabled) root.startWatch()
  Component.onCompleted: {
    settingsReader.running = true
    haveProcess.running = true
    drawReader.running = true
  }

  // Helper output is collected a chunk at a time up to a cap; a helper
  // that says more than that is stopped and its output dropped.
  readonly property int maxHelperOutput: 8192

  function collect(proc, chunk, limit) {
    if (proc.overflow) return
    proc.buf += String(chunk || "")
    if (proc.buf.length > (limit || maxHelperOutput)) {
      proc.overflow = true
      proc.buf = ""
      proc.signal(15)
    }
  }

  function takeOutput(proc) {
    var text = proc.overflow ? "" : proc.buf
    proc.buf = ""
    proc.overflow = false
    return text
  }

  Process {
    id: settingsReader
    property string buf: ""
    property bool overflow: false
    command: root.helperCommand(["--read-settings"])
    stdout: SplitParser {
      splitMarker: ""
      onRead: function(chunk) { root.collect(settingsReader, chunk, 524288) }
    }
    onExited: function(code) { root.loadSettings(code === 0 ? root.takeOutput(settingsReader) : "") }
  }

  Process {
    id: settingsWriter
    stdinEnabled: true
    command: root.helperCommand(["--write-settings"])
    onStarted: {
      write(root.pendingSettings)
      stdinEnabled = false
    }
    onExited: function(code) {
      if (!root || root.stopping) return
      stdinEnabled = true
      if (code !== 0) root.lastError = "Could not save the OLED settings"
      if (root.settingsDirty) {
        root.settingsDirty = false
        root.flushSettings()
      }
    }
  }

  // Which saved results exist (custom import, rendered text, a drawing),
  // without reading them into the shell.
  Process {
    id: haveProcess
    property string buf: ""
    property bool overflow: false
    command: root.helperCommand(["--have", "--out-dir", root.customDir])
    stdout: SplitParser {
      splitMarker: ""
      onRead: function(chunk) { if (root && !root.stopping) root.collect(haveProcess, chunk) }
    }
    onExited: function(code) {
      if (!root || root.stopping) return
      var msg = null
      try { msg = JSON.parse(root.takeOutput(haveProcess)) } catch (e) {}
      if (!msg || typeof msg !== "object") return
      root.hasCustom = msg.custom === true
      root.hasText = msg.text === true
      if (Number(msg.customDelayMs) > 0)
        root.customFileDelayMs = Math.max(50, Math.min(500, Math.round(Number(msg.customDelayMs))))
    }
  }

  Process {
    id: drawReader
    property string buf: ""
    property bool overflow: false
    command: root.helperCommand(["--read-drawing", "--out-dir", root.customDir])
    stdout: SplitParser {
      splitMarker: ""
      onRead: function(chunk) { if (root && !root.stopping) root.collect(drawReader, chunk) }
    }
    onExited: function(code) {
      if (!root || root.stopping) return
      var pix = code === 0 ? root.hexToPixels(root.takeOutput(drawReader)) : null
      if (!pix) return
      root.drawPixels = pix
      root.hasDrawing = true
      root.drawRev++
    }
  }

  Process {
    id: drawWriter
    property string pending: ""
    stdinEnabled: true
    command: root.helperCommand(["--write-drawing", "--out-dir", root.customDir])
    onStarted: {
      write(pending + "\n")
      stdinEnabled = false
    }
    onExited: {
      if (!root || root.stopping) return
      stdinEnabled = true
      if (pending !== root.pixelsToHex(root.drawPixels)) drawPersistTimer.restart()
    }
  }

  // The canvas is saved once you pause, not on every pixel.
  Timer {
    id: drawPersistTimer
    interval: 800
    repeat: false
    onTriggered: {
      if (!root || root.stopping) return
      if (drawWriter.running) {
        restart()
        return
      }
      drawWriter.pending = root.pixelsToHex(root.drawPixels)
      drawWriter.running = true
    }
  }

  // Animated styles re-render once you pause, not on every pixel.
  Timer {
    id: drawRenderTimer
    interval: 600
    repeat: false
    onTriggered: if (root && !root.stopping) root.renderDrawing()
  }

  Process {
    id: drawRenderProcess
    running: false
    property string buf: ""
    property bool overflow: false
    property string errBuf: ""
    stdout: SplitParser {
      splitMarker: ""
      onRead: function(chunk) { if (root && !root.stopping) root.collect(drawRenderProcess, chunk) }
    }
    stderr: SplitParser {
      onRead: function(line) { if (root && !root.stopping && drawRenderProcess.errBuf.length < 400) drawRenderProcess.errBuf += String(line || "") + " " }
    }
    onExited: function(code) {
      if (!root || root.stopping) return
      root.drawRenderBusy = false
      var out = root.takeOutput(drawRenderProcess)
      var err = drawRenderProcess.errBuf.trim()
      drawRenderProcess.errBuf = ""
      if (root.drawRenderQueued) {
        root.drawRenderQueued = false
        root.renderDrawing()
        return
      }
      if (code !== 0) {
        root.lastError = (err !== "" ? err : "Could not animate the drawing").slice(0, 200)
        return
      }
      var msg = null
      try { msg = JSON.parse(out.trim()) } catch (e) {}
      if (msg && msg.delay_ms)
        root.drawDelayMs = Math.max(50, Math.min(500, Math.round(Number(msg.delay_ms))))
      root.drawPreviewRev = root.pendingDrawRev
      root.drawPreviewStale = false
      root.lastError = ""
      root.setPreset("draw")
    }
  }

  // Coalesce a drag's worth of edits into ~25 frames a second on the live
  // stream's stdin; the canvas itself is saved once you pause.
  Timer {
    id: drawSaveTimer
    interval: 40
    repeat: false
    onTriggered: {
      if (!root || root.stopping) return
      if (root.isDraw && !root.drawAnimated) root.sendToStream(root.pixelsToHex(root.drawPixels))
      drawPersistTimer.restart()
    }
  }

  Process {
    id: drawFromProcess
    running: false
    property string buf: ""
    property bool overflow: false
    stdout: SplitParser {
      splitMarker: ""
      onRead: function(chunk) { if (root && !root.stopping) root.collect(drawFromProcess, chunk) }
    }
    onExited: function(code) {
      if (!root || root.stopping) return
      root.drawFromBusy = false
      var out = root.takeOutput(drawFromProcess)
      var pix = code === 0 ? root.hexToPixels(out) : null
      if (!pix) {
        root.lastError = "Could not copy the screen"
        return
      }
      root.pushUndo()
      root.drawPixels = pix
      root.drawChanged()
    }
  }


  Timer {
    id: saveTimer
    interval: 200
    repeat: false
    onTriggered: if (root && !root.stopping) root.flushSettings()
  }

  Timer {
    id: thresholdTimer
    interval: 350
    repeat: false
    onTriggered: if (root && !root.stopping && root.isCustom) root.reimportSaved()
  }

  Process {
    id: watchProcess
    running: false
    stdinEnabled: true
    onStarted: if (root && !root.stopping) root.streamStarted()
    stdout: SplitParser {
      onRead: function(value) { if (root && !root.stopping) root.handleLine(value) }
    }
    stderr: SplitParser {
      onRead: function(value) {
        if (root && !root.stopping && value && root.enabled) root.lastError = String(value).slice(0, 200)
      }
    }
    onExited: {
      if (!root || root.stopping) return
      if (root.restartQueued) root.launchWatch()
      else if (root.releaseQueued) root.runRelease()
      else if (root.peakActive) {
        // A Peak stream that ends unasked (it exits a few seconds after
        // asking for the hand-back, or it failed) takes the takeover with
        // it: the user's own screen comes back now, not after a backoff.
        root.peakActive = false
        root.startWatch()
      }
      else if (root.enabled && !root.sleeping) {
        // apply.py waits for the keyboard itself, so an exit here is a crash.
        // One that keeps crashing within a minute waits twice as long each
        // time (5 s up to 5 min) instead of respawning every 5 s forever.
        var quick = Date.now() - restartTimer.startedAt < 60000
        restartTimer.interval = quick ? Math.min(restartTimer.interval * 2, 300000) : 5000
        restartTimer.restart()
      }
    }
  }

  IdleMonitor {
    id: idleMonitor
    enabled: root.sleepMinutes > 0
    timeout: Math.max(1, root.sleepMinutes) * 60
    respectInhibitors: true
  }

  Connections {
    target: Hyprland
    function onRawEvent(event) { if (root && !root.stopping) root.handleHyprlandEvent(event) }
  }

  Process {
    id: restProcess
    running: false
  }

  Process {
    id: pickProcess
    running: false
    property string buf: ""
    property bool overflow: false
    stdout: SplitParser {
      splitMarker: ""
      onRead: function(chunk) { if (root && !root.stopping) root.collect(pickProcess, chunk) }
    }
    onExited: function(code) {
      if (!root || root.stopping) return
      root.pickBusy = false
      var path = root.takeOutput(pickProcess).trim()
      if (code === 0 && path !== "" && path.indexOf("\n") < 0) root.importImage(path)
    }
  }

  Process {
    id: importProcess
    running: false
    property string buf: ""
    property bool overflow: false
    property string errBuf: ""
    stdout: SplitParser {
      splitMarker: ""
      onRead: function(chunk) { if (root && !root.stopping) root.collect(importProcess, chunk) }
    }
    stderr: SplitParser {
      onRead: function(line) { if (root && !root.stopping && importProcess.errBuf.length < 400) importProcess.errBuf += String(line || "") + " " }
    }
    onExited: function(code) {
      if (!root || root.stopping) return
      root.importBusy = false
      root.renderingTextStyle = ""
      var out = root.takeOutput(importProcess)
      var err = importProcess.errBuf.trim()
      importProcess.errBuf = ""
      if (root.reimportQueued) {
        root.reimportQueued = false
        Qt.callLater(function() { if (root && !root.stopping && root.isCustom) root.reimportSaved() })
      }
      if (code !== 0) {
        root.keepDelayOnImport = false
        root.lastError = (err !== "" ? err : (root.pendingKind === "text" ? "Could not render text" : "Could not import image")).slice(0, 200)
        return
      }
      if (root.pendingKind === "text") {
        var textMsg = null
        try { textMsg = JSON.parse(out.trim()) } catch (e) {}
        if (textMsg && textMsg.label !== undefined) root.customText = String(textMsg.label)
        if (textMsg && textMsg.style) root.textStyle = String(textMsg.style)
        if (textMsg && textMsg.font) root.textFont = String(textMsg.font)
        if (textMsg && textMsg.delay_ms)
          root.textDelayMs = Math.max(50, Math.min(500, Math.round(Number(textMsg.delay_ms))))
        root.hasText = true
        root.textPreviewRev = root.pendingPreviewSuffix
        root.lastError = ""
        root.setPreset("text")
        return
      }
      // A re-import (contrast) keeps the gif's own name and speed.
      var again = root.keepDelayOnImport
      var label = (again ? root.customLabel : root.sourceLabel) || "Custom"
      var srcFile = root.sourceFile
      var delay = again ? (root.customDelayMs || root.delayMs) : root.delayMs
      try {
        var msg = JSON.parse(out.trim())
        if (msg && msg.label && !again) label = String(msg.label)
        if (msg && msg.source) srcFile = String(msg.source)
        if (msg && msg.delay_ms && !again)
          delay = Math.max(50, Math.min(500, Math.round(Number(msg.delay_ms))))
      } catch (e) {}
      root.keepDelayOnImport = false
      // Another screen was picked while the contrast was being redone: it stays.
      if (again && !root.isCustom) {
        root.customPreviewRev = root.pendingPreviewSuffix
        if (root.settingsLoaded) root.scheduleSave()
        return
      }
      root.customDelayMs = delay
      root.peakActive = false
      root.dismissGuest()
      root.preset = "custom"
      root.hasCustom = true
      root.sourceLabel = label
      root.customLabel = label
      root.sourceFile = srcFile
      root.delayMs = delay
      root.customPreviewRev = root.pendingPreviewSuffix
      root.lastError = ""
      if (root.settingsLoaded) root.scheduleSave()
      root.setEnabled(true)
    }
  }

  Process {
    id: udevProcess
    onExited: function(code) {
      if (!root || root.stopping) return
      root.udevBusy = false
      if (code === 0) {
        root.lastError = ""
      } else {
        root.lastError = "Access request cancelled"
      }
    }
  }

  Timer {
    id: restartTimer
    property real startedAt: 0
    interval: 5000
    repeat: false
    onTriggered: if (root && !root.stopping) root.startWatch()
  }

  IpcHandler {
    target: "io.github.auxxed.steelseries-oled"
    function udev(): void { root.installUdev() }
    function status(): string { return root.statusLabel }
    function sleepAfter(minutes: int): void { root.setSleepMinutes(minutes) }
    function power(): void { root.toggleEnabled() }
    // omarchy, static, spin, waves, screensaver, screensaver:<effect>,
    // info:clock, info:system, info:media, and custom, text or draw once
    // they exist.
    // Renders text in the current text style and shows it.
    function text(value: string): string {
      if (String(value || "").trim() === "") return "empty"
      if (root.importBusy || root.pickBusy) return "busy"
      root.setCustomText(value)
      return "rendering"
    }
    // typewriter, static, spin, waves, screensaver or screensaver:<effect>.
    function textStyle(name: string): string {
      if (!root.isTextStyle(name)) return "unknown style"
      if (!root.hasText) return "no text yet"
      if (root.importBusy || root.pickBusy) return "busy"
      if (name === root.textStyle) {
        root.useText()
        return "showing"
      }
      root.setTextStyle(name)
      return "rendering"
    }
    function preset(name: string): string {
      var ok = root.bundledOrder.indexOf(name) !== -1 || root.isScreensaverPreset(name) || root.isInfoPreset(name)
        || (name === "custom" && root.hasCustom) || (name === "text" && root.hasText) || (name === "draw" && root.hasDrawing)
      if (!ok) return "unknown preset"
      root.setPreset(name)
      return root.preset
    }
    // "on": a Puffco Peak's heat cycle (from QuickPuff) takes the OLED over
    // until "off", or until the Peak has been out of a heat cycle for ~20 s.
    // Never saved; "off" brings back what was showing. "ok" or a reason.
    // "on NAME": the program writing $XDG_RUNTIME_DIR/oled-guest/NAME.hex
    // draws the screen until "off", or until it stops writing. "status" says
    // "on NAME", "off", or "dismissed" after a screen was picked over it.
    function guest(state: string, name: string): string {
      if (state === "on") return root.startGuest(name)
      if (state === "off") return root.endGuest() ? "ok" : "not on"
      if (state === "status") return root.guestActive ? "on " + root.guestName : (root.guestDismissed ? "dismissed" : "off")
      return "use on NAME, off or status"
    }
    function peak(state: string): string {
      if (state === "on") return root.startPeak()
      if (state === "off") return root.endPeak() ? "ok" : "not on"
      return "use on or off"
    }
  }

  Component.onDestruction: {
    stopping = true
    restartQueued = false
    releaseQueued = false
    settingsDirty = false
    drawRenderQueued = false
    mediaTimer.stop()
    drawPersistTimer.stop()
    drawRenderTimer.stop()
    drawSaveTimer.stop()
    saveTimer.stop()
    thresholdTimer.stop()
    restartTimer.stop()
    watchProcess.running = false
    if (pluginDir !== "" && !restProcess.running) {
      restProcess.command = restCommand()
      restProcess.running = true
    }
  }
}
