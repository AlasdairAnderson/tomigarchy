import QtQuick
import qs.Commons as Commons

Rectangle {
  id: root

  property string uiFont: Commons.Style.font.family
  property string mouseAreaObjectName: ""
  signal clicked()

  width: Commons.Style.space(22)
  height: Commons.Style.space(22)
  radius: Commons.Style.space(4)
  color: overflowMouse.containsMouse
    ? Commons.Util.alpha(Commons.Color.foreground, 0.16)
    : Commons.Util.alpha(Commons.Color.foreground, 0.08)
  border.width: 1
  border.color: Commons.Util.alpha(Commons.Color.foreground, 0.16)

  Text {
    anchors.centerIn: parent
    text: "⋯"
    color: Commons.Color.foreground
    font.family: root.uiFont
    font.pixelSize: Commons.Style.font.body
    font.bold: true
  }

  MouseArea {
    id: overflowMouse
    objectName: root.mouseAreaObjectName
    anchors.fill: parent
    hoverEnabled: true
    cursorShape: Qt.PointingHandCursor
    onClicked: root.clicked()
  }
}
