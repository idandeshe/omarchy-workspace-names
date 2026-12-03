import QtQuick
import qs.Commons
import qs.Ui

// Editor for the workspace list, plus the plugin's settings view. Reads and
// writes through hostWidget (BarWidget.qml), which owns the store and the
// Hyprland sync.
//
// Edits accumulate in a draft and are committed by the Save button, so a whole
// pass over the list is one file write and one reconcile. Closing with a dirty
// draft asks before throwing it away.
Panel {
  id: root
  moduleName: "idan.workspace-names"
  ipcTarget: "idan.workspace-names"
  manageIpc: false

  property var anchorItem: null

  // The bar tracks the widget mounted in its slot, not this nested panel, so
  // the popout coordinator has to be handed that widget as our identity.
  property var hostWidget: null
  readonly property var barIdentity: hostWidget || root

  // Workspace id currently being typed into, or 0. Doubles as the flag that
  // parks PanelKeyCatcher so j/k/x reach the text field as characters.
  property int editingId: 0

  // Workspace id whose colour palette is expanded, or 0. Only one at a time.
  property int paletteRowId: 0

  property string view: "names"      // "names" | "settings"

  // Which monitor's ten workspaces the names view is editing, as its block
  // (0 = ids 1-10, 1 = ids 11-20, ...). Opens on the bar's own monitor. The
  // draft spans every monitor, so switching here loses nothing and Save
  // commits them all at once.
  property int editBlock: 0
  onEditBlockChanged: {
    root.editingId = 0
    root.paletteRowId = 0
    root.syncFields()
  }

  // Plugged-in monitors as [{ name, block }], in block order.
  readonly property var monitors: {
    var list = []
    var blocks = root.hostWidget ? root.hostWidget.blocks : {}
    for (var name in blocks) list.push({ name: name, block: blocks[name] })
    list.sort(function(left, right) { return left.block - right.block })
    return list
  }
  // The workspace showing on the monitor whose tab is open; the editor marks
  // its row. A monitor showing a workspace from another block marks nothing
  // here, because that row is not on this tab. One monitor, or blocks not
  // known yet: fall back to the bar's own monitor.
  readonly property int editActiveId: {
    if (!root.hostWidget) return 0
    for (var i = 0; i < root.monitors.length; i++) {
      if (root.monitors[i].block === root.editBlock) return root.hostWidget.activeIdOn(root.monitors[i].name)
    }
    return root.hostWidget.focusedId
  }

  property bool confirmOpen: false

  readonly property color foreground: bar ? bar.foreground : Color.foreground
  readonly property string fontFamily: bar ? bar.fontFamily : Style.font.family

  // ---- Draft ---------------------------------------------------------------
  property var draftNames: ({})
  property var draftColors: ({})

  function draftName(id) {
    var value = root.draftNames[String(id)]
    return value === undefined || value === null ? "" : String(value)
  }

  function draftColor(id) {
    var value = root.draftColors[String(id)]
    return value === undefined || value === null ? "" : String(value)
  }

  // Every id either side knows about, across all monitors.
  readonly property var dirtyIds: {
    var ids = []
    if (!root.hostWidget) return ids
    var seen = {}
    var maps = [root.draftNames, root.draftColors, root.hostWidget.names, root.hostWidget.colors]
    for (var m = 0; m < maps.length; m++) {
      for (var key in maps[m]) {
        var id = parseInt(key, 10)
        if (!(id > 0) || seen[id]) continue
        seen[id] = true
        if (root.draftName(id) !== root.hostWidget.nameFor(id)
            || root.draftColor(id) !== root.hostWidget.colorFor(id)) ids.push(id)
      }
    }
    return ids
  }

  readonly property int dirtyCount: root.dirtyIds.length
  readonly property bool dirty: root.dirtyCount > 0

  function isDirtyRow(id) { return root.dirtyIds.indexOf(id) !== -1 }

  function seedDraft() {
    var names = {}
    var colors = {}
    if (root.hostWidget) {
      for (var nameKey in root.hostWidget.names) names[nameKey] = root.hostWidget.names[nameKey]
      for (var colorKey in root.hostWidget.colors) colors[colorKey] = root.hostWidget.colors[colorKey]
    }
    root.draftNames = names
    root.draftColors = colors
    root.syncFields()
  }

  // The no-op guard matters: syncFields writes into the fields, which fires
  // onTextChanged straight back here, and reassigning the map every time would
  // loop.
  function setDraftName(id, value) {
    var label = String(value === undefined || value === null ? "" : value).trim()
    if (label === root.draftName(id)) return
    var next = {}
    for (var key in root.draftNames) next[key] = root.draftNames[key]
    if (label === "") delete next[String(id)]
    else next[String(id)] = label
    root.draftNames = next
  }

  function setDraftColor(id, hex) {
    var value = String(hex === undefined || hex === null ? "" : hex)
    if (value === root.draftColor(id)) return
    var next = {}
    for (var key in root.draftColors) next[key] = root.draftColors[key]
    if (value === "") delete next[String(id)]
    else next[String(id)] = value
    root.draftColors = next
  }

  function save() {
    if (root.hostWidget) root.hostWidget.applyDraft(root.draftNames, root.draftColors)
  }

  // ---- Lifecycle -----------------------------------------------------------
  function open() {
    root.controller.show()
    if (root.hostWidget && root.hostWidget.updateChecks) root.hostWidget.checkForUpdate()
    // The palette is read from the theme's colors.toml without a file watch,
    // so refresh it here in case the theme changed since the last open.
    if (root.hostWidget) root.hostWidget.reloadPalette()
    if (root.hostWidget) root.editBlock = root.hostWidget.block
    root.seedDraft()
  }

  function openFromHotkey() { root.open() }

  // Every deliberate close routes through here so unsaved work cannot vanish.
  // KeyboardPanel's outside-click dismissal calls owner.close(), which reaches
  // this through BarWidget.close(), so that path is guarded too.
  function requestClose() {
    if (root.dirty) {
      root.confirmOpen = true
      return
    }
    root.finishClose()
  }

  function finishClose() {
    root.editingId = 0
    root.paletteRowId = 0
    root.view = "names"
    root.confirmOpen = false
    root.controller.hide()
  }

  function discardAndClose() {
    root.seedDraft()
    root.finishClose()
  }

  function saveAndClose() {
    root.save()
    root.finishClose()
  }

  function close() { root.requestClose() }

  function toggle() { root.opened ? root.requestClose() : root.open() }

  // Another bar widget claiming the popout is not the user deciding to leave
  // the editor, so this closes quietly and keeps the draft. The prompt comes on
  // the next deliberate close. Overrides the base, which would route through
  // the guarded close().
  function closeForPopoutSwitch() {
    root.popoutSwitchClosing = true
    root.confirmOpen = false
    root.controller.hide()
    Qt.callLater(function() { root.popoutSwitchClosing = false })
  }

  function switchPanel(direction) {
    if (root.bar && typeof root.bar.switchPanelFrom === "function")
      return root.bar.switchPanelFrom(root.barIdentity, direction)
    return false
  }

  // Typing into a field breaks its binding to the draft, so re-seed every row
  // whenever the draft is replaced wholesale.
  function syncFields() {
    for (var i = 0; i < rows.count; i++) {
      var entry = rows.itemAt(i)
      if (entry) entry.reset()
    }
  }

  function togglePalette(id) {
    root.paletteRowId = root.paletteRowId === id ? 0 : id
  }

  function pickColor(id, hex) {
    root.setDraftColor(id, hex)
    root.paletteRowId = 0
  }

  KeyboardPanel {
    id: panel
    anchorItem: root.anchorItem
    owner: root.barIdentity
    bar: root.bar
    open: root.opened
    focusTarget: keyCatcher
    contentWidth: panel.fittedContentWidth(Style.space(392))
    contentHeight: panel.fittedContentHeight(column.implicitHeight)

    PanelKeyCatcher {
      id: keyCatcher
      anchors.fill: parent
      blocked: root.editingId !== 0

      // Escape unwinds one layer at a time and never destroys work: it dismisses
      // the unsaved-changes dialog rather than answering it.
      onCloseRequested: {
        if (root.confirmOpen) root.confirmOpen = false
        else if (root.paletteRowId !== 0) root.paletteRowId = 0
        else if (root.view === "settings") root.view = "names"
        else root.requestClose()
      }

      onActivateRequested: if (root.confirmOpen) root.saveAndClose()
      onTabRequested: function(direction) { if (!root.confirmOpen) root.switchPanel(direction) }

      Column {
        id: column
        width: parent.width
        spacing: Style.space(4)

        Item {
          width: parent.width
          height: Style.space(24)

          PanelActionButton {
            id: backButton
            visible: root.view === "settings"
            anchors.left: parent.left
            anchors.verticalCenter: parent.verticalCenter
            iconText: ""
            tooltipText: "Back"
            size: Style.space(20)
            foreground: root.foreground
            fontFamily: root.fontFamily
            onClicked: root.view = "names"
          }

          PanelSectionHeader {
            anchors.left: backButton.visible ? backButton.right : parent.left
            anchors.leftMargin: backButton.visible ? Style.space(6) : 0
            anchors.verticalCenter: parent.verticalCenter
            text: root.view === "settings" ? "SETTINGS" : "WORKSPACE NAMES"
            foreground: root.foreground
            fontFamily: root.fontFamily
          }

          PanelActionButton {
            visible: root.view === "names"
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            iconText: ""
            tooltipText: "Settings"
            size: Style.space(20)
            foreground: root.foreground
            fontFamily: root.fontFamily
            onClicked: root.view = "settings"
          }
        }

        Item { width: 1; height: Style.space(2) }

        // ---- Names view ------------------------------------------------------
        Column {
          width: parent.width
          spacing: Style.space(4)
          visible: root.view === "names"

          // One tab per monitor; hidden with a single screen, where there is
          // nothing to choose.
          Row {
            visible: root.monitors.length > 1
            spacing: Style.space(4)
            height: visible ? Style.space(26) : 0

            Repeater {
              model: root.monitors

              WidgetButton {
                required property var modelData
                readonly property bool current: modelData.block === root.editBlock
                bar: root.bar
                text: modelData.name + (root.hostWidget && modelData.block === root.hostWidget.block ? " •" : "")
                foreground: current ? root.foreground : Qt.darker(root.foreground, 1.5)
                tooltipText: "Name " + modelData.name + "'s workspaces"
                horizontalMargin: 6
                onPressed: function(b) { root.editBlock = modelData.block }
              }
            }
          }

          Repeater {
            id: rows
            model: 10

            // The delegate is a Column so an opened palette expands in flow and
            // pushes the rows below it down, rather than covering them.
            Column {
              id: entry
              required property int index
              readonly property int slot: index + 1
          readonly property int wsId: root.editBlock * 10 + entry.slot
              readonly property bool focusedWorkspace: root.editActiveId === entry.wsId
              // "You are here": the on-screen row gets the bar chips' tint, in
              // its own colour, else the widget's fallback colour.
              readonly property bool marked: entry.focusedWorkspace && root.hostWidget !== null && root.hostWidget.editorMarker
              readonly property color paint: entry.assigned !== "" ? entry.assigned
                : (root.hostWidget ? root.hostWidget.baseColor : Color.accent)
              readonly property string assigned: root.draftColor(entry.wsId)
              readonly property bool paletteOpen: root.paletteRowId === entry.wsId
              readonly property bool changed: root.isDirtyRow(entry.wsId)

              width: parent.width
              spacing: Style.space(4)

              function reset() { field.text = root.draftName(entry.wsId) }

              Component.onCompleted: entry.reset()
              onWsIdChanged: entry.reset()

              Item {
                width: parent.width
                height: rowLine.height

                Rectangle {
                  anchors.fill: parent
                  anchors.leftMargin: -Style.space(4)
                  anchors.rightMargin: -Style.space(4)
                  visible: entry.marked
                  radius: Math.min(Style.cornerRadius, height / 2)
                  color: Util.alpha(entry.paint, 0.12)
                  border.width: Math.max(1, Style.space(1))
                  border.color: Util.alpha(entry.paint, 0.35)
                }

                Row {
                  id: rowLine
                  spacing: Style.space(8)
                  height: Style.space(30)

                  Text {
                    width: Style.space(14)
                    anchors.verticalCenter: parent.verticalCenter
                    horizontalAlignment: Text.AlignRight
                    // Workspace 10 sits under the 0 key, so label it the way the
                    // keyboard does rather than the way Hyprland numbers it.
                    text: entry.slot === 10 ? "0" : String(entry.slot)
                    color: entry.focusedWorkspace ? root.foreground : Qt.darker(root.foreground, 1.5)
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.body
                    font.bold: entry.focusedWorkspace
                  }

                  // Assigned colour, and the handle that opens the palette.
                  // Hollow when the workspace has no colour of its own.
                  Rectangle {
                    width: Style.space(14)
                    height: Style.space(14)
                    radius: height / 2
                    anchors.verticalCenter: parent.verticalCenter
                    color: entry.assigned !== "" ? entry.assigned : "transparent"
                    border.width: Math.max(1, Style.space(1))
                    border.color: entry.assigned !== "" ? Qt.lighter(entry.assigned, 1.3)
                                                        : Qt.darker(root.foreground, 1.5)
                    opacity: entry.paletteOpen || swatchMouse.containsMouse ? 1 : 0.8

                    MouseArea {
                      id: swatchMouse
                      anchors.fill: parent
                      hoverEnabled: true
                      cursorShape: Qt.PointingHandCursor
                      onClicked: root.togglePalette(entry.wsId)
                    }
                  }

                  TextField {
                    id: field
                    width: Style.space(250)
                    anchors.verticalCenter: parent.verticalCenter
                    verticalPadding: Style.space(3)
                    placeholderText: "unnamed"
                    foreground: root.foreground
                    font.family: root.fontFamily

                    onTextChanged: root.setDraftName(entry.wsId, field.text)

                    onActiveFocusChanged: {
                      if (activeFocus) root.editingId = entry.wsId
                      else if (root.editingId === entry.wsId) root.editingId = 0
                    }

                    Keys.onPressed: function(event) {
                      // Enter and Esc only move focus now -- Save is what commits.
                      // Esc puts the row back to its last saved value.
                      if (event.key === Qt.Key_Escape) {
                        field.text = root.hostWidget ? root.hostWidget.nameFor(entry.wsId) : ""
                        keyCatcher.forceActiveFocus()
                        event.accepted = true
                      } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                        keyCatcher.forceActiveFocus()
                        event.accepted = true
                      }
                    }
                  }

                  // Unsaved-change marker for this row.
                  Rectangle {
                    width: Style.space(6)
                    height: Style.space(6)
                    radius: height / 2
                    anchors.verticalCenter: parent.verticalCenter
                    visible: entry.changed
                    color: root.bar ? root.bar.urgent : Color.urgent
                  }
                }
              }

              Row {
                visible: entry.paletteOpen
                spacing: Style.space(6)
                height: visible ? Style.space(22) : 0

                // Line the chips up under the swatch that opened them.
                Item { width: Style.space(22); height: 1 }

                // Clears the colour back to the widget's base colour.
                Rectangle {
                  width: Style.space(16)
                  height: Style.space(16)
                  radius: height / 2
                  anchors.verticalCenter: parent.verticalCenter
                  color: "transparent"
                  border.width: Math.max(1, Style.space(1))
                  border.color: Qt.darker(root.foreground, 1.5)
                  opacity: noneMouse.containsMouse ? 1 : 0.7

                  MouseArea {
                    id: noneMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.pickColor(entry.wsId, "")
                  }
                }

                Repeater {
                  model: root.hostWidget ? root.hostWidget.palette : []

                  Rectangle {
                    id: chip
                    required property string modelData
                    readonly property bool selected: entry.assigned === chip.modelData

                    width: Style.space(16)
                    height: Style.space(16)
                    radius: height / 2
                    anchors.verticalCenter: parent.verticalCenter
                    color: chip.modelData
                    border.width: Math.max(1, Style.space(1))
                    border.color: chip.selected ? root.foreground : Qt.darker(chip.modelData, 1.3)
                    opacity: chip.selected || chipMouse.containsMouse ? 1 : 0.8

                    MouseArea {
                      id: chipMouse
                      anchors.fill: parent
                      hoverEnabled: true
                      cursorShape: Qt.PointingHandCursor
                      onClicked: root.pickColor(entry.wsId, chip.modelData)
                    }
                  }
                }
              }
            }
          }
        }

        // ---- Settings view ---------------------------------------------------
        Column {
          width: parent.width
          spacing: Style.space(6)
          visible: root.view === "settings"

          Toggle {
            width: parent.width
            label: "Always show names"
            description: "Show every named workspace in the bar, not just the current one. Click a name to switch to it."
            checked: root.hostWidget ? root.hostWidget.alwaysShowNames : false
            foreground: root.foreground
            fontFamily: root.fontFamily
            // Toggle is stateless about the value, so flip it here.
            onClicked: if (root.hostWidget) root.hostWidget.setAlwaysShowNames(!root.hostWidget.alwaysShowNames)
          }

          Toggle {
            width: parent.width
            label: "Show name on switch"
            description: "When you switch to a named workspace, show its name for a moment at the top of that screen."
            checked: root.hostWidget ? root.hostWidget.switchFlash : false
            foreground: root.foreground
            fontFamily: root.fontFamily
            onClicked: if (root.hostWidget) root.hostWidget.setSwitchFlash(!root.hostWidget.switchFlash)
          }

          Toggle {
            width: parent.width
            label: "Mark current workspace in editor"
            description: "Highlight the row of the workspace that is on screen, on each monitor's tab."
            checked: root.hostWidget ? root.hostWidget.editorMarker : true
            foreground: root.foreground
            fontFamily: root.fontFamily
            onClicked: if (root.hostWidget) root.hostWidget.setEditorMarker(!root.hostWidget.editorMarker)
          }

          Toggle {
            width: parent.width
            label: "Check for updates"
            description: "Fetch this plugin's repository at startup and every six hours to see if a newer version exists."
            checked: root.hostWidget ? root.hostWidget.updateChecks : true
            foreground: root.foreground
            fontFamily: root.fontFamily
            onClicked: if (root.hostWidget) root.hostWidget.setUpdateChecks(!root.hostWidget.updateChecks)
          }

          PanelSeparator { width: parent.width }

          // Version + update state.
          Item {
            width: parent.width
            height: Style.space(34)

            Column {
              anchors.left: parent.left
              anchors.verticalCenter: parent.verticalCenter
              spacing: Style.space(2)

              Text {
                text: root.hostWidget && root.hostWidget.installedVersion !== ""
                  ? "Version " + root.hostWidget.installedVersion
                  : "Version"
                color: root.foreground
                font.family: root.fontFamily
                font.pixelSize: Style.font.body
              }

              Text {
                text: {
                  if (!root.hostWidget) return ""
                  if (!root.hostWidget.gitManaged) return "installed manually — not updatable"
                  if (root.hostWidget.checking) return "checking…"
                  if (root.hostWidget.updateAvailable) return root.hostWidget.updateVersion + " available"
                  if (root.hostWidget.installedAhead) return "ahead of published " + root.hostWidget.remoteVersion
                  if (!root.hostWidget.updateChecks) return "update checks off"
                  return "up to date"
                }
                color: root.hostWidget && root.hostWidget.updateAvailable
                  ? (root.bar ? root.bar.urgent : Color.urgent)
                  : Qt.darker(root.foreground, 1.5)
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
              }
            }

            Button {
              anchors.right: parent.right
              anchors.verticalCenter: parent.verticalCenter
              visible: root.hostWidget && root.hostWidget.gitManaged
              text: root.hostWidget && root.hostWidget.updateAvailable ? "Update" : "Check now"
              bordered: true
              foreground: root.foreground
              fontFamily: root.fontFamily
              onClicked: {
                if (!root.hostWidget) return
                // The update opens a terminal showing the diff before anything
                // is pulled, so the panel gets out of the way.
                if (root.hostWidget.updateAvailable) { root.hostWidget.runUpdate(); root.requestClose() }
                else root.hostWidget.checkForUpdate()
              }
            }
          }

          Text {
            width: parent.width
            wrapMode: Text.WordWrap
            visible: root.hostWidget !== null && root.hostWidget.updateAvailable
            text: "Updating opens a terminal showing what changed. Restart the shell afterwards to load it."
            color: Qt.darker(root.foreground, 1.5)
            font.family: root.fontFamily
            font.pixelSize: Style.font.caption
          }
        }

        Item { width: 1; height: Style.space(2) }

        // ---- Footer ----------------------------------------------------------
        Item {
          width: parent.width
          height: Style.space(30)
          visible: root.view === "names"

          Text {
            anchors.left: parent.left
            anchors.verticalCenter: parent.verticalCenter
            width: parent.width - saveButton.width - Style.space(10)
            wrapMode: Text.WordWrap
            text: root.dirty
              ? (root.dirtyCount === 1 ? "1 unsaved change" : root.dirtyCount + " unsaved changes")
              : "Click a swatch to colour"
            color: root.dirty ? (root.bar ? root.bar.urgent : Color.urgent) : Qt.darker(root.foreground, 1.5)
            font.family: root.fontFamily
            font.pixelSize: Style.font.caption
          }

          Button {
            id: saveButton
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            text: "Save"
            bordered: true
            enabled: root.dirty
            opacity: root.dirty ? 1 : 0.45
            foreground: root.foreground
            fontFamily: root.fontFamily
            onClicked: root.save()
          }
        }
      }

      // Guard against losing a dirty draft on close.
      //
      // ConfirmDialog styles its *confirm* slot as the destructive one (red),
      // so Discard is mapped there and Save takes the cancel slot. That also
      // makes the safe action what a stray click on the scrim resolves to.
      ConfirmDialog {
        anchors.fill: parent
        opened: root.confirmOpen
        message: root.dirtyCount === 1
          ? "1 unsaved change."
          : root.dirtyCount + " unsaved changes."
        cancelText: "Save"
        confirmText: "Discard"
        selectedIndex: 0
        foreground: root.foreground
        fontFamily: root.fontFamily
        onCanceled: root.saveAndClose()
        onConfirmed: root.discardAndClose()
      }
    }
  }
}
