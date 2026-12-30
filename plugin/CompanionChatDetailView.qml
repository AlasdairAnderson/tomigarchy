import QtQuick
import QtQuick.Controls
import qs.Ui
import qs.Commons as Commons
import "SessionState.js" as SessionState
import "ProviderHelpers.js" as ProviderHelpers

FocusScope {
  id: root
  focus: true
  Keys.priority: Keys.BeforeItem
  property var controller: null
  property var subject: null
  property string subjectId: ""
  property bool draftMode: false
  property var providersList: []
  property var workspaceContext: ({ entries: [], scratchDir: "" })
  property bool detached: false
  property string uiFont: Commons.Style.font.family
  readonly property bool newSessionInputFocused: newSessionView.primaryInputFocused
  readonly property bool pickerOpen: newSessionView.pickerOpen || contextHandoffBar.pickerOpen
  property var pendingHandoffBySubjectId: ({})
  function focusNewSessionInput() { return newSessionView.focusPrimaryInput() }
  readonly property string monoFont: Commons.Style.font && Commons.Style.font.mono ? Commons.Style.font.mono : "monospace"
  readonly property var snapshot: controller ? controller.snapshot : null
  readonly property bool hasDiffCommand: controller ? Boolean(controller.hasDiffCommand) : false
  readonly property var detailsByKey: controller && controller.detailsByKey ? controller.detailsByKey : ({})
  readonly property var expandedDetailKeys: controller && controller.expandedDetailKeys ? controller.expandedDetailKeys : ({})
  readonly property var pendingActionsMap: controller && controller.pendingActions ? controller.pendingActions : ({})
  readonly property var inlineErrorsMap: controller && controller.inlineErrors ? controller.inlineErrors : ({})
  readonly property string backButtonText: "← Back to Sessions"
  signal backRequested()
  signal closeRequested()
  signal openSettingsRequested()
  signal promoteRequested(var subject)
  function triggerBack() { root.backRequested() }
  implicitHeight: Commons.Style.space(500)
  property var focusedTextInputs: []
  readonly property bool anyTextInputFocused: root.focusedTextInputs.length > 0
  property string lastFocusedControl: ""
  property string _focusedAttentionRequestId: ""

  onEffectiveSelectedChatIdChanged: {
    root._focusedAttentionRequestId = ""
    contextHandoffBar.pickerOpen = false
  }

  function setPendingHandoffTarget(subjectId, target) {
    if (!subjectId) return
    var next = Object.assign({}, root.pendingHandoffBySubjectId)
    if (target && target.instanceId) {
      next[subjectId] = target
    } else {
      delete next[subjectId]
    }
    root.pendingHandoffBySubjectId = next
  }

  function clearPendingHandoffTarget(subjectId) {
    if (!subjectId || !root.pendingHandoffBySubjectId[subjectId]) return
    var next = Object.assign({}, root.pendingHandoffBySubjectId)
    delete next[subjectId]
    root.pendingHandoffBySubjectId = next
  }

  onSelectedHistoryStateChanged: {
    if (root._focusedAttentionRequestId === "" || root.effectiveSelectedChatId === "") {
      return
    }
    var targetReqId = root._focusedAttentionRequestId
    Qt.callLater(function() {
      if (root._focusedAttentionRequestId !== targetReqId || root.effectiveSelectedChatId === "" || root.anyTextInputFocused) {
        return
      }
      var liveCard = root.findLiveAttentionCard(targetReqId)
      if (!liveCard) {
        root._focusedAttentionRequestId = ""
        return
      }
      if (!liveCard.isChoicesFocused && !liveCard.isInputFocused && !liveCard.activeFocus) {
        root.focusResponseControl(targetReqId)
      }
    })
  }

  function setInputFocused(inputItem, active) {
    if (!inputItem) return
    var next = []
    for (var i = 0; i < root.focusedTextInputs.length; i++) {
      var candidate = root.focusedTextInputs[i]
      if (candidate && candidate !== inputItem && candidate.visible && candidate.activeFocus) {
        next.push(candidate)
      }
    }
    if (active && inputItem.visible && inputItem.activeFocus) {
      next.push(inputItem)
    }
    root.focusedTextInputs = next
  }

  component ArtifactChip: CompanionButton {
    id: artifactChip
    property string subjectId: ""
    property string artifactPath: ""
    objectName: "artifactOpenBtn"

    readonly property bool isOpening: Boolean(
      artifactChip.subjectId &&
      artifactChip.artifactPath &&
      SessionState.findPendingAction(root.pendingActionsMap, artifactChip.subjectId, "open-artifact:" + artifactChip.artifactPath)
    )

    text: "↗ " + artifactChip.artifactPath
    busy: artifactChip.isOpening
    busyText: "Opening..."
    variant: "subtle"
    active: true
    bold: false
    uiFont: root.uiFont
    elideMode: Text.ElideMiddle
    buttonHeight: compact ? Commons.Style.space(18) : Commons.Style.space(20)
    horizontalPadding: compact ? Commons.Style.space(10) : Commons.Style.space(12)
    buttonRadius: compact ? Commons.Style.space(3) : Commons.Style.space(4)
    width: Math.min(parent ? parent.width : Commons.Style.space(200), implicitWidth)
    scaleOnPress: true
    onClicked: {
      if (artifactChip.artifactPath) {
        root.openArtifact(artifactChip.subjectId, artifactChip.artifactPath)
      }
    }
  }

  component DetailCodeBlock: Column {
    id: codeBlock
    property string heading: ""
    property string content: ""
    property color textColor: Commons.Color.foreground
    property color boxColor: Commons.Util.alpha(Commons.Color.background, 0.55)
    property bool showOpenDiffAction: false
    property string subjectId: ""

    visible: Boolean(codeBlock.content)
    width: parent ? parent.width : 0
    spacing: Commons.Style.space(2)

    Row {
      width: parent.width
      spacing: Commons.Style.space(6)

      Text {
        text: codeBlock.heading
        color: Commons.Color.muted
        font.family: root.uiFont
        font.pixelSize: Commons.Style.font.caption
        font.bold: true
        anchors.verticalCenter: parent.verticalCenter
      }

      CompanionButton {
        visible: codeBlock.showOpenDiffAction && root.hasDiffCommand
        text: "Open diff"
        busy: Boolean(SessionState.findPendingAction(root.pendingActionsMap, codeBlock.subjectId, "open-diff"))
        busyText: "Opening..."
        variant: "subtle"
        active: true
        compact: true
        buttonHeight: Commons.Style.space(18)
        horizontalPadding: Commons.Style.space(10)
        buttonRadius: Commons.Style.space(3)
        uiFont: root.uiFont
        onClicked: root.openDiff(codeBlock.subjectId)
      }
    }

    Rectangle {
      width: parent.width
      implicitHeight: codeBlockTxt.implicitHeight + Commons.Style.space(8)
      radius: Commons.Style.space(4)
      color: codeBlock.boxColor

      Text {
        id: codeBlockTxt
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.margins: Commons.Style.space(4)
        text: codeBlock.content
        color: codeBlock.textColor
        font.family: root.monoFont
        font.pixelSize: Commons.Style.font.caption
        wrapMode: Text.WrapAnywhere
      }
    }
  }

  component InspectionDetailPanel: Rectangle {
    id: detailPanel
    property var detailState: null
    property string subjectId: ""
    property bool showOpenDiffAction: false
    readonly property var detailData: detailState && detailState.detail ? detailState.detail : null
    readonly property var artifactsList: SessionState.toList(detailData && detailData.artifacts)

    width: parent ? parent.width : 0
    implicitHeight: visible ? (detailCol.implicitHeight + Commons.Style.space(12)) : 0
    radius: Commons.Style.space(4)
    color: Commons.Util.alpha(Commons.Color.background, 0.55)
    border.width: 1
    border.color: Commons.Util.alpha(Commons.Color.foreground, 0.14)

    Column {
      id: detailCol
      anchors.left: parent.left
      anchors.right: parent.right
      anchors.top: parent.top
      anchors.margins: Commons.Style.space(6)
      spacing: Commons.Style.space(6)

      Text {
        visible: Boolean(detailPanel.detailState && detailPanel.detailState.loading === true && !detailPanel.detailData)
        text: "Loading details..."
        color: Commons.Color.muted
        font.family: root.uiFont
        font.pixelSize: Commons.Style.font.caption
      }

      Text {
        visible: Boolean(detailPanel.detailState && detailPanel.detailState.error && detailPanel.detailState.error !== "")
        width: parent.width
        text: detailPanel.detailState && detailPanel.detailState.error ? detailPanel.detailState.error : ""
        color: Commons.Color.urgent
        font.family: root.uiFont
        font.pixelSize: Commons.Style.font.caption
        wrapMode: Text.Wrap
      }

      Column {
        visible: Boolean(detailPanel.detailData && detailPanel.detailData.prompt)
        width: parent.width
        spacing: Commons.Style.space(2)

        Text {
          text: "PROMPT"
          color: Commons.Color.muted
          font.family: root.uiFont
          font.pixelSize: Commons.Style.font.caption
          font.bold: true
        }

        Text {
          width: parent.width
          text: detailPanel.detailData && detailPanel.detailData.prompt ? detailPanel.detailData.prompt : ""
          color: Commons.Color.foreground
          font.family: root.uiFont
          font.pixelSize: Commons.Style.font.caption
          wrapMode: Text.Wrap
        }
      }

      DetailCodeBlock {
        heading: "COMMAND"
        content: detailPanel.detailData && detailPanel.detailData.command ? detailPanel.detailData.command : ""
      }

      DetailCodeBlock {
        heading: "DIFF"
        content: detailPanel.detailData && detailPanel.detailData.diff ? detailPanel.detailData.diff : ""
        showOpenDiffAction: detailPanel.showOpenDiffAction
        subjectId: detailPanel.subjectId
      }

      DetailCodeBlock {
        heading: "OUTPUT"
        content: detailPanel.detailData && detailPanel.detailData.output ? detailPanel.detailData.output : ""
        textColor: Commons.Color.muted
        boxColor: Commons.Util.alpha(Commons.Color.background, 0.4)
      }

      Column {
        visible: detailPanel.artifactsList.length > 0
        width: parent.width
        spacing: Commons.Style.space(4)

        Text {
          text: "FILES"
          color: Commons.Color.muted
          font.family: root.uiFont
          font.pixelSize: Commons.Style.font.caption
          font.bold: true
        }

        Flow {
          width: parent.width
          spacing: Commons.Style.space(4)

          Repeater {
            model: detailPanel.artifactsList

            ArtifactChip {
              required property var modelData
              subjectId: detailPanel.subjectId
              artifactPath: modelData ? modelData.path : ""
            }
          }
        }
      }
    }
  }

  component InlineAttentionCard: Rectangle {
    id: attnCard
    property var attnData: null
    property string entryItemId: ""
    property string fallbackSummary: ""
    property bool showPromptWhenFallbackOnly: true
    readonly property bool isLive: Boolean(attnData && attnData.live === true)
    readonly property string targetRequestId: attnData && attnData.requestId ? String(attnData.requestId) : ""
    readonly property string targetTurnId: attnData && attnData.turnId ? String(attnData.turnId) : ""
    readonly property var detailTarget: ({
      subjectId: root.effectiveSelectedChatId,
      itemId: attnCard.entryItemId,
      requestId: attnCard.targetRequestId,
      turnId: attnCard.targetTurnId
    })
    readonly property bool expanded: root.isDetailExpanded(attnCard.detailTarget)
    readonly property var detailState: root.getDetailState(attnCard.detailTarget)
    readonly property var choicesList: SessionState.toList(attnData && attnData.choices)
    property int focusedChoiceIndex: -1
    readonly property bool isChoicesFocused: attnCard.focusedChoiceIndex >= 0 && (choicesScope.activeFocus || choicesScope.focus)
    readonly property bool isInputFocused: attnAnswerInput.activeFocus || attnAnswerInput.focus
    readonly property var pendingEntry: SessionState.findPendingAttentionAction(root.pendingActionsMap, root.effectiveSelectedChatId, attnCard.targetRequestId)
    readonly property bool isBusy: attnCard.pendingEntry !== null
    readonly property string busyLabel: attnCard.pendingEntry && attnCard.pendingEntry.label ? String(attnCard.pendingEntry.label) : ""
    readonly property string inlineErrorText: SessionState.findInlineError(root.inlineErrorsMap, root.effectiveSelectedChatId, attnCard.targetRequestId ? ("attention:" + attnCard.targetRequestId) : "")

    objectName: "inlineAttentionCard_" + attnCard.targetRequestId

    function focusResponseControl() {
      if (!attnCard.isLive) return ""
      if (attnCard.choicesList.length > 0) {
        attnCard.focusedChoiceIndex = 0
        choicesScope.focus = true
        choicesScope.forceActiveFocus()
        return "attention_choices"
      }
      if (attnCard.attnData && attnCard.attnData.kind === "answer") {
        attnAnswerInput.forceActiveFocus()
        return "attention_input"
      }
      return ""
    }

    function clearChoiceFocus() {
      attnCard.focusedChoiceIndex = -1
      choicesScope.focus = false
    }

    function stepChoiceFocus(delta, event) {
      if (attnCard.choicesList.length === 0) return
      var cur = attnCard.focusedChoiceIndex >= 0 ? attnCard.focusedChoiceIndex : 0
      attnCard.focusedChoiceIndex = (cur + delta + attnCard.choicesList.length) % attnCard.choicesList.length
      if (event) event.accepted = true
    }

    function activateFocusedChoice(event) {
      if (attnCard.isBusy) {
        if (event) event.accepted = true
        return
      }
      if (attnCard.focusedChoiceIndex >= 0 && attnCard.focusedChoiceIndex < attnCard.choicesList.length) {
        var choice = attnCard.choicesList[attnCard.focusedChoiceIndex]
        if (choice && choice.id !== undefined) {
          var focusedBtn = choicesRepeater.itemAt(attnCard.focusedChoiceIndex)
          if (focusedBtn && typeof focusedBtn.flashPressed === "function") {
            focusedBtn.flashPressed()
          }
          attnCard.dispatchChoice(choice.id)
          if (event) event.accepted = true
        }
      }
    }

    width: parent ? parent.width : 0
    implicitHeight: visible ? (attnCol.implicitHeight + Commons.Style.space(12)) : 0
    radius: Commons.Style.space(6)
    color: isLive
      ? Commons.Util.alpha(Commons.Color.urgent, 0.08)
      : Commons.Util.alpha(Commons.Color.foreground, 0.04)
    border.width: 1
    border.color: isLive
      ? Commons.Util.alpha(Commons.Color.urgent, 0.35)
      : Commons.Util.alpha(Commons.Color.foreground, 0.1)

    function dispatchChoice(choiceId, onResult) {
      if (attnCard.isBusy) return
      if (!attnCard.attnData || !root.controller) return
      var matched = null
      for (var i = 0; i < attnCard.choicesList.length; i++) {
        if (attnCard.choicesList[i] && attnCard.choicesList[i].id === choiceId) {
          matched = attnCard.choicesList[i]
          break
        }
      }
      SessionState.dispatchAttentionChoice(
        root.controller,
        root.effectiveSelectedChatId,
        attnCard.attnData,
        matched,
        choiceId,
        onResult
      )
    }

    Column {
      id: attnCol
      anchors.left: parent.left
      anchors.right: parent.right
      anchors.top: parent.top
      anchors.margins: Commons.Style.space(6)
      spacing: Commons.Style.space(6)

      Row {
        width: parent.width
        spacing: Commons.Style.space(6)

        Text {
          text: {
            var meta = SessionState.attentionKindMeta(attnCard.attnData ? attnCard.attnData.kind : "")
            return attnCard.isLive ? meta.liveTitle : meta.resolvedTitle
          }
          color: attnCard.isLive ? Commons.Color.urgent : Commons.Color.muted
          font.family: root.uiFont
          font.pixelSize: Commons.Style.font.caption
          font.bold: true
        }

        Text {
          visible: Boolean(attnCard.attnData && attnCard.attnData.operation)
          text: attnCard.attnData && attnCard.attnData.operation
            ? ("• " + attnCard.attnData.operation + (attnCard.attnData.resource ? (" on " + attnCard.attnData.resource) : ""))
            : ""
          color: Commons.Color.foreground
          font.family: root.uiFont
          font.pixelSize: Commons.Style.font.caption
          elide: Text.ElideRight
          width: Math.max(0, parent.width - Commons.Style.space(195))
          anchors.verticalCenter: parent.verticalCenter
        }

        CompanionButton {
          id: attnInspectBtn
          objectName: "inspectAttentionBtn"
          visible: Boolean(
            (!attnCard.attnData || attnCard.attnData.kind !== "remediation") &&
            (attnCard.targetRequestId !== "" || attnCard.entryItemId !== "")
          )
          text: attnCard.expanded ? "Hide details" : "Inspect"
          variant: "subtle"
          active: attnCard.expanded
          compact: true
          buttonHeight: Commons.Style.space(20)
          horizontalPadding: Commons.Style.space(10)
          buttonRadius: Commons.Style.space(4)
          uiFont: root.uiFont
          onClicked: root.toggleDetail(attnCard.detailTarget)
        }
      }

      Text {
        visible: attnCard.showPromptWhenFallbackOnly
          ? Boolean((attnCard.attnData && attnCard.attnData.prompt) || attnCard.fallbackSummary)
          : Boolean(attnCard.attnData && attnCard.attnData.prompt)
        width: parent.width
        text: (attnCard.attnData && attnCard.attnData.prompt) || attnCard.fallbackSummary || ""
        color: Commons.Color.foreground
        font.family: root.uiFont
        font.pixelSize: Commons.Style.font.caption
        wrapMode: Text.Wrap
      }

      CompanionRateLimitCountdown {
        objectName: "inlineAttentionRateLimitCountdown_" + attnCard.targetRequestId
        width: parent.width
        active: attnCard.isLive
        rateLimitResetAt: attnCard.attnData && attnCard.attnData.rateLimitResetAt ? attnCard.attnData.rateLimitResetAt : ""
        uiFont: root.uiFont
      }

      InspectionDetailPanel {
        visible: attnCard.expanded
        width: parent.width
        detailState: attnCard.detailState
        subjectId: root.effectiveSelectedChatId
        showOpenDiffAction: true
      }

      FocusScope {
        id: choicesScope
        objectName: "inlineAttentionChoicesScope_" + attnCard.targetRequestId
        visible: Boolean(attnCard.isLive && attnCard.choicesList.length > 0)
        width: parent.width
        implicitHeight: visible ? choicesFlow.implicitHeight : 0
        activeFocusOnTab: true

        onActiveFocusChanged: {
          if (!activeFocus) {
            attnCard.focusedChoiceIndex = -1
          } else if (attnCard.focusedChoiceIndex < 0 && attnCard.choicesList.length > 0) {
            attnCard.focusedChoiceIndex = 0
          }
        }

        Keys.onLeftPressed: function(event) { attnCard.stepChoiceFocus(-1, event) }
        Keys.onRightPressed: function(event) { attnCard.stepChoiceFocus(1, event) }
        Keys.onUpPressed: function(event) { attnCard.stepChoiceFocus(-1, event) }
        Keys.onDownPressed: function(event) { attnCard.stepChoiceFocus(1, event) }
        Keys.onReturnPressed: function(event) { attnCard.activateFocusedChoice(event) }
        Keys.onEnterPressed: function(event) { attnCard.activateFocusedChoice(event) }
        Keys.onSpacePressed: function(event) { attnCard.activateFocusedChoice(event) }
        Keys.onTabPressed: function(event) {
          if (attnCard.attnData && attnCard.attnData.kind === "answer") {
            attnCard.clearChoiceFocus()
            attnAnswerInput.forceActiveFocus()
            event.accepted = true
          }
        }

        Flow {
          id: choicesFlow
          width: parent.width
          spacing: Commons.Style.space(6)

          Repeater {
            id: choicesRepeater
            model: attnCard.choicesList

            CompanionChoiceButton {
              id: attnChoiceBtn
              required property var modelData
              required property int index
              objectName: "inlineAttentionChoiceBtn_" + (attnChoiceBtn.modelData ? attnChoiceBtn.modelData.id : "")
              mouseAreaObjectName: "inlineAttentionChoiceMouse_" + (attnChoiceBtn.modelData ? attnChoiceBtn.modelData.id : "")
              choiceData: attnChoiceBtn.modelData
              focused: attnCard.isChoicesFocused && attnCard.focusedChoiceIndex === index
              disabled: attnCard.isBusy
              busy: attnCard.isBusy && SessionState.isChoicePending(attnCard.pendingEntry, attnChoiceBtn.modelData ? attnChoiceBtn.modelData.id : "")
              busyText: attnCard.busyLabel
              uiFont: root.uiFont
              onClicked: attnCard.dispatchChoice(attnChoiceBtn.modelData.id)
            }
          }
        }
      }

      Row {
        visible: Boolean(attnCard.isLive && attnCard.attnData && attnCard.attnData.kind === "answer")
        width: parent.width
        spacing: Commons.Style.space(6)

        Rectangle {
          width: parent.width - attnSubmitBtn.width - Commons.Style.space(6)
          height: Commons.Style.space(26)
          radius: Commons.Style.space(4)
          opacity: attnCard.isBusy ? 0.65 : 1.0
          color: Commons.Util.alpha(Commons.Color.background, 0.6)
          border.width: attnAnswerInput.activeFocus ? 2 : 1
          border.color: attnAnswerInput.activeFocus
            ? Commons.Color.accent
            : Commons.Util.alpha(Commons.Color.foreground, 0.2)

          TextInput {
            id: attnAnswerInput
            objectName: "inlineAttentionAnswerInput_" + attnCard.targetRequestId
            anchors.fill: parent
            anchors.margins: Commons.Style.space(4)
            verticalAlignment: TextInput.AlignVCenter
            color: Commons.Color.foreground
            font.family: root.uiFont
            font.pixelSize: Commons.Style.font.caption
            clip: true
            focus: false
            enabled: !attnCard.isBusy
            onActiveFocusChanged: root.setInputFocused(attnAnswerInput, activeFocus)
            onVisibleChanged: if (!visible) root.setInputFocused(attnAnswerInput, false)
            Component.onDestruction: root.setInputFocused(attnAnswerInput, false)
            onTextEdited: {
              if (root.effectiveSelectedChatId && attnCard.targetRequestId && root.controller && typeof root.controller.clearInlineError === "function") {
                root.controller.clearInlineError(root.effectiveSelectedChatId, "attention:" + attnCard.targetRequestId)
              }
            }

            function triggerAnswer() {
              if (attnCard.isBusy) return
              var trimmed = attnAnswerInput.text.trim()
              if (trimmed !== "") {
                attnSubmitBtn.flashPressed()
                attnCard.dispatchChoice(trimmed, function(ok) {
                  if (ok) {
                    attnAnswerInput.text = ""
                  }
                })
              }
            }

            onAccepted: triggerAnswer()
          }
        }

        CompanionButton {
          id: attnSubmitBtn
          objectName: "inlineAttentionSubmitBtn_" + attnCard.targetRequestId
          text: "Submit"
          busy: attnCard.isBusy
          busyText: attnCard.busyLabel !== "" ? attnCard.busyLabel : "Sending answer..."
          variant: "accent"
          compact: true
          buttonHeight: Commons.Style.space(26)
          horizontalPadding: Commons.Style.space(12)
          buttonRadius: Commons.Style.space(4)
          uiFont: root.uiFont
          onClicked: attnAnswerInput.triggerAnswer()
        }
      }

      Text {
        objectName: "inlineAttentionBusyStatus_" + attnCard.targetRequestId
        visible: attnCard.isLive && attnCard.isBusy && attnCard.busyLabel !== ""
        width: parent.width
        text: attnCard.busyLabel
        color: Commons.Color.muted
        font.family: root.uiFont
        font.pixelSize: Commons.Style.font.caption
      }

      Rectangle {
        objectName: "inlineAttentionError_" + attnCard.targetRequestId
        visible: attnCard.isLive && attnCard.inlineErrorText !== ""
        width: parent.width
        implicitHeight: attnErrTxt.implicitHeight + Commons.Style.space(8)
        radius: Commons.Style.space(4)
        color: Commons.Util.alpha(Commons.Color.urgent, 0.14)
        border.width: 1
        border.color: Commons.Util.alpha(Commons.Color.urgent, 0.55)

        Text {
          id: attnErrTxt
          anchors.left: parent.left
          anchors.right: parent.right
          anchors.verticalCenter: parent.verticalCenter
          anchors.margins: Commons.Style.space(6)
          text: attnCard.inlineErrorText
          color: Commons.Color.urgent
          font.family: root.uiFont
          font.pixelSize: Commons.Style.font.caption
          wrapMode: Text.WordWrap
        }
      }
    }
  }

  readonly property var activeChats: SessionState.getActiveChats(root.snapshot)
  readonly property string effectiveSelectedChatId: root.subjectId || (root.subject ? root.subject.id : "")
  readonly property var selectedSubject: root.subject

  readonly property int activeChatIndex: {
    if (!root.effectiveSelectedChatId || !Array.isArray(root.activeChats)) return -1
    for (var i = 0; i < root.activeChats.length; i++) {
      if (root.activeChats[i] && root.activeChats[i].id === root.effectiveSelectedChatId) {
        return i
      }
    }
    return -1
  }

  readonly property var selectedHistoryState: {
    if (!root.effectiveSelectedChatId) {
      return { entries: [], nextCursor: null, hasMore: false, loading: false, loadingOlder: false, error: "" }
    }
    if (root.controller && root.controller.historyBySubjectId && root.controller.historyBySubjectId[root.effectiveSelectedChatId]) {
      return root.controller.historyBySubjectId[root.effectiveSelectedChatId]
    }
    return { entries: [], nextCursor: null, hasMore: false, loading: false, loadingOlder: false, error: "" }
  }

  readonly property var unrenderedLiveAttention: {
    if (!root.selectedSubject || !Array.isArray(root.selectedSubject.attention)) return []
    var renderedLiveIds = {}
    var entries = root.selectedHistoryState && Array.isArray(root.selectedHistoryState.entries)
      ? root.selectedHistoryState.entries
      : []
    for (var i = 0; i < entries.length; i++) {
      var e = entries[i]
      if (e && e.kind === "attention_request" && e.attention && e.attention.live === true && e.attention.requestId) {
        renderedLiveIds[e.attention.requestId] = true
      }
    }
    var out = []
    for (var j = 0; j < root.selectedSubject.attention.length; j++) {
      var att = root.selectedSubject.attention[j]
      if (att && att.live === true && (!att.requestId || !renderedLiveIds[att.requestId])) {
        // Avoid duplicate limit prompts when Context handoff is active for this chat
        if (singleChatView.handoffActive && att.kind === "remediation") continue
        out.push(att)
      }
    }
    return out
  }

  function openChat(subjectId) {
    if (root.controller && typeof root.controller.openChat === "function") {
      root.controller.openChat(subjectId)
    }
  }

  function goBack() { root.backRequested() }

  function findLiveAttentionCard(preferredRequestId) {
    var fallback = null
    // Prefer unrendered live attention cards (most recent at the end)
    for (var i = liveAttentionRepeater.count - 1; i >= 0; i--) {
      var liveItem = liveAttentionRepeater.itemAt(i)
      if (!liveItem || !liveItem.visible || !liveItem.isLive) continue
      if (preferredRequestId && liveItem.targetRequestId === preferredRequestId) {
        return liveItem
      }
      if (!fallback) fallback = liveItem
    }
    // Check live attention cards rendered inline inside history entries
    for (var j = historyRepeater.count - 1; j >= 0; j--) {
      var histItem = historyRepeater.itemAt(j)
      var attnCard = histItem ? histItem.attnHistoryCardRef : null
      if (!attnCard || !attnCard.visible || !attnCard.isLive) continue
      if (preferredRequestId && attnCard.targetRequestId === preferredRequestId) {
        return attnCard
      }
      if (!fallback) fallback = attnCard
    }
    return fallback
  }

  function focusResponseControl(preferredRequestId) {
    if (root.effectiveSelectedChatId === "") return ""
    var liveCard = root.findLiveAttentionCard(preferredRequestId || "")
    if (liveCard) {
      var focusedKind = liveCard.focusResponseControl()
      if (focusedKind !== "") {
        root._focusedAttentionRequestId = liveCard.targetRequestId || (preferredRequestId || "")
        root.lastFocusedControl = focusedKind
        return focusedKind
      }
    }
    root._focusedAttentionRequestId = ""
    if (composerArea.visible) {
      chatPromptInput.forceActiveFocus()
      root.lastFocusedControl = "prompt"
      return "prompt"
    }
    root.forceActiveFocus()
    root.lastFocusedControl = "card"
    return "card"
  }

  function cycleChat(delta) {
    if (root.controller && typeof root.controller.cycleActiveChat === "function") {
      return root.controller.cycleActiveChat(delta)
    }
    return ""
  }

  function loadOlder() {
    if (root.controller && typeof root.controller.loadOlderTurns === "function" && root.effectiveSelectedChatId) {
      root.controller.loadOlderTurns(root.effectiveSelectedChatId)
    }
  }

  function getDraft(subjectId) {
    if (!subjectId) return ""
    if (root.controller && typeof root.controller.getDraft === "function") {
      return root.controller.getDraft(subjectId)
    }
    return ""
  }

  function setDraft(subjectId, text) {
    if (!subjectId) return
    if (root.controller && typeof root.controller.setDraft === "function") {
      root.controller.setDraft(subjectId, text)
    }
  }

  function submitThread(workspace, prompt) {
    if (controller && typeof controller.startThread === "function") {
      controller.startThread(workspace, prompt)
    }
  }

  function submitPrompt(subjectId, text, deliveryMode) {
    if (singleChatView.snoozeActive) {
      return
    }
    if (singleChatView.handoffActive) {
      contextHandoffBar.pickerOpen = false
      if (singleChatView.handoffBlocked || !singleChatView.activeHandoffTarget) {
        return
      }
      var target = singleChatView.activeHandoffTarget
      if (controller && typeof controller.handoffSubject === "function") {
        controller.handoffSubject(subjectId, text, target, function(ok) {
          if (ok) {
            root.clearPendingHandoffTarget(subjectId)
          }
        })
      }
      return
    }
    if (singleChatView.composeViaResume) {
      if (controller && typeof controller.resumeSubject === "function") {
        controller.resumeSubject(subjectId, text)
      }
      return
    }
    if (controller && typeof controller.promptSubject === "function") {
      controller.promptSubject(subjectId, text, deliveryMode)
    } else {
      setDraft(subjectId, "")
    }
  }

  function submitStop(subjectId) {
    if (controller && typeof controller.stopSubject === "function") {
      controller.stopSubject(subjectId)
    }
  }

  function submitArchive(subjectId) {
    if (!subjectId || !controller || typeof controller.settleSubject !== "function") return
    controller.settleSubject(subjectId, function(ok) {
      if (ok) {
        root.goBack()
      }
    })
  }

  function submitRestore() {
    if (!controller || !root.selectedSubject || !root.selectedSubject.id) return
    if (typeof controller.restoreSubject === "function") {
      controller.restoreSubject(root.selectedSubject)
    }
  }

  function toggleArchiveRestore() {
    if (root.effectiveSelectedChatId === "") return false
    if (singleChatView.hasSettle) {
      root.submitArchive(root.effectiveSelectedChatId)
      return true
    }
    if (singleChatView.canRestore) {
      root.submitRestore()
      return true
    }
    return false
  }

  function isDetailExpanded(target) {
    if (!target || !target.subjectId) return false
    var map = root.expandedDetailKeys
    if (!map) return false
    var key = SessionState.detailCacheKey(target)
    return map[key] === true
  }

  function getDetailState(target) {
    if (!target || !target.subjectId) return { loading: false, error: "", detail: null }
    var map = root.detailsByKey
    var key = SessionState.detailCacheKey(target)
    return (map && map[key]) ? map[key] : { loading: false, error: "", detail: null }
  }

  function toggleDetail(target) {
    if (!target || !target.subjectId) return
    if (controller && typeof controller.toggleDetail === "function") {
      controller.toggleDetail(target)
    }
  }

  function openArtifact(subjectId, relativePath) {
    if (!subjectId || !relativePath) return
    if (controller && typeof controller.openArtifact === "function") {
      controller.openArtifact(subjectId, relativePath)
    }
  }

  function openDiff(subjectId) {
    if (!subjectId || !root.hasDiffCommand) return
    if (controller && typeof controller.openDiff === "function") {
      controller.openDiff(subjectId)
    }
  }

  function handleCardKey(key, modifiers) {
    if (root.draftMode) return false
    if (!root.activeFocus) return false
    var typing = root.anyTextInputFocused
    var hasAlt = (modifiers & Qt.AltModifier) !== 0
    var hasCtrl = (modifiers & Qt.ControlModifier) !== 0
    var hasShift = (modifiers & Qt.ShiftModifier) !== 0

    // Escape closes an open handoff picker or snooze menu even while the composer input has focus
    if (key === Qt.Key_Escape && (contextHandoffBar.pickerOpen || contextHandoffBar.snoozeMenuOpen)) {
      contextHandoffBar.pickerOpen = false
      contextHandoffBar.snoozeMenuOpen = false
      return true
    }

    // Card-scoped modifier shortcuts cycle active sessions or toggle Archive/Restore even while typing
    if (hasCtrl && hasShift && key === Qt.Key_A) {
      return root.toggleArchiveRestore()
    }
    if ((hasAlt && key === Qt.Key_Right) || (hasCtrl && !hasShift && key === Qt.Key_Tab)) {
      return root.cycleChat(1) !== ""
    }
    if ((hasAlt && key === Qt.Key_Left) || (hasCtrl && (key === Qt.Key_Backtab || (hasShift && key === Qt.Key_Tab)))) {
      return root.cycleChat(-1) !== ""
    }

    // Plain keys must never hijack cursor movement or character entry inside a TextInput
    if (!typing) {
      if (!hasCtrl && !hasAlt && !hasShift && key === Qt.Key_E) {
        return root.toggleArchiveRestore()
      }
      if (key === Qt.Key_BracketRight || key === Qt.Key_PageDown) {
        return root.cycleChat(1) !== ""
      }
      if (key === Qt.Key_BracketLeft || key === Qt.Key_PageUp) {
        return root.cycleChat(-1) !== ""
      }
      if (key === Qt.Key_Escape && detailChatActionMenu.open) {
        detailChatActionMenu.closeMenu()
        return true
      }
      if (key === Qt.Key_Escape && root.effectiveSelectedChatId !== "") {
        root.goBack()
        return true
      }
    }
    return false
  }

  Keys.onPressed: function(event) {
    if (root.handleCardKey(event.key, event.modifiers)) {
      event.accepted = true
    }
  }

  // ========================================================= NEW SESSION DRAFT VIEW
  CompanionNewSessionView {
    id: newSessionView
    anchors.fill: parent
    visible: root.draftMode && root.effectiveSelectedChatId === ""
    open: visible
    controller: root.controller
    providersList: root.providersList
    detached: root.detached
    uiFont: root.uiFont
    onBackRequested: root.backRequested()
    onCloseRequested: root.closeRequested()
    onOpenSettingsRequested: root.openSettingsRequested()
    onOpenWorkspaceSettingsRequested: function(workspaceId) {
      if (root.controller && typeof root.controller.openWorkspaceSettings === "function") {
        root.controller.openWorkspaceSettings(workspaceId)
      } else {
        root.openSettingsRequested()
      }
    }
  }

  // ========================================================= SINGLE-CHAT VIEW
  Item {
    id: singleChatView
    anchors.fill: parent
    visible: !root.draftMode && root.effectiveSelectedChatId !== ""

    property bool hasStop: SessionState.hasCapability(root.selectedSubject, "stop")
    property bool hasSettle: SessionState.hasCapability(root.selectedSubject, "settle")
    property bool hasResume: SessionState.hasCapability(root.selectedSubject, "resume")
    property bool canRestore: SessionState.canRestoreSubject(root.selectedSubject)
    property bool isHistoric: SessionState.isHistoricSession(root.selectedSubject)
    property bool hasPrompt: SessionState.hasCapability(root.selectedSubject, "prompt")
    property bool canCompose: hasPrompt || hasResume
    readonly property string defaultProviderInstanceId: root.snapshot && root.snapshot.settings && root.snapshot.settings.defaultProviderInstanceId
      ? String(root.snapshot.settings.defaultProviderInstanceId)
      : ""
    readonly property var handoffState: ProviderHelpers.resolveHandoffState(
      root.selectedSubject,
      root.providersList,
      singleChatView.defaultProviderInstanceId
    )
    readonly property var customHandoffTarget: root.effectiveSelectedChatId && root.pendingHandoffBySubjectId[root.effectiveSelectedChatId]
      ? root.pendingHandoffBySubjectId[root.effectiveSelectedChatId]
      : null
    readonly property var effectiveHandoffSelection: ProviderHelpers.resolveEffectiveHandoffTarget(
      singleChatView.handoffState,
      singleChatView.customHandoffTarget
    )
    readonly property var activeHandoffTarget: singleChatView.effectiveHandoffSelection
      ? singleChatView.effectiveHandoffSelection.target
      : null
    readonly property bool handoffTargetInvalidated: Boolean(
      singleChatView.effectiveHandoffSelection && singleChatView.effectiveHandoffSelection.isInvalidated === true
    )
    readonly property bool handoffActive: Boolean(singleChatView.handoffState && singleChatView.handoffState.active === true)
    readonly property var snoozeState: root.selectedSubject && root.selectedSubject.snooze
      ? root.selectedSubject.snooze
      : null
    readonly property bool isRemindSnooze: ProviderHelpers.isActiveRemindSnooze(
      singleChatView.snoozeState,
      singleChatView.handoffState
    )
    readonly property bool isAutoSendSnooze: ProviderHelpers.isActiveAutoSendSnooze(
      singleChatView.snoozeState,
      singleChatView.handoffState
    )
    readonly property bool snoozeActive: singleChatView.isRemindSnooze || singleChatView.isAutoSendSnooze
    readonly property var snoozePending: SessionState.findPendingAction(root.pendingActionsMap, root.effectiveSelectedChatId, "snooze")
    readonly property var cancelSnoozePending: SessionState.findPendingAction(root.pendingActionsMap, root.effectiveSelectedChatId, "cancel-snooze")
    onHandoffActiveChanged: {
      if (!singleChatView.handoffActive && root.effectiveSelectedChatId !== "") {
        root.clearPendingHandoffTarget(root.effectiveSelectedChatId)
      }
    }
    function hydrateSnoozeDraftIfNeeded() {
      if (
        root.effectiveSelectedChatId !== "" &&
        singleChatView.snoozeState &&
        singleChatView.snoozeState.hasDraft === true &&
        root.controller &&
        typeof root.controller.loadSnoozeDraft === "function"
      ) {
        root.controller.loadSnoozeDraft(
          root.effectiveSelectedChatId,
          singleChatView.snoozeState.id || ""
        )
      }
    }
    onSnoozeStateChanged: singleChatView.hydrateSnoozeDraftIfNeeded()
    Connections {
      target: root
      function onEffectiveSelectedChatIdChanged() {
        singleChatView.hydrateSnoozeDraftIfNeeded()
      }
    }
    Component.onCompleted: singleChatView.hydrateSnoozeDraftIfNeeded()

    property string _pendingSnoozeDraftSubjectId: ""
    property string _pendingSnoozeDraftText: ""
    function flushSnoozeDraftSync() {
      if (snoozeDraftSyncTimer.running) {
        snoozeDraftSyncTimer.stop()
      }
      if (
        singleChatView._pendingSnoozeDraftSubjectId !== "" &&
        root.controller &&
        typeof root.controller.updateSnoozeDraft === "function"
      ) {
        var sid = singleChatView._pendingSnoozeDraftSubjectId
        var txt = singleChatView._pendingSnoozeDraftText
        singleChatView._pendingSnoozeDraftSubjectId = ""
        root.controller.updateSnoozeDraft(sid, txt)
      }
    }
    Timer {
      id: snoozeDraftSyncTimer
      interval: 250
      repeat: false
      onTriggered: singleChatView.flushSnoozeDraftSync()
    }
    Component.onDestruction: singleChatView.flushSnoozeDraftSync()
    readonly property bool handoffBlocked: Boolean(singleChatView.handoffState && singleChatView.handoffState.blocked === true)
    readonly property bool composeViaResume: !hasPrompt && hasResume
    readonly property string composerActionKey: singleChatView.handoffActive
      ? "handoff"
      : (composeViaResume ? "resume" : "prompt")
    property bool isRunning: Boolean(root.selectedSubject && root.selectedSubject.execution === "running")
    readonly property var stopPending: SessionState.findPendingAction(root.pendingActionsMap, root.effectiveSelectedChatId, "stop")
    readonly property var settlePending: SessionState.findPendingAction(root.pendingActionsMap, root.effectiveSelectedChatId, "settle")
    readonly property var restorePending: SessionState.findPendingAction(root.pendingActionsMap, root.effectiveSelectedChatId, "unsettle")
      || SessionState.findPendingAction(root.pendingActionsMap, root.effectiveSelectedChatId, "resume")
    readonly property var diffPending: SessionState.findPendingAction(root.pendingActionsMap, root.effectiveSelectedChatId, "open-diff")
    readonly property var promptPending: SessionState.findPendingAction(root.pendingActionsMap, root.effectiveSelectedChatId, singleChatView.composerActionKey)
    readonly property string composerErrorText: SessionState.findInlineError(root.inlineErrorsMap, root.effectiveSelectedChatId, singleChatView.composerActionKey)
      || SessionState.findInlineError(root.inlineErrorsMap, root.effectiveSelectedChatId, "snooze")
      || SessionState.findInlineError(root.inlineErrorsMap, root.effectiveSelectedChatId, "cancel-snooze")

    Row {
      id: surfaceActions
      anchors.top: parent.top
      anchors.right: parent.right
      visible: root.detached
      height: visible ? implicitHeight : 0
      spacing: Commons.Style.space(6)
      CompanionSurfaceToggleButton { controller: root.controller; detached: root.detached; dockOnly: true; uiFont: root.uiFont }
      CompanionCloseButton { uiFont: root.uiFont; onCloseRequested: root.closeRequested() }
    }

    function openHeaderContextMenu() {
      if (root.selectedSubject) {
        var mapped = detailChatMenuBtn.mapToItem(singleChatView, 0, detailChatMenuBtn.height)
        detailChatActionMenu.openForSubject(root.selectedSubject, mapped ? mapped.y : Commons.Style.space(32))
      }
    }

    // Top Navigation & Actions Bar
    Column {
      id: chatHeader
      objectName: "detailChatHeader"
      anchors.top: surfaceActions.bottom
      anchors.topMargin: surfaceActions.visible ? Commons.Style.space(6) : 0
      anchors.left: parent.left
      anchors.right: parent.right
      spacing: Commons.Style.space(6)

      Item {
        width: parent.width
        height: chatHeaderStack.implicitHeight

        MouseArea {
          id: detailHeaderRightClickMouseArea
          objectName: "detailHeaderRightClickMouseArea"
          anchors.fill: parent
          acceptedButtons: Qt.RightButton
          onClicked: singleChatView.openHeaderContextMenu()
        }

        Column {
          id: chatHeaderStack
          width: parent.width
          spacing: Commons.Style.space(6)

          Item {
            id: chatHeaderRow
            width: parent.width
            implicitHeight: Math.max(backBtn.height, rightHeaderControls.implicitHeight)

            // Back button
            CompanionButton {
              id: backBtn
              objectName: "backToChatsButton"
              mouseAreaObjectName: "backToChatsMouseArea"
              anchors.left: parent.left
              anchors.verticalCenter: parent.verticalCenter
              text: root.backButtonText
              variant: "subtle"
              compact: true
              buttonHeight: Commons.Style.space(24)
              horizontalPadding: Commons.Style.space(12)
              buttonRadius: Commons.Style.space(4)
              uiFont: root.uiFont
              onClicked: root.goBack()
            }

            Row {
              id: rightHeaderControls
              anchors.right: parent.right
              anchors.verticalCenter: parent.verticalCenter
              spacing: Commons.Style.space(6)

            // Prev / Next active chat cycle controls
            Row {
              id: cycleGroup
              visible: root.activeChats.length > 0
              spacing: Commons.Style.space(4)
              anchors.verticalCenter: parent.verticalCenter

              CompanionButton {
                text: "‹"
                variant: "subtle"
                compact: true
                buttonHeight: Commons.Style.space(22)
                width: Commons.Style.space(22)
                horizontalPadding: 0
                buttonRadius: Commons.Style.space(4)
                fontPixelSize: Commons.Style.font.body
                uiFont: root.uiFont
                onClicked: root.cycleChat(-1)
              }

              Text {
                anchors.verticalCenter: parent.verticalCenter
                text: (root.activeChatIndex >= 0 ? (root.activeChatIndex + 1) : "-") + "/" + root.activeChats.length
                color: Commons.Color.muted
                font.family: root.uiFont
                font.pixelSize: Commons.Style.font.caption
              }

              CompanionButton {
                text: "›"
                variant: "subtle"
                compact: true
                buttonHeight: Commons.Style.space(22)
                width: Commons.Style.space(22)
                horizontalPadding: 0
                buttonRadius: Commons.Style.space(4)
                fontPixelSize: Commons.Style.font.body
                uiFont: root.uiFont
                onClicked: root.cycleChat(1)
              }
            }

            // Open diff / Stop quick controls
            Row {
              id: chatHeaderActions
              spacing: Commons.Style.space(4)
              anchors.verticalCenter: parent.verticalCenter

              CompanionButton {
                id: openDiffHeaderBtn
                objectName: "openDiffHeaderBtn"
                visible: root.hasDiffCommand
                text: "Open diff"
                busy: singleChatView.diffPending !== null
                busyText: "Opening..."
                variant: "subtle"
                compact: true
                buttonHeight: Commons.Style.space(22)
                horizontalPadding: Commons.Style.space(10)
                buttonRadius: Commons.Style.space(4)
                uiFont: root.uiFont
                onClicked: root.openDiff(root.effectiveSelectedChatId)
              }

              CompanionButton {
                id: archiveHeaderBtn
                objectName: "sessionDetailArchiveBtn"
                mouseAreaObjectName: "sessionDetailArchiveMouseArea"
                visible: singleChatView.hasSettle
                text: "Archive"
                busy: singleChatView.settlePending !== null
                busyText: "Archiving..."
                variant: "subtle"
                compact: true
                buttonHeight: Commons.Style.space(22)
                horizontalPadding: Commons.Style.space(10)
                buttonRadius: Commons.Style.space(4)
                uiFont: root.uiFont
                onClicked: root.submitArchive(root.effectiveSelectedChatId)
              }

              CompanionButton {
                id: restoreHeaderBtn
                objectName: "sessionDetailRestoreBtn"
                mouseAreaObjectName: "sessionDetailRestoreMouseArea"
                visible: singleChatView.isHistoric && singleChatView.canRestore
                text: "Restore"
                busy: singleChatView.restorePending !== null
                busyText: "Restoring..."
                variant: "accent"
                compact: true
                buttonHeight: Commons.Style.space(22)
                horizontalPadding: Commons.Style.space(10)
                buttonRadius: Commons.Style.space(4)
                uiFont: root.uiFont
                onClicked: root.submitRestore()
              }

              CompanionButton {
                id: stopHeaderBtn
                objectName: "chatDetailStopBtn"
                visible: singleChatView.hasStop
                text: "Stop"
                busy: singleChatView.stopPending !== null
                busyText: singleChatView.stopPending && singleChatView.stopPending.label ? singleChatView.stopPending.label : "Stopping..."
                variant: "urgent"
                compact: true
                buttonHeight: Commons.Style.space(22)
                horizontalPadding: Commons.Style.space(10)
                buttonRadius: Commons.Style.space(4)
                uiFont: root.uiFont
                onClicked: root.submitStop(root.effectiveSelectedChatId)
              }

              CompanionOverflowButton {
                id: detailChatMenuBtn
                objectName: "detailChatMenuButton"
                mouseAreaObjectName: "detailChatMenuMouseArea"
                uiFont: root.uiFont
                onClicked: singleChatView.openHeaderContextMenu()
              }
            }
            }
          }

          // Full-width chat title, workspace identity, provider/model metadata, and status
          CompanionSubjectHeader {
            width: parent.width
            subject: root.selectedSubject
            workspaceContext: root.workspaceContext
            providersList: root.providersList
            uiFont: root.uiFont
          }
        }
      }

      Rectangle {
        id: historicDetailBanner
        objectName: "historicSessionBanner"
        visible: singleChatView.isHistoric
        width: parent.width
        implicitHeight: visible ? (historicBannerTxt.implicitHeight + Commons.Style.space(12)) : 0
        radius: Commons.Style.space(4)
        color: Commons.Util.alpha(Commons.Color.foreground, 0.05)
        border.width: 1
        border.color: Commons.Util.alpha(Commons.Color.foreground, 0.14)

        Text {
          id: historicBannerTxt
          objectName: "historicSessionBannerText"
          anchors.left: parent.left
          anchors.right: parent.right
          anchors.verticalCenter: parent.verticalCenter
          anchors.margins: Commons.Style.space(6)
          text: root.selectedSubject && root.selectedSubject.scratchFolderState === "cleaned"
            ? (singleChatView.canRestore
                ? "Archived Scratch session — folder was cleaned up. Restoring creates an empty folder; previously deleted files are unavailable."
                : "Archived Scratch session — folder was cleaned up; previously deleted files are unavailable.")
            : (singleChatView.canRestore
                ? "Archived session — reply or press Ctrl+Shift+A to Restore to Active."
                : "Archived session — unavailable to restore.")
          color: Commons.Color.muted
          font.family: root.uiFont
          font.pixelSize: Commons.Style.font.caption
          wrapMode: Text.WordWrap
        }
      }

      Rectangle {
        id: scratchRecreatedBanner
        objectName: "scratchRecreatedBanner"
        visible: !singleChatView.isHistoric && Boolean(root.selectedSubject && root.selectedSubject.scratchFolderState === "recreated")
        width: parent.width
        implicitHeight: visible ? (scratchRecreatedBannerTxt.implicitHeight + Commons.Style.space(12)) : 0
        radius: Commons.Style.space(4)
        color: Commons.Util.alpha(Commons.Color.warning, 0.1)
        border.width: 1
        border.color: Commons.Util.alpha(Commons.Color.warning, 0.35)

        Text {
          id: scratchRecreatedBannerTxt
          objectName: "scratchRecreatedBannerText"
          anchors.left: parent.left
          anchors.right: parent.right
          anchors.verticalCenter: parent.verticalCenter
          anchors.margins: Commons.Style.space(6)
          text: "Empty Scratch folder recreated on resume — previously deleted files are unavailable. Conversation history is preserved."
          color: Commons.Color.foreground
          font.family: root.uiFont
          font.pixelSize: Commons.Style.font.caption
          wrapMode: Text.WordWrap
        }
      }

      Rectangle {
        width: parent.width
        height: 1
        color: Commons.Util.alpha(Commons.Color.foreground, 0.1)
      }
    }

    // Scrollable History + Inline Attention Area
    Flickable {
      id: historyFlickable
      anchors.top: chatHeader.bottom
      anchors.topMargin: Commons.Style.space(8)
      anchors.left: parent.left
      anchors.right: parent.right
      anchors.bottom: composerArea.visible ? composerArea.top : parent.bottom
      anchors.bottomMargin: composerArea.visible ? Commons.Style.space(8) : 0
      contentHeight: historyColumn.implicitHeight
      clip: true
      boundsBehavior: Flickable.StopAtBounds

      Column {
        id: historyColumn
        width: parent.width
        spacing: Commons.Style.space(8)

        // Load older turns button
        CompanionButton {
          id: loadOlderBtn
          visible: Boolean(root.selectedHistoryState && root.selectedHistoryState.hasMore === true)
          width: parent.width
          text: "Load older turns"
          busy: Boolean(root.selectedHistoryState && root.selectedHistoryState.loadingOlder)
          busyText: "Loading older..."
          variant: "subtle"
          active: true
          buttonHeight: Commons.Style.space(26)
          buttonRadius: Commons.Style.space(4)
          uiFont: root.uiFont
          onClicked: root.loadOlder()
        }

        // Loading / error / empty notices
        Text {
          visible: {
            var entries = root.selectedHistoryState && Array.isArray(root.selectedHistoryState.entries)
              ? root.selectedHistoryState.entries
              : []
            return entries.length === 0
          }
          width: parent.width
          wrapMode: Text.Wrap
          color: root.selectedHistoryState && root.selectedHistoryState.error
            ? Commons.Color.urgent
            : Commons.Color.muted
          font.family: root.uiFont
          font.pixelSize: Commons.Style.font.caption
          text: {
            if (root.selectedHistoryState && root.selectedHistoryState.loading) return "Loading session history..."
            if (root.selectedHistoryState && root.selectedHistoryState.error) return root.selectedHistoryState.error
            return "No messages yet."
          }
        }

        // History Entries
        Repeater {
          id: historyRepeater
          model: root.selectedHistoryState && Array.isArray(root.selectedHistoryState.entries)
            ? root.selectedHistoryState.entries
            : []

          Item {
            id: entryItem
            required property var modelData
            readonly property alias attnHistoryCardRef: attnHistoryBox
            width: parent.width
            implicitHeight: {
              if (modelData.kind === "tool_activity") return toolRow.implicitHeight
              if (modelData.kind === "attention_request") return attnHistoryBox.implicitHeight
              if (modelData.kind === "system_notice") return noticeBox.implicitHeight
              return msgBox.implicitHeight
            }

            // User / Assistant Markdown Message
            Rectangle {
              id: msgBox
              visible: entryItem.modelData.kind === "user_message" || entryItem.modelData.kind === "assistant_message"
              width: parent.width
              implicitHeight: visible ? (msgCol.implicitHeight + Commons.Style.space(12)) : 0
              radius: Commons.Style.space(6)
              color: entryItem.modelData.kind === "user_message"
                ? Commons.Util.alpha(Commons.Color.accent, 0.12)
                : Commons.Util.alpha(Commons.Color.foreground, 0.05)
              border.width: 1
              border.color: entryItem.modelData.kind === "user_message"
                ? Commons.Util.alpha(Commons.Color.accent, 0.28)
                : Commons.Util.alpha(Commons.Color.foreground, 0.1)

              Column {
                id: msgCol
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.margins: Commons.Style.space(6)
                spacing: Commons.Style.space(3)

                Text {
                  text: entryItem.modelData.kind === "user_message" ? "You" : "Tomigarchy"
                  color: entryItem.modelData.kind === "user_message" ? Commons.Color.accent : Commons.Color.muted
                  font.family: root.uiFont
                  font.pixelSize: Commons.Style.font.caption
                  font.bold: true
                }

                Text {
                  width: parent.width
                  textFormat: Text.MarkdownText
                  text: entryItem.modelData.markdown || entryItem.modelData.summary || ""
                  color: Commons.Color.foreground
                  font.family: root.uiFont
                  font.pixelSize: Commons.Style.font.body
                  wrapMode: Text.Wrap
                }
              }
            }

            // Collapsed 1-line Tool Activity Row (expandable on demand into memory)
            Column {
              id: toolRow
              visible: entryItem.modelData.kind === "tool_activity"
              width: parent.width
              spacing: Commons.Style.space(4)

              readonly property bool canInspect: Boolean(
                entryItem.modelData.hasDetail === true ||
                entryItem.modelData.toolType === "command" ||
                entryItem.modelData.toolType === "file_change"
              )
              readonly property var entryArtifacts: SessionState.toList(entryItem.modelData && entryItem.modelData.artifacts)
              readonly property var detailTarget: ({
                subjectId: root.effectiveSelectedChatId,
                itemId: entryItem.modelData.id || "",
                requestId: "",
                turnId: entryItem.modelData.turnId || ""
              })
              readonly property bool expanded: root.isDetailExpanded(toolRow.detailTarget)
              readonly property var detailState: root.getDetailState(toolRow.detailTarget)

              Rectangle {
                width: parent.width
                implicitHeight: Commons.Style.space(22)
                radius: Commons.Style.space(4)
                color: Commons.Util.alpha(Commons.Color.foreground, 0.04)

                Row {
                  anchors.fill: parent
                  anchors.leftMargin: Commons.Style.space(6)
                  anchors.rightMargin: Commons.Style.space(6)
                  spacing: Commons.Style.space(6)

                  Rectangle {
                    id: toolKindPill
                    anchors.verticalCenter: parent.verticalCenter
                    height: Commons.Style.space(16)
                    width: toolKindTxt.implicitWidth + Commons.Style.space(8)
                    radius: Commons.Style.space(3)
                    color: Commons.Util.alpha(Commons.Color.foreground, 0.1)

                    Text {
                      id: toolKindTxt
                      anchors.centerIn: parent
                      text: entryItem.modelData.toolType === "command"
                        ? "CMD"
                        : (entryItem.modelData.toolType === "file_change" ? "FILE" : "TOOL")
                      color: Commons.Color.muted
                      font.family: root.uiFont
                      font.pixelSize: Commons.Style.font.caption
                      font.bold: true
                    }
                  }

                  Text {
                    anchors.verticalCenter: parent.verticalCenter
                    width: Math.max(0, parent.width - toolKindPill.width - (toolInspectBtn.visible ? (toolInspectBtn.width + Commons.Style.space(6)) : 0) - Commons.Style.space(6))
                    text: entryItem.modelData.summary || ""
                    color: Commons.Color.muted
                    font.family: root.uiFont
                    font.pixelSize: Commons.Style.font.caption
                    maximumLineCount: 1
                    elide: Text.ElideRight
                    wrapMode: Text.NoWrap
                  }

                  CompanionButton {
                    id: toolInspectBtn
                    objectName: "inspectToolBtn"
                    visible: toolRow.canInspect
                    anchors.verticalCenter: parent.verticalCenter
                    text: toolRow.expanded ? "Hide" : "Inspect"
                    variant: "subtle"
                    active: toolRow.expanded
                    compact: true
                    buttonHeight: Commons.Style.space(16)
                    horizontalPadding: Commons.Style.space(8)
                    buttonRadius: Commons.Style.space(3)
                    uiFont: root.uiFont
                    onClicked: root.toggleDetail(toolRow.detailTarget)
                  }
                }
              }

              // Inline workspace artifact opener chips when not expanded
              Flow {
                visible: !toolRow.expanded && toolRow.entryArtifacts.length > 0
                width: parent.width
                spacing: Commons.Style.space(4)

                Repeater {
                  model: toolRow.entryArtifacts

                  ArtifactChip {
                    required property var modelData
                    subjectId: root.effectiveSelectedChatId
                    artifactPath: modelData ? modelData.path : ""
                    compact: true
                  }
                }
              }

              InspectionDetailPanel {
                visible: toolRow.expanded
                width: parent.width
                detailState: toolRow.detailState
                subjectId: root.effectiveSelectedChatId
                showOpenDiffAction: true
              }
            }

            // Inline Attention Request (Live or Resolved)
            InlineAttentionCard {
              id: attnHistoryBox
              visible: entryItem.modelData.kind === "attention_request"
              width: parent.width
              entryItemId: entryItem.modelData.id || ""
              attnData: entryItem.modelData.attention || null
              fallbackSummary: entryItem.modelData.summary || ""
              showPromptWhenFallbackOnly: true
            }

            // System Notice
            Rectangle {
              id: noticeBox
              visible: entryItem.modelData.kind === "system_notice"
              width: parent.width
              implicitHeight: visible ? (noticeTxt.implicitHeight + Commons.Style.space(8)) : 0
              radius: Commons.Style.space(4)
              color: Commons.Util.alpha(Commons.Color.foreground, 0.04)

              Text {
                id: noticeTxt
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.margins: Commons.Style.space(4)
                text: entryItem.modelData.markdown || entryItem.modelData.summary || ""
                color: Commons.Color.muted
                font.family: root.uiFont
                font.pixelSize: Commons.Style.font.caption
                wrapMode: Text.Wrap
              }
            }
          }
        }

        // Live attention items from snapshot not already in history entries
        Repeater {
          id: liveAttentionRepeater
          model: root.unrenderedLiveAttention

          InlineAttentionCard {
            id: liveAttnCard
            required property var modelData
            width: parent.width
            attnData: liveAttnCard.modelData
            fallbackSummary: ""
            showPromptWhenFallbackOnly: false
          }
        }
      }
    }

    // Click-outside dismiss scrim while the handoff picker or snooze menu popover is open
    MouseArea {
      id: handoffPickerDismissScrim
      objectName: "handoffPickerDismissScrim"
      visible: contextHandoffBar.pickerOpen || contextHandoffBar.snoozeMenuOpen
      anchors.fill: parent
      z: 15
      onClicked: {
        contextHandoffBar.pickerOpen = false
        contextHandoffBar.snoozeMenuOpen = false
      }
    }

    // Composer Footer (draft preserved in-memory across navigation & surfaces; cleared only on ok: true)
    Column {
      id: composerArea
      visible: singleChatView.canCompose
      anchors.left: parent.left
      anchors.right: parent.right
      anchors.bottom: parent.bottom
      z: 20
      spacing: Commons.Style.space(4)

      CompanionContextHandoffBar {
        id: contextHandoffBar
        width: parent.width
        handoffState: singleChatView.handoffState
        selectedTarget: singleChatView.activeHandoffTarget
        snoozeState: singleChatView.snoozeState
        draftText: chatPromptInput.text
        snoozePending: singleChatView.snoozePending !== null
        cancelSnoozePending: singleChatView.cancelSnoozePending !== null
        targetInvalidated: singleChatView.handoffTargetInvalidated
        uiFont: root.uiFont
        onOpenSettingsRequested: root.openSettingsRequested()
        onTargetSelected: function(target) {
          root.setPendingHandoffTarget(root.effectiveSelectedChatId, target)
          if (root.controller && typeof root.controller.clearInlineError === "function" && root.effectiveSelectedChatId !== "") {
            root.controller.clearInlineError(root.effectiveSelectedChatId, "handoff")
          }
        }
        onRemindMeRequested: {
          if (root.effectiveSelectedChatId !== "" && root.controller && typeof root.controller.snoozeSubject === "function") {
            root.controller.snoozeSubject(
              root.effectiveSelectedChatId,
              "remind",
              root.getDraft(root.effectiveSelectedChatId)
            )
          }
        }
        onAutoSendRequested: {
          var currentDraft = chatPromptInput.text
          if (
            root.effectiveSelectedChatId !== "" &&
            currentDraft.trim() !== "" &&
            root.controller &&
            typeof root.controller.snoozeSubject === "function"
          ) {
            root.controller.snoozeSubject(
              root.effectiveSelectedChatId,
              "auto_send",
              currentDraft
            )
          }
        }
        onCancelSnoozeRequested: {
          var wasAutoSend = singleChatView.isAutoSendSnooze
          if (singleChatView.isRemindSnooze) {
            singleChatView.flushSnoozeDraftSync()
          }
          if (root.effectiveSelectedChatId !== "" && root.controller && typeof root.controller.cancelSnooze === "function") {
            root.controller.cancelSnooze(root.effectiveSelectedChatId, function(ok) {
              if (ok && wasAutoSend && chatPromptInput.visible) {
                Qt.callLater(function() {
                  if (chatPromptInput.enabled) {
                    chatPromptInput.forceActiveFocus()
                  }
                })
              }
            })
          }
        }
      }

      Rectangle {
        id: composerInlineErrorBanner
        objectName: "composerInlineError"
        visible: singleChatView.composerErrorText !== ""
        width: parent.width
        implicitHeight: composerErrorLabel.implicitHeight + Commons.Style.space(8)
        radius: Commons.Style.space(4)
        color: Commons.Util.alpha(Commons.Color.urgent, 0.14)
        border.width: 1
        border.color: Commons.Util.alpha(Commons.Color.urgent, 0.55)

        Text {
          id: composerErrorLabel
          anchors.left: parent.left
          anchors.right: parent.right
          anchors.verticalCenter: parent.verticalCenter
          anchors.margins: Commons.Style.space(6)
          text: singleChatView.composerErrorText
          color: Commons.Color.urgent
          font.family: root.uiFont
          font.pixelSize: Commons.Style.font.caption
          wrapMode: Text.WordWrap
        }
      }

      Row {
        id: composerInputRow
        width: parent.width
        spacing: Commons.Style.space(6)

        Rectangle {
          id: composerContainer
          width: parent.width - composerButtonsRow.width - Commons.Style.space(6)
          height: Commons.Style.space(28)
          radius: Commons.Style.space(4)
          opacity: (singleChatView.promptPending !== null || singleChatView.isAutoSendSnooze) ? 0.65 : 1.0
          color: Commons.Util.alpha(Commons.Color.background, 0.45)
          border.width: chatPromptInput.activeFocus ? 2 : 1
          border.color: chatPromptInput.activeFocus
            ? Commons.Color.accent
            : Commons.Util.alpha(Commons.Color.foreground, 0.18)

          Behavior on border.color {
            ColorAnimation { duration: 100 }
          }

          TextInput {
            id: chatPromptInput
            objectName: "chatDetailPromptInput"
            anchors.fill: parent
            anchors.margins: Commons.Style.space(4)
            verticalAlignment: TextInput.AlignVCenter
            color: Commons.Color.foreground
            font.family: root.uiFont
            font.pixelSize: Commons.Style.font.caption
            clip: true
            enabled: singleChatView.promptPending === null && !singleChatView.isAutoSendSnooze

            property bool syncingDraft: false
            readonly property string savedDraft: root.getDraft(root.effectiveSelectedChatId)

            function syncFromController() {
              if (text === savedDraft) return
              syncingDraft = true
              text = savedDraft
              syncingDraft = false
            }

            onSavedDraftChanged: syncFromController()
            Component.onCompleted: syncFromController()
            onActiveFocusChanged: {
              root.setInputFocused(chatPromptInput, activeFocus)
              if (!activeFocus && singleChatView.isRemindSnooze) {
                singleChatView.flushSnoozeDraftSync()
              }
            }
            onVisibleChanged: if (!visible) root.setInputFocused(chatPromptInput, false)
            Component.onDestruction: root.setInputFocused(chatPromptInput, false)

            onTextChanged: {
              if (!syncingDraft && root.effectiveSelectedChatId !== "") {
                root.setDraft(root.effectiveSelectedChatId, text)
                if (singleChatView.isRemindSnooze) {
                  singleChatView._pendingSnoozeDraftSubjectId = root.effectiveSelectedChatId
                  singleChatView._pendingSnoozeDraftText = text
                  snoozeDraftSyncTimer.restart()
                }
                if (root.controller && typeof root.controller.clearInlineError === "function") {
                  root.controller.clearInlineError(root.effectiveSelectedChatId, singleChatView.composerActionKey)
                }
              }
            }

            Text {
              text: singleChatView.isAutoSendSnooze
                ? "Auto-send queued — cancel send to edit..."
                : (singleChatView.isRemindSnooze
                    ? "Draft saved — we'll remind you when ready..."
                    : (singleChatView.handoffActive
                        ? (singleChatView.handoffBlocked
                            ? "Draft saved — enable a ready account to continue..."
                            : "Message to continue on " + (singleChatView.activeHandoffTarget ? singleChatView.activeHandoffTarget.modelLabel : "ready account") + "...")
                        : (singleChatView.isRunning
                            ? "Steer (Enter) or Queue (Shift+Enter)..."
                            : (singleChatView.isHistoric ? "Reply to restore & continue..." : "Prompt..."))))
              color: Commons.Color.muted
              visible: !chatPromptInput.text && !chatPromptInput.activeFocus
              font.family: root.uiFont
              font.pixelSize: Commons.Style.font.caption
              elide: Text.ElideRight
              width: parent.width
              anchors.verticalCenter: parent.verticalCenter
            }

            function flashActionButton(deliveryMode) {
              var targetMode = deliveryMode || ""
              for (var i = 0; i < composerButtonsRepeater.count; i++) {
                var btn = composerButtonsRepeater.itemAt(i)
                if (btn && btn.actionMode === targetMode && typeof btn.flashPressed === "function") {
                  btn.flashPressed()
                  break
                }
              }
            }

            function submitMode(deliveryMode) {
              if (singleChatView.promptPending !== null) return
              if (singleChatView.snoozeActive) return
              if (singleChatView.handoffActive && singleChatView.handoffBlocked) return
              var trimmed = chatPromptInput.text.trim()
              if (trimmed !== "" && root.effectiveSelectedChatId !== "") {
                chatPromptInput.flashActionButton(singleChatView.handoffActive ? "" : (deliveryMode || ""))
                root.submitPrompt(root.effectiveSelectedChatId, trimmed, singleChatView.handoffActive ? undefined : deliveryMode)
                // Draft is preserved until controller clears it on ok: true.
              }
            }

            Keys.onPressed: function(event) {
              if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                var mode = (singleChatView.isRunning && !singleChatView.handoffActive) ? ((event.modifiers & Qt.ShiftModifier) ? "queue" : "steer") : undefined
                chatPromptInput.submitMode(mode)
                event.accepted = true
              }
            }

            onAccepted: {
              chatPromptInput.submitMode((singleChatView.isRunning && !singleChatView.handoffActive) ? "steer" : undefined)
            }
          }
        }

        Row {
          id: composerButtonsRow
          spacing: Commons.Style.space(4)

          Repeater {
            id: composerButtonsRepeater
            model: (singleChatView.isRunning && !singleChatView.handoffActive)
              ? [
                  { label: "Steer ↵", mode: "steer", accent: true, busyLabel: "Steering..." },
                  { label: "Queue ⇧↵", mode: "queue", accent: false, busyLabel: "Queueing..." }
                ]
              : [
                  { label: "Send", mode: "", accent: true, busyLabel: singleChatView.handoffActive ? "Continuing..." : "Sending..." }
                ]

            delegate: CompanionButton {
              id: composerActionBtn
              required property var modelData
              readonly property string actionMode: composerActionBtn.modelData.mode || ""
              readonly property bool isPendingThisMode: Boolean(
                singleChatView.promptPending &&
                (
                  (composerActionBtn.actionMode === "" && (!singleChatView.promptPending.meta || singleChatView.promptPending.meta.deliveryMode === "send")) ||
                  (singleChatView.promptPending.meta && singleChatView.promptPending.meta.deliveryMode === composerActionBtn.actionMode)
                )
              )
              objectName: "composerActionBtn_" + (composerActionBtn.actionMode || "send")
              mouseAreaObjectName: "composerActionMouse_" + (composerActionBtn.actionMode || "send")
              text: composerActionBtn.modelData.label
              busy: composerActionBtn.isPendingThisMode
              busyText: singleChatView.promptPending && singleChatView.promptPending.label
                ? singleChatView.promptPending.label
                : composerActionBtn.modelData.busyLabel
              disabled: (singleChatView.promptPending !== null && !composerActionBtn.isPendingThisMode)
                || singleChatView.snoozeActive
                || (singleChatView.handoffActive && singleChatView.handoffBlocked)
              variant: "subtle"
              active: Boolean(composerActionBtn.modelData.accent)
              compact: true
              buttonHeight: Commons.Style.space(28)
              horizontalPadding: Commons.Style.space(12)
              buttonRadius: Commons.Style.space(4)
              uiFont: root.uiFont
              onClicked: chatPromptInput.submitMode(composerActionBtn.modelData.mode || undefined)
            }
          }
        }
      }
    }

    CompanionChatActionMenu {
      id: detailChatActionMenu
      objectName: "detailChatActionMenu"
      anchors.fill: parent
      controller: root.controller
      providersList: root.snapshot && root.snapshot.engine && root.snapshot.engine.providers
        ? root.snapshot.engine.providers
        : []
      hasDiffCommand: root.hasDiffCommand
      engineConnected: !!(root.snapshot && root.snapshot.engine && root.snapshot.engine.connected)
      scratchWorkspaceDir: root.workspaceContext && root.workspaceContext.scratchDir
        ? root.workspaceContext.scratchDir
        : ""
      uiFont: root.uiFont
      onSettled: root.goBack()
      onPromoteRequested: function(subj) { root.promoteRequested(subj) }
    }
  }
}
