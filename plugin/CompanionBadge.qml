import QtQuick
import qs.Commons as Commons
import qs.Commons

Rectangle {
  id: badge

  property int count: 0
  property string stateName: "idle"
  property string fontFamily: Style.font.family
  property bool dotOnly: false

  visible: count > 0 || dotOnly
  height: dotOnly ? 6 : Style.space(16)
  width: dotOnly ? 6 : Math.max(Style.space(16), badgeText.implicitWidth + Style.space(8))
  radius: height / 2
  color: (stateName === "attention" || stateName === "failed")
    ? Commons.Color.urgent
    : (count > 0
      ? Commons.Color.accent
      : Qt.rgba(Commons.Color.foreground.r, Commons.Color.foreground.g, Commons.Color.foreground.b, 0.4))
  border.width: dotOnly ? 0 : 1
  border.color: Commons.Color.background

  Text {
    id: badgeText
    visible: !badge.dotOnly && badge.count > 0
    anchors.centerIn: parent
    text: badge.count > 9 ? "9+" : String(badge.count)
    color: Commons.Color.background
    font.family: badge.fontFamily
    font.pixelSize: Style.font.caption
    font.bold: true
  }
}
