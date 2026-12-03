import QtQuick
import qs.Commons as Commons

CompanionInteractiveSurface {
  id: pill

  property string text: ""
  property string busyText: ""
  property string uiFont: Commons.Style.font.family
  property color textColor: Commons.Color.foreground
  property bool bold: false
  property string clickAreaObjectName: ""
  property int horizontalPadding: Commons.Style.space(10)
  property int pillHeight: Commons.Style.space(18)
  property int pillRadius: Commons.Style.cornerRadius > 0
    ? Math.min(Commons.Style.cornerRadius, Math.floor(pillHeight / 2))
    : Math.floor(pillHeight / 2)

  readonly property string displayText: (pill.busy && pill.busyText !== "") ? pill.busyText : pill.text

  clickable: false
  mouseAreaObjectName: pill.clickAreaObjectName
  implicitHeight: pillHeight
  implicitWidth: pillText.implicitWidth + horizontalPadding
  height: pillHeight
  width: implicitWidth
  radius: pillRadius
  scale: pill.pressed ? 0.97 : 1.0

  Behavior on scale {
    NumberAnimation { duration: 70; easing.type: Easing.OutQuad }
  }

  // Hover/press tint + 2px keyboard focus ring overlay (preserves caller's border properties)
  Rectangle {
    anchors.fill: parent
    radius: parent.radius
    color: pill.pressed
      ? Commons.Util.alpha(Commons.Color.foreground, 0.14)
      : (pill.hovered ? Commons.Util.alpha(Commons.Color.foreground, 0.08) : Commons.Util.alpha(Commons.Color.foreground, 0.0))
    border.width: pill.showFocusRing ? 2 : 0
    border.color: Commons.Color.accent

    Behavior on color {
      ColorAnimation { duration: 100 }
    }
  }

  Text {
    id: pillText
    anchors.centerIn: parent
    text: pill.displayText
    color: pill.textColor
    font.family: pill.uiFont
    font.pixelSize: Commons.Style.font.caption
    font.bold: pill.bold
  }
}
