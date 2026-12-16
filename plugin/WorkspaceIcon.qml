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
    return value === "accent" ? Commons.Color.accent : (value || Commons.Color.foreground)
  }

  Image {
    id: favicon
    anchors.fill: parent
    source: root.entry && !root.entry.icon ? (root.entry.iconFile || root.entry.favicon || "") : ""
    sourceSize.width: width * 2
    sourceSize.height: height * 2
    fillMode: Image.PreserveAspectFit
    cache: false
  }

  Text {
    anchors.centerIn: parent
    visible: favicon.status !== Image.Ready
    text: (root.entry && root.entry.icon) ? root.entry.icon : ""
    color: (root.entry && root.entry.icon) ? root.resolveColour(root.entry.colour) : Commons.Color.foreground
    font.family: Commons.Style.font.family
    font.pixelSize: Math.max(Commons.Style.space(11), Math.round(root.width * ((root.entry && root.entry.icon) ? 0.85 : 0.78)))
  }
}
