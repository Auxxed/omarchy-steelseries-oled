import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui

Panel {
  id: root
  moduleName: "io.github.auxxed.steelseries-oled"
  manageIpc: false

  property var anchorItem: null
  property var hostWidget: null
  readonly property var barIdentity: hostWidget || root
  readonly property var oled: hostWidget && hostWidget.oled ? hostWidget.oled : null
  readonly property bool ready: !!oled
  readonly property bool on: ready && oled.enabled
  readonly property bool live: ready && oled.looping
  readonly property bool asleep: on && oled.sleeping
  readonly property color foreground: bar ? bar.foreground : Commons.Color.foreground
  readonly property color dim: Qt.darker(foreground, 1.45)
  readonly property string fontFamily: bar ? bar.fontFamily : Style.font.family
  readonly property bool canOpen: bar !== null && anchorItem !== null
  readonly property bool busy: ready && (oled.importBusy || oled.pickBusy)
  // The text style a render in flight is producing, else the current one.
  readonly property string shownTextStyle: ready ? (oled.renderingTextStyle !== "" ? oled.renderingTextStyle : oled.textStyle) : ""

  // Which source tab is showing. Follows whatever is playing each time the
  // panel opens; switching tabs on its own never changes the OLED.
  property string tab: "logo"
  readonly property var tabs: [
    { value: "logo", label: "Logo" },
    { value: "effects", label: "Effects" },
    { value: "images", label: "GIFs" },
    { value: "text", label: "Text" },
    { value: "info", label: "Info" },
    { value: "create", label: "Create" }
  ]

  // Create tab: the stage becomes the canvas. Left paints with the current
  // tool, right does the opposite (ink <-> erase).
  readonly property bool creating: tab === "create"
  // Animated drawings show their rendered loop; the editable canvas takes
  // over while the cursor is on the stage, before the first render, or
  // when the drawing isn't on the OLED yet.
  readonly property bool animatedPreview: ready && oled.isDraw && oled.drawAnimated && !oled.drawPreviewStale
  readonly property bool showCanvas: ready && ((oled.peakActive && !creating)
    || ((creating || oled.isDraw || oled.isInfo)
      && (!animatedPreview || (creating && (painter.containsMouse || painter.pressed)))))
  // An info screen (or a Peak takeover over any preset) is drawn by
  // apply.py; the panel shows the frames it sends back. Everything else on
  // the canvas is the drawing.
  readonly property bool showInfoFrame: ready && (oled.isInfo || oled.peakActive) && !creating
  property string drawTool: "pen"
  property int brush: 1
  readonly property var drawTools: [
    { value: "pen", label: "Pen" },
    { value: "erase", label: "Erase" },
    { value: "line", label: "Line" },
    { value: "box", label: "Box" }
  ]
  readonly property var brushSizes: [1, 2, 3, 5]

  function tabForPreset() {
    if (!ready) return "logo"
    if (oled.isScreensaver) return "effects"
    if (oled.isCustom) return "images"
    if (oled.isText) return "text"
    if (oled.isDraw) return "create"
    if (oled.isInfo) return "info"
    return "logo"
  }

  onOpenedChanged: {
    if (opened) tab = tabForPreset()
    if (ready) oled.previewWanted = opened
  }
  Component.onDestruction: {
    if (ready && opened) oled.previewWanted = false
  }

  function open() {
    if (!canOpen) return
    root.controller.show()
  }

  function close() {
    root.controller.hide()
  }

  function switchPanel(direction) {
    if (root.bar && typeof root.bar.switchPanelFrom === "function")
      return root.bar.switchPanelFrom(root.barIdentity, direction)
    return false
  }

  KeyboardPanel {
    id: panel
    anchorItem: root.anchorItem
    owner: root.barIdentity
    bar: root.bar
    open: root.opened
    focusTarget: keyCatcher
    // Wider while creating so each OLED pixel is a bigger target.
    contentWidth: panel.fittedContentWidth(Style.space(root.creating ? 572 : 440))
    contentHeight: panel.fittedContentHeight(content.implicitHeight, Style.space(780))

    PanelKeyCatcher {
      id: keyCatcher
      anchors.fill: parent
      onCloseRequested: root.close()
      onTabRequested: function(direction) { root.switchPanel(direction) }
      onActivateRequested: if (root.ready) root.oled.toggleEnabled()
      onTextKey: function(t) {
        if (t === " " && root.ready) root.oled.toggleEnabled()
        else if ((t === "i" || t === "I") && root.ready) root.oled.toggleInvert()
        else if ((t === "r" || t === "R") && root.ready) root.oled.surpriseMe(root.tab)
        else if ((t === "u" || t === "U") && root.ready && root.oled.needsUdev)
          root.oled.installUdev()
        else if ((t === "z" || t === "Z") && root.ready && root.creating)
          root.oled.drawUndo()
      }

      Flickable {
        id: panelFlick
        anchors.fill: parent
        contentWidth: width
        contentHeight: content.implicitHeight
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        flickableDirection: Flickable.VerticalFlick
        interactive: contentHeight > height

        Column {
          id: content
          width: panelFlick.width
          spacing: Style.space(12)

          // ── Header ────────────────────────────────────────────────
          PanelHero {
            width: parent.width
            title: "SteelSeries OLED"
            meta: root.ready ? root.oled.statusLabel : "…"
            foreground: root.foreground
            fontFamily: root.fontFamily
            iconOpacity: root.on ? 1.0 : 0.4
            iconComponent: Component {
              Text {
                textFormat: Text.PlainText
                text: "\uF11C"
                color: root.foreground
                font.family: root.fontFamily
                font.pixelSize: Style.font.display
              }
            }
            trailingControl: Component {
              ToggleSwitch {
                checked: root.on
                foreground: root.foreground
                onToggled: if (root.ready) root.oled.toggleEnabled()
              }
            }
          }

          // ── The stage: a pixel-exact stand-in for the keyboard OLED ──
          Item {
            id: stage
            width: parent.width
            height: bezel.height + Style.space(6)

            // Largest whole-number scale that fits, so every OLED pixel
            // lands on a crisp block and the dot grid lines up.
            readonly property int px: Math.max(1, Math.floor((width - Style.space(24)) / 128))

            Rectangle {
              id: glow
              anchors.fill: bezel
              anchors.margins: -Style.space(3)
              radius: bezel.radius + Style.space(3)
              color: "transparent"
              border.width: Style.space(2)
              border.color: Commons.Color.accent
              opacity: 0
              visible: root.live

              SequentialAnimation on opacity {
                running: root.live && root.opened && Style.duration(1600) > 0
                loops: Animation.Infinite
                NumberAnimation { from: 0.08; to: 0.45; duration: Style.duration(1600); easing.type: Easing.InOutSine }
                NumberAnimation { from: 0.45; to: 0.08; duration: Style.duration(1600); easing.type: Easing.InOutSine }
              }
            }

            Rectangle {
              id: bezel
              anchors.horizontalCenter: parent.horizontalCenter
              anchors.bottom: parent.bottom
              width: screen.width + Style.space(20)
              height: screen.height + Style.space(20)
              radius: Math.max(Style.cornerRadius, Style.space(6))
              color: "#050505"
              border.width: 1
              border.color: Util.alpha(root.foreground, 0.18)

              Item {
                id: screen
                anchors.centerIn: parent
                width: 128 * stage.px
                height: 40 * stage.px
                clip: true

                AnimatedImage {
                  anchors.fill: parent
                  visible: !root.showCanvas
                  fillMode: Image.Stretch
                  asynchronous: false
                  cache: true
                  smooth: false
                  playing: true
                  // Closed, the panel's window is hidden but the GIF would
                  // go on decoding frames; it picks up again on open.
                  paused: !root.opened
                  // Every custom/text render writes a uniquely-numbered preview
                  // file (apply.py's preview_paths()) instead of overwriting one
                  // fixed name, so this URL is only ever equal to a previous one
                  // when the content is actually the same — no cache-busting
                  // trick needed, and no stale frame to worry about.
                  source: root.ready ? root.oled.previewUrl : ""
                  opacity: root.on && !root.asleep ? 1 : 0.25
                  layer.enabled: root.ready && root.oled.invert
                  layer.smooth: false
                  layer.effect: ShaderEffect {
                    fragmentShader: Qt.resolvedUrl("invert.frag.qsb")
                  }
                  onStatusChanged: if (status === AnimatedImage.Ready) playing = true

                  Behavior on opacity { NumberAnimation { duration: Style.duration(220) } }
                }

                // The drawing, run-length filled per row so a full repaint is
                // at most a few hundred rects.
                Canvas {
                  id: drawCanvas
                  anchors.fill: parent
                  visible: root.showCanvas
                  readonly property int rev: root.ready ? (root.showInfoFrame ? root.oled.infoRev : root.oled.drawRev) : 0
                  onRevChanged: requestPaint()
                  readonly property bool infoFrame: root.showInfoFrame
                  onInfoFrameChanged: requestPaint()
                  onVisibleChanged: if (visible) requestPaint()
                  onWidthChanged: requestPaint()
                  opacity: root.on && !root.asleep ? 1 : 0.25
                  layer.enabled: root.ready && root.oled.invert
                  layer.smooth: false
                  layer.effect: ShaderEffect {
                    fragmentShader: Qt.resolvedUrl("invert.frag.qsb")
                  }
                  onPaint: {
                    var ctx = getContext("2d")
                    ctx.fillStyle = "#000000"
                    ctx.fillRect(0, 0, width, height)
                    if (!root.ready) return
                    var pix = root.showInfoFrame ? root.oled.infoPixels : root.oled.drawPixels
                    var s = stage.px
                    ctx.fillStyle = "#ffffff"
                    for (var y = 0; y < 40; y++) {
                      var run = -1
                      for (var x = 0; x <= 128; x++) {
                        var lit = x < 128 && pix[y * 128 + x]
                        if (lit && run < 0) run = x
                        else if (!lit && run >= 0) {
                          ctx.fillRect(run * s, y * s, (x - run) * s, s)
                          run = -1
                        }
                      }
                    }
                  }
                }

                MouseArea {
                  id: painter
                  anchors.fill: parent
                  enabled: root.ready && root.creating
                  hoverEnabled: true
                  preventStealing: true
                  acceptedButtons: Qt.LeftButton | Qt.RightButton
                  cursorShape: Qt.CrossCursor
                  property int lastX: -1
                  property int lastY: -1
                  property int startX: 0
                  property int startY: 0
                  property int hoverX: -1
                  property int hoverY: -1
                  property bool ink: true

                  function cellX(v) { return Math.max(0, Math.min(127, Math.floor(v / stage.px))) }
                  function cellY(v) { return Math.max(0, Math.min(39, Math.floor(v / stage.px))) }

                  function apply(x, y) {
                    var o = root.oled
                    if (root.drawTool === "line") o.previewLine(startX, startY, x, y, ink, root.brush)
                    else if (root.drawTool === "box") o.previewRect(startX, startY, x, y, ink, root.brush)
                    else o.paintSegment(lastX, lastY, x, y, ink, root.brush)
                    lastX = x
                    lastY = y
                  }

                  onPressed: function(mouse) {
                    ink = (mouse.button === Qt.LeftButton) !== (root.drawTool === "erase")
                    startX = lastX = cellX(mouse.x)
                    startY = lastY = cellY(mouse.y)
                    root.oled.beginStroke()
                    apply(startX, startY)
                  }
                  onPositionChanged: function(mouse) {
                    hoverX = cellX(mouse.x)
                    hoverY = cellY(mouse.y)
                    if (!pressed) return
                    if (hoverX === lastX && hoverY === lastY) return
                    apply(hoverX, hoverY)
                  }
                  onReleased: root.oled.endStroke()
                  onCanceled: root.oled.endStroke()
                  onExited: hoverX = -1
                  // Wheel steps the brush size.
                  onWheel: function(wheel) {
                    var i = root.brushSizes.indexOf(root.brush)
                    i = Math.max(0, Math.min(root.brushSizes.length - 1, i + (wheel.angleDelta.y > 0 ? 1 : -1)))
                    root.brush = root.brushSizes[i]
                  }
                }

                // Brush footprint under the cursor.
                Rectangle {
                  visible: painter.enabled && painter.hoverX >= 0
                  readonly property int r0: -Math.floor((root.brush - 1) / 2)
                  x: (painter.hoverX + r0) * stage.px
                  y: (painter.hoverY + r0) * stage.px
                  width: root.brush * stage.px
                  height: width
                  color: "transparent"
                  border.width: 1
                  border.color: Commons.Color.accent
                }

                // Dot-matrix grid: a hairline between every OLED pixel.
                Canvas {
                  anchors.fill: parent
                  visible: stage.px >= 3
                  onWidthChanged: requestPaint()
                  onHeightChanged: requestPaint()
                  onPaint: {
                    var ctx = getContext("2d")
                    ctx.reset()
                    ctx.fillStyle = "rgba(0, 0, 0, 0.45)"
                    for (var x = stage.px; x < width; x += stage.px) ctx.fillRect(x - 1, 0, 1, height)
                    for (var y = stage.px; y < height; y += stage.px) ctx.fillRect(0, y - 1, width, 1)
                  }
                }

                Text {
                  anchors.centerIn: parent
                  visible: root.ready && (!root.on || root.asleep) && !root.creating
                  textFormat: Text.PlainText
                  text: root.asleep ? "ASLEEP" : "DISPLAY OFF"
                  color: Util.alpha("#ffffff", 0.55)
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.bodySmall
                  font.letterSpacing: 3
                  font.bold: true
                }
              }

              // Status pill riding the bezel's top edge, clear of the pixels.
              Rectangle {
                anchors.right: parent.right
                anchors.rightMargin: Style.space(12)
                anchors.verticalCenter: parent.top
                height: pillRow.implicitHeight + Style.space(4)
                width: pillRow.implicitWidth + Style.space(10)
                radius: height / 2
                color: "#050505"
                border.width: 1
                border.color: Util.alpha(root.foreground, 0.18)
                visible: root.ready

                Row {
                  id: pillRow
                  anchors.centerIn: parent
                  spacing: Style.space(4)

                  Rectangle {
                    id: liveDot
                    anchors.verticalCenter: parent.verticalCenter
                    width: Style.space(6)
                    height: width
                    radius: width / 2
                    color: root.live ? Commons.Color.accent : (root.ready && root.oled.needsUdev ? Commons.Color.urgent : Util.alpha("#ffffff", 0.35))

                    SequentialAnimation on opacity {
                      running: root.live && root.opened && Style.duration(700) > 0
                      loops: Animation.Infinite
                      onRunningChanged: if (!running) liveDot.opacity = 1
                      NumberAnimation { to: 0.25; duration: Style.duration(700) }
                      NumberAnimation { to: 1; duration: Style.duration(700) }
                    }
                  }

                  Text {
                    anchors.verticalCenter: parent.verticalCenter
                    textFormat: Text.PlainText
                    text: root.live
                      ? (root.oled.idleSyncActive && !root.oled.peakActive ? "IDLE" : "LIVE")
                      : (root.ready ? root.oled.statusLabel.toUpperCase() : "")
                    color: Util.alpha("#ffffff", 0.8)
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.caption
                    font.letterSpacing: 1.5
                    font.bold: true
                  }
                }
              }
            }
          }

          // ── Now playing + dice ────────────────────────────────────
          Item {
            width: parent.width
            height: Math.max(nowPlaying.implicitHeight, diceButton.height)

            Column {
              id: nowPlaying
              anchors.left: parent.left
              anchors.right: invertButton.left
              anchors.rightMargin: Style.space(8)
              anchors.verticalCenter: parent.verticalCenter
              spacing: Style.space(1)

              Text {
                textFormat: Text.PlainText
                text: root.ready && root.oled.idleSyncActive && !root.oled.peakActive ? "FOLLOWING SCREENSAVER" : "NOW PLAYING"
                color: root.dim
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
                font.letterSpacing: 1.5
                font.bold: true
              }

              Text {
                width: parent.width
                textFormat: Text.PlainText
                elide: Text.ElideRight
                text: root.ready
                  ? (root.oled.idleSyncActive && !root.oled.peakActive ? "All effects, shuffled" : root.oled.showingLabel)
                  : ""
                color: root.foreground
                font.family: root.fontFamily
                font.pixelSize: Style.font.heading
                font.bold: true
              }
            }

            Button {
              id: invertButton
              anchors.right: diceButton.left
              anchors.rightMargin: Style.space(6)
              anchors.verticalCenter: parent.verticalCenter
              iconText: "\uF042"
              tooltipText: root.ready && root.oled.invert ? "Inverted — click to restore (I)" : "Invert black and white (I)"
              selected: root.ready && root.oled.invert
              bordered: true
              foreground: root.foreground
              fontFamily: root.fontFamily
              onClicked: if (root.ready) root.oled.toggleInvert()
            }

            Button {
              id: diceButton
              anchors.right: parent.right
              anchors.verticalCenter: parent.verticalCenter
              iconText: "\uF074"
              text: "Surprise me"
              bordered: true
              tooltipText: ({
                logo: "Random logo style (R)",
                effects: "Random screensaver effect (R)",
                images: "Random GIF from the library (R)",
                text: "Random style for your text (R)",
                info: "Another info screen (R)",
                create: "Random animation for your drawing (R)"
              })[root.tab] || "Surprise me (R)"
              foreground: root.foreground
              fontFamily: root.fontFamily
              iconRotation: 0
              onClicked: {
                if (!root.ready) return
                root.oled.surpriseMe(root.tab)
                spin.restart()
              }

              RotationAnimation on iconRotation {
                id: spin
                running: false
                from: 0
                to: 360
                duration: Style.duration(450)
                easing.type: Easing.OutBack
              }
            }
          }

          // ── Source tabs ───────────────────────────────────────────
          ButtonGroup {
            width: parent.width
            options: root.tabs
            value: root.tab
            foreground: root.foreground
            fontFamily: root.fontFamily
            onChanged: function(v) { root.tab = v }
          }

          // Logo: the bundled wordmark cycle.
          Column {
            width: parent.width
            spacing: Style.space(8)
            visible: root.tab === "logo"

            Flow {
              width: parent.width
              spacing: Style.space(6)

              Repeater {
                model: root.ready ? root.oled.bundledOrder : []
                delegate: Button {
                  required property var modelData
                  text: root.oled.bundledLabels[modelData] || modelData
                  selected: root.ready && root.oled.preset === modelData
                  bordered: true
                  foreground: root.foreground
                  fontFamily: root.fontFamily
                  onClicked: if (root.ready) root.oled.setPreset(modelData)
                }
              }
            }

            Text {
              width: parent.width
              textFormat: Text.PlainText
              wrapMode: Text.WordWrap
              text: "The official wordmark: typed out, still, spun in 3D, or riding a wave. Screensaver (all) plays every effect shuffled."
              color: root.dim
              font.family: root.fontFamily
              font.pixelSize: Style.font.bodySmall
            }
          }

          // Info: screens apply.py draws live.
          Column {
            width: parent.width
            spacing: Style.space(8)
            visible: root.tab === "info"

            Flow {
              width: parent.width
              spacing: Style.space(6)

              Repeater {
                model: root.ready ? root.oled.infoModes : []
                delegate: Button {
                  required property var modelData
                  text: root.oled.infoLabels[modelData] || modelData
                  selected: root.ready && root.oled.preset === "info:" + modelData
                  bordered: true
                  foreground: root.foreground
                  fontFamily: root.fontFamily
                  onClicked: if (root.ready) root.oled.setPreset("info:" + modelData)
                }
              }
            }

            Text {
              width: parent.width
              textFormat: Text.PlainText
              wrapMode: Text.WordWrap
              text: "The time and date, the CPU, memory and CPU temperature, or what is playing (any MPRIS player; the clock when nothing plays). The clock moves a pixel now and then so nothing burns in."
              color: root.dim
              font.family: root.fontFamily
              font.pixelSize: Style.font.bodySmall
            }
          }

          // Effects: every ttfx screensaver effect as a chip.
          EffectPicker {
            width: parent.width
            visible: root.tab === "effects"
            current: root.ready ? root.oled.preset : ""
            allTooltip: "Every effect, shuffled — like the real screensaver"
            onPicked: function(style) { if (root.ready) root.oled.setPreset(style) }
          }

          // Images: bundled/online gifs plus your own imports.
          Column {
            width: parent.width
            spacing: Style.space(8)
            visible: root.tab === "images"

            PanelSectionHeader {
              text: "LIBRARY"
              foreground: root.foreground
              fontFamily: root.fontFamily
            }

            Row {
              width: parent.width
              spacing: Style.space(6)

              // No Next button: Surprise me (R) above already picks another.
              TextField {
                id: gifFilter
                width: parent.width
                placeholderText: "Search " + (root.ready ? root.oled.webGifs.length : "") + " GIFs…"
                foreground: root.foreground
                font.family: root.fontFamily
                Keys.onEscapePressed: text = ""
              }
            }

            Flickable {
              id: gifScroll
              width: parent.width
              readonly property real rowStep: gifFlow.children.length > 1 ? gifFlow.children[0].height + gifFlow.spacing : 1
              height: Math.min(gifFlow.implicitHeight, rowStep * 5.5)
              contentWidth: width
              contentHeight: gifFlow.implicitHeight
              clip: true
              boundsBehavior: Flickable.StopAtBounds
              interactive: contentHeight > height

              Grid {
                id: gifFlow
                width: gifScroll.width
                columns: 3
                spacing: Style.space(5)
                readonly property real cell: (width - spacing * (columns - 1)) / columns

                Repeater {
                  model: {
                    if (!root.ready) return []
                    var q = gifFilter.text.trim().toLowerCase()
                    var all = root.oled.webGifs
                    var out = []
                    for (var i = 0; i < all.length; i++) {
                      if (q === "" || all[i].name.toLowerCase().indexOf(q) !== -1)
                        out.push({ idx: i, name: all[i].name, bundled: !!all[i].path })
                    }
                    return out
                  }
                  delegate: Button {
                    required property var modelData
                    width: gifFlow.cell
                    text: modelData.name
                    tooltipText: modelData.bundled ? "Ships with the plugin" : "Fetched from nlog.us when picked"
                    // The index isn't kept across restarts; the playing GIF's name is.
                    selected: root.ready && root.oled.isCustom && (root.oled.webGifIndex >= 0
                      ? root.oled.webGifIndex === modelData.idx
                      : root.oled.sourceLabel === modelData.name)
                    bordered: true
                    fontSize: Style.font.bodySmall
                    horizontalPadding: Style.space(8)
                    foreground: root.foreground
                    fontFamily: root.fontFamily
                    opacity: root.busy ? 0.5 : 1
                    onClicked: if (root.ready && !root.busy) root.oled.jumpToWebGif(modelData.idx)
                  }
                }
              }
            }

            Text {
              visible: gifFlow.children.length <= 1
              textFormat: Text.PlainText
              text: "No GIF matches “" + gifFilter.text + "”"
              color: root.dim
              font.family: root.fontFamily
              font.pixelSize: Style.font.bodySmall
            }

            PanelSectionHeader {
              text: "YOUR OWN"
              foreground: root.foreground
              fontFamily: root.fontFamily
            }

            Row {
              width: parent.width
              spacing: Style.space(6)

              Button {
                width: root.ready && root.oled.hasCustom ? (parent.width - parent.spacing) / 2 : parent.width
                iconText: "\uF07C"
                text: root.busy ? "Importing…" : "Choose image"
                tooltipText: "GIF, PNG, JPG, WebP or BMP — resized to 128×40, 1-bit"
                bordered: true
                foreground: root.foreground
                fontFamily: root.fontFamily
                onClicked: {
                  if (!root.ready || root.busy) return
                  root.close()
                  root.oled.pickImage()
                }
              }

              Button {
                visible: root.ready && root.oled.hasCustom
                width: (parent.width - parent.spacing) / 2
                iconText: "\uF1DA"
                text: "Last image"
                selected: root.ready && root.oled.isCustom
                bordered: true
                foreground: root.foreground
                fontFamily: root.fontFamily
                onClicked: if (root.ready && !root.oled.isCustom) root.oled.useCustom()
              }
            }

            Column {
              width: parent.width
              spacing: Style.space(4)
              visible: root.ready && root.oled.isCustom

              Item {
                width: parent.width
                height: contrastLabel.implicitHeight

                Text {
                  id: contrastLabel
                  textFormat: Text.PlainText
                  text: "Contrast"
                  color: root.dim
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.bodySmall
                }

                Text {
                  anchors.right: parent.right
                  textFormat: Text.PlainText
                  text: (root.ready ? root.oled.threshold : 50) + "%"
                  color: root.foreground
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.bodySmall
                  font.bold: true
                }
              }

              PanelSlider {
                width: parent.width
                bar: root.bar
                value: root.ready ? root.oled.threshold : 50
                minimum: 10
                maximum: 90
                step: 5
                integer: true
                onReleased: function(v) { if (root.ready && root.oled.isCustom) root.oled.setThreshold(v) }
              }
            }
          }

          // Text: type anything, pick a font and style.
          Column {
            width: parent.width
            spacing: Style.space(8)
            visible: root.tab === "text"

            Row {
              width: parent.width
              spacing: Style.space(6)

              TextField {
                id: textInput
                width: parent.width - renderButton.width - parent.spacing
                placeholderText: "Type in Omarchy Block…"
                text: root.ready ? root.oled.customText : ""
                foreground: root.foreground
                font.family: root.fontFamily
                onAccepted: if (root.ready && text.trim() !== "") root.oled.setCustomText(text.trim())
              }

              Button {
                id: renderButton
                iconText: root.busy ? "" : "\uF04B"
                text: root.busy ? "…" : (root.ready && root.oled.isText && textInput.text.trim() === root.oled.customText ? "Showing" : "Show")
                selected: root.ready && root.oled.isText && textInput.text.trim() === root.oled.customText
                bordered: true
                foreground: root.foreground
                fontFamily: root.fontFamily
                onClicked: {
                  if (!root.ready || root.busy) return
                  var typed = textInput.text.trim()
                  if (typed === "") return
                  if (!root.oled.hasText || typed !== root.oled.customText) root.oled.setCustomText(typed)
                  else root.oled.useText()
                }
              }
            }

            PanelSectionHeader {
              text: "STYLE"
              foreground: root.foreground
              fontFamily: root.fontFamily
            }

            ButtonGroup {
              enabled: root.ready && root.oled.hasText && !root.busy
              opacity: enabled ? 1 : 0.4
              options: root.ready
                ? root.oled.textStyleOrder.map(function(s) { return { value: s, label: root.oled.textStyleLabel(s) } })
                : []
              value: root.shownTextStyle
              foreground: root.foreground
              fontFamily: root.fontFamily
              onChanged: function(v) { if (root.ready) root.oled.setTextStyle(v) }
            }

            PanelSectionHeader {
              text: "SCREENSAVER EFFECTS"
              foreground: root.foreground
              fontFamily: root.fontFamily
            }

            EffectPicker {
              width: parent.width
              enabled: root.ready && root.oled.hasText && !root.busy
              opacity: enabled ? 1 : 0.4
              visibleRows: 3.5
              current: root.shownTextStyle
              allTooltip: "Every effect on your text, shuffled"
              onPicked: function(style) {
                if (!root.ready) return
                if (style === root.oled.textStyle) root.oled.useText()
                else root.oled.setTextStyle(style)
              }
            }

            Text {
              width: parent.width
              textFormat: Text.PlainText
              wrapMode: Text.WordWrap
              text: root.ready && root.busy && root.oled.renderingTextStyle !== ""
                ? "Rendering " + root.oled.textStyleLabel(root.oled.renderingTextStyle).toLowerCase() + "…"
                : "The logo's screensaver effects, run on your text. All plays every one back to back and takes about 15 seconds to render."
              color: root.dim
              font.family: root.fontFamily
              font.pixelSize: Style.font.bodySmall
            }
          }

          // Create: paint the OLED directly on the stage above.
          Column {
            id: createColumn
            width: parent.width
            spacing: Style.space(8)
            visible: root.creating
            onVisibleChanged: {
              if (!visible || !root.ready || saveName.text !== "") return
              var label = root.oled.drawSaveLabel()
              if (label !== "") saveName.text = label
            }

            Item {
              width: parent.width
              height: styleGroup.height

              Text {
                id: styleLabel
                anchors.verticalCenter: parent.verticalCenter
                width: brushLabel.implicitWidth
                textFormat: Text.PlainText
                text: "Style"
                color: root.dim
                font.family: root.fontFamily
                font.pixelSize: Style.font.bodySmall
              }

              ButtonGroup {
                id: styleGroup
                anchors.left: styleLabel.right
                anchors.leftMargin: Style.space(10)
                anchors.right: parent.right
                options: [
                  { value: "static", label: "Still" },
                  { value: "typewriter", label: "Typewriter" },
                  { value: "spin", label: "Spin" },
                  { value: "waves", label: "Waves" }
                ]
                value: root.ready ? root.oled.drawStyle : "typewriter"
                fontSize: Style.font.bodySmall
                foreground: root.foreground
                fontFamily: root.fontFamily
                onChanged: function(v) { if (root.ready) root.oled.setDrawStyle(v) }
              }
            }

            ButtonGroup {
              width: parent.width
              options: root.drawTools
              value: root.drawTool
              foreground: root.foreground
              fontFamily: root.fontFamily
              onChanged: function(v) { root.drawTool = v }
            }

            Item {
              width: parent.width
              height: brushGroup.height

              Text {
                id: brushLabel
                anchors.verticalCenter: parent.verticalCenter
                textFormat: Text.PlainText
                text: "Brush"
                color: root.dim
                font.family: root.fontFamily
                font.pixelSize: Style.font.bodySmall
              }

              ButtonGroup {
                id: brushGroup
                anchors.left: brushLabel.right
                anchors.leftMargin: Style.space(10)
                anchors.right: parent.right
                options: root.brushSizes.map(function(n) { return { value: String(n), label: n + " px" } })
                value: String(root.brush)
                fontSize: Style.font.bodySmall
                foreground: root.foreground
                fontFamily: root.fontFamily
                onChanged: function(v) { root.brush = Number(v) }
              }
            }

            Flow {
              width: parent.width
              spacing: Style.space(6)

              Button {
                iconText: ""
                text: "Undo"
                tooltipText: "Undo the last stroke (Z)"
                bordered: true
                enabled: root.ready && root.oled.drawUndoStack.length > 0
                opacity: enabled ? 1 : 0.4
                foreground: root.foreground
                fontFamily: root.fontFamily
                onClicked: root.oled.drawUndo()
              }

              Button {
                iconText: ""
                text: "Clear"
                bordered: true
                foreground: root.foreground
                fontFamily: root.fontFamily
                onClicked: if (root.ready) root.oled.drawFillAll(false)
              }

              Button {
                iconText: ""
                text: "Fill"
                bordered: true
                foreground: root.foreground
                fontFamily: root.fontFamily
                onClicked: if (root.ready) root.oled.drawFillAll(true)
              }

              Button {
                iconText: ""
                text: "Flip"
                tooltipText: "Swap lit and dark pixels in the drawing"
                bordered: true
                foreground: root.foreground
                fontFamily: root.fontFamily
                onClicked: if (root.ready) root.oled.drawFlip()
              }

              Button {
                iconText: ""
                text: root.ready && root.oled.drawFromBusy ? "Copying…" : "Copy screen"
                tooltipText: "Start from what's on the OLED: the wordmark, your text or image"
                bordered: true
                visible: root.ready && !root.oled.isDraw
                foreground: root.foreground
                fontFamily: root.fontFamily
                onClicked: if (root.ready) root.oled.drawFromScreen()
              }

              Button {
                iconText: ""
                text: "Show"
                tooltipText: "Put your drawing on the OLED"
                bordered: true
                visible: root.ready && root.oled.hasDrawing && !root.oled.isDraw
                foreground: root.foreground
                fontFamily: root.fontFamily
                onClicked: root.oled.showDrawing()
              }
            }

            PanelSectionHeader {
              text: "SAVED"
              foreground: root.foreground
              fontFamily: root.fontFamily
            }

            Row {
              id: saveRow
              width: parent.width
              spacing: Style.space(6)

              function commitSave() {
                if (!root.ready || !root.oled.hasDrawing) return
                var stored = root.oled.saveDrawing(saveName.text)
                if (stored !== "") saveName.text = stored
              }

              TextField {
                id: saveName
                width: parent.width - saveButton.width - (deleteSaveButton.visible ? deleteSaveButton.width + saveRow.spacing : 0) - saveRow.spacing
                placeholderText: "Name this drawing…"
                maximumLength: 24
                foreground: root.foreground
                font.family: root.fontFamily
                onAccepted: saveRow.commitSave()
              }

              Button {
                id: saveButton
                iconText: ""
                text: "Save"
                tooltipText: "Keep this drawing. Saving the same name updates it"
                bordered: true
                enabled: root.ready && root.oled.hasDrawing
                opacity: enabled ? 1 : 0.4
                foreground: root.foreground
                fontFamily: root.fontFamily
                onClicked: saveRow.commitSave()
              }

              Button {
                id: deleteSaveButton
                iconText: ""
                text: "Delete"
                tooltipText: "Remove the selected save. The canvas stays"
                bordered: true
                visible: root.ready && root.oled.activeDrawSave !== ""
                foreground: root.foreground
                fontFamily: root.fontFamily
                onClicked: {
                  if (!root.ready || root.oled.activeDrawSave === "") return
                  root.oled.deleteDrawing(root.oled.activeDrawSave)
                  saveName.text = ""
                }
              }
            }

            Flow {
              width: parent.width
              spacing: Style.space(5)
              visible: root.ready && root.oled.savedDrawings.length > 0

              Repeater {
                model: root.ready ? root.oled.savedDrawings : []
                delegate: Button {
                  required property var modelData
                  text: modelData.name
                  tooltipText: "Load this drawing"
                  selected: root.ready && root.oled.activeDrawSave === modelData.id
                  bordered: true
                  fontSize: Style.font.bodySmall
                  horizontalPadding: Style.space(8)
                  foreground: root.foreground
                  fontFamily: root.fontFamily
                  onClicked: {
                    if (!root.ready) return
                    root.oled.loadDrawing(modelData.id)
                    saveName.text = modelData.name
                  }
                }
              }
            }

            Text {
              width: parent.width
              textFormat: Text.PlainText
              wrapMode: Text.WordWrap
              text: {
                if (!root.ready) return ""
                if (root.oled.drawRenderBusy) return "Animating…"
                var tip = " Right-click erases; scroll changes the brush; hover the screen to edit."
                if (!root.oled.drawAnimated) return "Still: strokes land on the keyboard as you draw." + tip
                return "Separate shapes animate like the letters of the logo, a moment after you stop drawing." + tip
              }
              color: root.dim
              font.family: root.fontFamily
              font.pixelSize: Style.font.bodySmall
            }
          }

          PanelSeparator {
            width: parent.width
            foreground: root.foreground
          }

          // ── Tuning ────────────────────────────────────────────────
          Toggle {
            width: parent.width
            label: "Follow screensaver"
            description: "While Omarchy's idle screensaver is up, the OLED plays the same effects, then goes back"
            checked: root.ready && root.oled.idleSync
            foreground: root.foreground
            fontFamily: root.fontFamily
            onClicked: if (root.ready) root.oled.toggleIdleSync()
          }

          Column {
            width: parent.width
            spacing: Style.space(4)

            Text {
              textFormat: Text.PlainText
              text: "Sleep when idle"
              color: root.dim
              font.family: root.fontFamily
              font.pixelSize: Style.font.bodySmall
            }

            ButtonGroup {
              width: parent.width
              options: [
                { value: "0", label: "Never" },
                { value: "5", label: "5 min" },
                { value: "10", label: "10 min" },
                { value: "30", label: "30 min" },
                { value: "60", label: "1 hr" }
              ]
              value: root.ready ? String(root.oled.sleepMinutes) : "10"
              fontSize: Style.font.bodySmall
              foreground: root.foreground
              fontFamily: root.fontFamily
              onChanged: function(v) { if (root.ready) root.oled.setSleepMinutes(Number(v)) }
            }
          }

          // Info screens run at their own pace, so Speed has nothing to set.
          Column {
            width: parent.width
            spacing: Style.space(4)
            visible: !(root.ready && root.oled.isInfo)

            Item {
              width: parent.width
              height: speedLabel.implicitHeight

              Text {
                id: speedLabel
                textFormat: Text.PlainText
                text: "Speed"
                color: root.dim
                font.family: root.fontFamily
                font.pixelSize: Style.font.bodySmall
              }

              Text {
                anchors.right: parent.right
                textFormat: Text.PlainText
                // Lower delay = faster; show it as frames per second too.
                text: {
                  var ms = root.ready ? root.oled.delayMs : 100
                  return ms + " ms · " + Math.round(1000 / ms) + " fps"
                }
                color: root.foreground
                font.family: root.fontFamily
                font.pixelSize: Style.font.bodySmall
                font.bold: true
              }
            }

            PanelSlider {
              width: parent.width
              bar: root.bar
              value: root.ready ? root.oled.delayMs : 100
              minimum: 50
              maximum: 400
              step: 10
              integer: true
              onReleased: function(v) { if (root.ready) root.oled.setDelayMs(v) }
            }
          }

          // ── Access / errors ───────────────────────────────────────
          Button {
            visible: root.ready && root.oled.needsUdev
            width: parent.width
            iconText: "\uF084"
            text: (root.ready && root.oled.udevBusy) ? "Waiting…" : "Allow keyboard access (U)"
            bordered: true
            foreground: root.foreground
            fontFamily: root.fontFamily
            onClicked: if (root.ready) root.oled.installUdev()
          }

          Text {
            visible: root.ready && root.oled.lastError !== "" && !root.oled.needsUdev && !root.oled.udevBusy
            width: parent.width
            textFormat: Text.PlainText
            wrapMode: Text.WordWrap
            text: root.ready ? root.oled.lastError : ""
            color: Commons.Color.urgent
            font.family: root.fontFamily
            font.pixelSize: Style.font.bodySmall
          }
        }
      }
    }
  }

  // Every screensaver effect as a searchable grid, with an All chip for
  // every effect shuffled. The Effects tab plays them on the logo, the Text
  // tab on your text. `current` is what is playing ("screensaver" or
  // "screensaver:<effect>"); `picked` hands back the one clicked.
  component EffectPicker: Column {
    id: picker
    property string current: ""
    property string allTooltip: ""
    // Whole rows shown before the grid scrolls (a half row cues that it does).
    property real visibleRows: 5.5
    signal picked(string style)

    spacing: Style.space(8)

    Row {
      width: parent.width
      spacing: Style.space(6)

      TextField {
        id: effectFilter
        width: parent.width - shuffleAllButton.width - parent.spacing
        placeholderText: "Search " + (root.ready ? root.oled.screensaverEffects.length : "") + " effects…"
        foreground: root.foreground
        font.family: root.fontFamily
        Keys.onEscapePressed: text = ""
      }

      Button {
        id: shuffleAllButton
        iconText: "\uF074"
        text: "All"
        tooltipText: picker.allTooltip
        selected: picker.current === "screensaver"
        bordered: true
        foreground: root.foreground
        fontFamily: root.fontFamily
        onClicked: picker.picked("screensaver")
      }
    }

    Flickable {
      id: effectScroll
      width: parent.width
      readonly property real rowStep: effectFlow.children.length > 1 ? effectFlow.children[0].height + effectFlow.spacing : 1
      height: Math.min(effectFlow.implicitHeight, rowStep * picker.visibleRows)
      contentWidth: width
      contentHeight: effectFlow.implicitHeight
      clip: true
      boundsBehavior: Flickable.StopAtBounds
      interactive: contentHeight > height

      // A three-column grid of equal cells reads as a list to pick
      // from; free-width pills wrapped into a ragged wall.
      Grid {
        id: effectFlow
        width: effectScroll.width
        columns: 3
        spacing: Style.space(5)
        readonly property real cell: (width - spacing * (columns - 1)) / columns

        Repeater {
          model: {
            if (!root.ready) return []
            var q = effectFilter.text.trim().toLowerCase()
            var all = root.oled.screensaverEffects
            var out = []
            for (var i = 0; i < all.length; i++) {
              if (q === "" || root.oled.effectLabel(all[i]).toLowerCase().indexOf(q) !== -1)
                out.push(all[i])
            }
            return out
          }
          delegate: Button {
            required property var modelData
            width: effectFlow.cell
            text: root.oled.effectLabel(modelData)
            selected: picker.current === "screensaver:" + modelData
            bordered: true
            fontSize: Style.font.bodySmall
            horizontalPadding: Style.space(8)
            foreground: root.foreground
            fontFamily: root.fontFamily
            onClicked: picker.picked("screensaver:" + modelData)
          }
        }
      }
    }

    Text {
      visible: effectFlow.children.length <= 1
      textFormat: Text.PlainText
      text: "No effect matches “" + effectFilter.text + "”"
      color: root.dim
      font.family: root.fontFamily
      font.pixelSize: Style.font.bodySmall
    }
  }
}
