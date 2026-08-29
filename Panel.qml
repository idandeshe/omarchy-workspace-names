import QtQuick
import qs.Commons
import qs.Ui

// Popup editor for the whole workspace-name list. Reads and writes through
// hostWidget (BarWidget.qml), which owns the store and the Hyprland sync.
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

  readonly property color foreground: bar ? bar.foreground : Color.foreground
  readonly property string fontFamily: bar ? bar.fontFamily : Style.font.family

  function open() {
    root.controller.show()
    // The palette is read from the theme's colors.toml without a file watch,
    // so refresh it here in case the theme changed since the last open.
    if (root.hostWidget) root.hostWidget.reloadPalette()
    root.syncFields()
  }

  function openFromHotkey() { root.open() }

  function close() {
    root.editingId = 0
    root.paletteRowId = 0
    root.controller.hide()
  }

  function toggle() { root.opened ? root.close() : root.open() }

  function switchPanel(direction) {
    if (root.bar && typeof root.bar.switchPanelFrom === "function")
      return root.bar.switchPanelFrom(root.barIdentity, direction)
    return false
  }

  // Typing into a field breaks its binding to the store, so re-seed every row
  // on open -- otherwise a name changed elsewhere (hand-edited JSON, another
  // monitor's copy of the panel) would show stale text here.
  function syncFields() {
    for (var i = 0; i < rows.count; i++) {
      var entry = rows.itemAt(i)
      if (entry) entry.reset()
    }
  }

  function commit(id, value) {
    if (root.hostWidget) root.hostWidget.setName(id, value)
  }

  function togglePalette(id) {
    root.paletteRowId = root.paletteRowId === id ? 0 : id
  }

  function pickColor(id, hex) {
    if (root.hostWidget) root.hostWidget.setColor(id, hex)
    root.paletteRowId = 0
  }

  KeyboardPanel {
    id: panel
    anchorItem: root.anchorItem
    owner: root.barIdentity
    bar: root.bar
    open: root.opened
    focusTarget: keyCatcher
    contentWidth: panel.fittedContentWidth(Style.space(376))
    contentHeight: panel.fittedContentHeight(column.implicitHeight)

    PanelKeyCatcher {
      id: keyCatcher
      anchors.fill: parent
      blocked: root.editingId !== 0
      onCloseRequested: {
        // Escape backs out of an open palette first, and only then the panel.
        if (root.paletteRowId !== 0) root.paletteRowId = 0
        else root.close()
      }
      onTabRequested: function(direction) { root.switchPanel(direction) }

      Column {
        id: column
        width: parent.width
        spacing: Style.space(4)

        PanelSectionHeader {
          text: "WORKSPACE NAMES"
          foreground: root.foreground
          fontFamily: root.fontFamily
        }

        Item { width: 1; height: Style.space(2) }

        Repeater {
          id: rows
          model: 10

          // The delegate is a Column so an opened palette expands in flow and
          // pushes the rows below it down, rather than covering them.
          Column {
            id: entry
            required property int index
            readonly property int wsId: index + 1
            readonly property bool focusedWorkspace: root.hostWidget && root.hostWidget.focusedId === entry.wsId
            readonly property string assigned: root.hostWidget ? root.hostWidget.colorFor(entry.wsId) : ""
            readonly property bool paletteOpen: root.paletteRowId === entry.wsId

            width: parent.width
            spacing: Style.space(4)

            function reset() {
              field.text = root.hostWidget ? root.hostWidget.nameFor(entry.wsId) : ""
            }

            Component.onCompleted: entry.reset()

            Row {
              spacing: Style.space(8)
              height: Style.space(30)

              Text {
                width: Style.space(14)
                anchors.verticalCenter: parent.verticalCenter
                horizontalAlignment: Text.AlignRight
                // Workspace 10 sits under the 0 key, so label it the way the
                // keyboard does rather than the way Hyprland numbers it.
                text: entry.wsId === 10 ? "0" : String(entry.wsId)
                color: entry.focusedWorkspace ? root.foreground : Qt.darker(root.foreground, 1.5)
                font.family: root.fontFamily
                font.pixelSize: Style.font.body
                font.bold: entry.focusedWorkspace
              }

              // Assigned colour, and the handle that opens the palette. Hollow
              // when the workspace has no colour of its own.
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

                onActiveFocusChanged: {
                  if (activeFocus) root.editingId = entry.wsId
                  else if (root.editingId === entry.wsId) {
                    root.editingId = 0
                    root.commit(entry.wsId, field.text)
                  }
                }

                Keys.onPressed: function(event) {
                  if (event.key === Qt.Key_Escape) {
                    entry.reset()
                    keyCatcher.forceActiveFocus()
                    event.accepted = true
                  } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                    root.commit(entry.wsId, field.text)
                    keyCatcher.forceActiveFocus()
                    event.accepted = true
                  }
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

        Item { width: 1; height: Style.space(2) }

        Text {
          width: parent.width
          wrapMode: Text.WordWrap
          text: "Enter saves · Esc cancels · click a swatch to colour"
          color: Qt.darker(root.foreground, 1.5)
          font.family: root.fontFamily
          font.pixelSize: Style.font.caption
        }
      }
    }
  }
}
