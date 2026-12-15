import QtQuick
import qs.Commons as Commons

Item {
  id: root
  required property var entry
  readonly property bool imageReady: favicon.status === Image.Ready
  readonly property bool imageFailed: favicon.status === Image.Error
  width: Commons.Style.space(24)
  height: width

  function resolveColour(value) {
    if (value === "foreground") return Commons.Color.foreground
    return value === "accent" ? Commons.Color.accent : value
  }

  Image {
    id: favicon
    anchors.fill: parent
    source: root.entry.icon ? "" : root.entry.iconFile || root.entry.favicon || ""
    sourceSize.width: width * 2
    sourceSize.height: height * 2
    fillMode: Image.PreserveAspectFit
    cache: false
  }

  Text {
    anchors.centerIn: parent
    visible: favicon.status !== Image.Ready
    text: root.entry.icon || ""
    color: root.entry.icon ? root.resolveColour(root.entry.colour) : Commons.Color.foreground
    font.family: Commons.Style.font.family
    font.pixelSize: Commons.Style.space(root.entry.icon ? 18 : 16)
  }
}
