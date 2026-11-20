import QtQuick
import qs.Commons as Commons

Rectangle {
  id: root

  property bool connected: false
  property string uiFont: Commons.Style.font.family

  height: Commons.Style.space(18)
  width: connText.implicitWidth + Commons.Style.space(10)
  radius: Commons.Style.space(9)
  color: root.connected
    ? Commons.Util.alpha(Commons.Color.accent, 0.2)
    : Commons.Util.alpha(Commons.Color.urgent, 0.2)
  border.width: 1
  border.color: root.connected ? Commons.Color.accent : Commons.Color.urgent

  Text {
    id: connText
    anchors.centerIn: parent
    text: root.connected ? "Connected" : "Offline"
    font.family: root.uiFont
    font.pixelSize: Commons.Style.font.caption
    color: root.connected ? Commons.Color.accent : Commons.Color.urgent
  }
}
