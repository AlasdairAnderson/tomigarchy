import QtQuick
import qs.Commons as Commons
import qs.Commons

Rectangle {
  id: badge

  property int count: 0
  property string stateName: "idle"
  property string fontFamily: Commons.Style.font.family
  property bool dotOnly: false

  visible: count > 0 || dotOnly
  height: dotOnly ? Commons.Style.space(6) : Commons.Style.space(16)
  width: dotOnly ? Commons.Style.space(6) : Math.max(Commons.Style.space(16), badgeText.implicitWidth + Commons.Style.space(8))
  radius: height / 2
  color: (stateName === "attention" || stateName === "failed")
    ? Commons.Color.urgent
    : (count > 0
      ? Commons.Color.accent
      : Commons.Util.alpha(Commons.Color.foreground, 0.4))
  border.width: dotOnly ? 0 : 1
  border.color: Commons.Color.background

  Text {
    id: badgeText
    visible: !badge.dotOnly && badge.count > 0
    anchors.centerIn: parent
    text: badge.count > 9 ? "9+" : String(badge.count)
    color: Commons.Color.background
    font.family: badge.fontFamily
    font.pixelSize: Commons.Style.font.caption
    font.bold: true
  }
}
