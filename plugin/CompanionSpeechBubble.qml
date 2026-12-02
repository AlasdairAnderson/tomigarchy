import QtQuick
import QtQuick.Controls
import qs.Commons as Commons
import "AvatarLoader.js" as Helpers
import "NotificationRouter.js" as Router

FocusScope {
  id: root

  property var bubble: null
  property var controller: null
  property string uiFont: Commons.Style.font.family

  signal bubbleClicked(string subjectId, string bubbleKey)
  signal dismissRequested(string bubbleKey)
  signal focusReleased()

  readonly property string tier: bubble && bubble.tier ? String(bubble.tier) : "completed"
  readonly property string bubbleKey: bubble && bubble.key ? String(bubble.key) : ""
  readonly property string subjectId: bubble && bubble.subjectId ? String(bubble.subjectId) : ""
  readonly property var choicesList: Helpers.toList(bubble && bubble.choices)
  readonly property bool hasDiscreteChoices: Router.hasDiscreteBubbleChoices(root.bubble)
  readonly property bool isUrgentTier: root.tier === "attention" || root.tier === "failed"
  readonly property color accentTone: root.isUrgentTier ? Commons.Color.urgent : Commons.Color.accent

  property int _localFocusedChoiceIndex: -1
  readonly property int focusedChoiceIndex: (root.controller && typeof root.controller.focusedBubbleKey === "string")
    ? (root.controller.focusedBubbleKey === root.bubbleKey ? root.controller.focusedChoiceIndex : -1)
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
    if (root.controller && typeof root.controller.setFocusedBubble === "function") {
      var targetIdx = (root.controller.focusedBubbleKey === root.bubbleKey && root.controller.focusedChoiceIndex >= 0)
        ? root.controller.focusedChoiceIndex
        : 0
      root.controller.setFocusedBubble(root.bubbleKey, targetIdx)
    } else {
      root._localFocusedChoiceIndex = 0
    }
    root.focus = true
    root.forceActiveFocus()
    return true
  }

  function clearChoiceFocus() {
    root._localFocusedChoiceIndex = -1
    if (root.controller && root.controller.focusedBubbleKey === root.bubbleKey && typeof root.controller.clearBubbleChoicesFocus === "function") {
      root.controller.clearBubbleChoicesFocus()
    }
    root.focus = false
  }

  function stepChoiceFocus(delta, event) {
    if (root.choicesList.length === 0) return
    if (root.controller && typeof root.controller.stepFocusedBubbleChoice === "function") {
      root.controller.stepFocusedBubbleChoice(delta, root.bubbleKey)
    } else {
      var cur = root._localFocusedChoiceIndex >= 0 ? root._localFocusedChoiceIndex : 0
      root._localFocusedChoiceIndex = (cur + delta + root.choicesList.length) % root.choicesList.length
    }
    if (event) event.accepted = true
  }

  function activateFocusedChoice(event) {
    var idx = root.focusedChoiceIndex
    if (idx >= 0 && idx < root.choicesList.length) {
      root.triggerChoice(root.choicesList[idx])
      if (event) event.accepted = true
    }
  }

  function releaseFocusOnEscape(event) {
    root.clearChoiceFocus()
    root.focusReleased()
    if (event) event.accepted = true
  }

  function choicePalette(style) {
    if (style === "accent") {
      return {
        bg: Commons.Color.accent,
        border: Commons.Color.accent,
        fg: Commons.Color.background
      }
    }
    if (style === "urgent") {
      return {
        bg: Commons.Util.alpha(Commons.Color.urgent, 0.22),
        border: Commons.Color.urgent,
        fg: Commons.Color.urgent
      }
    }
    return {
      bg: Commons.Util.alpha(Commons.Color.foreground, 0.1),
      border: Commons.Util.alpha(Commons.Color.foreground, 0.2),
      fg: Commons.Color.foreground
    }
  }

  function triggerChoice(choice) {
    if (!choice || !root.controller || !root.bubble) return
    if (choice.action === "approve") {
      if (typeof root.controller.approveSubject === "function") {
        root.controller.approveSubject(
          root.subjectId,
          root.bubble.requestId || "",
          root.bubble.turnId || "",
          choice.id
        )
      }
    } else if (choice.action === "answer") {
      if (typeof root.controller.answerSubject === "function") {
        root.controller.answerSubject(
          root.subjectId,
          root.bubble.requestId || "",
          root.bubble.turnId || "",
          choice.id,
          root.bubble.questionId || ""
        )
      }
    } else if (choice.action === "fork" || choice.action === "wait") {
      Helpers.dispatchRemediationChoice(
        root.controller,
        root.subjectId,
        root.bubble.requestId || "",
        choice,
        choice.id || ""
      )
    } else if (choice.action === "open_chat") {
      root.bubbleClicked(root.subjectId, root.bubbleKey)
    }
  }

  onActiveFocusChanged: {
    if (!activeFocus) {
      root._localFocusedChoiceIndex = -1
      if (root._destroying) return
      var keyAtBlur = root.bubbleKey
      Qt.callLater(function() {
        if (!root || root._destroying || root.activeFocus) return
        if (root.controller && root.controller.focusedBubbleKey === keyAtBlur && typeof root.controller.clearBubbleChoicesFocus === "function") {
          root.controller.clearBubbleChoicesFocus()
        }
      })
    } else if (root.choicesList.length > 0) {
      if (root.controller && typeof root.controller.setFocusedBubble === "function") {
        if (root.controller.focusedBubbleKey !== root.bubbleKey || root.controller.focusedChoiceIndex < 0) {
          root.controller.setFocusedBubble(root.bubbleKey, 0)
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
      : Commons.Util.alpha(root.accentTone, root.isUrgentTier ? 0.55 : 0.35)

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
      objectName: "speechBubbleClickArea_" + root.bubbleKey
      anchors.fill: parent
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
          text: root.bubble && root.bubble.title ? root.bubble.title : "Untitled Chat"
          color: Commons.Color.foreground
          font.family: root.uiFont
          font.pixelSize: Commons.Style.font.caption
          font.bold: true
          elide: Text.ElideRight
          maximumLineCount: 1
        }

        Rectangle {
          id: dismissBtn
          objectName: "speechBubbleDismiss_" + root.bubbleKey
          anchors.verticalCenter: parent.verticalCenter
          width: Commons.Style.space(18)
          height: Commons.Style.space(18)
          radius: Commons.Style.space(4)
          color: dismissMouse.containsMouse
            ? Commons.Util.alpha(Commons.Color.foreground, 0.14)
            : Commons.Util.alpha(Commons.Color.foreground, 0.0)

          Text {
            anchors.centerIn: parent
            text: "×"
            color: Commons.Color.muted
            font.family: root.uiFont
            font.pixelSize: Commons.Style.font.body
            font.bold: true
          }

          MouseArea {
            id: dismissMouse
            objectName: "speechBubbleDismissMouse_" + root.bubbleKey
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: root.dismissRequested(root.bubbleKey)
          }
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
          model: root.choicesList

          Rectangle {
            id: choiceBtn
            required property var modelData
            required property int index
            readonly property bool isFocusedChoice: root.isChoicesFocused && root.focusedChoiceIndex === index
            readonly property var palette: root.choicePalette(modelData ? modelData.style : "neutral")
            objectName: "speechBubbleChoice_" + root.bubbleKey + "_" + modelData.id

            height: Commons.Style.space(22)
            width: Math.min(parent.width, choiceLabel.implicitWidth + Commons.Style.space(12))
            radius: Commons.Style.space(4)
            color: palette.bg
            border.width: isFocusedChoice ? 2 : 1
            border.color: isFocusedChoice ? Commons.Color.foreground : palette.border

            Text {
              id: choiceLabel
              anchors.centerIn: parent
              width: Math.min(implicitWidth, parent.width - Commons.Style.space(8))
              text: choiceBtn.modelData ? choiceBtn.modelData.label : ""
              color: choiceBtn.palette.fg
              font.family: root.uiFont
              font.pixelSize: Commons.Style.font.caption
              font.bold: true
              elide: Text.ElideRight
              maximumLineCount: 1
            }

            MouseArea {
              objectName: "speechBubbleChoiceMouse_" + root.bubbleKey + "_" + choiceBtn.modelData.id
              anchors.fill: parent
              cursorShape: Qt.PointingHandCursor
              onClicked: root.triggerChoice(choiceBtn.modelData)
            }
          }
        }
      }
    }
  }
}
