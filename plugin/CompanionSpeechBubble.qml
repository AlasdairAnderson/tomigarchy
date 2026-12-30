import QtQuick
import QtQuick.Controls
import qs.Commons as Commons
import "SessionState.js" as SessionState
import "NotificationRouter.js" as Router

FocusScope {
  id: root

  property var bubble: null
  property var store: null
  property var notifications: null
  property string uiFont: Commons.Style.font.family

  signal bubbleClicked(string subjectId, string bubbleKey)
  signal dismissRequested(string bubbleKey)
  signal focusReleased()

  readonly property string tier: bubble && bubble.tier ? String(bubble.tier) : "completed"
  readonly property string bubbleKey: bubble && bubble.key ? String(bubble.key) : ""
  readonly property string subjectId: bubble && bubble.subjectId ? String(bubble.subjectId) : ""
  readonly property string requestId: bubble && bubble.requestId ? String(bubble.requestId) : ""
  readonly property var pendingMap: root.store && root.store.pendingActions ? root.store.pendingActions : ({})
  readonly property var pendingEntry: SessionState.findPendingAttentionAction(root.pendingMap, root.subjectId, root.requestId)
  readonly property bool isBusy: root.pendingEntry !== null
  readonly property string busyLabel: root.pendingEntry && root.pendingEntry.label ? String(root.pendingEntry.label) : ""
  readonly property var choicesList: SessionState.toList(bubble && bubble.choices)
  readonly property bool hasDiscreteChoices: Router.hasDiscreteBubbleChoices(root.bubble)
  readonly property bool isUrgentTier: root.tier === "attention" || root.tier === "failed"
  readonly property color accentTone: root.isUrgentTier ? Commons.Color.urgent : Commons.Color.accent

  property int _localFocusedChoiceIndex: -1
  readonly property int focusedChoiceIndex: (root.notifications && typeof root.notifications.focusedBubbleKey === "string")
    ? (root.notifications.focusedBubbleKey === root.bubbleKey ? root.notifications.focusedChoiceIndex : -1)
    : root._localFocusedChoiceIndex
  readonly property bool isChoicesFocused: root.focusedChoiceIndex >= 0 && (root.activeFocus || root.focus)
  property bool fadingOut: false
  property bool _destroying: false

  Component.onDestruction: root._destroying = true

  objectName: "speechBubble_" + root.bubbleKey
  activeFocusOnTab: root.hasDiscreteChoices
  implicitHeight: bubbleCard.implicitHeight
  opacity: root.fadingOut ? 0.0 : 1.0

  Behavior on opacity {
    NumberAnimation { duration: 250; easing.type: Easing.OutQuad }
  }

  Timer {
    id: fadeOutTimer
    readonly property real expiresAt: root.bubble && typeof root.bubble.expiresAtMs === "number" ? root.bubble.expiresAtMs : 0
    interval: expiresAt > 0 ? Math.max(0, expiresAt - Date.now() - 250) : 0
    running: expiresAt > 0 && !root.fadingOut
    repeat: false
    onTriggered: root.fadingOut = true
  }

  onBubbleChanged: {
    root.fadingOut = false
    if (fadeOutTimer.expiresAt > 0) {
      fadeOutTimer.restart()
    }
  }

  function focusChoices() {
    if (!root.hasDiscreteChoices || root.choicesList.length === 0) return false
    if (root.notifications && typeof root.notifications.setFocusedBubble === "function") {
      var targetIdx = (root.notifications.focusedBubbleKey === root.bubbleKey && root.notifications.focusedChoiceIndex >= 0)
        ? root.notifications.focusedChoiceIndex
        : 0
      root.notifications.setFocusedBubble(root.bubbleKey, targetIdx)
    } else {
      root._localFocusedChoiceIndex = 0
    }
    root.focus = true
    root.forceActiveFocus()
    return true
  }

  function clearChoiceFocus() {
    root._localFocusedChoiceIndex = -1
    if (root.notifications && root.notifications.focusedBubbleKey === root.bubbleKey && typeof root.notifications.clearBubbleChoicesFocus === "function") {
      root.notifications.clearBubbleChoicesFocus()
    }
    root.focus = false
  }

  function stepChoiceFocus(delta, event) {
    if (root.choicesList.length === 0) return
    if (root.notifications && typeof root.notifications.stepFocusedBubbleChoice === "function") {
      root.notifications.stepFocusedBubbleChoice(delta, root.bubbleKey)
    } else {
      var cur = root._localFocusedChoiceIndex >= 0 ? root._localFocusedChoiceIndex : 0
      root._localFocusedChoiceIndex = (cur + delta + root.choicesList.length) % root.choicesList.length
    }
    if (event) event.accepted = true
  }

  function activateFocusedChoice(event) {
    var idx = root.focusedChoiceIndex
    if (idx >= 0 && idx < root.choicesList.length) {
      var targetChoice = root.choicesList[idx]
      if (root.isBusy && (!targetChoice || targetChoice.action !== "open_chat")) {
        if (event) event.accepted = true
        return
      }
      var focusedBtn = bubbleChoicesRepeater.itemAt(idx)
      if (focusedBtn && typeof focusedBtn.flashPressed === "function") {
        focusedBtn.flashPressed()
      }
      root.triggerChoice(targetChoice)
      if (event) event.accepted = true
    }
  }

  function releaseFocusOnEscape(event) {
    root.clearChoiceFocus()
    root.focusReleased()
    if (event) event.accepted = true
  }

  function triggerChoice(choice) {
    if (!choice || !root.bubble) return
    if (choice.action === "open_chat") {
      root.bubbleClicked(root.subjectId, root.bubbleKey)
      return
    }
    if (root.isBusy || !root.store) return
    if (choice.action === "approve") {
      if (typeof root.store.approveSubject === "function") {
        root.store.approveSubject(
          root.subjectId,
          root.bubble.requestId || "",
          root.bubble.turnId || "",
          choice.id
        )
      }
    } else if (choice.action === "answer") {
      if (typeof root.store.answerSubject === "function") {
        root.store.answerSubject(
          root.subjectId,
          root.bubble.requestId || "",
          root.bubble.turnId || "",
          choice.id,
          root.bubble.questionId || ""
        )
      }
    } else if (choice.action === "fork" || choice.action === "wait") {
      SessionState.dispatchRemediationChoice(
        root.store,
        root.subjectId,
        root.bubble.requestId || "",
        choice,
        choice.id || ""
      )
    }
  }

  onActiveFocusChanged: {
    if (!activeFocus) {
      root._localFocusedChoiceIndex = -1
      if (root._destroying) return
      var keyAtBlur = root.bubbleKey
      Qt.callLater(function() {
        if (!root || root._destroying || root.activeFocus) return
        if (root.notifications && root.notifications.focusedBubbleKey === keyAtBlur && typeof root.notifications.clearBubbleChoicesFocus === "function") {
          root.notifications.clearBubbleChoicesFocus()
        }
      })
    } else if (root.choicesList.length > 0) {
      if (root.notifications && typeof root.notifications.setFocusedBubble === "function") {
        if (root.notifications.focusedBubbleKey !== root.bubbleKey || root.notifications.focusedChoiceIndex < 0) {
          root.notifications.setFocusedBubble(root.bubbleKey, 0)
        }
      } else if (root._localFocusedChoiceIndex < 0) {
        root._localFocusedChoiceIndex = 0
      }
    }
  }

  Keys.onLeftPressed: function(event) { root.stepChoiceFocus(-1, event) }
  Keys.onRightPressed: function(event) { root.stepChoiceFocus(1, event) }
  Keys.onUpPressed: function(event) { root.stepChoiceFocus(-1, event) }
  Keys.onDownPressed: function(event) { root.stepChoiceFocus(1, event) }
  Keys.onReturnPressed: function(event) { root.activateFocusedChoice(event) }
  Keys.onEnterPressed: function(event) { root.activateFocusedChoice(event) }
  Keys.onSpacePressed: function(event) { root.activateFocusedChoice(event) }
  Keys.onEscapePressed: function(event) { root.releaseFocusOnEscape(event) }

  Rectangle {
    id: bubbleCard
    width: root.width
    implicitHeight: bubbleContent.implicitHeight + Commons.Style.space(14)
    radius: Commons.Style.cornerRadius > 0 ? Commons.Style.cornerRadius : Commons.Style.space(8)
    color: Commons.Color.popups ? Commons.Color.popups.background : Commons.Color.background
    border.width: root.isChoicesFocused ? 2 : 1
    border.color: root.isChoicesFocused
      ? root.accentTone
      : (bubbleBodyMouse.containsMouse
        ? Commons.Util.alpha(root.accentTone, 0.8)
        : Commons.Util.alpha(root.accentTone, root.isUrgentTier ? 0.55 : 0.35))

    Behavior on border.color {
      ColorAnimation { duration: 100 }
    }

    // Left urgency accent stripe
    Rectangle {
      anchors.left: parent.left
      anchors.top: parent.top
      anchors.bottom: parent.bottom
      anchors.margins: 1
      width: Commons.Style.space(3)
      radius: Commons.Style.space(2)
      color: root.accentTone
    }

    // Clicking anywhere on the bubble body opens the card directly to that chat
    MouseArea {
      id: bubbleBodyMouse
      objectName: "speechBubbleClickArea_" + root.bubbleKey
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      onClicked: root.bubbleClicked(root.subjectId, root.bubbleKey)
    }

    Column {
      id: bubbleContent
      anchors.left: parent.left
      anchors.right: parent.right
      anchors.top: parent.top
      anchors.leftMargin: Commons.Style.space(10)
      anchors.rightMargin: Commons.Style.space(8)
      anchors.topMargin: Commons.Style.space(7)
      spacing: Commons.Style.space(4)

      Row {
        id: headerRow
        width: parent.width
        spacing: Commons.Style.space(6)

        Rectangle {
          id: tierDot
          anchors.verticalCenter: parent.verticalCenter
          width: Commons.Style.space(6)
          height: Commons.Style.space(6)
          radius: width / 2
          color: root.accentTone
        }

        Text {
          objectName: "speechBubbleTitle_" + root.bubbleKey
          width: Math.max(0, headerRow.width - tierDot.width - dismissBtn.width - headerRow.spacing * 2)
          anchors.verticalCenter: parent.verticalCenter
          text: root.bubble && root.bubble.title ? root.bubble.title : "Untitled Session"
          color: Commons.Color.foreground
          font.family: root.uiFont
          font.pixelSize: Commons.Style.font.caption
          font.bold: true
          elide: Text.ElideRight
          maximumLineCount: 1
        }

        CompanionButton {
          id: dismissBtn
          objectName: "speechBubbleDismiss_" + root.bubbleKey
          mouseAreaObjectName: "speechBubbleDismissMouse_" + root.bubbleKey
          anchors.verticalCenter: parent.verticalCenter
          text: "×"
          variant: "ghost"
          compact: true
          buttonHeight: Commons.Style.space(18)
          width: Commons.Style.space(18)
          horizontalPadding: 0
          buttonRadius: Commons.Style.space(4)
          fontPixelSize: Commons.Style.font.body
          uiFont: root.uiFont
          onClicked: root.dismissRequested(root.bubbleKey)
        }
      }

      Text {
        objectName: "speechBubbleSummary_" + root.bubbleKey
        width: parent.width
        text: root.bubble && root.bubble.summary ? root.bubble.summary : ""
        color: Commons.Color.muted
        font.family: root.uiFont
        font.pixelSize: Commons.Style.font.caption
        elide: Text.ElideRight
        maximumLineCount: 1
      }

      Flow {
        id: choicesFlow
        visible: root.choicesList.length > 0
        width: parent.width
        spacing: Commons.Style.space(5)

        Repeater {
          id: bubbleChoicesRepeater
          model: root.choicesList

          CompanionChoiceButton {
            id: choiceBtn
            required property var modelData
            required property int index
            readonly property bool isFocusedChoice: root.isChoicesFocused && root.focusedChoiceIndex === index
            readonly property bool isTriggeredChoice: root.isBusy && SessionState.isChoicePending(root.pendingEntry, choiceBtn.modelData ? choiceBtn.modelData.id : "")
            objectName: "speechBubbleChoice_" + root.bubbleKey + "_" + modelData.id
            mouseAreaObjectName: "speechBubbleChoiceMouse_" + root.bubbleKey + "_" + choiceBtn.modelData.id
            choiceData: choiceBtn.modelData
            focused: choiceBtn.isFocusedChoice
            disabled: root.isBusy && !choiceBtn.isTriggeredChoice && !(choiceBtn.modelData && choiceBtn.modelData.action === "open_chat")
            busy: choiceBtn.isTriggeredChoice
            busyText: root.busyLabel
            elideMode: Text.ElideRight
            buttonHeight: Commons.Style.space(22)
            horizontalPadding: Commons.Style.space(12)
            width: Math.min(parent.width, implicitWidth)
            uiFont: root.uiFont
            onClicked: root.triggerChoice(choiceBtn.modelData)
          }
        }
      }
    }
  }
}
