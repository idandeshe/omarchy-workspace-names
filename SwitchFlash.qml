import QtQuick
import Quickshell
import Quickshell.Wayland
import qs.Commons
import qs.Ui

// The name of the workspace you just switched to, shown for a moment at the top
// of the screen and then gone.
//
// Built on the shell's own OverlayWindow, like the stock OSD: it maps a fresh
// surface on the focused monitor each time it opens, waits for that output's
// scale before drawing, and keeps nothing parked when hidden. Its input region
// is empty and it never takes the keyboard, so it cannot get in the way of
// anything underneath.
Item {
  id: root

  property bool opened: false
  property string label: ""
  property color paint: Color.accent
  readonly property int duration: 1200

  readonly property int padX: Style.space(18)
  readonly property int padY: Style.space(10)

  function show(nextLabel, nextPaint) {
    root.label = String(nextLabel || "")
    root.paint = nextPaint
    root.opened = root.label !== ""
    if (root.opened) hideTimer.restart()
  }

  Timer {
    id: hideTimer
    interval: root.duration
    onTriggered: root.opened = false
  }

  TextMetrics {
    id: labelMetrics
    font.family: Style.font.family
    font.pixelSize: Style.font.display
    text: root.label
  }

  OverlayWindow {
    shown: root.opened
    shownKeyboardFocus: WlrKeyboardFocus.None
    WlrLayershell.namespace: "workspace-names-flash"
    mask: Region {}

    // The bar chips' look, scaled up: the name in the workspace's colour on a
    // faint tint of it, with a hairline border in the same hue. A plain
    // Rectangle rather than BorderSurface, whose theme border spec would
    // override the workspace's colour.
    Rectangle {
      id: card
      readonly property int line: Math.max(1, Style.space(1))
      width: root.padX + Math.ceil(labelMetrics.advanceWidth) + root.padX
      height: root.padY + Style.font.display + root.padY
      anchors.horizontalCenter: parent.horizontalCenter
      anchors.top: parent.top
      // The stock OSD's distance from its edge, which also clears the bar.
      anchors.topMargin: Style.space(67)
      color: Util.alpha(Color.background, 0.97)
      border.width: card.line
      border.color: Util.alpha(root.paint, 0.6)
      radius: Style.cornerRadius

      Rectangle {
        anchors.fill: parent
        anchors.margins: card.line
        radius: Math.max(0, card.radius - card.line)
        color: Util.alpha(root.paint, 0.12)
      }

      Text {
        anchors.centerIn: parent
        textFormat: Text.PlainText
        text: root.label
        color: root.paint
        font.family: Style.font.family
        font.pixelSize: Style.font.display
      }
    }
  }
}
