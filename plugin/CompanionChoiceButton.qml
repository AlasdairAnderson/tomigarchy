import QtQuick
import qs.Commons as Commons

Rectangle {
  id: root

  property var choiceData: null
  property bool focused: false
  property int horizontalPadding: Commons.Style.space(14)
  property string uiFont: Commons.Style.font.family
  property string mouseAreaObjectName: ""

  signal clicked()

  readonly property string styleKind: root.choiceData && typeof root.choiceData.style === "string"
    ? root.choiceData.style
    : "neutral"

  readonly property var stylePalette: {
    if (root.styleKind === "urgent") {
      return {
        bg: Commons.Util.alpha(Commons.Color.urgent, 0.25),
        border: Commons.Color.urgent,
        fg: Commons.Color.urgent
      }
    }
    if (root.styleKind === "accent") {
      return {
        bg: Commons.Color.accent,
        border: Commons.Color.accent,
        fg: Commons.Color.background
      }
    }
    return {
      bg: Commons.Util.alpha(Commons.Color.foreground, 0.15),
      border: Commons.Util.alpha(Commons.Color.foreground, 0.15),
      fg: Commons.Color.foreground
    }
  }

  height: Commons.Style.space(24)
  width: labelText.implicitWidth + root.horizontalPadding
  radius: Commons.Style.space(4)
  color: root.stylePalette.bg
  border.width: root.focused ? 2 : 1
  border.color: root.focused ? Commons.Color.foreground : root.stylePalette.border

  Text {
    id: labelText
    anchors.centerIn: parent
    text: root.choiceData && root.choiceData.label !== undefined ? String(root.choiceData.label) : ""
    color: root.stylePalette.fg
    font.family: root.uiFont
    font.pixelSize: Commons.Style.font.caption
    font.bold: true
  }

  MouseArea {
    objectName: root.mouseAreaObjectName
    anchors.fill: parent
    cursorShape: Qt.PointingHandCursor
    onClicked: root.clicked()
  }
}
