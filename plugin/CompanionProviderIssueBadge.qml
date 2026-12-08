import QtQuick
import qs.Commons as Commons
import "ProviderHelpers.js" as ProviderHelpers

CompanionInteractiveSurface {
  id: root

  property int count: 0
  property string prefix: "⚠ "
  property bool filled: true
  property int badgeHeight: Commons.Style.space(16)
  property string uiFont: Commons.Style.font.family
  property string textObjectName: ""

  readonly property string formattedCount: ProviderHelpers.formatIssueCountBadge(root.count)
  readonly property bool badgeHovered: root.clickable && root.visible && root.hovered

  clickable: false
  visible: root.count > 0
  height: root.badgeHeight
  width: Math.max(Commons.Style.space(18), badgeText.implicitWidth + Commons.Style.space(root.filled ? 8 : 10))
  radius: height / 2
  color: root.filled
    ? (root.pressed ? Commons.Util.alpha(Commons.Color.urgent, 0.8) : Commons.Color.urgent)
    : (root.pressed
      ? Commons.Util.alpha(Commons.Color.urgent, 0.34)
      : (root.hovered
        ? Commons.Util.alpha(Commons.Color.urgent, 0.26)
        : Commons.Util.alpha(Commons.Color.urgent, 0.18)))
  border.width: root.showFocusRing ? 2 : 1
  border.color: root.showFocusRing
    ? Commons.Color.accent
    : (root.filled ? Commons.Color.background : Commons.Color.urgent)

  Text {
    id: badgeText
    objectName: root.textObjectName
    anchors.centerIn: parent
    text: root.prefix + root.formattedCount
    color: root.filled ? Commons.Color.background : Commons.Color.urgent
    font.family: root.uiFont
    font.pixelSize: Commons.Style.font.caption
    font.bold: true
  }
}
