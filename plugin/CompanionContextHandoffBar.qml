import QtQuick
import qs.Commons as Commons
import "ProviderHelpers.js" as ProviderHelpers

Column {
  id: root
  objectName: "contextHandoffBar"

  property var handoffState: null
  property string uiFont: Commons.Style.font.family
  signal openSettingsRequested()

  readonly property bool isActive: Boolean(root.handoffState && root.handoffState.active === true)
  readonly property bool isBlocked: Boolean(root.handoffState && root.handoffState.blocked === true)
  readonly property string reasonKind: root.handoffState && root.handoffState.reason ? String(root.handoffState.reason) : ""
  readonly property string reasonText: root.handoffState && root.handoffState.reasonText ? String(root.handoffState.reasonText) : ""
  readonly property string rateLimitResetAt: root.handoffState && root.handoffState.rateLimitResetAt ? String(root.handoffState.rateLimitResetAt) : ""
  readonly property var suggestedTarget: root.handoffState && root.handoffState.suggestedTarget ? root.handoffState.suggestedTarget : null

  property double nowMs: Date.now()
  readonly property string countdownText: root.reasonKind === "rate_limited" && root.rateLimitResetAt !== ""
    ? ProviderHelpers.formatRateLimitCountdown(root.rateLimitResetAt, root.nowMs)
    : ""
  readonly property string fullReasonLine: root.countdownText !== ""
    ? (root.reasonText + " · " + root.countdownText)
    : root.reasonText

  readonly property string sourceProviderId: root.handoffState && root.handoffState.sourceProviderId
    ? String(root.handoffState.sourceProviderId)
    : ""
  readonly property string destProviderId: root.suggestedTarget && root.suggestedTarget.providerId
    ? String(root.suggestedTarget.providerId)
    : ""
  readonly property string sourceModelLabel: root.handoffState && root.handoffState.sourceModelLabel
    ? String(root.handoffState.sourceModelLabel)
    : ""
  readonly property string destModelLabel: root.suggestedTarget && root.suggestedTarget.modelLabel
    ? String(root.suggestedTarget.modelLabel)
    : ""

  visible: root.isActive
  width: parent ? parent.width : 0
  spacing: Commons.Style.space(4)

  onRateLimitResetAtChanged: root.nowMs = Date.now()
  onVisibleChanged: if (root.visible) root.nowMs = Date.now()

  Timer {
    interval: 1000
    running: root.visible && root.reasonKind === "rate_limited" && root.rateLimitResetAt !== ""
    repeat: true
    onTriggered: root.nowMs = Date.now()
  }

  // Row 1: Centred reason and optional reset countdown between horizontal dividers
  Item {
    id: reasonDividerRow
    objectName: "handoffReasonDividerRow"
    width: parent.width
    height: reasonTextItem.implicitHeight

    readonly property real minDividerWidth: Commons.Style.space(16)
    readonly property real dividerGap: Commons.Style.space(8)
    readonly property real maxReasonWidth: Math.max(Commons.Style.space(80), width - (minDividerWidth + dividerGap) * 2)

    Text {
      id: reasonTextItem
      objectName: "handoffReasonText"
      anchors.horizontalCenter: parent.horizontalCenter
      anchors.verticalCenter: parent.verticalCenter
      width: Math.min(implicitWidth, reasonDividerRow.maxReasonWidth)
      text: root.fullReasonLine
      color: root.reasonKind === "rate_limited" ? Commons.Color.urgent : Commons.Color.muted
      font.family: root.uiFont
      font.pixelSize: Commons.Style.font.caption
      font.bold: root.reasonKind === "rate_limited"
      horizontalAlignment: Text.AlignHCenter
      wrapMode: Text.Wrap
    }

    Rectangle {
      id: leftDivider
      objectName: "handoffLeftDivider"
      anchors.left: parent.left
      anchors.right: reasonTextItem.left
      anchors.rightMargin: reasonDividerRow.dividerGap
      anchors.verticalCenter: reasonTextItem.verticalCenter
      height: 1
      color: Commons.Util.alpha(Commons.Color.foreground, 0.16)
    }

    Rectangle {
      id: rightDivider
      objectName: "handoffRightDivider"
      anchors.left: reasonTextItem.right
      anchors.leftMargin: reasonDividerRow.dividerGap
      anchors.right: parent.right
      anchors.verticalCenter: reasonTextItem.verticalCenter
      height: 1
      color: Commons.Util.alpha(Commons.Color.foreground, 0.16)
    }
  }

  // Row 2A: Single Context handoff row when a ready destination is available
  Item {
    id: handoffRow
    objectName: "handoffRouteRow"
    visible: !root.isBlocked && root.suggestedTarget !== null
    width: parent.width
    height: visible ? Commons.Style.space(22) : 0

    readonly property real itemGap: Commons.Style.space(4)
    readonly property real fixedWidth:
      handoffGlyph.implicitWidth +
      handoffPrefixLabel.implicitWidth +
      sourceProviderIcon.width +
      arrowLabel.implicitWidth +
      destProviderIcon.width +
      chevronLabel.implicitWidth +
      (itemGap * 7)
    readonly property real availableModelsWidth: Math.max(0, width - fixedWidth)
    readonly property real sourceNaturalWidth: sourceModelMeasure.implicitWidth
    readonly property real destNaturalWidth: destModelMeasure.implicitWidth
    readonly property real totalNaturalModelsWidth: sourceNaturalWidth + destNaturalWidth
    readonly property real halfModelBudget: Math.floor(availableModelsWidth / 2)
    readonly property real sourceModelWidth: totalNaturalModelsWidth <= availableModelsWidth
      ? sourceNaturalWidth
      : (sourceNaturalWidth <= halfModelBudget
          ? sourceNaturalWidth
          : (destNaturalWidth <= halfModelBudget
              ? Math.max(0, availableModelsWidth - destNaturalWidth)
              : halfModelBudget))
    readonly property real destModelWidth: totalNaturalModelsWidth <= availableModelsWidth
      ? destNaturalWidth
      : Math.max(0, availableModelsWidth - sourceModelWidth)

    // Hidden measurements so Text.elide never alters our budget calculations
    Text {
      id: sourceModelMeasure
      visible: false
      text: root.sourceModelLabel
      font.family: root.uiFont
      font.pixelSize: Commons.Style.font.caption
    }

    Text {
      id: destModelMeasure
      visible: false
      text: root.destModelLabel
      font.family: root.uiFont
      font.pixelSize: Commons.Style.font.caption
      font.bold: true
    }

    Row {
      id: handoffInnerRow
      anchors.left: parent.left
      anchors.verticalCenter: parent.verticalCenter
      spacing: handoffRow.itemGap

      Text {
        id: handoffGlyph
        text: "\uf0ec"
        color: Commons.Color.muted
        font.family: root.uiFont
        font.pixelSize: Commons.Style.font.caption
        anchors.verticalCenter: parent.verticalCenter
      }

      Text {
        id: handoffPrefixLabel
        objectName: "handoffPrefixLabel"
        text: "Context handoff"
        color: Commons.Color.muted
        font.family: root.uiFont
        font.pixelSize: Commons.Style.font.caption
        anchors.verticalCenter: parent.verticalCenter
      }

      CompanionProviderIcon {
        id: sourceProviderIcon
        objectName: "handoffSourceProviderIcon"
        providerId: root.sourceProviderId
        tintColor: Commons.Color.muted
        iconSize: Commons.Style.space(14)
        anchors.verticalCenter: parent.verticalCenter
      }

      Text {
        id: sourceModelText
        objectName: "handoffSourceModelText"
        width: handoffRow.sourceModelWidth
        text: root.sourceModelLabel
        color: Commons.Color.muted
        font.family: root.uiFont
        font.pixelSize: Commons.Style.font.caption
        elide: Text.ElideRight
        maximumLineCount: 1
        anchors.verticalCenter: parent.verticalCenter
      }

      Text {
        id: arrowLabel
        objectName: "handoffArrowText"
        text: "→"
        color: Commons.Color.muted
        font.family: root.uiFont
        font.pixelSize: Commons.Style.font.caption
        anchors.verticalCenter: parent.verticalCenter
      }

      CompanionProviderIcon {
        id: destProviderIcon
        objectName: "handoffDestProviderIcon"
        providerId: root.destProviderId
        tintColor: Commons.Color.accent
        iconSize: Commons.Style.space(14)
        anchors.verticalCenter: parent.verticalCenter
      }

      Text {
        id: destModelText
        objectName: "handoffDestModelText"
        width: handoffRow.destModelWidth
        text: root.destModelLabel
        color: Commons.Color.foreground
        font.family: root.uiFont
        font.pixelSize: Commons.Style.font.caption
        font.bold: true
        elide: Text.ElideRight
        maximumLineCount: 1
        anchors.verticalCenter: parent.verticalCenter
      }

      Text {
        id: chevronLabel
        objectName: "handoffDestChevron"
        text: "▾"
        color: Commons.Color.muted
        font.family: root.uiFont
        font.pixelSize: Commons.Style.font.caption
        anchors.verticalCenter: parent.verticalCenter
      }
    }
  }

  // Row 2B: Blocked state with Open Settings recovery action when no ready account exists
  Rectangle {
    id: blockedRow
    objectName: "handoffBlockedRow"
    visible: root.isBlocked
    width: parent.width
    height: visible ? (Math.max(blockedReasonText.implicitHeight, openSettingsBtn.height) + Commons.Style.space(8)) : 0
    radius: Commons.Style.space(4)
    color: Commons.Util.alpha(Commons.Color.foreground, 0.06)
    border.width: 1
    border.color: Commons.Util.alpha(Commons.Color.foreground, 0.14)

    Text {
      id: blockedReasonText
      objectName: "handoffBlockedText"
      anchors.left: parent.left
      anchors.leftMargin: Commons.Style.space(8)
      anchors.right: openSettingsBtn.visible ? openSettingsBtn.left : parent.right
      anchors.rightMargin: Commons.Style.space(8)
      anchors.verticalCenter: parent.verticalCenter
      text: root.handoffState && root.handoffState.blockedReason ? String(root.handoffState.blockedReason) : ""
      color: Commons.Color.muted
      font.family: root.uiFont
      font.pixelSize: Commons.Style.font.caption
      wrapMode: Text.WordWrap
    }

    CompanionButton {
      id: openSettingsBtn
      objectName: "handoffOpenSettingsBtn"
      visible: Boolean(root.handoffState && root.handoffState.offerOpenSettings === true)
      anchors.right: parent.right
      anchors.rightMargin: Commons.Style.space(6)
      anchors.verticalCenter: parent.verticalCenter
      text: "Open Settings"
      variant: "subtle"
      active: true
      compact: true
      buttonHeight: Commons.Style.space(22)
      horizontalPadding: Commons.Style.space(8)
      buttonRadius: Commons.Style.space(4)
      uiFont: root.uiFont
      onClicked: root.openSettingsRequested()
    }
  }
}
