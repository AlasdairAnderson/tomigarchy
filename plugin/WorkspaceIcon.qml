import QtQuick
import qs.Commons as Commons

Item {
  id: root
  required property var entry
  width: Commons.Style.space(24)
  height: width

  Image {
    id: favicon
    anchors.fill: parent
    source: root.entry.icon ? "" : root.entry.favicon || ""
    sourceSize.width: width * 2
    sourceSize.height: height * 2
    fillMode: Image.PreserveAspectFit
    cache: false
  }

  Text {
    anchors.centerIn: parent
    visible: favicon.status !== Image.Ready
    text: root.entry.icon || ""
    color: root.entry.icon && root.entry.colour !== "accent" ? root.entry.colour : Commons.Color.accent
    font.family: Commons.Style.font.family
    font.pixelSize: Commons.Style.space(18)
  }
}
