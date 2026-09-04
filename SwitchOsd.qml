import QtQuick
import Quickshell
import Quickshell.Wayland
import qs.Commons
import qs.Ui

// Transient top-center overlay naming the workspace you just switched to.
// Same layer-shell shape as Omarchy's own OSD: a visual-only Overlay surface
// with an empty input region, so it can never intercept a click. Styled like
// the bar chips -- the name in the workspace's colour on a tinted pill -- so
// the popup and the tag it echoes read as one thing.
Item {
  id: root

  property bool opened: false
  property string label: ""
  property color paint: Color.accent
  property int duration: 1200

  readonly property int pad: Style.space(16)

  function show(nextLabel, nextPaint) {
    var value = String(nextLabel || "")
    if (value === "") {
      hideTimer.stop()
      root.opened = false
      return
    }
    root.label = value
    root.paint = nextPaint
    root.opened = true
    hideTimer.restart()
  }

  Timer {
    id: hideTimer
    interval: root.duration
    onTriggered: root.opened = false
  }

  PanelWindow {
    visible: root.opened
    anchors { top: true; bottom: true; left: true; right: true }
    color: "transparent"
    WlrLayershell.namespace: "workspace-names-osd"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
    exclusionMode: ExclusionMode.Ignore
    // Visual-only surface: keep the layer-shell input region empty so the
    // popup never blocks clicks to whatever is under it.
    mask: Region {}

    BorderSurface {
      id: card
      width: card.borderLeft + root.pad + Math.ceil(labelMetrics.advanceWidth)
        + root.pad + card.borderRight
      height: card.borderTop + Math.round(root.pad * 0.75) + Style.font.display
        + Math.round(root.pad * 0.75) + card.borderBottom
      anchors.horizontalCenter: parent.horizontalCenter
      anchors.top: parent.top
      // Clear of the bar, matching the stock OSD's distance from its edge.
      anchors.topMargin: Style.space(67)
      color: Color.tooltip.background
      borderSpec: Border.surfaceSpec("tooltip", "border",
        Util.alpha(root.paint, 0.45), 1)
      radius: Style.cornerRadius

      // The chips' tint, scaled up: colour identifies, the surface carries.
      Rectangle {
        anchors.fill: parent
        anchors.margins: 1
        radius: card.radius
        color: Util.alpha(root.paint, 0.12)
      }

      Text {
        anchors.centerIn: parent
        text: root.label
        color: root.paint
        font.family: Style.font.family
        font.pixelSize: Style.font.display
      }
    }
  }

  TextMetrics {
    id: labelMetrics
    font.family: Style.font.family
    font.pixelSize: Style.font.display
    text: root.label
  }
}
