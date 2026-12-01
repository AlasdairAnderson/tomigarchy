import QtQuick
import qs.Commons as Commons
import "ProviderHelpers.js" as ProviderHelpers

Rectangle {
  id: root

  property string rateLimitResetAt: ""
  property bool active: true
  property bool boxed: false
  property string uiFont: Commons.Style.font.family

  property double nowMs: Date.now()
  readonly property string countdownText: ProviderHelpers.formatRateLimitCountdown(root.rateLimitResetAt, root.nowMs)
  readonly property string text: root.countdownText !== "" ? ("⏱ " + root.countdownText) : ""

  visible: root.active && root.countdownText !== ""
  implicitHeight: visible
    ? (root.boxed ? (countdownLabel.implicitHeight + Commons.Style.space(8)) : countdownLabel.implicitHeight)
    : 0
  radius: root.boxed ? Commons.Style.space(4) : 0
  color: root.boxed ? Commons.Util.alpha(Commons.Color.urgent, 0.12) : "transparent"
  border.width: root.boxed ? 1 : 0
  border.color: root.boxed ? Commons.Util.alpha(Commons.Color.urgent, 0.35) : "transparent"

  onRateLimitResetAtChanged: root.nowMs = Date.now()
  onVisibleChanged: if (root.visible) root.nowMs = Date.now()

  Timer {
    interval: 1000
    running: root.visible && root.active && root.rateLimitResetAt !== ""
    repeat: true
    onTriggered: root.nowMs = Date.now()
  }

  Text {
    id: countdownLabel
    anchors.left: parent.left
    anchors.right: parent.right
    anchors.verticalCenter: parent.verticalCenter
    anchors.margins: root.boxed ? Commons.Style.space(6) : 0
    text: root.text
    color: Commons.Color.urgent
    font.family: root.uiFont
    font.pixelSize: Commons.Style.font.caption
    font.bold: true
    wrapMode: Text.WordWrap
  }
}
