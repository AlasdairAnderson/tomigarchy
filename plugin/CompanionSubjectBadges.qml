import QtQuick
import qs.Commons as Commons
import "SessionState.js" as SessionState
import "ProviderHelpers.js" as ProviderHelpers

Flow {
  id: root

  property var subject: null
  property bool showAttentionBadge: true
  property bool showCoverageBadge: true
  property string uiFont: Commons.Style.font.family

  readonly property var liveAttn: SessionState.filterLiveAttention(root.subject ? root.subject.attention : null)

  spacing: Commons.Style.space(4)

  // Provider & Profile Badge (ADR-0006)
  Rectangle {
    objectName: "subjectProviderBadge"
    visible: !!(root.subject && root.subject.key && root.subject.key.providerId)
    height: Commons.Style.space(20)
    width: provBadgeText.implicitWidth + Commons.Style.space(8)
    radius: Commons.Style.space(4)
    color: Commons.Util.alpha(Commons.Color.foreground, 0.08)
    border.width: 1
    border.color: Commons.Util.alpha(Commons.Color.foreground, 0.14)

    Text {
      id: provBadgeText
      anchors.centerIn: parent
      text: root.subject && root.subject.key
        ? ProviderHelpers.formatProviderBadge(root.subject.key.providerId, root.subject.key.providerInstanceId)
        : ""
      color: Commons.Color.foreground
      font.family: root.uiFont
      font.pixelSize: Commons.Style.font.caption
    }
  }

  // Execution Badge
  Rectangle {
    height: Commons.Style.space(20)
    width: execText.implicitWidth + Commons.Style.space(8)
    radius: Commons.Style.space(4)
    color: root.subject && root.subject.execution === "running"
      ? Commons.Util.alpha(Commons.Color.accent, 0.25)
      : Commons.Util.alpha(Commons.Color.foreground, 0.08)

    Text {
      id: execText
      anchors.centerIn: parent
      text: "Exec: " + (root.subject ? root.subject.execution : "unknown")
      color: root.subject && root.subject.execution === "running" ? Commons.Color.accent : Commons.Color.foreground
      font.family: root.uiFont
      font.pixelSize: Commons.Style.font.caption
    }
  }

  // Attention Badge
  Rectangle {
    visible: root.showAttentionBadge && root.liveAttn.length > 0
    height: Commons.Style.space(20)
    width: attnText.implicitWidth + Commons.Style.space(8)
    radius: Commons.Style.space(4)
    color: Commons.Util.alpha(Commons.Color.urgent, 0.25)

    Text {
      id: attnText
      anchors.centerIn: parent
      text: "Attention: " + (root.liveAttn.length > 0 ? root.liveAttn[0].kind : "")
      color: Commons.Color.urgent
      font.family: root.uiFont
      font.pixelSize: Commons.Style.font.caption
      font.bold: true
    }
  }

  // Unread Outcome Badge
  Rectangle {
    visible: !!(root.subject && root.subject.unreadOutcome && root.subject.unreadOutcome.unread)
    height: Commons.Style.space(20)
    width: unreadText.implicitWidth + Commons.Style.space(8)
    radius: Commons.Style.space(4)
    color: root.subject && root.subject.unreadOutcome && root.subject.unreadOutcome.result === "failed"
      ? Commons.Util.alpha(Commons.Color.urgent, 0.2)
      : Commons.Util.alpha(Commons.Color.accent, 0.2)

    Text {
      id: unreadText
      anchors.centerIn: parent
      text: "Unread: " + (root.subject && root.subject.unreadOutcome ? root.subject.unreadOutcome.result : "")
      color: root.subject && root.subject.unreadOutcome && root.subject.unreadOutcome.result === "failed"
        ? Commons.Color.urgent
        : Commons.Color.accent
      font.family: root.uiFont
      font.pixelSize: Commons.Style.font.caption
    }
  }

  // Coverage Badge
  Rectangle {
    visible: root.showCoverageBadge && !!(root.subject && root.subject.coverage)
    height: Commons.Style.space(20)
    width: covText.implicitWidth + Commons.Style.space(8)
    radius: Commons.Style.space(4)
    color: Commons.Util.alpha(Commons.Color.foreground, 0.08)

    Text {
      id: covText
      anchors.centerIn: parent
      text: "Coverage: " + (root.subject ? root.subject.coverage : "")
      color: Commons.Color.muted
      font.family: root.uiFont
      font.pixelSize: Commons.Style.font.caption
    }
  }

  // Freshness Badge
  Rectangle {
    height: Commons.Style.space(20)
    width: freshText.implicitWidth + Commons.Style.space(8)
    radius: Commons.Style.space(4)
    color: root.subject && root.subject.freshness === "stale"
      ? Commons.Util.alpha(Commons.Color.urgent, 0.2)
      : Commons.Util.alpha(Commons.Color.foreground, 0.08)

    Text {
      id: freshText
      anchors.centerIn: parent
      text: "Freshness: " + (root.subject ? root.subject.freshness : "unknown")
      color: root.subject && root.subject.freshness === "stale" ? Commons.Color.urgent : Commons.Color.muted
      font.family: root.uiFont
      font.pixelSize: Commons.Style.font.caption
    }
  }
}
