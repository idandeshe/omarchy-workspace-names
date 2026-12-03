import QtQuick
import qs.Commons
import qs.Ui

// One workspace label in the bar: the name, plus a tinted pill in that
// workspace's colour. Both bar modes -- the lone focused label and each entry
// of the always-show row -- are this component, so the two cannot drift apart.
Item {
  id: root

  property var bar: null
  property int wsId: 0
  // What the number keys call it: Hyprland numbers each monitor's workspaces
  // in a block of ten, so workspace 13 is the second monitor's 3.
  readonly property int slot: root.wsId > 0 ? (root.wsId - 1) % 10 + 1 : 0
  readonly property string slotLabel: root.slot === 10 ? "0" : String(root.slot)
  property string label: ""
  // "" when the workspace has no colour of its own.
  property string assigned: ""
  // Colour to paint with when the workspace has none of its own.
  property color fallback: Color.accent
  property bool focused: false

  signal switchRequested()
  signal editRequested()

  readonly property bool hasLabel: root.label !== ""
  readonly property color paint: root.assigned !== "" ? root.assigned : root.fallback

  // Falls back to a tag glyph so the editor stays reachable when nothing is
  // named yet.
  readonly property string display: root.hasLabel ? root.label : ""

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  // Unfocused entries recede as a unit -- outline and text together. Done here
  // rather than through WidgetButton.dimmed, whose fixed 0.45 is far too faint
  // once a chip has an outline to carry.
  opacity: root.focused || !root.hasLabel ? 1 : 0.78

  WidgetButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: root.display
    foreground: root.paint
    // Only the bare fallback glyph dims on its own account; a labelled chip
    // gets its recede from the root opacity above.
    dimmed: !root.hasLabel && root.assigned === ""
    tooltipText: root.hasLabel
      ? (root.focused ? "Workspace " + root.slotLabel + ": " + root.label
                      : "Switch to workspace " + root.slotLabel + ": " + root.label)
      : "Name this workspace"
    horizontalMargin: 7.5

    onPressed: function(b) {
      // Right click always edits. Left click switches -- except on the
      // workspace you are already on, where there is nowhere to switch to and
      // the click is what keeps the editor reachable while the row is showing.
      if (b === Qt.RightButton || root.focused) root.editRequested()
      else root.switchRequested()
    }
  }

  // Every named chip gets a container, so the group reads as a row of tags
  // rather than as more bar glyphs -- that contrast is what sets the names
  // apart from the icons beside them. Weight carries the state instead:
  // the focused chip is filled, the rest are outlines. A tint rather than a
  // solid fill, because at a 26px bar height a saturated block costs more
  // legibility than the prominence buys.
  //
  // The bare fallback glyph stays uncontained: it is a quiet affordance for
  // reaching the editor, not a tag.
  Rectangle {
    anchors.fill: button
    anchors.topMargin: Style.space(3)
    anchors.bottomMargin: Style.space(3)
    z: -1
    visible: root.hasLabel
    color: root.focused ? Util.alpha(root.paint, 0.18) : "transparent"
    border.color: Util.alpha(root.paint, root.focused ? 0.45 : 0.28)
    border.width: Math.max(1, Style.space(1))
    // Follows Hyprland's decoration:rounding through Style.cornerRadius, so the
    // pill matches the window corners on this desktop -- square where they are.
    radius: Math.min(Style.cornerRadius, height / 2)
  }
}
