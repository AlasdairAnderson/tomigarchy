import QtQuick
import QtQuick.Controls
import qs.Ui
import qs.Commons as Commons
import "AvatarLoader.js" as Helpers

FocusScope {
  id: root
  focus: true
  Keys.priority: Keys.BeforeItem
  property var controller: null
  property var subject: null
  property string subjectId: ""
  property bool detached: false
  property string uiFont: Commons.Style.font.family
  readonly property string monoFont: Commons.Style.font && Commons.Style.font.mono ? Commons.Style.font.mono : "monospace"
  readonly property var snapshot: controller ? controller.snapshot : null
  readonly property bool hasDiffCommand: controller ? Boolean(controller.hasDiffCommand) : false
  readonly property var detailsByKey: controller ? controller.detailsByKey : localDetailsByKey
  readonly property var expandedDetailKeys: controller ? controller.expandedDetailKeys : localExpandedDetailKeys
  readonly property string backButtonText: "← Back to Chats"
  signal backRequested()
  signal closeRequested()
  function triggerBack() { root.backRequested() }
  implicitHeight: Commons.Style.space(500)
  property string localSelectedChatId: ""
  property var localDraftsBySubjectId: ({})
  property var localDetailsByKey: ({})
  property var localExpandedDetailKeys: ({})
  property var focusedTextInputs: []
  readonly property bool anyTextInputFocused: root.focusedTextInputs.length > 0
  property string lastFocusedControl: ""
  property string _focusedAttentionRequestId: ""

  onEffectiveSelectedChatIdChanged: {
    root._focusedAttentionRequestId = ""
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

  component ArtifactChip: Rectangle {
    id: artifactChip
    property string subjectId: ""
    property string artifactPath: ""
    property bool compact: false
    objectName: "artifactOpenBtn"

    height: compact ? Commons.Style.space(18) : Commons.Style.space(20)
    width: Math.min(parent ? parent.width : Commons.Style.space(200), artifactChipTxt.implicitWidth + (compact ? Commons.Style.space(10) : Commons.Style.space(12)))
    radius: compact ? Commons.Style.space(3) : Commons.Style.space(4)
    color: Commons.Util.alpha(Commons.Color.accent, compact ? 0.12 : 0.14)
    border.width: 1
    border.color: Commons.Util.alpha(Commons.Color.accent, compact ? 0.3 : 0.35)

    Text {
      id: artifactChipTxt
      anchors.centerIn: parent
      width: Math.min(implicitWidth, parent.width - Commons.Style.space(8))
      text: "↗ " + artifactChip.artifactPath
      color: Commons.Color.accent
      font.family: root.uiFont
      font.pixelSize: Commons.Style.font.caption
      elide: Text.ElideMiddle
      maximumLineCount: 1
    }

    MouseArea {
      anchors.fill: parent
      cursorShape: Qt.PointingHandCursor
      onClicked: {
        if (artifactChip.artifactPath) {
          root.openArtifact(artifactChip.subjectId, artifactChip.artifactPath)
        }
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

      Rectangle {
        visible: codeBlock.showOpenDiffAction && root.hasDiffCommand
        height: Commons.Style.space(18)
        width: codeBlockDiffTxt.implicitWidth + Commons.Style.space(10)
        radius: Commons.Style.space(3)
        color: Commons.Util.alpha(Commons.Color.accent, 0.18)
        border.width: 1
        border.color: Commons.Color.accent

        Text {
          id: codeBlockDiffTxt
          anchors.centerIn: parent
          text: "Open diff"
          color: Commons.Color.accent
          font.family: root.uiFont
          font.pixelSize: Commons.Style.font.caption
          font.bold: true
        }

        MouseArea {
          anchors.fill: parent
          cursorShape: Qt.PointingHandCursor
          onClicked: root.openDiff(codeBlock.subjectId)
        }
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
    readonly property var artifactsList: Helpers.toList(detailData && detailData.artifacts)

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
    readonly property var choicesList: Helpers.toList(attnData && attnData.choices)
    property int focusedChoiceIndex: -1
    readonly property bool isChoicesFocused: attnCard.focusedChoiceIndex >= 0 && (choicesScope.activeFocus || choicesScope.focus)
    readonly property bool isInputFocused: attnAnswerInput.activeFocus || attnAnswerInput.focus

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
      if (attnCard.focusedChoiceIndex >= 0 && attnCard.focusedChoiceIndex < attnCard.choicesList.length) {
        var choice = attnCard.choicesList[attnCard.focusedChoiceIndex]
        if (choice && choice.id !== undefined) {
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

    function dispatchChoice(choiceId) {
      if (!attnCard.attnData || !root.controller) return
      if (attnCard.attnData.kind === "remediation") {
        var matched = null
        for (var i = 0; i < attnCard.choicesList.length; i++) {
          if (attnCard.choicesList[i] && attnCard.choicesList[i].id === choiceId) {
            matched = attnCard.choicesList[i]
            break
          }
        }
        Helpers.dispatchRemediationChoice(
          root.controller,
          root.effectiveSelectedChatId,
          attnCard.attnData.requestId || "",
          matched,
          choiceId
        )
        return
      }
      if (attnCard.attnData.kind === "answer") {
        if (typeof root.controller.answerSubject === "function") {
          root.controller.answerSubject(
            root.effectiveSelectedChatId,
            attnCard.attnData.requestId,
            attnCard.attnData.turnId || "",
            choiceId,
            attnCard.attnData.questionId || ""
          )
        }
      } else if (typeof root.controller.approveSubject === "function") {
        root.controller.approveSubject(
          root.effectiveSelectedChatId,
          attnCard.attnData.requestId,
          attnCard.attnData.turnId || "",
          choiceId
        )
      }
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
            var meta = Helpers.attentionKindMeta(attnCard.attnData ? attnCard.attnData.kind : "")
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

        Rectangle {
          id: attnInspectBtn
          objectName: "inspectAttentionBtn"
          visible: Boolean(
            (!attnCard.attnData || attnCard.attnData.kind !== "remediation") &&
            (attnCard.targetRequestId !== "" || attnCard.entryItemId !== "")
          )
          height: Commons.Style.space(20)
          width: attnInspectTxt.implicitWidth + Commons.Style.space(10)
          radius: Commons.Style.space(4)
          color: attnCard.expanded
            ? Commons.Util.alpha(Commons.Color.accent, 0.2)
            : Commons.Util.alpha(Commons.Color.foreground, 0.1)
          border.width: 1
          border.color: attnCard.expanded
            ? Commons.Color.accent
            : Commons.Util.alpha(Commons.Color.foreground, 0.2)

          Text {
            id: attnInspectTxt
            anchors.centerIn: parent
            text: attnCard.expanded ? "Hide details" : "Inspect"
            color: attnCard.expanded ? Commons.Color.accent : Commons.Color.foreground
            font.family: root.uiFont
            font.pixelSize: Commons.Style.font.caption
            font.bold: true
          }

          MouseArea {
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onClicked: root.toggleDetail(attnCard.detailTarget)
          }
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
            model: attnCard.choicesList

            Rectangle {
              id: attnChoiceBtn
              required property var modelData
              required property int index
              readonly property bool isFocusedChoice: attnCard.isChoicesFocused && attnCard.focusedChoiceIndex === index
              height: Commons.Style.space(24)
              width: attnChoiceTxt.implicitWidth + Commons.Style.space(14)
              radius: Commons.Style.space(4)
              color: attnChoiceBtn.modelData && attnChoiceBtn.modelData.style === "urgent"
                ? Commons.Util.alpha(Commons.Color.urgent, 0.25)
                : (attnChoiceBtn.modelData && attnChoiceBtn.modelData.style === "accent"
                  ? Commons.Color.accent
                  : Commons.Util.alpha(Commons.Color.foreground, 0.15))
              border.width: isFocusedChoice ? 2 : 1
              border.color: isFocusedChoice
                ? Commons.Color.foreground
                : (attnChoiceBtn.modelData && attnChoiceBtn.modelData.style === "urgent"
                  ? Commons.Color.urgent
                  : (attnChoiceBtn.modelData && attnChoiceBtn.modelData.style === "accent" ? Commons.Color.accent : Commons.Util.alpha(Commons.Color.foreground, 0.1)))

              Text {
                id: attnChoiceTxt
                anchors.centerIn: parent
                text: attnChoiceBtn.modelData ? attnChoiceBtn.modelData.label : ""
                color: attnChoiceBtn.modelData && attnChoiceBtn.modelData.style === "accent"
                  ? Commons.Color.background
                  : (attnChoiceBtn.modelData && attnChoiceBtn.modelData.style === "urgent" ? Commons.Color.urgent : Commons.Color.foreground)
                font.family: root.uiFont
                font.pixelSize: Commons.Style.font.caption
                font.bold: true
              }

              MouseArea {
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                onClicked: attnCard.dispatchChoice(attnChoiceBtn.modelData.id)
              }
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
          color: Commons.Util.alpha(Commons.Color.background, 0.6)
          border.width: 1
          border.color: Commons.Util.alpha(Commons.Color.foreground, 0.2)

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
            onActiveFocusChanged: root.setInputFocused(attnAnswerInput, activeFocus)
            onVisibleChanged: if (!visible) root.setInputFocused(attnAnswerInput, false)
            Component.onDestruction: root.setInputFocused(attnAnswerInput, false)

            function triggerAnswer() {
              if (attnAnswerInput.text.trim() !== "") {
                attnCard.dispatchChoice(attnAnswerInput.text.trim())
                attnAnswerInput.text = ""
              }
            }

            onAccepted: triggerAnswer()
          }
        }

        Rectangle {
          id: attnSubmitBtn
          height: Commons.Style.space(26)
          width: attnSubmitTxt.implicitWidth + Commons.Style.space(12)
          radius: Commons.Style.space(4)
          color: Commons.Color.accent

          Text {
            id: attnSubmitTxt
            anchors.centerIn: parent
            text: "Submit"
            color: Commons.Color.background
            font.family: root.uiFont
            font.pixelSize: Commons.Style.font.caption
            font.bold: true
          }

          MouseArea {
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onClicked: attnAnswerInput.triggerAnswer()
          }
        }
      }
    }
  }

  readonly property var activeChats: Helpers.getActiveChats(root.snapshot)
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
        out.push(att)
      }
    }
    return out
  }

  function openChat(subjectId) {
    if (root.controller && typeof root.controller.openChat === "function") {
      root.controller.openChat(subjectId)
    } else {
      root.localSelectedChatId = subjectId ? String(subjectId) : ""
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
    var nextId = Helpers.nextWrappedChatId(root.activeChats || [], root.effectiveSelectedChatId, delta)
    if (!nextId) return ""
    root.localSelectedChatId = nextId
    return nextId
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
    return typeof root.localDraftsBySubjectId[subjectId] === "string" ? root.localDraftsBySubjectId[subjectId] : ""
  }

  function setDraft(subjectId, text) {
    if (!subjectId) return
    if (root.controller && typeof root.controller.setDraft === "function") {
      root.controller.setDraft(subjectId, text)
      return
    }
    root.localDraftsBySubjectId = Helpers.withUpdatedDraft(root.localDraftsBySubjectId, subjectId, text)
  }

  function submitThread(workspace, prompt) {
    if (controller && typeof controller.startThread === "function") {
      controller.startThread(workspace, prompt)
    }
  }

  function submitPrompt(subjectId, text, deliveryMode) {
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

  function submitAcknowledge(subjectId) {
    if (controller && typeof controller.acknowledgeSubject === "function") {
      controller.acknowledgeSubject(subjectId)
    }
  }

  function isDetailExpanded(target) {
    if (!target || !target.subjectId) return false
    var map = root.expandedDetailKeys
    if (!map) return false
    var key = Helpers.detailCacheKey(target)
    return map[key] === true
  }

  function getDetailState(target) {
    if (!target || !target.subjectId) return { loading: false, error: "", detail: null }
    var map = root.detailsByKey
    var key = Helpers.detailCacheKey(target)
    return (map && map[key]) ? map[key] : { loading: false, error: "", detail: null }
  }

  function toggleDetail(target) {
    if (!target || !target.subjectId) return
    if (controller && typeof controller.toggleDetail === "function") {
      controller.toggleDetail(target)
      return
    }
    var key = Helpers.detailCacheKey(target)
    root.localExpandedDetailKeys = Helpers.withToggledKey(root.localExpandedDetailKeys, key)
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
    if (!root.activeFocus) return false
    var typing = root.anyTextInputFocused
    var hasAlt = (modifiers & Qt.AltModifier) !== 0
    var hasCtrl = (modifiers & Qt.ControlModifier) !== 0
    var hasShift = (modifiers & Qt.ShiftModifier) !== 0

    // Card-scoped modifier shortcuts cycle active chats even when focus is inside a composer
    if ((hasAlt && key === Qt.Key_Right) || (hasCtrl && !hasShift && key === Qt.Key_Tab)) {
      return root.cycleChat(1) !== ""
    }
    if ((hasAlt && key === Qt.Key_Left) || (hasCtrl && (key === Qt.Key_Backtab || (hasShift && key === Qt.Key_Tab)))) {
      return root.cycleChat(-1) !== ""
    }

    // Plain keys must never hijack cursor movement or character entry inside a TextInput
    if (!typing) {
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

  // ========================================================= SINGLE-CHAT VIEW
  Item {
    id: singleChatView
    anchors.fill: parent
    visible: root.effectiveSelectedChatId !== ""

    property bool hasStop: Boolean(root.selectedSubject && root.selectedSubject.capabilities && root.selectedSubject.capabilities.indexOf("stop") !== -1)
    property bool hasAck: Boolean(root.selectedSubject && root.selectedSubject.unreadOutcome && root.selectedSubject.unreadOutcome.unread === true)
    property bool hasPrompt: Boolean(root.selectedSubject && root.selectedSubject.capabilities && root.selectedSubject.capabilities.indexOf("prompt") !== -1)
    property bool isRunning: Boolean(root.selectedSubject && root.selectedSubject.execution === "running")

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
            Rectangle {
              id: backBtn
              objectName: "backToChatsButton"
              anchors.left: parent.left
              anchors.verticalCenter: parent.verticalCenter
              height: Commons.Style.space(24)
              width: backText.implicitWidth + Commons.Style.space(12)
              radius: Commons.Style.space(4)
              color: Commons.Util.alpha(Commons.Color.foreground, 0.1)
              border.width: 1
              border.color: Commons.Util.alpha(Commons.Color.foreground, 0.18)

              Text {
                id: backText
                anchors.centerIn: parent
                text: root.backButtonText
                color: Commons.Color.foreground
                font.family: root.uiFont
                font.pixelSize: Commons.Style.font.caption
                font.bold: true
              }

              MouseArea {
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                objectName: "backToChatsMouseArea"
                onClicked: root.goBack()
              }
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

              Rectangle {
                height: Commons.Style.space(22)
                width: Commons.Style.space(22)
                radius: Commons.Style.space(4)
                color: Commons.Util.alpha(Commons.Color.foreground, 0.08)
                border.width: 1
                border.color: Commons.Util.alpha(Commons.Color.foreground, 0.15)

                Text {
                  anchors.centerIn: parent
                  text: "‹"
                  color: Commons.Color.foreground
                  font.family: root.uiFont
                  font.pixelSize: Commons.Style.font.body
                  font.bold: true
                }

                MouseArea {
                  anchors.fill: parent
                  cursorShape: Qt.PointingHandCursor
                  onClicked: root.cycleChat(-1)
                }
              }

              Text {
                anchors.verticalCenter: parent.verticalCenter
                text: (root.activeChatIndex >= 0 ? (root.activeChatIndex + 1) : "-") + "/" + root.activeChats.length
                color: Commons.Color.muted
                font.family: root.uiFont
                font.pixelSize: Commons.Style.font.caption
              }

              Rectangle {
                height: Commons.Style.space(22)
                width: Commons.Style.space(22)
                radius: Commons.Style.space(4)
                color: Commons.Util.alpha(Commons.Color.foreground, 0.08)
                border.width: 1
                border.color: Commons.Util.alpha(Commons.Color.foreground, 0.15)

                Text {
                  anchors.centerIn: parent
                  text: "›"
                  color: Commons.Color.foreground
                  font.family: root.uiFont
                  font.pixelSize: Commons.Style.font.body
                  font.bold: true
                }

                MouseArea {
                  anchors.fill: parent
                  cursorShape: Qt.PointingHandCursor
                  onClicked: root.cycleChat(1)
                }
              }
            }

            // Open diff / Stop / Acknowledge quick controls
            Row {
              id: chatHeaderActions
              spacing: Commons.Style.space(4)
              anchors.verticalCenter: parent.verticalCenter

              Rectangle {
                id: openDiffHeaderBtn
                objectName: "openDiffHeaderBtn"
                visible: root.hasDiffCommand
                height: Commons.Style.space(22)
                width: chatDiffText.implicitWidth + Commons.Style.space(10)
                radius: Commons.Style.space(4)
                color: Commons.Util.alpha(Commons.Color.foreground, 0.1)
                border.width: 1
                border.color: Commons.Util.alpha(Commons.Color.foreground, 0.22)

                Text {
                  id: chatDiffText
                  anchors.centerIn: parent
                  text: "Open diff"
                  color: Commons.Color.foreground
                  font.family: root.uiFont
                  font.pixelSize: Commons.Style.font.caption
                  font.bold: true
                }

                MouseArea {
                  anchors.fill: parent
                  cursorShape: Qt.PointingHandCursor
                  onClicked: root.openDiff(root.effectiveSelectedChatId)
                }
              }

              Rectangle {
                visible: singleChatView.hasStop
                height: Commons.Style.space(22)
                width: chatStopText.implicitWidth + Commons.Style.space(10)
                radius: Commons.Style.space(4)
                color: Commons.Util.alpha(Commons.Color.urgent, 0.2)
                border.width: 1
                border.color: Commons.Color.urgent

                Text {
                  id: chatStopText
                  anchors.centerIn: parent
                  text: "Stop"
                  color: Commons.Color.urgent
                  font.family: root.uiFont
                  font.pixelSize: Commons.Style.font.caption
                  font.bold: true
                }

                MouseArea {
                  anchors.fill: parent
                  cursorShape: Qt.PointingHandCursor
                  onClicked: root.submitStop(root.effectiveSelectedChatId)
                }
              }

              Rectangle {
                visible: singleChatView.hasAck
                height: Commons.Style.space(22)
                width: chatAckText.implicitWidth + Commons.Style.space(10)
                radius: Commons.Style.space(4)
                color: Commons.Color.accent

                Text {
                  id: chatAckText
                  anchors.centerIn: parent
                  text: "Acknowledge"
                  color: Commons.Color.background
                  font.family: root.uiFont
                  font.pixelSize: Commons.Style.font.caption
                  font.bold: true
                }

                MouseArea {
                  anchors.fill: parent
                  cursorShape: Qt.PointingHandCursor
                  onClicked: root.submitAcknowledge(root.effectiveSelectedChatId)
                }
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

          // Full-width chat title and workspace label (actions live in chatHeaderActions above)
          CompanionSubjectHeader {
            width: parent.width
            subject: root.selectedSubject
            uiFont: root.uiFont
          }
        }
      }

      CompanionSubjectBadges {
        width: parent.width
        subject: root.selectedSubject
        showAttentionBadge: false
        showCoverageBadge: false
        uiFont: root.uiFont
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
        Rectangle {
          id: loadOlderBtn
          visible: Boolean(root.selectedHistoryState && root.selectedHistoryState.hasMore === true)
          width: parent.width
          height: Commons.Style.space(26)
          radius: Commons.Style.space(4)
          color: Commons.Util.alpha(Commons.Color.foreground, 0.08)
          border.width: 1
          border.color: Commons.Util.alpha(Commons.Color.foreground, 0.16)

          Text {
            anchors.centerIn: parent
            text: root.selectedHistoryState && root.selectedHistoryState.loadingOlder
              ? "Loading older..."
              : "Load older turns"
            color: Commons.Color.accent
            font.family: root.uiFont
            font.pixelSize: Commons.Style.font.caption
            font.bold: true
          }

          MouseArea {
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            enabled: !(root.selectedHistoryState && root.selectedHistoryState.loadingOlder)
            onClicked: root.loadOlder()
          }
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
            if (root.selectedHistoryState && root.selectedHistoryState.loading) return "Loading chat history..."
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
              readonly property var entryArtifacts: Helpers.toList(entryItem.modelData && entryItem.modelData.artifacts)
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

                  Rectangle {
                    id: toolInspectBtn
                    objectName: "inspectToolBtn"
                    visible: toolRow.canInspect
                    anchors.verticalCenter: parent.verticalCenter
                    height: Commons.Style.space(16)
                    width: toolInspectTxt.implicitWidth + Commons.Style.space(8)
                    radius: Commons.Style.space(3)
                    color: toolRow.expanded
                      ? Commons.Util.alpha(Commons.Color.accent, 0.2)
                      : Commons.Util.alpha(Commons.Color.foreground, 0.08)

                    Text {
                      id: toolInspectTxt
                      anchors.centerIn: parent
                      text: toolRow.expanded ? "Hide" : "Inspect"
                      color: toolRow.expanded ? Commons.Color.accent : Commons.Color.muted
                      font.family: root.uiFont
                      font.pixelSize: Commons.Style.font.caption
                      font.bold: true
                    }

                    MouseArea {
                      anchors.fill: parent
                      cursorShape: Qt.PointingHandCursor
                      onClicked: root.toggleDetail(toolRow.detailTarget)
                    }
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

    // Composer Footer (draft preserved in-memory across navigation & surfaces)
    Row {
      id: composerArea
      visible: singleChatView.hasPrompt
      anchors.left: parent.left
      anchors.right: parent.right
      anchors.bottom: parent.bottom
      spacing: Commons.Style.space(6)

      Rectangle {
        id: composerContainer
        width: parent.width - composerButtonsRow.width - Commons.Style.space(6)
        height: Commons.Style.space(28)
        radius: Commons.Style.space(4)
        color: Commons.Util.alpha(Commons.Color.background, 0.45)
        border.width: 1
        border.color: Commons.Util.alpha(Commons.Color.foreground, 0.18)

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
          onActiveFocusChanged: root.setInputFocused(chatPromptInput, activeFocus)
          onVisibleChanged: if (!visible) root.setInputFocused(chatPromptInput, false)
          Component.onDestruction: root.setInputFocused(chatPromptInput, false)

          onTextChanged: {
            if (!syncingDraft && root.effectiveSelectedChatId !== "") {
              root.setDraft(root.effectiveSelectedChatId, text)
            }
          }

          Text {
            text: singleChatView.isRunning ? "Steer (Enter) or Queue (Shift+Enter)..." : "Prompt..."
            color: Commons.Color.muted
            visible: !chatPromptInput.text && !chatPromptInput.activeFocus
            font.family: root.uiFont
            font.pixelSize: Commons.Style.font.caption
            anchors.verticalCenter: parent.verticalCenter
          }

          function submitMode(deliveryMode) {
            var trimmed = chatPromptInput.text.trim()
            if (trimmed !== "" && root.effectiveSelectedChatId !== "") {
              root.submitPrompt(root.effectiveSelectedChatId, trimmed, deliveryMode)
              syncingDraft = true
              chatPromptInput.text = ""
              syncingDraft = false
            }
          }

          Keys.onPressed: function(event) {
            if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
              var mode = singleChatView.isRunning ? ((event.modifiers & Qt.ShiftModifier) ? "queue" : "steer") : undefined
              chatPromptInput.submitMode(mode)
              event.accepted = true
            }
          }

          onAccepted: {
            chatPromptInput.submitMode(singleChatView.isRunning ? "steer" : undefined)
          }
        }
      }

      Row {
        id: composerButtonsRow
        spacing: Commons.Style.space(4)

        Repeater {
          model: singleChatView.isRunning
            ? [
                { label: "Steer ↵", mode: "steer", accent: true },
                { label: "Queue ⇧↵", mode: "queue", accent: false }
              ]
            : [
                { label: "Send", mode: "", accent: true }
              ]

          delegate: Rectangle {
            id: composerActionBtn
            required property var modelData
            height: Commons.Style.space(28)
            width: composerActionTxt.implicitWidth + Commons.Style.space(12)
            radius: Commons.Style.space(4)
            color: composerActionBtn.modelData.accent
              ? Commons.Util.alpha(Commons.Color.accent, 0.25)
              : Commons.Util.alpha(Commons.Color.foreground, 0.1)
            border.width: 1
            border.color: composerActionBtn.modelData.accent
              ? Commons.Color.accent
              : Commons.Util.alpha(Commons.Color.foreground, 0.25)

            Text {
              id: composerActionTxt
              anchors.centerIn: parent
              text: composerActionBtn.modelData.label
              color: composerActionBtn.modelData.accent ? Commons.Color.accent : Commons.Color.foreground
              font.family: root.uiFont
              font.pixelSize: Commons.Style.font.caption
              font.bold: true
            }

            MouseArea {
              anchors.fill: parent
              cursorShape: Qt.PointingHandCursor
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
      uiFont: root.uiFont
    }
  }
}
