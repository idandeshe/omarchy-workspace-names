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

  // ---- Per-monitor workspaces ----------------------------------------------
  // Since Omarchy 4.5 every monitor has workspaces 1-10 of its own, which
  // Hyprland numbers in a block of ten per physical monitor: 1-10, 11-20, and
  // so on (default/hypr/monitor-workspaces.lua). A block follows the monitor's
  // make, model and serial across replugs, so a global Hyprland id already
  // means "this slot on this monitor" -- names are keyed by it, and a v2 file's
  // 1-10 keys land on the first monitor's block unchanged.
  //
  // Detection mirrors the stock omarchy.workspaces widget, so the two cannot
  // disagree about which block a bar belongs to.
  readonly property int slots: 10
  // Ten monitors' worth of blocks; anything beyond that is not a workspace the
  // number keys can reach.
  readonly property int maxId: 100

  readonly property var monitor: {
    var window = root.QsWindow.window
    var screen = window ? window.screen : null
    return screen ? Hyprland.monitorFor(screen) : Hyprland.focusedMonitor
  }
  readonly property string monitorName: root.monitor ? root.monitor.name : ""

  // Connector -> block, from the file Hyprland keeps them in.
  property var blocks: ({})

  function readBlocks(text) {
    var next = {}
    var lines = String(text || "").split("\n")
    for (var i = 0; i < lines.length; i++) {
      var fields = lines[i].split("\t")
      if (fields.length >= 3 && fields[1] !== "") next[fields[1]] = parseInt(fields[0], 10)
    }
    root.blocks = next
  }

  FileView {
    path: (Quickshell.env("XDG_STATE_HOME") || Quickshell.env("HOME") + "/.local/state") + "/omarchy/monitor-workspaces"
    watchChanges: true
    printErrors: false
    onFileChanged: reload()
    onLoaded: root.readBlocks(text())
    onLoadFailed: root.readBlocks("")
  }

  function blockOf(id) { return Math.floor((id - 1) / root.slots) }
  function slotOf(id) { return (id - 1) % root.slots + 1 }
  function validId(id) { return id >= 1 && id <= root.maxId }

  // Until Hyprland has written the file, the workspace a monitor shows is in
  // its own block.
  readonly property int block: {
    var block = root.blocks[root.monitorName]
    if (block !== undefined) return block
    var active = root.monitor && root.monitor.activeWorkspace ? root.monitor.activeWorkspace.id : -1
    return active > 0 ? root.blockOf(active) : 0
  }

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
        if (root.validId(id) && label !== "") nextNames[String(id)] = label
      }
      var colors = parsed && parsed.colors ? parsed.colors : {}
      for (var colorKey in colors) {
        var colorId = parseInt(colorKey, 10)
        var hex = root.sanitizeColor(colors[colorKey])
        if (root.validId(colorId) && hex !== "") nextColors[String(colorId)] = hex
      }
    } catch (e) {
      // A hand-edit mid-save reads as truncated JSON; keep the last good maps
      // rather than wiping every name off the bar.
      return
    }
    root.names = nextNames
    root.colors = nextColors
    root.storeLoaded = true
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

  // Commit a whole edit at once. The editor batches its rows behind a Save
  // button, so this is one file write and one Hyprland reconcile for the lot
  // rather than one of each per row. setName/setColor stay for single changes.
  function applyDraft(names, colors) {
    var nextNames = {}
    for (var nameKey in names) {
      var label = root.sanitize(names[nameKey])
      if (label !== "") nextNames[String(nameKey)] = label
    }
    var nextColors = {}
    for (var colorKey in colors) {
      var hex = root.sanitizeColor(colors[colorKey])
      if (hex !== "") nextColors[String(colorKey)] = hex
    }
    root.names = nextNames
    root.colors = nextColors
    root.saveStore()
    root.applyAll()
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
  //
  // Two startup traps, both seen on a shell restart:
  // - The bar and the workspace list are ready before the store has been read.
  //   Reconciling then would treat every workspace as unnamed and rename it to
  //   its bare id, so nothing is touched until the store has loaded once.
  // - Quickshell's first view of workspace names can be stale -- it reported
  //   the old names for workspaces Hyprland had already reset to ids -- so
  //   `ws.name` alone cannot decide that a rename is unnecessary. `applied`
  //   records what this instance last sent per id; an id it has never sent is
  //   renamed regardless, which makes the first reconcile a full one.
  property bool storeLoaded: false
  property var applied: ({})

  function applyAll() {
    // One bar per monitor, each seeing every workspace: let one of them rename.
    if (!root.bar || !root.checkLeader || !root.storeLoaded) return
    var values = Hyprland.workspaces.values
    for (var i = 0; i < values.length; i++) {
      var ws = values[i]
      // Skip special/scratchpad workspaces (negative ids) and anything outside
      // the blocks the number keys reach -- this plugin does not own those.
      if (!ws || !root.validId(ws.id)) continue
      // Hyprland names a fresh workspace after its own id, so that string is
      // also what "no name" reverts to.
      var desired = root.nameFor(ws.id)
      if (desired === "") desired = String(ws.id)
      if (ws.name !== desired || root.applied[ws.id] !== desired) {
        root.rename(ws.id, desired)
        root.applied[ws.id] = desired
      }
    }
  }

  function luaString(value) {
    return "\"" + String(value).replace(/\\/g, "\\\\").replace(/"/g, "\\\"") + "\""
  }

  function rename(id, label) {
    var lua = "hl.dsp.workspace.rename({ workspace = \"" + id + "\", name = " + root.luaString(label) + " })"
    root.bar.run("hyprctl dispatch " + Util.shellQuote(lua))
  }

  onCheckLeaderChanged: root.applyAll()

  onBarChanged: {
    root.injectPanel()
    root.applyAll()
  }

  Connections {
    target: Hyprland.workspaces
    function onValuesChanged() { root.applyAll() }
  }

  // ---- Label ---------------------------------------------------------------
  // The workspace this bar's monitor shows, whichever monitor has focus -- each
  // bar captions its own screen.
  readonly property int focusedId: root.monitor && root.monitor.activeWorkspace ? root.monitor.activeWorkspace.id : 0
  readonly property string focusedLabel: root.nameFor(root.focusedId)

  readonly property string focusedColor: root.colorFor(root.focusedId)

  // Colour for a workspace with none of its own: `"color"` from this widget's
  // shell.json entry, else the theme accent. A workspace's own colour is
  // applied per chip, so this is only ever the fallback.
  readonly property color baseColor: {
    var custom = String(root.setting("color", "") || "")
    return custom !== "" ? custom : Color.accent
  }

  // The named workspaces that are on this bar's screen right now: first the
  // ones from this monitor's own block, in workspace order. The always-show row
  // is built from this, so it grows and shrinks as you name things and as
  // workspaces open, close and move. A name for an empty slot stays saved but
  // off the bar until that slot is opened; Hyprland keeps the focused workspace
  // alive even when it is empty, so the one you are on always shows.
  //
  // A name travels with its workspace: after SUPER+TAB (swap_monitors) or a
  // move to the other screen, it leaves this bar and shows on the other one.
  //
  // After them come named guests: workspaces from another monitor's block that
  // sit on this one (swapped or moved here, left over from an unplug, or from
  // before Omarchy went per-monitor) -- the same order the stock workspace pips
  // use.
  readonly property var namedIds: {
    var own = []
    var guests = []
    var here = {}
    var values = Hyprland.workspaces.values
    for (var i = 0; i < values.length; i++) {
      var ws = values[i]
      if (ws && ws.monitor && ws.monitor.name === root.monitorName) here[ws.id] = true
    }
    for (var key in root.names) {
      var id = parseInt(key, 10)
      if (!root.validId(id) || !here[id]) continue
      if (root.blockOf(id) === root.block) own.push(id)
      else guests.push(id)
    }
    var byId = function(left, right) { return left - right }
    own.sort(byId)
    guests.sort(byId)
    return own.concat(guests)
  }

  readonly property bool alwaysShowNames: root.setting("alwaysShowNames", false) === true

  // A vertical bar has no room for a row, and with nothing named there would be
  // no chips at all -- both fall back to the single chip, which also keeps the
  // tag glyph (and with it the editor) reachable.
  readonly property bool rowMode: root.alwaysShowNames && !root.vertical && root.namedIds.length > 0

  // Widget settings live in the bar layout entry in shell.json, written through
  // the shell's own API -- the same path omarchy.power and omarchy.clock use to
  // persist a toggled setting.
  function setSetting(key, value) {
    var next = {}
    next[key] = value
    root.settings = Object.assign({}, root.settings, next)
    if (root.bar && root.bar.shell && typeof root.bar.shell.updateEntryInline === "function")
      root.bar.shell.updateEntryInline(root.moduleName, root.settings)
  }

  function setAlwaysShowNames(value) { root.setSetting("alwaysShowNames", value === true) }
  function setUpdateChecks(value) { root.setSetting("updateChecks", value === true) }
  function setSwitchFlash(value) { root.setSetting("switchFlash", value === true) }
  function setEditorMarker(value) { root.setSetting("editorMarker", value === true) }

  // ---- Editor marker -------------------------------------------------------
  // Feature flag for the editor's "you are here" row. On by default: it only
  // changes the editor, never the bar or the desktop.
  readonly property bool editorMarker: root.setting("editorMarker", true) !== false

  // The workspace a monitor is showing right now, by connector name; 0 if the
  // monitor is not plugged in. The editor asks this per tab, so each tab marks
  // the workspace on its own screen rather than on the bar's.
  function activeIdOn(name) {
    var monitors = Hyprland.monitors.values
    for (var i = 0; i < monitors.length; i++) {
      var m = monitors[i]
      if (m && m.name === name) return m.activeWorkspace ? m.activeWorkspace.id : 0
    }
    return 0
  }

  // ---- Name flash on switch ------------------------------------------------
  // Feature flag, off by default: when you switch to a named workspace, its
  // name shows for a moment at the top of that screen.
  //
  // Every bar owns one, and only the bar on the focused monitor shows it, so a
  // switch flashes once on the screen it happened on. A workspace that lands
  // on this screen because it was *moved* -- SUPER+TAB swaps the two monitors --
  // is not a switch and stays quiet.
  //
  // A change is judged a moment after it happens rather than on the spot, for
  // two reasons: Hyprland's move event and Quickshell's active-workspace update
  // arrive in either order, and Quickshell can briefly credit a switch to the
  // wrong monitor until the stock widget's refresh corrects it.
  readonly property bool switchFlash: root.setting("switchFlash", false) === true
  readonly property int flashSettleMs: 150
  // Any move within this window of a change marks the change as a move.
  readonly property int flashMoveWindowMs: 500
  // The last workspace this bar settled on. 0 until the first settle, which is
  // a baseline taken at startup and never a switch.
  property int flashSettledId: 0
  property double lastMoveAt: 0

  Connections {
    target: Hyprland
    function onRawEvent(event) {
      var name = event ? String(event.name) : ""
      if (name === "moveworkspacev2" || name === "moveworkspace") root.lastMoveAt = Date.now()
    }
  }

  onFocusedIdChanged: flashSettle.restart()

  Timer {
    id: flashSettle
    interval: root.flashSettleMs
    onTriggered: root.settleFlash()
  }

  function settleFlash() {
    var id = root.focusedId
    var previous = root.flashSettledId
    root.flashSettledId = id
    if (previous === 0 || id < 1 || id === previous) return
    if (!root.switchFlash) return
    if (!root.monitor || Hyprland.focusedMonitor !== root.monitor) return
    if (Date.now() - root.lastMoveAt < root.flashMoveWindowMs + root.flashSettleMs) return
    var label = root.nameFor(id)
    if (label === "") return
    var assigned = root.colorFor(id)
    if (flashLoader.item) flashLoader.item.show(label, assigned !== "" ? assigned : root.baseColor)
  }

  Loader {
    id: flashLoader
    active: root.switchFlash
    source: Qt.resolvedUrl("SwitchFlash.qml")
  }

  // Same dispatch omarchy.workspaces uses for its pips: a slot on this bar's
  // monitor goes through Omarchy's per-monitor focus, which is what Super + N
  // runs; anything else is focused by its Hyprland id.
  function focusWorkspace(id) {
    if (!root.bar) return
    var expression = root.blockOf(id) === root.block && root.monitorName !== ""
      ? "o.workspaces.focus(" + root.slotOf(id) + ", " + root.luaString(root.monitorName) + ")"
      : "hl.dsp.focus({ workspace = \"" + id + "\" })"
    root.bar.run("hyprctl dispatch " + Util.shellQuote(expression))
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

  // ---- Update check --------------------------------------------------------
  // Same shape as the first-party omarchy.system-update widget: a Process, a
  // six-hour repeating Timer, and a flag the UI binds to.
  //
  // The HEAD vs FETCH_HEAD comparison is exactly what omarchy-plugin-update
  // does, so what this reports and what an update would actually do cannot
  // disagree. Nothing is merged here -- the incoming manifest is read straight
  // out of the fetched ref, so the UI can name the version on offer.
  readonly property bool updateChecks: root.setting("updateChecks", true) !== false
  property string installedVersion: ""
  // What origin publishes. Deliberately distinct from installedVersion (the
  // working-tree manifest -- what is actually running). Treating "the remote ref
  // differs" as "an update exists" is what made an older published version show
  // up as an available update whenever a checkout was ahead of origin.
  property string remoteVersion: ""
  property bool gitManaged: true
  property bool checking: false

  // Component-wise numeric compare; null when either side is not plain dotted
  // digits, so a prerelease suffix or a hand-edited manifest can never be read
  // as newer.
  //
  // Both strings are validated up front rather than per component: comparing as
  // it goes returns on the first difference, so a suffix sitting past that point
  // would slip through unchecked.
  function compareVersions(a, b) {
    var plain = /^\d+(\.\d+)*$/
    if (!plain.test(String(a)) || !plain.test(String(b))) return null
    var pa = String(a).split(".")
    var pb = String(b).split(".")
    var count = Math.max(pa.length, pb.length)
    for (var i = 0; i < count; i++) {
      var dl = i < pa.length ? parseInt(pa[i], 10) : 0
      var dr = i < pb.length ? parseInt(pb[i], 10) : 0
      if (dl !== dr) return dl - dr
    }
    return 0
  }

  readonly property var versionDelta: {
    if (root.remoteVersion === "" || root.installedVersion === "") return null
    return root.compareVersions(root.remoteVersion, root.installedVersion)
  }

  // Only a strictly newer published version counts. Missing an update costs a
  // delayed upgrade; a false one offers to downgrade you.
  readonly property bool updateAvailable: root.versionDelta !== null && root.versionDelta > 0
  readonly property bool installedAhead: root.versionDelta !== null && root.versionDelta < 0

  // Kept so Panel.qml and the gear tooltip need no change.
  readonly property string updateVersion: root.updateAvailable ? root.remoteVersion : ""

  // A bar widget is instantiated once per monitor. Without this, a two-screen
  // setup would fetch twice on every tick.
  readonly property bool checkLeader: {
    if (!root.bar || typeof root.bar.moduleWidgets !== "function") return true
    var peers = root.bar.moduleWidgets(root.moduleName)
    return peers.length === 0 || peers[0] === root
  }

  function checkForUpdate() {
    if (!root.updateChecks || checkProc.running) return
    root.checking = true
    checkProc.running = true
  }

  function applyCheckResult(text) {
    var out = String(text || "").trim()
    root.checking = false
    root.gitManaged = out !== "NOGIT"
    root.remoteVersion = (out === "NOGIT" || out === "") ? "" : out
  }

  function runUpdate() {
    if (!root.bar) return
    // Omarchy's documented policy is that a plugin update shows its diff before
    // touching anything, and its own system-update widget opens a terminal the
    // same way. `--yes` is the scripting path, not a button.
    root.bar.run("omarchy-launch-floating-terminal-with-presentation "
      + Util.shellQuote("omarchy plugin update " + root.moduleName))
  }

  Process {
    id: checkProc
    command: ["bash", "-lc",
      "export GIT_TERMINAL_PROMPT=0\n"
      + "d=\"$HOME/.config/omarchy/plugins/" + root.moduleName + "\"\n"
      + "[ -d \"$d/.git\" ] || { echo NOGIT; exit 0; }\n"
      // timeout so a dead network or a credential prompt can never wedge this.
      // --no-tags: fetched tags add entries to FETCH_HEAD, and a bare
      // `rev-parse FETCH_HEAD` would resolve to whichever landed first.
      + "timeout 20 git -C \"$d\" fetch --no-tags --quiet origin HEAD 2>/dev/null || exit 0\n"
      + "git -C \"$d\" show FETCH_HEAD:manifest.json 2>/dev/null | grep -m1 '\"version\"' | cut -d'\"' -f4\n"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: root.applyCheckResult(text)
    }
    onExited: function(exitCode) { root.checking = false }
  }

  // Reads our own installed version for the settings row. Local file, no network.
  FileView {
    id: manifestFile
    path: Quickshell.env("HOME") + "/.config/omarchy/plugins/" + root.moduleName + "/manifest.json"
    watchChanges: false
    printErrors: false
    onLoaded: {
      try { root.installedVersion = String(JSON.parse(text()).version || "") } catch (e) {}
    }
  }

  Timer {
    interval: 21600000   // 6h, matching omarchy.system-update
    running: root.updateChecks && root.checkLeader
    repeat: true
    triggeredOnStart: true
    onTriggered: root.checkForUpdate()
  }

  // ---- Panel wiring --------------------------------------------------------
  function injectPanel() {
    var target = panelLoader.item
    if (!target) return
    if ("bar" in target) target.bar = root.bar
    if ("settings" in target) target.settings = root.settings
    if ("anchorItem" in target) target.anchorItem = root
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
  function toggle() { root.togglePanel() }
  function closeForPopoutSwitch() { if (panelLoader.item) panelLoader.item.closeForPopoutSwitch() }

  // Straight to the settings view. Worth its own route because in row mode a
  // left click on a name switches workspace, leaving the editor reachable only
  // by clicking the current workspace or right-clicking -- neither announces
  // itself.
  function openSettings() {
    var panel = panelLoader.item
    if (!panel) return
    panel.view = "settings"
    if (!panel.opened && panel.openFromHotkey) panel.openFromHotkey()
  }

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

  // The bar's open-panel dot should track the label, not the padded slot. In
  // row mode there is no single label to track, so fall through to the bar's
  // own default by reporting no hint.
  readonly property real openPanelIndicatorWidth: root.rowMode ? 0 : soloChip.implicitWidth

  implicitWidth: root.leadingPad + (root.rowMode ? nameRow.implicitWidth : soloChip.implicitWidth)
  implicitHeight: root.rowMode ? nameRow.implicitHeight : soloChip.implicitHeight

  // One chip per named workspace. Clicking one switches to it; clicking the
  // one you are on opens the editor.
  Row {
    id: nameRow
    visible: root.rowMode
    anchors.right: parent.right
    anchors.verticalCenter: parent.verticalCenter
    // Outlined chips need more air between them than bare text did.
    spacing: Style.space(4)

    Repeater {
      model: root.rowMode ? root.namedIds : []

      Chip {
        required property int modelData

        bar: root.bar
        wsId: modelData
        label: root.nameFor(modelData)
        assigned: root.colorFor(modelData)
        fallback: root.baseColor
        focused: root.focusedId === modelData
        onSwitchRequested: root.focusWorkspace(modelData)
        onEditRequested: root.togglePanel()
      }
    }

    // Trails the names: a visible way into the settings, since the chips
    // themselves are spoken for by switching. Doubles as the pending-update
    // signal, so a waiting update adds no new bar chrome.
    Item {
      implicitWidth: gearButton.implicitWidth
      implicitHeight: gearButton.implicitHeight

      WidgetButton {
        id: gearButton
        anchors.fill: parent
        bar: root.bar
        text: "\uf013"
        foreground: root.baseColor
        dimmed: !root.updateAvailable
        tooltipText: root.updateAvailable
          ? "Update available: " + root.updateVersion
          : "Workspace name settings"
        horizontalMargin: 6
        onPressed: function(b) { root.openSettings() }
      }

      Rectangle {
        visible: root.updateAvailable
        width: Style.space(5)
        height: Style.space(5)
        radius: height / 2
        anchors.right: gearButton.right
        anchors.top: gearButton.top
        anchors.rightMargin: Style.space(3)
        anchors.topMargin: Style.space(5)
        color: root.bar ? root.bar.urgent : Color.urgent
      }
    }
  }

  // The focused workspace on its own -- the default, and the fallback whenever
  // a row would be empty or would not fit.
  Chip {
    id: soloChip
    visible: !root.rowMode
    anchors.right: parent.right
    anchors.verticalCenter: parent.verticalCenter
    bar: root.bar
    wsId: root.focusedId
    label: root.focusedLabel
    assigned: root.focusedColor
    fallback: root.baseColor
    focused: true
    onSwitchRequested: root.togglePanel()
    onEditRequested: root.togglePanel()
  }
}
