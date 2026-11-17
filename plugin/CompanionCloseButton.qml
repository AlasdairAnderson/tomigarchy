import QtQuick
import qs.Commons as Commons

Rectangle {
  id: root

  property string uiFont: Commons.Style.font.family
  signal closeRequested()

  height: Commons.Style.space(22)
  width: Commons.Style.space(22)
  radius: width / 2
  color: Commons.Util.alpha(Commons.Color.foreground, 0.1)

  Text {
    anchors.centerIn: parent
    text: "✕"
    color: Commons.Color.foreground
    font.family: root.uiFont
    font.pixelSize: Commons.Style.font.caption
  }

  MouseArea {
    anchors.fill: parent
    cursorShape: Qt.PointingHandCursor
    onClicked: root.closeRequested()
  }
}
