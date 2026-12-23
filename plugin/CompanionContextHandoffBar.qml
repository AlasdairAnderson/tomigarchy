import QtQuick
import qs.Commons as Commons
import "ProviderHelpers.js" as ProviderHelpers

Item {
  id: root
  objectName: "contextHandoffBar"

  property var handoffState: null
  property var selectedTarget: null
  property var snoozeState: null
  property bool targetInvalidated: false
  property bool pickerOpen: false
  property bool snoozeMenuOpen: false
  property bool snoozePending: false
  property bool cancelSnoozePending: false
  property string uiFont: Commons.Style.font.family
  signal openSettingsRequested()
  signal targetSelected(var target)
  signal remindMeRequested()
  signal undoSnoozeRequested()

  readonly property bool isActive: Boolean(root.handoffState && root.handoffState.active === true)
  readonly property bool isBlocked: Boolean(root.handoffState && root.handoffState.blocked === true)
  readonly property string reasonKind: root.handoffState && root.handoffState.reason ? String(root.handoffState.reason) : ""
  readonly property string reasonText: root.handoffState && root.handoffState.reasonText ? String(root.handoffState.reasonText) : ""
  readonly property string rateLimitResetAt: root.handoffState && root.handoffState.rateLimitResetAt ? String(root.handoffState.rateLimitResetAt) : ""
  readonly property bool isSnoozedRemind: ProviderHelpers.isActiveRemindSnooze(root.snoozeState, root.handoffState)
  readonly property bool showSnoozeControl: root.isActive && root.reasonKind === "rate_limited" && !root.isSnoozedRemind
  readonly property bool barVisible: root.isActive || root.isSnoozedRemind
  readonly property var eligibleProviders: root.handoffState && ProviderHelpers.isList(root.handoffState.eligibleProviders)
    ? root.handoffState.eligibleProviders
    : []
  readonly property var effectiveTarget: root.selectedTarget
    ? root.selectedTarget
    : (root.handoffState && root.handoffState.suggestedTarget ? root.handoffState.suggestedTarget : null)

  property double nowMs: Date.now()
  readonly property string countdownText: root.reasonKind === "rate_limited" && root.rateLimitResetAt !== ""
    ? ProviderHelpers.formatRateLimitCountdown(root.rateLimitResetAt, root.nowMs)
    : ""
  readonly property string fullReasonLine: root.reasonText !== ""
    ? (root.countdownText !== "" ? (root.reasonText + " · " + root.countdownText) : root.reasonText)
    : (root.isSnoozedRemind ? "Waiting to confirm account recovery" : "")

  readonly property string sourceProviderId: root.handoffState && root.handoffState.sourceProviderId
    ? String(root.handoffState.sourceProviderId)
    : ""
  readonly property string destProviderId: root.effectiveTarget && root.effectiveTarget.providerId
    ? String(root.effectiveTarget.providerId)
    : ""
  readonly property string sourceModelLabel: root.handoffState && root.handoffState.sourceModelLabel
    ? String(root.handoffState.sourceModelLabel)
    : ""
  readonly property string destModelLabel: root.effectiveTarget && root.effectiveTarget.modelLabel
    ? String(root.effectiveTarget.modelLabel)
    : ""
  readonly property bool canOpenPicker: root.isActive && !root.isBlocked && !root.isSnoozedRemind && root.eligibleProviders.length > 0

  visible: root.barVisible
  width: parent ? parent.width : 0
  implicitHeight: root.barVisible ? barCol.implicitHeight : 0
  height: implicitHeight

  onIsActiveChanged: {
    if (!root.isActive) {
      root.pickerOpen = false
      root.snoozeMenuOpen = false
    }
  }
  onIsBlockedChanged: {
    if (root.isBlocked) root.pickerOpen = false
  }
  onIsSnoozedRemindChanged: {
    if (root.isSnoozedRemind) {
      root.pickerOpen = false
      root.snoozeMenuOpen = false
    }
  }
  onReasonKindChanged: {
    if (root.reasonKind !== "rate_limited") root.snoozeMenuOpen = false
  }
  onRateLimitResetAtChanged: root.nowMs = Date.now()
  onVisibleChanged: if (root.visible) root.nowMs = Date.now()

  Timer {
    interval: 1000
    running: root.visible && root.reasonKind === "rate_limited" && root.rateLimitResetAt !== ""
    repeat: true
    onTriggered: root.nowMs = Date.now()
  }

  // Compact three-column Provider / Model / Thinking popover floating above the bar
  // so both the reason divider and the composer stay visible.
  CompanionModelPicker {
    id: handoffPickerPopover
    objectName: "handoffModelPickerPopover"
    visible: root.canOpenPicker && root.pickerOpen
    anchors.left: parent.left
    anchors.right: parent.right
    anchors.bottom: barCol.top
    anchors.bottomMargin: Commons.Style.space(4)
    z: 50
    providers: root.eligibleProviders
    selectedInstanceId: root.effectiveTarget && root.effectiveTarget.instanceId ? String(root.effectiveTarget.instanceId) : ""
    selectedModel: root.effectiveTarget && root.effectiveTarget.model ? String(root.effectiveTarget.model) : ""
    selectedThinking: root.effectiveTarget && root.effectiveTarget.thinking ? String(root.effectiveTarget.thinking) : ""
    uiFont: root.uiFont
    onSelectionChanged: function(target) {
      root.targetSelected(target)
    }
  }

  // Compact Snooze dropdown menu anchored above the Snooze trigger (stacked layout, no subtitles)
  Rectangle {
    id: snoozeMenuPopover
    objectName: "handoffSnoozeMenu"
    visible: root.showSnoozeControl && root.snoozeMenuOpen
    z: 55
    width: Math.min(parent.width, Commons.Style.space(144))
    height: snoozeMenuCol.implicitHeight + Commons.Style.space(8)
    x: Math.max(0, Math.min(parent.width - width, reasonCluster.x + reasonCluster.width - width))
    anchors.bottom: barCol.top
    anchors.bottomMargin: Commons.Style.space(4)
    radius: Commons.Style.space(6)
    color: Commons.Color.background
    border.width: 1
    border.color: Commons.Util.alpha(Commons.Color.foreground, 0.22)

    Column {
      id: snoozeMenuCol
      anchors.left: parent.left
      anchors.right: parent.right
      anchors.verticalCenter: parent.verticalCenter
      anchors.leftMargin: Commons.Style.space(4)
      anchors.rightMargin: Commons.Style.space(4)
      spacing: 0

      Rectangle {
        id: snoozeRemindMeBtn
        objectName: "snoozeRemindMeBtn"
        width: parent.width
        height: Commons.Style.space(26)
        radius: Commons.Style.space(4)
        color: snoozeRemindMeMouse.containsMouse
          ? Commons.Util.alpha(Commons.Color.accent, 0.16)
          : "transparent"

        Row {
          anchors.left: parent.left
          anchors.leftMargin: Commons.Style.space(8)
          anchors.verticalCenter: parent.verticalCenter
          spacing: Commons.Style.space(6)

          Text {
            id: snoozeRemindBellIcon
            objectName: "snoozeRemindBellIcon"
            text: "\uf0f3"
            color: Commons.Color.accent
            font.family: root.uiFont
            font.pixelSize: Commons.Style.font.caption
            anchors.verticalCenter: parent.verticalCenter
          }

          Text {
            objectName: "snoozeRemindMeLabel"
            text: "Remind me"
            color: Commons.Color.foreground
            font.family: root.uiFont
            font.pixelSize: Commons.Style.font.caption
            font.bold: true
            anchors.verticalCenter: parent.verticalCenter
          }
        }

        MouseArea {
          id: snoozeRemindMeMouse
          objectName: "snoozeRemindMeMouse"
          anchors.fill: parent
          hoverEnabled: true
          enabled: !root.snoozePending
          cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
          onClicked: {
            root.snoozeMenuOpen = false
            root.remindMeRequested()
          }
        }
      }
    }
  }

  Column {
    id: barCol
    width: parent.width
    spacing: Commons.Style.space(4)

    // Row 1: Centred reason and optional reset countdown (+ Snooze for usage limits) between horizontal dividers
    Item {
      id: reasonDividerRow
      objectName: "handoffReasonDividerRow"
      width: parent.width
      height: Math.max(reasonTextItem.implicitHeight, snoozeBtn.visible ? snoozeBtn.height : 0)

      readonly property real minDividerWidth: Commons.Style.space(12)
      readonly property real dividerGap: Commons.Style.space(8)
      readonly property real snoozeReserve: root.showSnoozeControl
        ? (snoozeBtn.width + Commons.Style.space(6))
        : 0
      readonly property real maxReasonWidth: Math.max(
        Commons.Style.space(80),
        width - (minDividerWidth + dividerGap) * 2 - snoozeReserve
      )

      Row {
        id: reasonCluster
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.verticalCenter: parent.verticalCenter
        spacing: Commons.Style.space(6)

        Text {
          id: reasonTextItem
          objectName: "handoffReasonText"
          width: Math.min(implicitWidth, reasonDividerRow.maxReasonWidth)
          text: root.fullReasonLine
          color: root.reasonKind === "rate_limited" ? Commons.Color.urgent : Commons.Color.muted
          font.family: root.uiFont
          font.pixelSize: Commons.Style.font.caption
          font.bold: root.reasonKind === "rate_limited"
          horizontalAlignment: Text.AlignHCenter
          wrapMode: Text.Wrap
          anchors.verticalCenter: parent.verticalCenter
        }

        CompanionButton {
          id: snoozeBtn
          objectName: "handoffSnoozeBtn"
          mouseAreaObjectName: "handoffSnoozeMouse"
          visible: root.showSnoozeControl
          text: root.snoozeMenuOpen ? "Snooze ▴" : "Snooze ▾"
          busy: root.snoozePending
          busyText: "Snoozing..."
          variant: "subtle"
          active: root.snoozeMenuOpen
          compact: true
          buttonHeight: Commons.Style.space(20)
          horizontalPadding: Commons.Style.space(8)
          buttonRadius: Commons.Style.space(4)
          uiFont: root.uiFont
          anchors.verticalCenter: parent.verticalCenter
          onClicked: {
            root.pickerOpen = false
            root.snoozeMenuOpen = !root.snoozeMenuOpen
          }
        }
      }

      Rectangle {
        id: leftDivider
        objectName: "handoffLeftDivider"
        anchors.left: parent.left
        anchors.right: reasonCluster.left
        anchors.rightMargin: reasonDividerRow.dividerGap
        anchors.verticalCenter: reasonCluster.verticalCenter
        height: 1
        color: Commons.Util.alpha(Commons.Color.foreground, 0.16)
      }

      Rectangle {
        id: rightDivider
        objectName: "handoffRightDivider"
        anchors.left: reasonCluster.right
        anchors.leftMargin: reasonDividerRow.dividerGap
        anchors.right: parent.right
        anchors.verticalCenter: reasonCluster.verticalCenter
        height: 1
        color: Commons.Util.alpha(Commons.Color.foreground, 0.16)
      }
    }

    // Row 2A: Single Context handoff row when a ready destination is available
    Item {
      id: handoffRow
      objectName: "handoffRouteRow"
      visible: !root.isSnoozedRemind && !root.isBlocked && root.effectiveTarget !== null
      width: parent.width
      height: visible ? Commons.Style.space(22) : 0

      readonly property real itemGap: Commons.Style.space(4)
      readonly property real triggerPadX: Commons.Style.space(4)
      readonly property real fixedWidth:
        handoffGlyph.implicitWidth +
        handoffPrefixLabel.implicitWidth +
        sourceProviderIcon.width +
        arrowLabel.implicitWidth +
        destProviderIcon.width +
        chevronLabel.implicitWidth +
        (triggerPadX * 2) +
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

        Rectangle {
          id: destTrigger
          objectName: "handoffDestTrigger"
          height: Commons.Style.space(20)
          width: destTriggerRow.implicitWidth + (handoffRow.triggerPadX * 2)
          radius: Commons.Style.space(4)
          anchors.verticalCenter: parent.verticalCenter
          color: root.pickerOpen
            ? Commons.Util.alpha(Commons.Color.accent, 0.16)
            : (destTriggerMouse.containsMouse ? Commons.Util.alpha(Commons.Color.foreground, 0.08) : "transparent")

          Row {
            id: destTriggerRow
            anchors.centerIn: parent
            spacing: handoffRow.itemGap

            CompanionProviderIcon {
              id: destProviderIcon
              objectName: "handoffDestProviderIcon"
              providerId: root.destProviderId
              tintColor: root.targetInvalidated ? Commons.Color.urgent : Commons.Color.accent
              iconSize: Commons.Style.space(14)
              anchors.verticalCenter: parent.verticalCenter
            }

            Text {
              id: destModelText
              objectName: "handoffDestModelText"
              width: handoffRow.destModelWidth
              text: root.destModelLabel
              color: root.targetInvalidated ? Commons.Color.urgent : Commons.Color.foreground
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
              text: root.pickerOpen ? "▴" : "▾"
              color: root.pickerOpen ? Commons.Color.accent : Commons.Color.muted
              font.family: root.uiFont
              font.pixelSize: Commons.Style.font.caption
              anchors.verticalCenter: parent.verticalCenter
            }
          }

          MouseArea {
            id: destTriggerMouse
            objectName: "handoffDestTriggerMouse"
            anchors.fill: parent
            hoverEnabled: true
            enabled: root.canOpenPicker
            cursorShape: root.canOpenPicker ? Qt.PointingHandCursor : Qt.ArrowCursor
            onClicked: {
              if (root.canOpenPicker) {
                root.snoozeMenuOpen = false
                root.pickerOpen = !root.pickerOpen
              }
            }
          }
        }
      }
    }

    // Row 2B: Blocked state with Open Settings recovery action when no ready account exists
    Rectangle {
      id: blockedRow
      objectName: "handoffBlockedRow"
      visible: !root.isSnoozedRemind && root.isBlocked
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

    // Row 2C: Active Snooze (Remind me) state replacing the handoff row, with Undo control
    Rectangle {
      id: snoozedRow
      objectName: "handoffSnoozedRow"
      visible: root.isSnoozedRemind
      width: parent.width
      height: visible ? (Math.max(snoozedStatusText.implicitHeight, undoSnoozeBtn.height) + Commons.Style.space(8)) : 0
      radius: Commons.Style.space(4)
      color: Commons.Util.alpha(Commons.Color.accent, 0.10)
      border.width: 1
      border.color: Commons.Util.alpha(Commons.Color.accent, 0.30)

      Text {
        id: snoozedBellGlyph
        objectName: "snoozedBellGlyph"
        anchors.left: parent.left
        anchors.leftMargin: Commons.Style.space(8)
        anchors.verticalCenter: parent.verticalCenter
        text: "\uf0f3"
        color: Commons.Color.accent
        font.family: root.uiFont
        font.pixelSize: Commons.Style.font.caption
      }

      Text {
        id: snoozedStatusText
        objectName: "handoffSnoozedText"
        anchors.left: snoozedBellGlyph.right
        anchors.leftMargin: Commons.Style.space(6)
        anchors.right: undoSnoozeBtn.left
        anchors.rightMargin: Commons.Style.space(8)
        anchors.verticalCenter: parent.verticalCenter
        text: "Reminder set — we'll notify you when available"
        color: Commons.Color.foreground
        font.family: root.uiFont
        font.pixelSize: Commons.Style.font.caption
        wrapMode: Text.WordWrap
      }

      CompanionButton {
        id: undoSnoozeBtn
        objectName: "snoozeUndoBtn"
        mouseAreaObjectName: "snoozeUndoMouse"
        anchors.right: parent.right
        anchors.rightMargin: Commons.Style.space(6)
        anchors.verticalCenter: parent.verticalCenter
        text: "Undo"
        busy: root.cancelSnoozePending
        busyText: "Undoing..."
        variant: "subtle"
        compact: true
        buttonHeight: Commons.Style.space(22)
        horizontalPadding: Commons.Style.space(8)
        buttonRadius: Commons.Style.space(4)
        uiFont: root.uiFont
        onClicked: root.undoSnoozeRequested()
      }
    }
  }
}
