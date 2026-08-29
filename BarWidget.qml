import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland
import qs.Commons
import qs.Ui

// Bar slot for the workspace-names plugin. Owns the persisted id -> name map
// and keeps Hyprland's own workspace names in sync with it; Panel.qml is the
// editor and reads/writes through this widget.
BarWidget {
  id: root
  moduleName: "idan.workspace-names"

  // ---- Store ---------------------------------------------------------------
  // Hyprland's workspace names are runtime-only state, wiped by every restart,
  // so the map is the source of truth and Hyprland is the thing we reconcile.
  property var names: ({})
  // Kept as a map parallel to `names` rather than nested per-workspace objects,
  // so a v1 file -- which has no `colors` key at all -- still loads unchanged.
  property var colors: ({})
  readonly property string storePath: Quickshell.env("HOME") + "/.config/omarchy/workspace-names.json"

  function nameFor(id) {
    var value = names[String(id)]
    return value === undefined || value === null ? "" : String(value)
  }

  function colorFor(id) {
    var value = colors[String(id)]
    return value === undefined || value === null ? "" : String(value)
  }

  // Names ride into a Lua expression and onto a bar label, and a workspace name
  // is not worth a control character or an unbounded string either way.
  function sanitize(value) {
    return String(value === undefined || value === null ? "" : value)
      .replace(/[\x00-\x1f\x7f]/g, "")
      .trim()
      .slice(0, 24)
  }

  // Deliberately not `sanitize`: that one trims and truncates, which would turn
  // a malformed hex into a shorter string that still parses as a colour. A
  // value either is a plain 6-digit hex or it is dropped.
  function sanitizeColor(value) {
    var hex = String(value === undefined || value === null ? "" : value).trim()
    return /^#[0-9A-Fa-f]{6}$/.test(hex) ? hex : ""
  }

  // Copy-on-write so the property assignment is what notifies; mutating the
  // existing object in place would leave every binding on it stale.
  function withEntry(map, id, value) {
    var next = {}
    for (var key in map) next[key] = map[key]
    if (value === "") delete next[String(id)]
    else next[String(id)] = value
    return next
  }

  function loadStore(text) {
    var nextNames = {}
    var nextColors = {}
    try {
      var parsed = JSON.parse(text)
      var names = parsed && parsed.names ? parsed.names : {}
      for (var key in names) {
        var id = parseInt(key, 10)
        var label = root.sanitize(names[key])
        if (id >= 1 && id <= 10 && label !== "") nextNames[String(id)] = label
      }
      var colors = parsed && parsed.colors ? parsed.colors : {}
      for (var colorKey in colors) {
        var colorId = parseInt(colorKey, 10)
        var hex = root.sanitizeColor(colors[colorKey])
        if (colorId >= 1 && colorId <= 10 && hex !== "") nextColors[String(colorId)] = hex
      }
    } catch (e) {
      // A hand-edit mid-save reads as truncated JSON; keep the last good maps
      // rather than wiping every name off the bar.
      return
    }
    root.names = nextNames
    root.colors = nextColors
    root.applyAll()
  }

  function saveStore() {
    storeFile.setText(JSON.stringify({ version: 2, names: root.names, colors: root.colors }, null, 2) + "\n")
  }

  function setName(id, value) {
    root.names = root.withEntry(root.names, id, root.sanitize(value))
    root.saveStore()
    root.applyAll()
  }

  // No applyAll: colours are display-only and never reach Hyprland, which has
  // no notion of a workspace colour.
  function setColor(id, value) {
    root.colors = root.withEntry(root.colors, id, root.sanitizeColor(value))
    root.saveStore()
  }

  FileView {
    id: storeFile
    path: root.storePath
    watchChanges: true
    atomicWrites: true
    printErrors: false
    onLoaded: root.loadStore(text())
    onLoadFailed: root.loadStore("{}")
    onFileChanged: reload()
  }

  // ---- Hyprland reconciliation ---------------------------------------------
  // `workspace.rename` only reaches workspaces that currently exist, so a name
  // declared for an empty slot has to be re-applied when that slot is first
  // opened -- hence reconciling on every change to the workspace set rather
  // than only on save.
  function applyAll() {
    if (!root.bar) return
    var values = Hyprland.workspaces.values
    for (var i = 0; i < values.length; i++) {
      var ws = values[i]
      // Skip special/scratchpad workspaces (negative ids) and anything outside
      // the range the number keys reach -- this plugin does not own those.
      if (!ws || ws.id < 1 || ws.id > 10) continue
      // Hyprland names a fresh workspace after its own id, so that string is
      // also what "no name" reverts to.
      var desired = root.nameFor(ws.id)
      if (desired === "") desired = String(ws.id)
      if (ws.name !== desired) root.rename(ws.id, desired)
    }
  }

  function luaString(value) {
    return "\"" + String(value).replace(/\\/g, "\\\\").replace(/"/g, "\\\"") + "\""
  }

  function rename(id, label) {
    var lua = "hl.dsp.workspace.rename({ workspace = \"" + id + "\", name = " + root.luaString(label) + " })"
    root.bar.run("hyprctl dispatch " + Util.shellQuote(lua))
  }

  onBarChanged: {
    root.injectPanel()
    root.applyAll()
  }

  Connections {
    target: Hyprland.workspaces
    function onValuesChanged() { root.applyAll() }
  }

  // ---- Label ---------------------------------------------------------------
  readonly property int focusedId: Hyprland.focusedWorkspace ? Hyprland.focusedWorkspace.id : 0
  readonly property string focusedLabel: root.nameFor(root.focusedId)

  readonly property string focusedColor: root.colorFor(root.focusedId)

  // The focused workspace's own colour wins; then `"color"` from this widget's
  // shell.json entry; then the theme accent.
  readonly property color labelColor: {
    if (root.focusedColor !== "") return root.focusedColor
    var custom = String(root.setting("color", "") || "")
    return custom !== "" ? custom : Color.accent
  }

  // ---- Placement -----------------------------------------------------------
  // The label is a caption for the workspace pips, so it sits at the end of the
  // left cluster rather than out in the middle of the bar. The pad is only
  // clearance from the last icon before it; a vertical bar stacks its widgets
  // and needs none.
  readonly property real leadingPad: root.vertical ? 0 : Style.space(6)

  // ---- Theme palette -------------------------------------------------------
  // The Color singleton keeps only foreground/background/accent/urgent/muted
  // and throws the rest of the palette away while parsing (Color.loadColors),
  // so read colors.toml directly to offer the theme's full set of hues.
  readonly property var paletteKeys: ["accent", "red", "orange", "yellow", "green", "cyan", "blue", "magenta"]
  property var palette: []

  function loadPalette(text) {
    var found = {}
    var lines = String(text || "").split("\n")
    for (var i = 0; i < lines.length; i++) {
      // Same line shape Color.loadColors matches.
      var match = lines[i].match(/^\s*([A-Za-z0-9_-]+)\s*=\s*["']?(#[0-9A-Fa-f]{6})/)
      if (match) found[match[1]] = match[2]
    }
    // Deduplicated: a theme whose accent is also its blue should not offer the
    // same swatch twice.
    var next = []
    for (var k = 0; k < root.paletteKeys.length; k++) {
      var hex = found[root.paletteKeys[k]]
      if (hex && next.indexOf(hex) === -1) next.push(hex)
    }
    root.palette = next
  }

  function reloadPalette() { paletteFile.reload() }

  FileView {
    id: paletteFile
    path: Color.currentThemePath + "/colors.toml"
    // Omarchy pushes a theme switch over shell IPC rather than by file watch,
    // and the theme directory is a symlink that gets repointed, so a watch here
    // would not fire. Color.accent changing is the reliable signal that the
    // shell has taken on a new theme.
    watchChanges: false
    printErrors: false
    onLoaded: root.loadPalette(text())
    onLoadFailed: root.loadPalette("")
  }

  Connections {
    target: Color
    function onAccentChanged() { root.reloadPalette() }
  }

  // ---- Panel wiring --------------------------------------------------------
  function injectPanel() {
    var target = panelLoader.item
    if (!target) return
    if ("bar" in target) target.bar = root.bar
    if ("settings" in target) target.settings = root.settings
    if ("anchorItem" in target) target.anchorItem = button
    if ("hostWidget" in target) target.hostWidget = root
  }

  function togglePanel() {
    if (panelLoader.item && panelLoader.item.toggle) panelLoader.item.toggle()
  }

  // Shape contract the bar's popout coordinator and shell.summon routing look
  // for on a bar-widget root.
  readonly property bool opened: panelLoader.item ? panelLoader.item.opened === true : false
  readonly property bool popoutSwitchClosing: panelLoader.item ? panelLoader.item.popoutSwitchClosing === true : false

  function open() { if (panelLoader.item && panelLoader.item.openFromHotkey) panelLoader.item.openFromHotkey() }
  function close() { if (panelLoader.item && panelLoader.item.close) panelLoader.item.close() }
  function closeForPopoutSwitch() { if (panelLoader.item) panelLoader.item.closeForPopoutSwitch() }

  onSettingsChanged: root.injectPanel()

  Loader {
    id: panelLoader
    active: true
    source: Qt.resolvedUrl("Panel.qml")
    visible: false
    onLoaded: {
      root.injectPanel()
      Qt.callLater(root.injectPanel)
    }
  }

  // The open-panel dot the bar draws under an active module should track the
  // label, not the whole padded slot.
  readonly property real openPanelIndicatorWidth: button.implicitWidth

  implicitWidth: root.leadingPad + button.implicitWidth
  implicitHeight: button.implicitHeight

  WidgetButton {
    id: button
    anchors.right: parent.right
    anchors.verticalCenter: parent.verticalCenter
    bar: root.bar
    // Falls back to a tag glyph so the editor stays reachable on a workspace
    // that has no name yet.
    text: root.focusedLabel !== "" ? root.focusedLabel : ""
    foreground: root.labelColor
    // A coloured-but-unnamed workspace still reads as deliberate, so only
    // dim the fallback glyph when there is nothing set at all.
    dimmed: root.focusedLabel === "" && root.focusedColor === ""
    tooltipText: root.focusedLabel !== "" ? "Workspace " + root.focusedId + ": " + root.focusedLabel : "Name this workspace"
    horizontalMargin: 7.5
    onPressed: function(b) { root.togglePanel() }
  }

  // Pill behind the label, in the focused workspace's colour. A tint rather
  // than a solid fill: at a 26px bar height a saturated block behind the label
  // costs more legibility than the extra prominence buys.
  Rectangle {
    anchors.fill: button
    anchors.topMargin: Style.space(3)
    anchors.bottomMargin: Style.space(3)
    z: -1
    visible: root.focusedColor !== ""
    color: Util.alpha(root.labelColor, 0.18)
    border.color: Util.alpha(root.labelColor, 0.45)
    border.width: Math.max(1, Style.space(1))
    // Follows Hyprland's decoration:rounding through Style.cornerRadius, so the
    // pill matches the window corners on this desktop -- square where they are.
    radius: Math.min(Style.cornerRadius, height / 2)
  }
}
