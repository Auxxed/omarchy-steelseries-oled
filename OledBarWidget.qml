import QtQuick
import Quickshell.Io
import qs.Ui

BarWidget {
  id: root
  moduleName: "io.github.auxxed.steelseries-oled"

  readonly property var oled: bar && bar.shell
    ? bar.shell.serviceFor(moduleName)
    : null
  readonly property bool ready: !!oled

  readonly property bool opened: panelItem ? panelItem.opened === true : false
  readonly property bool popoutSwitchClosing: panelItem ? panelItem.popoutSwitchClosing === true : false

  property var panelItem: null
  property bool destroying: false

  function open() {
    if (panelItem) panelItem.open()
    else root.requestPanel(true)
  }
  function close() {
    root.pendingOpen = false
    if (panelItem) panelItem.close()
  }
  function toggle() {
    if (panelItem) panelItem.toggle()
    else root.requestPanel(!root.pendingOpen)
  }
  function closeForPopoutSwitch() { if (panelItem) panelItem.closeForPopoutSwitch() }

  // The panel is built the first time it's opened, not at startup: its tree
  // is most of this plugin's memory, and there's a bar (so a copy) per
  // monitor. Nothing needs it while it's closed; the OLED itself, its IPC
  // and its settings all live in Service.qml, and the panel's animations
  // wait on `opened`. Once built it stays, so reopening is instant. An open
  // or toggle asked for before it exists waits in pendingOpen and is carried
  // out in onLoaded, so the first click opens it in one go.
  property bool pendingOpen: false

  function requestPanel(wanted) {
    root.pendingOpen = wanted
    if (wanted) panelLoader.active = true
  }

  function injectPanel() {
    var target = panelLoader.item
    if (!target) return
    panelItem = target
    if ("bar" in target) target.bar = root.bar
    if ("settings" in target) target.settings = root.settings
    if ("anchorItem" in target) target.anchorItem = button
    if ("hostWidget" in target) target.hostWidget = root
  }

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  onBarChanged: injectPanel()
  onSettingsChanged: injectPanel()

  Loader {
    id: panelLoader
    active: false
    source: Qt.resolvedUrl("OledPanel.qml")
    visible: false
    onLoaded: {
      root.injectPanel()
      Qt.callLater(function() { if (root && !root.destroying) root.injectPanel() })
      var panel = panelLoader.item
      if (root.pendingOpen) {
        root.pendingOpen = false
        panel.open()
      }
    }
  }

  // One bar widget per monitor, one IPC target: the first widget answers,
  // and opens the panel on the focused monitor through the shell.
  property bool ipcOwner: false

  function viaShell(action) {
    var sh = bar ? bar.shell : null
    if (!sh || typeof sh[action] !== "function") return false
    if (action === "hide") sh.hide(moduleName)
    else sh[action](moduleName, "{}")
    return true
  }

  Timer {
    id: ipcTimer
    interval: 1500
    running: !root.destroying
    onTriggered: {
      if (!root || root.destroying) return
      var items = root.bar && typeof root.bar.moduleWidgets === "function" ? root.bar.moduleWidgets(root.moduleName) : null
      root.ipcOwner = !items || !items.length || items[0] === root
    }
  }

  Component.onDestruction: {
    destroying = true
    ipcTimer.stop()
  }

  IpcHandler {
    target: "io.github.auxxed.steelseries-oled.panel"
    enabled: root.ipcOwner

    function open(): void { if (!root.viaShell("summon")) root.open() }
    function close(): void { if (!root.viaShell("hide")) root.close() }
    function show(): void { open() }
    function hide(): void { close() }
    function toggle(): void { if (!root.viaShell("toggle")) root.toggle() }
  }

  BarIconButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: "\uF11C"
    active: false
    useActiveColor: false
    dimmed: !(root.ready && root.oled.enabled)
    tooltipText: {
      if (!root.ready) return "OLED"
      if (!root.oled.enabled) return "OLED off"
      if (root.oled.sleeping) return "OLED asleep"
      return "OLED: " + root.oled.showingLabel
    }
    onPressed: function(b) {
      if (b === Qt.LeftButton) root.toggle()
      else if (b === Qt.RightButton && root.ready) root.oled.toggleEnabled()
    }
  }
}
