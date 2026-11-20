import QtQuick
import qs.Commons as Commons

Rectangle {
  id: root

  property var controller: null
  property bool detached: false
  property bool dockOnly: false
  property string uiFont: Commons.Style.font.family

  readonly property bool isDockState: root.dockOnly || root.detached

  height: Commons.Style.space(22)
  implicitWidth: toggleText.implicitWidth + Commons.Style.space(12)
  radius: Commons.Style.cornerRadius > 0 ? Commons.Style.cornerRadius : Commons.Style.space(4)
  color: root.isDockState
    ? Commons.Util.alpha(Commons.Color.accent, 0.2)
    : Commons.Util.alpha(Commons.Color.foreground, 0.08)
  border.width: 1
  border.color: root.isDockState
    ? Commons.Color.accent
    : Commons.Util.alpha(Commons.Color.foreground, 0.15)

  Text {
    id: toggleText
    anchors.centerIn: parent
    text: root.isDockState ? "Dock to Bar" : "Detach to Desktop"
    color: root.isDockState ? Commons.Color.accent : Commons.Color.foreground
    font.family: root.uiFont
    font.pixelSize: Commons.Style.font.caption
    font.bold: true
  }

  MouseArea {
    anchors.fill: parent
    cursorShape: Qt.PointingHandCursor
    onClicked: {
      if (!root.controller) return
      if (root.dockOnly && typeof root.controller.dock === "function") {
        root.controller.dock()
      } else if (typeof root.controller.toggleDetached === "function") {
        root.controller.toggleDetached()
      }
    }
  }
}
