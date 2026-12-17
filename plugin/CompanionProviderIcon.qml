import QtQuick
import qs.Commons as Commons
import "ProviderHelpers.js" as ProviderHelpers

Item {
  id: root

  property string providerId: ""
  property color tintColor: Commons.Color.foreground
  property real iconSize: Commons.Style.space(14)

  readonly property string svgDataUri: ProviderHelpers.providerIconSvgDataUri(root.providerId, String(root.tintColor))
  readonly property string fallbackGlyph: ProviderHelpers.providerIconGlyph(root.providerId)

  width: root.iconSize
  height: root.iconSize

  Image {
    id: svgImg
    anchors.fill: parent
    visible: root.svgDataUri !== ""
    source: root.svgDataUri
    sourceSize: Qt.size(Math.ceil(root.iconSize * 2), Math.ceil(root.iconSize * 2))
    fillMode: Image.PreserveAspectFit
    smooth: true
    mipmap: true
  }

  Text {
    anchors.centerIn: parent
    visible: root.svgDataUri === ""
    text: root.fallbackGlyph
    color: root.tintColor
    font.family: Commons.Style.font.family
    font.pixelSize: Math.max(9, Math.round(root.iconSize * 0.78))
    font.bold: true
  }
}
