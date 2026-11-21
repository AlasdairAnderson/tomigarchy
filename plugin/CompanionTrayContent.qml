import QtQuick
import QtQuick.Controls
import qs.Ui
import qs.Commons as Commons
import qs.Commons
import "AvatarLoader.js" as Loader

FocusScope {
  id: root
  focus: true
  Keys.priority: Keys.BeforeItem

  property var controller: null
  signal closeRequested()

  // Writable so standalone fixtures can inject a snapshot without a controller
  property var snapshot: controller ? controller.snapshot : null
  readonly property string companionState: controller ? controller.companionState : Loader.resolveCompanionState(root.snapshot)
  readonly property string companionSummary: controller ? controller.companionSummary : Loader.statusSummary(root.snapshot)
  readonly property var activeAvatarManifest: controller ? controller.activeAvatarManifest : null
  readonly property var availablePacks: controller ? controller.availablePacks : []
  readonly property string selectedAvatarId: controller ? controller.selectedAvatarId : ""
  readonly property bool detached: controller ? controller.detached : false
  readonly property string uiFont: controller && controller.bar ? controller.bar.fontFamily : Style.font.family
  readonly property string monoFont: Style.font && Style.font.mono ? Style.font.mono : "monospace"
  readonly property bool hasDiffCommand: controller ? Boolean(controller.hasDiffCommand) : Loader.hasConfiguredDiffCommand(null, root.snapshot)
  readonly property var detailsByKey: controller ? controller.detailsByKey : localDetailsByKey
  readonly property var expandedDetailKeys: controller ? controller.expandedDetailKeys : localExpandedDetailKeys

  property string localSelectedChatId: ""
  property var localDraftsBySubjectId: ({})
  property var localDetailsByKey: ({})
  property var localExpandedDetailKeys: ({})
  property bool newThreadDrawerOpen: false
  property var focusedTextInputs: []
  readonly property bool anyTextInputFocused: root.focusedTextInputs.length > 0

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

  component InspectionDetailPanel: Rectangle {
    id: detailPanel
    property var detailState: null
    property string subjectId: ""
    property bool showOpenDiffAction: false
    readonly property var detailData: detailState && detailState.detail ? detailState.detail : null
    readonly property var artifactsList: detailData && Array.isArray(detailData.artifacts) ? detailData.artifacts : []

    width: parent ? parent.width : 0
    implicitHeight: visible ? (detailCol.implicitHeight + Style.space(12)) : 0
    radius: Style.space(4)
    color: Qt.rgba(Commons.Color.background.r, Commons.Color.background.g, Commons.Color.background.b, 0.55)
    border.width: 1
    border.color: Qt.rgba(Commons.Color.foreground.r, Commons.Color.foreground.g, Commons.Color.foreground.b, 0.14)

    Column {
      id: detailCol
      anchors.left: parent.left
      anchors.right: parent.right
      anchors.top: parent.top
      anchors.margins: Style.space(6)
      spacing: Style.space(6)

      Text {
        visible: Boolean(detailPanel.detailState && detailPanel.detailState.loading === true && !detailPanel.detailData)
        text: "Loading details..."
        color: Commons.Color.muted
        font.family: root.uiFont
        font.pixelSize: Style.font.caption
      }

      Text {
        visible: Boolean(detailPanel.detailState && detailPanel.detailState.error && detailPanel.detailState.error !== "")
        width: parent.width
        text: detailPanel.detailState && detailPanel.detailState.error ? detailPanel.detailState.error : ""
        color: Commons.Color.urgent
        font.family: root.uiFont
        font.pixelSize: Style.font.caption
        wrapMode: Text.Wrap
      }

      Column {
        visible: Boolean(detailPanel.detailData && detailPanel.detailData.prompt)
        width: parent.width
        spacing: Style.space(2)

        Text {
          text: "PROMPT"
          color: Commons.Color.muted
          font.family: root.uiFont
          font.pixelSize: Style.font.caption
          font.bold: true
        }

        Text {
          width: parent.width
          text: detailPanel.detailData && detailPanel.detailData.prompt ? detailPanel.detailData.prompt : ""
          color: Commons.Color.foreground
          font.family: root.uiFont
          font.pixelSize: Style.font.caption
          wrapMode: Text.Wrap
        }
      }

      Column {
        visible: Boolean(detailPanel.detailData && detailPanel.detailData.command)
        width: parent.width
        spacing: Style.space(2)

        Text {
          text: "COMMAND"
          color: Commons.Color.muted
          font.family: root.uiFont
          font.pixelSize: Style.font.caption
          font.bold: true
        }

        Rectangle {
          width: parent.width
          implicitHeight: cmdText.implicitHeight + Style.space(8)
          radius: Style.space(4)
          color: Qt.rgba(0, 0, 0, 0.25)

          Text {
            id: cmdText
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: Style.space(4)
            text: detailPanel.detailData && detailPanel.detailData.command ? detailPanel.detailData.command : ""
            color: Commons.Color.foreground
            font.family: root.monoFont
            font.pixelSize: Style.font.caption
            wrapMode: Text.WrapAnywhere
          }
        }
      }

      Column {
        visible: Boolean(detailPanel.detailData && detailPanel.detailData.diff)
        width: parent.width
        spacing: Style.space(2)

        Row {
          width: parent.width
          spacing: Style.space(6)

          Text {
            text: "DIFF"
            color: Commons.Color.muted
            font.family: root.uiFont
            font.pixelSize: Style.font.caption
            font.bold: true
            anchors.verticalCenter: parent.verticalCenter
          }

          Rectangle {
            visible: detailPanel.showOpenDiffAction && root.hasDiffCommand
            height: Style.space(18)
            width: detailDiffBtnTxt.implicitWidth + Style.space(10)
            radius: Style.space(3)
            color: Qt.rgba(Commons.Color.accent.r, Commons.Color.accent.g, Commons.Color.accent.b, 0.18)
            border.width: 1
            border.color: Commons.Color.accent

            Text {
              id: detailDiffBtnTxt
              anchors.centerIn: parent
              text: "Open diff"
              color: Commons.Color.accent
              font.family: root.uiFont
              font.pixelSize: Style.font.caption
              font.bold: true
            }

            MouseArea {
              anchors.fill: parent
              cursorShape: Qt.PointingHandCursor
              onClicked: root.openDiff(detailPanel.subjectId)
            }
          }
        }

        Rectangle {
          width: parent.width
          implicitHeight: diffText.implicitHeight + Style.space(8)
          radius: Style.space(4)
          color: Qt.rgba(0, 0, 0, 0.25)

          Text {
            id: diffText
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: Style.space(4)
            text: detailPanel.detailData && detailPanel.detailData.diff ? detailPanel.detailData.diff : ""
            color: Commons.Color.foreground
            font.family: root.monoFont
            font.pixelSize: Style.font.caption
            wrapMode: Text.WrapAnywhere
          }
        }
      }

      Column {
        visible: Boolean(detailPanel.detailData && detailPanel.detailData.output)
        width: parent.width
        spacing: Style.space(2)

        Text {
          text: "OUTPUT"
          color: Commons.Color.muted
          font.family: root.uiFont
          font.pixelSize: Style.font.caption
          font.bold: true
        }

        Rectangle {
          width: parent.width
          implicitHeight: outText.implicitHeight + Style.space(8)
          radius: Style.space(4)
          color: Qt.rgba(0, 0, 0, 0.2)

          Text {
            id: outText
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: Style.space(4)
            text: detailPanel.detailData && detailPanel.detailData.output ? detailPanel.detailData.output : ""
            color: Commons.Color.muted
            font.family: root.monoFont
            font.pixelSize: Style.font.caption
            wrapMode: Text.WrapAnywhere
          }
        }
      }

      Column {
        visible: detailPanel.artifactsList.length > 0
        width: parent.width
        spacing: Style.space(4)

        Text {
          text: "FILES"
          color: Commons.Color.muted
          font.family: root.uiFont
          font.pixelSize: Style.font.caption
          font.bold: true
        }

        Flow {
          width: parent.width
          spacing: Style.space(4)

          Repeater {
            model: detailPanel.artifactsList

            Rectangle {
              id: detailArtifactChip
              required property var modelData
              height: Style.space(20)
              width: Math.min(parent.width, detailArtifactTxt.implicitWidth + Style.space(12))
              radius: Style.space(4)
              color: Qt.rgba(Commons.Color.accent.r, Commons.Color.accent.g, Commons.Color.accent.b, 0.14)
              border.width: 1
              border.color: Qt.rgba(Commons.Color.accent.r, Commons.Color.accent.g, Commons.Color.accent.b, 0.35)

              Text {
                id: detailArtifactTxt
                anchors.centerIn: parent
                width: Math.min(implicitWidth, parent.width - Style.space(8))
                text: "↗ " + (detailArtifactChip.modelData ? detailArtifactChip.modelData.path : "")
                color: Commons.Color.accent
                font.family: root.uiFont
                font.pixelSize: Style.font.caption
                elide: Text.ElideMiddle
                maximumLineCount: 1
              }

              MouseArea {
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                onClicked: {
                  if (detailArtifactChip.modelData && detailArtifactChip.modelData.path) {
                    root.openArtifact(detailPanel.subjectId, detailArtifactChip.modelData.path)
                  }
                }
              }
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
    readonly property bool expanded: root.isDetailExpanded(
      root.effectiveSelectedChatId,
      attnCard.entryItemId,
      attnCard.targetRequestId,
      attnCard.targetTurnId
    )
    readonly property var detailState: root.getDetailState(
      root.effectiveSelectedChatId,
      attnCard.entryItemId,
      attnCard.targetRequestId,
      attnCard.targetTurnId
    )

    width: parent ? parent.width : 0
    implicitHeight: visible ? (attnCol.implicitHeight + Style.space(12)) : 0
    radius: Style.space(6)
    color: isLive
      ? Qt.rgba(Commons.Color.urgent.r, Commons.Color.urgent.g, Commons.Color.urgent.b, 0.08)
      : Qt.rgba(Commons.Color.foreground.r, Commons.Color.foreground.g, Commons.Color.foreground.b, 0.04)
    border.width: 1
    border.color: isLive
      ? Qt.rgba(Commons.Color.urgent.r, Commons.Color.urgent.g, Commons.Color.urgent.b, 0.35)
      : Qt.rgba(Commons.Color.foreground.r, Commons.Color.foreground.g, Commons.Color.foreground.b, 0.1)

    function dispatchChoice(choiceId) {
      if (!attnCard.attnData || !root.controller) return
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
      anchors.margins: Style.space(6)
      spacing: Style.space(6)

      Row {
        width: parent.width
        spacing: Style.space(6)

        Text {
          text: {
            var isAnswer = attnCard.attnData && attnCard.attnData.kind === "answer"
            if (!attnCard.isLive) {
              return isAnswer ? "RESOLVED QUESTION" : "RESOLVED APPROVAL"
            }
            return isAnswer ? "QUESTION" : "APPROVAL REQUIRED"
          }
          color: attnCard.isLive ? Commons.Color.urgent : Commons.Color.muted
          font.family: root.uiFont
          font.pixelSize: Style.font.caption
          font.bold: true
        }

        Text {
          visible: Boolean(attnCard.attnData && attnCard.attnData.operation)
          text: attnCard.attnData && attnCard.attnData.operation
            ? ("• " + attnCard.attnData.operation + (attnCard.attnData.resource ? (" on " + attnCard.attnData.resource) : ""))
            : ""
          color: Commons.Color.foreground
          font.family: root.uiFont
          font.pixelSize: Style.font.caption
          elide: Text.ElideRight
          width: Math.max(0, parent.width - Style.space(195))
          anchors.verticalCenter: parent.verticalCenter
        }

        Rectangle {
          id: attnInspectBtn
          objectName: "inspectAttentionBtn"
          visible: Boolean(attnCard.targetRequestId !== "" || attnCard.entryItemId !== "")
          height: Style.space(20)
          width: attnInspectTxt.implicitWidth + Style.space(10)
          radius: Style.space(4)
          color: attnCard.expanded
            ? Qt.rgba(Commons.Color.accent.r, Commons.Color.accent.g, Commons.Color.accent.b, 0.2)
            : Qt.rgba(Commons.Color.foreground.r, Commons.Color.foreground.g, Commons.Color.foreground.b, 0.1)
          border.width: 1
          border.color: attnCard.expanded
            ? Commons.Color.accent
            : Qt.rgba(Commons.Color.foreground.r, Commons.Color.foreground.g, Commons.Color.foreground.b, 0.2)

          Text {
            id: attnInspectTxt
            anchors.centerIn: parent
            text: attnCard.expanded ? "Hide details" : "Inspect"
            color: attnCard.expanded ? Commons.Color.accent : Commons.Color.foreground
            font.family: root.uiFont
            font.pixelSize: Style.font.caption
            font.bold: true
          }

          MouseArea {
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onClicked: root.toggleDetail(
              root.effectiveSelectedChatId,
              attnCard.entryItemId,
              attnCard.targetRequestId,
              attnCard.targetTurnId
            )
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
        font.pixelSize: Style.font.caption
        wrapMode: Text.Wrap
      }

      InspectionDetailPanel {
        visible: attnCard.expanded
        width: parent.width
        detailState: attnCard.detailState
        subjectId: root.effectiveSelectedChatId
        showOpenDiffAction: true
      }

      Flow {
        visible: Boolean(attnCard.isLive && attnCard.attnData && attnCard.attnData.choices && attnCard.attnData.choices.length > 0)
        width: parent.width
        spacing: Style.space(6)

        Repeater {
          model: attnCard.attnData && attnCard.attnData.choices ? attnCard.attnData.choices : []

          Rectangle {
            id: attnChoiceBtn
            required property var modelData
            height: Style.space(24)
            width: attnChoiceTxt.implicitWidth + Style.space(14)
            radius: Style.space(4)
            color: attnChoiceBtn.modelData && attnChoiceBtn.modelData.style === "urgent"
              ? Qt.rgba(Commons.Color.urgent.r, Commons.Color.urgent.g, Commons.Color.urgent.b, 0.25)
              : (attnChoiceBtn.modelData && attnChoiceBtn.modelData.style === "accent"
                ? Commons.Color.accent
                : Qt.rgba(Commons.Color.foreground.r, Commons.Color.foreground.g, Commons.Color.foreground.b, 0.15))
            border.width: 1
            border.color: attnChoiceBtn.modelData && attnChoiceBtn.modelData.style === "urgent"
              ? Commons.Color.urgent
              : (attnChoiceBtn.modelData && attnChoiceBtn.modelData.style === "accent" ? Commons.Color.accent : Qt.rgba(1, 1, 1, 0.1))

            Text {
              id: attnChoiceTxt
              anchors.centerIn: parent
              text: attnChoiceBtn.modelData ? attnChoiceBtn.modelData.label : ""
              color: attnChoiceBtn.modelData && attnChoiceBtn.modelData.style === "accent"
                ? Commons.Color.background
                : (attnChoiceBtn.modelData && attnChoiceBtn.modelData.style === "urgent" ? Commons.Color.urgent : Commons.Color.foreground)
              font.family: root.uiFont
              font.pixelSize: Style.font.caption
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

      Row {
        visible: Boolean(attnCard.isLive && attnCard.attnData && attnCard.attnData.kind === "answer")
        width: parent.width
        spacing: Style.space(6)

        Rectangle {
          width: parent.width - attnSubmitBtn.width - Style.space(6)
          height: Style.space(26)
          radius: Style.space(4)
          color: Qt.rgba(Commons.Color.background.r, Commons.Color.background.g, Commons.Color.background.b, 0.6)
          border.width: 1
          border.color: Qt.rgba(Commons.Color.foreground.r, Commons.Color.foreground.g, Commons.Color.foreground.b, 0.2)

          TextInput {
            id: attnAnswerInput
            anchors.fill: parent
            anchors.margins: Style.space(4)
            verticalAlignment: TextInput.AlignVCenter
            color: Commons.Color.foreground
            font.family: root.uiFont
            font.pixelSize: Style.font.caption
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
          height: Style.space(26)
          width: attnSubmitTxt.implicitWidth + Style.space(12)
          radius: Style.space(4)
          color: Commons.Color.accent

          Text {
            id: attnSubmitTxt
            anchors.centerIn: parent
            text: "Submit"
            color: Commons.Color.background
            font.family: root.uiFont
            font.pixelSize: Style.font.caption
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

  readonly property var activeChats: Loader.getActiveChats(root.snapshot)
  readonly property string effectiveSelectedChatId: root.controller && typeof root.controller.selectedChatId === "string"
    ? root.controller.selectedChatId
    : root.localSelectedChatId

  readonly property var selectedSubject: {
    if (!root.effectiveSelectedChatId || !root.snapshot || !Array.isArray(root.snapshot.subjects)) {
      return null
    }
    for (var i = 0; i < root.snapshot.subjects.length; i++) {
      if (root.snapshot.subjects[i] && root.snapshot.subjects[i].id === root.effectiveSelectedChatId) {
        return root.snapshot.subjects[i]
      }
    }
    return null
  }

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

  function goBack() {
    if (root.controller && typeof root.controller.goBackToMenu === "function") {
      root.controller.goBackToMenu()
    } else {
      root.localSelectedChatId = ""
    }
  }

  function cycleChat(delta) {
    if (root.controller && typeof root.controller.cycleActiveChat === "function") {
      return root.controller.cycleActiveChat(delta)
    }
    var nextId = Loader.nextWrappedChatId(root.activeChats || [], root.effectiveSelectedChatId, delta)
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
    root.localDraftsBySubjectId = Loader.withUpdatedDraft(root.localDraftsBySubjectId, subjectId, text)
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

  function isDetailExpanded(subjectId, itemId, requestId, turnId) {
    if (!subjectId) return false
    var map = root.expandedDetailKeys
    if (!map) return false
    var key = Loader.detailCacheKey(subjectId, itemId, requestId, turnId)
    return map[key] === true
  }

  function getDetailState(subjectId, itemId, requestId, turnId) {
    if (!subjectId) return { loading: false, error: "", detail: null }
    var map = root.detailsByKey
    var key = Loader.detailCacheKey(subjectId, itemId, requestId, turnId)
    return (map && map[key]) ? map[key] : { loading: false, error: "", detail: null }
  }

  function toggleDetail(subjectId, itemId, requestId, turnId) {
    if (!subjectId) return
    if (controller && typeof controller.toggleDetail === "function") {
      controller.toggleDetail(subjectId, itemId, requestId, turnId)
      return
    }
    var key = Loader.detailCacheKey(subjectId, itemId, requestId, turnId)
    var next = {}
    var keys = Object.keys(root.localExpandedDetailKeys || {})
    for (var i = 0; i < keys.length; i++) {
      next[keys[i]] = root.localExpandedDetailKeys[keys[i]]
    }
    if (next[key] === true) {
      delete next[key]
    } else {
      next[key] = true
    }
    root.localExpandedDetailKeys = next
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

  implicitHeight: root.effectiveSelectedChatId !== ""
    ? Style.space(500)
    : trayColumn.implicitHeight

  // ========================================================= MENU VIEW
  Flickable {
    id: menuFlickable
    anchors.fill: parent
    visible: root.effectiveSelectedChatId === ""
    contentHeight: trayColumn.implicitHeight
    clip: true
    boundsBehavior: Flickable.StopAtBounds

    Column {
      id: trayColumn
      width: parent.width
      spacing: Style.space(12)

      // ---------------------------------- Header / Hero
      Item {
        width: parent.width
        implicitHeight: Math.max(heroAvatar.implicitHeight, heroInfo.implicitHeight)

        CompanionAvatar {
          id: heroAvatar
          anchors.left: parent.left
          anchors.verticalCenter: parent.verticalCenter
          manifest: root.activeAvatarManifest
          stateName: root.companionState
          targetSize: 44
        }

        Column {
          id: heroInfo
          anchors.left: heroAvatar.right
          anchors.leftMargin: Style.space(12)
          anchors.right: parent.right
          anchors.verticalCenter: parent.verticalCenter
          spacing: Style.space(2)

          Row {
            width: parent.width
            spacing: Style.space(8)

            Text {
              text: root.activeAvatarManifest ? root.activeAvatarManifest.name : "Tomigarchy Sentinel"
              color: Commons.Color.foreground
              font.family: root.uiFont
              font.pixelSize: Style.font.heading
              font.bold: true
              elide: Text.ElideRight
              anchors.verticalCenter: parent.verticalCenter
            }

            // Connection badge
            Rectangle {
              anchors.verticalCenter: parent.verticalCenter
              height: Style.space(18)
              width: connText.implicitWidth + Style.space(10)
              radius: Style.space(9)
              color: root.snapshot && root.snapshot.engine && root.snapshot.engine.connected
                ? Qt.rgba(0.06, 0.72, 0.50, 0.2)
                : Qt.rgba(0.94, 0.27, 0.27, 0.2)
              border.width: 1
              border.color: root.snapshot && root.snapshot.engine && root.snapshot.engine.connected
                ? Commons.Color.accent
                : Commons.Color.urgent

              Text {
                id: connText
                anchors.centerIn: parent
                text: root.snapshot && root.snapshot.engine && root.snapshot.engine.connected ? "Connected" : "Offline"
                font.family: root.uiFont
                font.pixelSize: Style.font.caption
                color: root.snapshot && root.snapshot.engine && root.snapshot.engine.connected
                  ? Commons.Color.accent
                  : Commons.Color.urgent
              }
            }

            Item {
              width: Math.max(0, parent.width - heroAvatar.width - heroInfo.width - detachBtn.width - Style.space(16))
              height: 1
            }

            // Detach / Dock Surface Toggle Action
            Rectangle {
              id: detachBtn
              anchors.verticalCenter: parent.verticalCenter
              height: Style.space(22)
              width: detachBtnText.implicitWidth + Style.space(14)
              radius: Style.space(11)
              color: root.detached
                ? Qt.rgba(Commons.Color.accent.r, Commons.Color.accent.g, Commons.Color.accent.b, 0.2)
                : Qt.rgba(Commons.Color.foreground.r, Commons.Color.foreground.g, Commons.Color.foreground.b, 0.08)
              border.width: 1
              border.color: root.detached
                ? Commons.Color.accent
                : Qt.rgba(Commons.Color.foreground.r, Commons.Color.foreground.g, Commons.Color.foreground.b, 0.15)

              Text {
                id: detachBtnText
                anchors.centerIn: parent
                text: root.detached ? "Dock to Bar" : "Detach to Desktop"
                font.family: root.uiFont
                font.pixelSize: Style.font.caption
                font.bold: true
                color: root.detached ? Commons.Color.accent : Commons.Color.foreground
              }

              MouseArea {
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                onClicked: {
                  if (root.controller && typeof root.controller.toggleDetached === "function") {
                    root.controller.toggleDetached()
                  }
                }
              }
            }
          }

          Text {
            text: root.companionSummary
            color: root.companionState === "attention"
              ? Commons.Color.urgent
              : (root.companionState === "failed"
                ? Commons.Color.urgent
                : (root.companionState === "unread_outcome" || root.companionState === "unread"
                  ? Commons.Color.accent
                  : Commons.Color.muted))
            font.family: root.uiFont
            font.pixelSize: Style.font.body
          }
        }
      }

      // ---------------------------- Avatar Pack Hot Selector
      Column {
        width: parent.width
        spacing: Style.space(6)
        visible: root.availablePacks && root.availablePacks.length > 0

        Text {
          text: "AVATAR PACKS"
          color: Commons.Color.muted
          font.family: root.uiFont
          font.pixelSize: Style.font.caption
          font.bold: true
        }

        Flow {
          width: parent.width
          spacing: Style.space(6)

          Repeater {
            model: root.availablePacks

            Rectangle {
              required property var modelData
              height: Style.space(26)
              width: packLabel.implicitWidth + Style.space(16)
              radius: Style.space(13)
              color: root.selectedAvatarId === modelData.manifest.id
                ? Qt.rgba(Commons.Color.accent.r, Commons.Color.accent.g, Commons.Color.accent.b, 0.25)
                : Qt.rgba(Commons.Color.foreground.r, Commons.Color.foreground.g, Commons.Color.foreground.b, 0.08)
              border.width: root.selectedAvatarId === modelData.manifest.id ? 1 : 0
              border.color: Commons.Color.accent

              Text {
                id: packLabel
                anchors.centerIn: parent
                text: modelData.manifest.name + (modelData.isBundled ? " (Starter)" : "")
                color: root.selectedAvatarId === modelData.manifest.id
                  ? Commons.Color.accent
                  : Commons.Color.foreground
                font.family: root.uiFont
                font.pixelSize: Style.font.caption
              }

              MouseArea {
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                onClicked: {
                  if (root.controller && typeof root.controller.selectAvatarPack === "function") {
                    root.controller.selectAvatarPack(modelData.manifest.id)
                  }
                }
              }
            }
          }
        }
      }

      // ---------------------------- Provider Status
      Column {
        width: parent.width
        spacing: Style.space(6)
        visible: Boolean(root.snapshot && root.snapshot.engine && root.snapshot.engine.providers && root.snapshot.engine.providers.length > 0)

        Text {
          text: "PROVIDERS"
          color: Commons.Color.muted
          font.family: root.uiFont
          font.pixelSize: Style.font.caption
          font.bold: true
        }

        Repeater {
          model: root.snapshot && root.snapshot.engine && root.snapshot.engine.providers ? root.snapshot.engine.providers : []

          Rectangle {
            required property var modelData
            width: parent.width
            implicitHeight: provCol.implicitHeight + Style.space(12)
            radius: Style.space(6)
            color: Qt.rgba(Commons.Color.foreground.r, Commons.Color.foreground.g, Commons.Color.foreground.b, 0.04)
            border.width: 1
            border.color: Qt.rgba(Commons.Color.foreground.r, Commons.Color.foreground.g, Commons.Color.foreground.b, 0.08)

            Column {
              id: provCol
              anchors.left: parent.left
              anchors.right: parent.right
              anchors.top: parent.top
              anchors.margins: Style.space(8)
              spacing: Style.space(4)

              Row {
                width: parent.width
                spacing: Style.space(8)

                Text {
                  text: (modelData.providerId || "codex").toUpperCase() + " (" + (modelData.setupMode === "managed" ? "Managed Auth" : "Existing CLI") + ")"
                  color: Commons.Color.foreground
                  font.family: root.uiFont
                  font.pixelSize: Style.font.body
                  font.bold: true
                }

                Rectangle {
                  anchors.verticalCenter: parent.verticalCenter
                  height: Style.space(18)
                  width: pStatusText.implicitWidth + Style.space(8)
                  radius: Style.space(4)
                  color: modelData.status === "ready"
                    ? Qt.rgba(0.06, 0.72, 0.50, 0.2)
                    : (modelData.status === "error" || modelData.status === "unauthenticated"
                      ? Qt.rgba(Commons.Color.urgent.r, Commons.Color.urgent.g, Commons.Color.urgent.b, 0.2)
                      : Qt.rgba(Commons.Color.foreground.r, Commons.Color.foreground.g, Commons.Color.foreground.b, 0.1))
                  border.width: 1
                  border.color: modelData.status === "ready"
                    ? Commons.Color.accent
                    : (modelData.status === "error" || modelData.status === "unauthenticated" ? Commons.Color.urgent : Commons.Color.muted)

                  Text {
                    id: pStatusText
                    anchors.centerIn: parent
                    text: modelData.status ? modelData.status.toUpperCase() : "UNKNOWN"
                    color: modelData.status === "ready"
                      ? Commons.Color.accent
                      : (modelData.status === "error" || modelData.status === "unauthenticated" ? Commons.Color.urgent : Commons.Color.muted)
                    font.family: root.uiFont
                    font.pixelSize: Style.font.caption
                    font.bold: true
                  }
                }
              }

              Text {
                visible: modelData.accountLabel !== undefined && modelData.accountLabel !== ""
                text: "Account: " + (modelData.accountLabel || "")
                color: Commons.Color.foreground
                font.family: root.uiFont
                font.pixelSize: Style.font.caption
              }

              Text {
                visible: modelData.message !== undefined && modelData.message !== ""
                text: modelData.message || ""
                color: Commons.Color.muted
                font.family: root.uiFont
                font.pixelSize: Style.font.caption
                wrapMode: Text.Wrap
                width: parent.width
              }

              Row {
                spacing: Style.space(6)
                visible: root.snapshot && root.snapshot.engine && root.snapshot.engine.connected

                Rectangle {
                  visible: modelData.status !== "ready"
                  height: Style.space(22)
                  width: signInText.implicitWidth + Style.space(12)
                  radius: Style.space(4)
                  color: Commons.Color.accent

                  Text {
                    id: signInText
                    anchors.centerIn: parent
                    text: "Sign In"
                    color: Commons.Color.background
                    font.family: root.uiFont
                    font.pixelSize: Style.font.caption
                    font.bold: true
                  }

                  MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                      if (root.controller && typeof root.controller.authLogin === "function") {
                        root.controller.authLogin()
                      }
                    }
                  }
                }

                Rectangle {
                  height: Style.space(22)
                  width: switchModeText.implicitWidth + Style.space(12)
                  radius: Style.space(4)
                  color: Qt.rgba(Commons.Color.foreground.r, Commons.Color.foreground.g, Commons.Color.foreground.b, 0.12)
                  border.width: 1
                  border.color: Qt.rgba(Commons.Color.foreground.r, Commons.Color.foreground.g, Commons.Color.foreground.b, 0.2)

                  Text {
                    id: switchModeText
                    anchors.centerIn: parent
                    text: modelData.setupMode === "managed" ? "Use Codex CLI" : "Use Managed Auth"
                    color: Commons.Color.foreground
                    font.family: root.uiFont
                    font.pixelSize: Style.font.caption
                  }

                  MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                      if (root.controller && typeof root.controller.configureProvider === "function") {
                        root.controller.configureProvider(modelData.setupMode === "managed" ? "existing" : "managed")
                      }
                    }
                  }
                }

                Rectangle {
                  visible: modelData.status === "ready"
                  height: Style.space(22)
                  width: logoutText.implicitWidth + Style.space(12)
                  radius: Style.space(4)
                  color: Qt.rgba(Commons.Color.urgent.r, Commons.Color.urgent.g, Commons.Color.urgent.b, 0.15)
                  border.width: 1
                  border.color: Commons.Color.urgent

                  Text {
                    id: logoutText
                    anchors.centerIn: parent
                    text: "Sign Out"
                    color: Commons.Color.urgent
                    font.family: root.uiFont
                    font.pixelSize: Style.font.caption
                    font.bold: true
                  }

                  MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                      if (root.controller && typeof root.controller.authLogout === "function") {
                        root.controller.authLogout()
                      }
                    }
                  }
                }
              }
            }
          }
        }
      }

      // ---------------------------- New Chat Drawer
      Column {
        width: parent.width
        spacing: Style.space(6)
        visible: root.snapshot && root.snapshot.engine && root.snapshot.engine.connected

        Row {
          width: parent.width
          spacing: Style.space(8)

          Text {
            text: "NEW CHAT"
            color: Commons.Color.muted
            font.family: root.uiFont
            font.pixelSize: Style.font.caption
            font.bold: true
            anchors.verticalCenter: parent.verticalCenter
          }

          Rectangle {
            height: Style.space(20)
            width: toggleDrawerText.implicitWidth + Style.space(12)
            radius: Style.space(4)
            color: root.newThreadDrawerOpen
              ? Qt.rgba(Commons.Color.accent.r, Commons.Color.accent.g, Commons.Color.accent.b, 0.2)
              : Qt.rgba(Commons.Color.foreground.r, Commons.Color.foreground.g, Commons.Color.foreground.b, 0.08)
            border.width: 1
            border.color: root.newThreadDrawerOpen
              ? Commons.Color.accent
              : Qt.rgba(Commons.Color.foreground.r, Commons.Color.foreground.g, Commons.Color.foreground.b, 0.15)
            anchors.verticalCenter: parent.verticalCenter

            Text {
              id: toggleDrawerText
              anchors.centerIn: parent
              text: root.newThreadDrawerOpen ? "Hide" : "New Chat"
              color: root.newThreadDrawerOpen ? Commons.Color.accent : Commons.Color.foreground
              font.family: root.uiFont
              font.pixelSize: Style.font.caption
              font.bold: true
            }

            MouseArea {
              anchors.fill: parent
              cursorShape: Qt.PointingHandCursor
              onClicked: root.newThreadDrawerOpen = !root.newThreadDrawerOpen
            }
          }
        }

        Rectangle {
          id: newThreadDrawer
          visible: root.newThreadDrawerOpen
          width: parent.width
          implicitHeight: visible ? (newThreadCol.implicitHeight + Style.space(16)) : 0
          radius: Style.space(6)
          color: Qt.rgba(Commons.Color.foreground.r, Commons.Color.foreground.g, Commons.Color.foreground.b, 0.04)
          border.width: 1
          border.color: Qt.rgba(Commons.Color.foreground.r, Commons.Color.foreground.g, Commons.Color.foreground.b, 0.08)

          Column {
            id: newThreadCol
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: Style.space(8)
            spacing: Style.space(6)

            Rectangle {
              width: parent.width
              height: Style.space(26)
              radius: Style.space(4)
              color: Qt.rgba(Commons.Color.background.r, Commons.Color.background.g, Commons.Color.background.b, 0.6)
              border.width: 1
              border.color: Qt.rgba(Commons.Color.foreground.r, Commons.Color.foreground.g, Commons.Color.foreground.b, 0.2)

              TextInput {
                id: workspaceInput
                anchors.fill: parent
                anchors.margins: Style.space(4)
                verticalAlignment: TextInput.AlignVCenter
                color: Commons.Color.foreground
                font.family: root.uiFont
                font.pixelSize: Style.font.caption
                clip: true
                focus: false
                text: ""
                onActiveFocusChanged: root.setInputFocused(workspaceInput, activeFocus)
                onVisibleChanged: if (!visible) root.setInputFocused(workspaceInput, false)
                Component.onDestruction: root.setInputFocused(workspaceInput, false)

                Text {
                  text: "Workspace directory (e.g. ~/projects/my-app)"
                  color: Commons.Color.muted
                  visible: !workspaceInput.text && !workspaceInput.activeFocus
                  font.family: root.uiFont
                  font.pixelSize: Style.font.caption
                  anchors.verticalCenter: parent.verticalCenter
                }
              }
            }

            Row {
              width: parent.width
              spacing: Style.space(6)

              Rectangle {
                width: parent.width - launchBtn.width - Style.space(6)
                height: Style.space(26)
                radius: Style.space(4)
                color: Qt.rgba(Commons.Color.background.r, Commons.Color.background.g, Commons.Color.background.b, 0.6)
                border.width: 1
                border.color: Qt.rgba(Commons.Color.foreground.r, Commons.Color.foreground.g, Commons.Color.foreground.b, 0.2)

                TextInput {
                  id: newChatPromptInput
                  anchors.fill: parent
                  anchors.margins: Style.space(4)
                  verticalAlignment: TextInput.AlignVCenter
                  color: Commons.Color.foreground
                  font.family: root.uiFont
                  font.pixelSize: Style.font.caption
                  clip: true
                  focus: false
                  text: ""
                  onActiveFocusChanged: root.setInputFocused(newChatPromptInput, activeFocus)
                  onVisibleChanged: if (!visible) root.setInputFocused(newChatPromptInput, false)
                  Component.onDestruction: root.setInputFocused(newChatPromptInput, false)

                  Text {
                    text: "Prompt (optional)"
                    color: Commons.Color.muted
                    visible: !newChatPromptInput.text && !newChatPromptInput.activeFocus
                    font.family: root.uiFont
                    font.pixelSize: Style.font.caption
                    anchors.verticalCenter: parent.verticalCenter
                  }

                  function triggerLaunch() {
                    root.submitThread(workspaceInput.text.trim(), newChatPromptInput.text.trim())
                    workspaceInput.text = ""
                    newChatPromptInput.text = ""
                    root.newThreadDrawerOpen = false
                  }

                  onAccepted: triggerLaunch()
                }
              }

              Rectangle {
                id: launchBtn
                width: launchText.implicitWidth + Style.space(16)
                height: Style.space(26)
                radius: Style.space(4)
                color: Commons.Color.accent

                Text {
                  id: launchText
                  anchors.centerIn: parent
                  text: "Launch"
                  color: Commons.Color.background
                  font.family: root.uiFont
                  font.pixelSize: Style.font.caption
                  font.bold: true
                }

                MouseArea {
                  anchors.fill: parent
                  cursorShape: Qt.PointingHandCursor
                  onClicked: newChatPromptInput.triggerLaunch()
                }
              }
            }
          }
        }
      }

      Rectangle {
        width: parent.width
        height: 1
        color: Qt.rgba(Commons.Color.foreground.r, Commons.Color.foreground.g, Commons.Color.foreground.b, 0.1)
      }

      // -------------------------------- Active Chats Priority Menu
      Column {
        width: parent.width
        spacing: Style.space(8)

        Row {
          width: parent.width
          spacing: Style.space(6)

          Text {
            text: "ACTIVE CHATS"
            color: Commons.Color.muted
            font.family: root.uiFont
            font.pixelSize: Style.font.caption
            font.bold: true
          }

          Text {
            visible: root.activeChats.length > 0
            text: "(" + root.activeChats.length + ")"
            color: Commons.Color.muted
            font.family: root.uiFont
            font.pixelSize: Style.font.caption
          }
        }

        // Empty state
        Text {
          visible: !root.activeChats || root.activeChats.length === 0
          text: "No active chats."
          color: Commons.Color.muted
          font.family: root.uiFont
          font.pixelSize: Style.font.body
        }

        Repeater {
          model: root.activeChats

          Rectangle {
            id: subjectCard
            required property var modelData
            property var liveAttnList: (subjectCard.modelData.attention || []).filter(function(a) { return a.live })
            property bool hasLiveAttn: liveAttnList.length > 0
            property bool hasFailedUnread: Boolean(subjectCard.modelData && subjectCard.modelData.unreadOutcome && subjectCard.modelData.unreadOutcome.unread === true && subjectCard.modelData.unreadOutcome.result === "failed")
            property bool hasUnread: Boolean(subjectCard.modelData && subjectCard.modelData.unreadOutcome && subjectCard.modelData.unreadOutcome.unread === true)

            width: parent.width
            implicitHeight: cardContent.implicitHeight + Style.space(16)
            radius: Style.space(8)
            color: subjectCard.hasLiveAttn || subjectCard.hasFailedUnread
              ? Qt.rgba(Commons.Color.urgent.r, Commons.Color.urgent.g, Commons.Color.urgent.b, 0.08)
              : (subjectCard.hasUnread
                ? Qt.rgba(Commons.Color.accent.r, Commons.Color.accent.g, Commons.Color.accent.b, 0.08)
                : Qt.rgba(Commons.Color.foreground.r, Commons.Color.foreground.g, Commons.Color.foreground.b, 0.04))
            border.width: 1
            border.color: subjectCard.hasLiveAttn || subjectCard.hasFailedUnread
              ? Qt.rgba(Commons.Color.urgent.r, Commons.Color.urgent.g, Commons.Color.urgent.b, 0.35)
              : (subjectCard.hasUnread
                ? Qt.rgba(Commons.Color.accent.r, Commons.Color.accent.g, Commons.Color.accent.b, 0.35)
                : Qt.rgba(Commons.Color.foreground.r, Commons.Color.foreground.g, Commons.Color.foreground.b, 0.08))

            // Clicking the active chat card opens the single-chat view
            MouseArea {
              anchors.fill: parent
              cursorShape: Qt.PointingHandCursor
              onClicked: root.openChat(subjectCard.modelData.id)
            }

            Column {
              id: cardContent
              anchors.left: parent.left
              anchors.right: parent.right
              anchors.top: parent.top
              anchors.margins: Style.space(8)
              spacing: Style.space(6)

              // Title + Quick Action Buttons
              Row {
                width: parent.width

                Column {
                  width: parent.width - actionButtons.width - (actionButtons.width > 0 ? Style.space(8) : 0)
                  spacing: Style.space(2)

                  Text {
                    text: subjectCard.modelData.title || subjectCard.modelData.id
                    color: Commons.Color.foreground
                    font.family: root.uiFont
                    font.pixelSize: Style.font.body
                    font.bold: true
                    elide: Text.ElideRight
                    width: parent.width
                  }

                  Text {
                    visible: subjectCard.modelData.workspaceLabel !== undefined && subjectCard.modelData.workspaceLabel !== ""
                    text: subjectCard.modelData.workspaceLabel || ""
                    color: Commons.Color.muted
                    font.family: root.uiFont
                    font.pixelSize: Style.font.caption
                    elide: Text.ElideRight
                    width: parent.width
                  }
                }

                Row {
                  id: actionButtons
                  spacing: Style.space(6)

                  Rectangle {
                    id: stopBtn
                    visible: subjectCard.modelData.capabilities !== undefined && subjectCard.modelData.capabilities.indexOf("stop") !== -1
                    height: Style.space(24)
                    width: stopText.implicitWidth + Style.space(14)
                    radius: Style.space(4)
                    color: Qt.rgba(Commons.Color.urgent.r, Commons.Color.urgent.g, Commons.Color.urgent.b, 0.2)
                    border.width: 1
                    border.color: Commons.Color.urgent

                    Text {
                      id: stopText
                      anchors.centerIn: parent
                      text: "Stop"
                      color: Commons.Color.urgent
                      font.family: root.uiFont
                      font.pixelSize: Style.font.caption
                      font.bold: true
                    }

                    MouseArea {
                      anchors.fill: parent
                      cursorShape: Qt.PointingHandCursor
                      onClicked: root.submitStop(subjectCard.modelData.id)
                    }
                  }

                  Rectangle {
                    id: ackBtn
                    visible: subjectCard.hasUnread
                    height: Style.space(24)
                    width: ackText.implicitWidth + Style.space(14)
                    radius: Style.space(4)
                    color: Commons.Color.accent

                    Text {
                      id: ackText
                      anchors.centerIn: parent
                      text: "Acknowledge"
                      color: Commons.Color.background
                      font.family: root.uiFont
                      font.pixelSize: Style.font.caption
                      font.bold: true
                    }

                    MouseArea {
                      anchors.fill: parent
                      cursorShape: Qt.PointingHandCursor
                      onClicked: root.submitAcknowledge(subjectCard.modelData.id)
                    }
                  }
                }
              }

              // Compact status pills
              Flow {
                width: parent.width
                spacing: Style.space(4)

                Rectangle {
                  height: Style.space(20)
                  width: execText.implicitWidth + Style.space(8)
                  radius: Style.space(4)
                  color: subjectCard.modelData.execution === "running"
                    ? Qt.rgba(Commons.Color.accent.r, Commons.Color.accent.g, Commons.Color.accent.b, 0.25)
                    : Qt.rgba(Commons.Color.foreground.r, Commons.Color.foreground.g, Commons.Color.foreground.b, 0.08)
                  Text {
                    id: execText
                    anchors.centerIn: parent
                    text: subjectCard.modelData.execution === "running" ? "Running" : "Idle"
                    color: subjectCard.modelData.execution === "running" ? Commons.Color.accent : Commons.Color.foreground
                    font.family: root.uiFont
                    font.pixelSize: Style.font.caption
                  }
                }

                Rectangle {
                  visible: subjectCard.hasLiveAttn
                  height: Style.space(20)
                  width: attnText.implicitWidth + Style.space(8)
                  radius: Style.space(4)
                  color: Qt.rgba(Commons.Color.urgent.r, Commons.Color.urgent.g, Commons.Color.urgent.b, 0.25)
                  Text {
                    id: attnText
                    anchors.centerIn: parent
                    text: "Needs " + (subjectCard.liveAttnList.length > 0 && subjectCard.liveAttnList[0].kind === "answer" ? "Answer" : "Approval")
                    color: Commons.Color.urgent
                    font.family: root.uiFont
                    font.pixelSize: Style.font.caption
                    font.bold: true
                  }
                }

                Rectangle {
                  visible: subjectCard.hasUnread
                  height: Style.space(20)
                  width: unreadText.implicitWidth + Style.space(8)
                  radius: Style.space(4)
                  color: subjectCard.hasFailedUnread
                    ? Qt.rgba(Commons.Color.urgent.r, Commons.Color.urgent.g, Commons.Color.urgent.b, 0.2)
                    : Qt.rgba(0.06, 0.72, 0.50, 0.2)
                  Text {
                    id: unreadText
                    anchors.centerIn: parent
                    text: subjectCard.hasFailedUnread ? "Unread Failure" : "Unread Update"
                    color: subjectCard.hasFailedUnread ? Commons.Color.urgent : Commons.Color.accent
                    font.family: root.uiFont
                    font.pixelSize: Style.font.caption
                  }
                }
              }

              // Concise prompt preview if awaiting attention
              Text {
                visible: subjectCard.hasLiveAttn && subjectCard.liveAttnList[0].prompt !== undefined && subjectCard.liveAttnList[0].prompt !== ""
                text: subjectCard.liveAttnList.length > 0 ? (subjectCard.liveAttnList[0].prompt || "") : ""
                color: Commons.Color.foreground
                font.family: root.uiFont
                font.pixelSize: Style.font.caption
                elide: Text.ElideRight
                maximumLineCount: 1
                width: parent.width
              }
            }
          }
        }
      }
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

    // Top Navigation & Actions Bar
    Column {
      id: chatHeader
      anchors.top: parent.top
      anchors.left: parent.left
      anchors.right: parent.right
      spacing: Style.space(6)

      Row {
        width: parent.width
        spacing: Style.space(6)

        // Back button
        Rectangle {
          id: backBtn
          height: Style.space(24)
          width: backText.implicitWidth + Style.space(12)
          radius: Style.space(4)
          color: Qt.rgba(Commons.Color.foreground.r, Commons.Color.foreground.g, Commons.Color.foreground.b, 0.1)
          border.width: 1
          border.color: Qt.rgba(Commons.Color.foreground.r, Commons.Color.foreground.g, Commons.Color.foreground.b, 0.18)

          Text {
            id: backText
            anchors.centerIn: parent
            text: "← Back"
            color: Commons.Color.foreground
            font.family: root.uiFont
            font.pixelSize: Style.font.caption
            font.bold: true
          }

          MouseArea {
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onClicked: root.goBack()
          }
        }

        // Title + workspace
        Column {
          width: Math.max(Style.space(80), parent.width - backBtn.width - cycleGroup.width - chatHeaderActions.width - Style.space(18))
          anchors.verticalCenter: parent.verticalCenter

          Text {
            text: root.selectedSubject ? (root.selectedSubject.title || root.selectedSubject.id) : root.effectiveSelectedChatId
            color: Commons.Color.foreground
            font.family: root.uiFont
            font.pixelSize: Style.font.body
            font.bold: true
            elide: Text.ElideRight
            maximumLineCount: 1
            width: parent.width
          }

          Text {
            visible: Boolean(root.selectedSubject && root.selectedSubject.workspaceLabel)
            text: root.selectedSubject && root.selectedSubject.workspaceLabel ? root.selectedSubject.workspaceLabel : ""
            color: Commons.Color.muted
            font.family: root.uiFont
            font.pixelSize: Style.font.caption
            elide: Text.ElideRight
            maximumLineCount: 1
            width: parent.width
          }
        }

        // Prev / Next active chat cycle controls
        Row {
          id: cycleGroup
          visible: root.activeChats.length > 0
          spacing: Style.space(4)
          anchors.verticalCenter: parent.verticalCenter

          Rectangle {
            height: Style.space(22)
            width: Style.space(22)
            radius: Style.space(4)
            color: Qt.rgba(Commons.Color.foreground.r, Commons.Color.foreground.g, Commons.Color.foreground.b, 0.08)
            border.width: 1
            border.color: Qt.rgba(Commons.Color.foreground.r, Commons.Color.foreground.g, Commons.Color.foreground.b, 0.15)

            Text {
              anchors.centerIn: parent
              text: "‹"
              color: Commons.Color.foreground
              font.family: root.uiFont
              font.pixelSize: Style.font.body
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
            font.pixelSize: Style.font.caption
          }

          Rectangle {
            height: Style.space(22)
            width: Style.space(22)
            radius: Style.space(4)
            color: Qt.rgba(Commons.Color.foreground.r, Commons.Color.foreground.g, Commons.Color.foreground.b, 0.08)
            border.width: 1
            border.color: Qt.rgba(Commons.Color.foreground.r, Commons.Color.foreground.g, Commons.Color.foreground.b, 0.15)

            Text {
              anchors.centerIn: parent
              text: "›"
              color: Commons.Color.foreground
              font.family: root.uiFont
              font.pixelSize: Style.font.body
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
          spacing: Style.space(4)
          anchors.verticalCenter: parent.verticalCenter

          Rectangle {
            id: openDiffHeaderBtn
            objectName: "openDiffHeaderBtn"
            visible: root.hasDiffCommand
            height: Style.space(22)
            width: chatDiffText.implicitWidth + Style.space(10)
            radius: Style.space(4)
            color: Qt.rgba(Commons.Color.foreground.r, Commons.Color.foreground.g, Commons.Color.foreground.b, 0.1)
            border.width: 1
            border.color: Qt.rgba(Commons.Color.foreground.r, Commons.Color.foreground.g, Commons.Color.foreground.b, 0.22)

            Text {
              id: chatDiffText
              anchors.centerIn: parent
              text: "Open diff"
              color: Commons.Color.foreground
              font.family: root.uiFont
              font.pixelSize: Style.font.caption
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
            height: Style.space(22)
            width: chatStopText.implicitWidth + Style.space(10)
            radius: Style.space(4)
            color: Qt.rgba(Commons.Color.urgent.r, Commons.Color.urgent.g, Commons.Color.urgent.b, 0.2)
            border.width: 1
            border.color: Commons.Color.urgent

            Text {
              id: chatStopText
              anchors.centerIn: parent
              text: "Stop"
              color: Commons.Color.urgent
              font.family: root.uiFont
              font.pixelSize: Style.font.caption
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
            height: Style.space(22)
            width: chatAckText.implicitWidth + Style.space(10)
            radius: Style.space(4)
            color: Commons.Color.accent

            Text {
              id: chatAckText
              anchors.centerIn: parent
              text: "Acknowledge"
              color: Commons.Color.background
              font.family: root.uiFont
              font.pixelSize: Style.font.caption
              font.bold: true
            }

            MouseArea {
              anchors.fill: parent
              cursorShape: Qt.PointingHandCursor
              onClicked: root.submitAcknowledge(root.effectiveSelectedChatId)
            }
          }
        }
      }

      Rectangle {
        width: parent.width
        height: 1
        color: Qt.rgba(Commons.Color.foreground.r, Commons.Color.foreground.g, Commons.Color.foreground.b, 0.1)
      }
    }

    // Scrollable History + Inline Attention Area
    Flickable {
      id: historyFlickable
      anchors.top: chatHeader.bottom
      anchors.topMargin: Style.space(8)
      anchors.left: parent.left
      anchors.right: parent.right
      anchors.bottom: composerArea.visible ? composerArea.top : parent.bottom
      anchors.bottomMargin: composerArea.visible ? Style.space(8) : 0
      contentHeight: historyColumn.implicitHeight
      clip: true
      boundsBehavior: Flickable.StopAtBounds

      Column {
        id: historyColumn
        width: parent.width
        spacing: Style.space(8)

        // Load older turns button
        Rectangle {
          id: loadOlderBtn
          visible: Boolean(root.selectedHistoryState && root.selectedHistoryState.hasMore === true)
          width: parent.width
          height: Style.space(26)
          radius: Style.space(4)
          color: Qt.rgba(Commons.Color.foreground.r, Commons.Color.foreground.g, Commons.Color.foreground.b, 0.08)
          border.width: 1
          border.color: Qt.rgba(Commons.Color.foreground.r, Commons.Color.foreground.g, Commons.Color.foreground.b, 0.16)

          Text {
            anchors.centerIn: parent
            text: root.selectedHistoryState && root.selectedHistoryState.loadingOlder
              ? "Loading older..."
              : "Load older turns"
            color: Commons.Color.accent
            font.family: root.uiFont
            font.pixelSize: Style.font.caption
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
          font.pixelSize: Style.font.caption
          text: {
            if (root.selectedHistoryState && root.selectedHistoryState.loading) return "Loading chat history..."
            if (root.selectedHistoryState && root.selectedHistoryState.error) return root.selectedHistoryState.error
            return "No messages yet."
          }
        }

        // History Entries
        Repeater {
          model: root.selectedHistoryState && Array.isArray(root.selectedHistoryState.entries)
            ? root.selectedHistoryState.entries
            : []

          Item {
            id: entryItem
            required property var modelData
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
              implicitHeight: visible ? (msgCol.implicitHeight + Style.space(12)) : 0
              radius: Style.space(6)
              color: entryItem.modelData.kind === "user_message"
                ? Qt.rgba(Commons.Color.accent.r, Commons.Color.accent.g, Commons.Color.accent.b, 0.12)
                : Qt.rgba(Commons.Color.foreground.r, Commons.Color.foreground.g, Commons.Color.foreground.b, 0.05)
              border.width: 1
              border.color: entryItem.modelData.kind === "user_message"
                ? Qt.rgba(Commons.Color.accent.r, Commons.Color.accent.g, Commons.Color.accent.b, 0.28)
                : Qt.rgba(Commons.Color.foreground.r, Commons.Color.foreground.g, Commons.Color.foreground.b, 0.1)

              Column {
                id: msgCol
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.margins: Style.space(6)
                spacing: Style.space(3)

                Text {
                  text: entryItem.modelData.kind === "user_message" ? "You" : "Tomigarchy"
                  color: entryItem.modelData.kind === "user_message" ? Commons.Color.accent : Commons.Color.muted
                  font.family: root.uiFont
                  font.pixelSize: Style.font.caption
                  font.bold: true
                }

                Text {
                  width: parent.width
                  textFormat: Text.MarkdownText
                  text: entryItem.modelData.markdown || entryItem.modelData.summary || ""
                  color: Commons.Color.foreground
                  font.family: root.uiFont
                  font.pixelSize: Style.font.body
                  wrapMode: Text.Wrap
                }
              }
            }

            // Collapsed 1-line Tool Activity Row (expandable on demand into memory)
            Column {
              id: toolRow
              visible: entryItem.modelData.kind === "tool_activity"
              width: parent.width
              spacing: Style.space(4)

              readonly property bool canInspect: Boolean(
                entryItem.modelData.hasDetail === true ||
                entryItem.modelData.toolType === "command" ||
                entryItem.modelData.toolType === "file_change"
              )
              readonly property var entryArtifacts: Array.isArray(entryItem.modelData.artifacts)
                ? entryItem.modelData.artifacts
                : []
              readonly property bool expanded: root.isDetailExpanded(
                root.effectiveSelectedChatId,
                entryItem.modelData.id || "",
                "",
                entryItem.modelData.turnId || ""
              )
              readonly property var detailState: root.getDetailState(
                root.effectiveSelectedChatId,
                entryItem.modelData.id || "",
                "",
                entryItem.modelData.turnId || ""
              )

              Rectangle {
                width: parent.width
                implicitHeight: Style.space(22)
                radius: Style.space(4)
                color: Qt.rgba(Commons.Color.foreground.r, Commons.Color.foreground.g, Commons.Color.foreground.b, 0.04)

                Row {
                  anchors.fill: parent
                  anchors.leftMargin: Style.space(6)
                  anchors.rightMargin: Style.space(6)
                  spacing: Style.space(6)

                  Rectangle {
                    id: toolKindPill
                    anchors.verticalCenter: parent.verticalCenter
                    height: Style.space(16)
                    width: toolKindTxt.implicitWidth + Style.space(8)
                    radius: Style.space(3)
                    color: Qt.rgba(Commons.Color.foreground.r, Commons.Color.foreground.g, Commons.Color.foreground.b, 0.1)

                    Text {
                      id: toolKindTxt
                      anchors.centerIn: parent
                      text: entryItem.modelData.toolType === "command"
                        ? "CMD"
                        : (entryItem.modelData.toolType === "file_change" ? "FILE" : "TOOL")
                      color: Commons.Color.muted
                      font.family: root.uiFont
                      font.pixelSize: Style.font.caption
                      font.bold: true
                    }
                  }

                  Text {
                    anchors.verticalCenter: parent.verticalCenter
                    width: Math.max(0, parent.width - toolKindPill.width - (toolInspectBtn.visible ? (toolInspectBtn.width + Style.space(6)) : 0) - Style.space(6))
                    text: entryItem.modelData.summary || ""
                    color: Commons.Color.muted
                    font.family: root.uiFont
                    font.pixelSize: Style.font.caption
                    maximumLineCount: 1
                    elide: Text.ElideRight
                    wrapMode: Text.NoWrap
                  }

                  Rectangle {
                    id: toolInspectBtn
                    objectName: "inspectToolBtn"
                    visible: toolRow.canInspect
                    anchors.verticalCenter: parent.verticalCenter
                    height: Style.space(16)
                    width: toolInspectTxt.implicitWidth + Style.space(8)
                    radius: Style.space(3)
                    color: toolRow.expanded
                      ? Qt.rgba(Commons.Color.accent.r, Commons.Color.accent.g, Commons.Color.accent.b, 0.2)
                      : Qt.rgba(Commons.Color.foreground.r, Commons.Color.foreground.g, Commons.Color.foreground.b, 0.08)

                    Text {
                      id: toolInspectTxt
                      anchors.centerIn: parent
                      text: toolRow.expanded ? "Hide" : "Inspect"
                      color: toolRow.expanded ? Commons.Color.accent : Commons.Color.muted
                      font.family: root.uiFont
                      font.pixelSize: Style.font.caption
                      font.bold: true
                    }

                    MouseArea {
                      anchors.fill: parent
                      cursorShape: Qt.PointingHandCursor
                      onClicked: root.toggleDetail(
                        root.effectiveSelectedChatId,
                        entryItem.modelData.id || "",
                        "",
                        entryItem.modelData.turnId || ""
                      )
                    }
                  }
                }
              }

              // Inline workspace artifact opener chips when not expanded
              Flow {
                visible: !toolRow.expanded && toolRow.entryArtifacts.length > 0
                width: parent.width
                spacing: Style.space(4)

                Repeater {
                  model: toolRow.entryArtifacts

                  Rectangle {
                    id: inlineArtifactChip
                    objectName: "artifactOpenBtn"
                    required property var modelData
                    height: Style.space(18)
                    width: Math.min(parent.width, inlineArtifactTxt.implicitWidth + Style.space(10))
                    radius: Style.space(3)
                    color: Qt.rgba(Commons.Color.accent.r, Commons.Color.accent.g, Commons.Color.accent.b, 0.12)
                    border.width: 1
                    border.color: Qt.rgba(Commons.Color.accent.r, Commons.Color.accent.g, Commons.Color.accent.b, 0.3)

                    Text {
                      id: inlineArtifactTxt
                      anchors.centerIn: parent
                      width: Math.min(implicitWidth, parent.width - Style.space(8))
                      text: "↗ " + (inlineArtifactChip.modelData ? inlineArtifactChip.modelData.path : "")
                      color: Commons.Color.accent
                      font.family: root.uiFont
                      font.pixelSize: Style.font.caption
                      elide: Text.ElideMiddle
                      maximumLineCount: 1
                    }

                    MouseArea {
                      anchors.fill: parent
                      cursorShape: Qt.PointingHandCursor
                      onClicked: {
                        if (inlineArtifactChip.modelData && inlineArtifactChip.modelData.path) {
                          root.openArtifact(root.effectiveSelectedChatId, inlineArtifactChip.modelData.path)
                        }
                      }
                    }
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
              implicitHeight: visible ? (noticeTxt.implicitHeight + Style.space(8)) : 0
              radius: Style.space(4)
              color: Qt.rgba(Commons.Color.foreground.r, Commons.Color.foreground.g, Commons.Color.foreground.b, 0.04)

              Text {
                id: noticeTxt
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.margins: Style.space(4)
                text: entryItem.modelData.markdown || entryItem.modelData.summary || ""
                color: Commons.Color.muted
                font.family: root.uiFont
                font.pixelSize: Style.font.caption
                wrapMode: Text.Wrap
              }
            }
          }
        }

        // Live attention items from snapshot not already in history entries
        Repeater {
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
      spacing: Style.space(6)

      Rectangle {
        id: composerContainer
        width: parent.width - composerButtonsRow.width - Style.space(6)
        height: Style.space(28)
        radius: Style.space(4)
        color: Qt.rgba(Commons.Color.background.r, Commons.Color.background.g, Commons.Color.background.b, 0.45)
        border.width: 1
        border.color: Qt.rgba(Commons.Color.foreground.r, Commons.Color.foreground.g, Commons.Color.foreground.b, 0.18)

        TextInput {
          id: chatPromptInput
          anchors.fill: parent
          anchors.margins: Style.space(4)
          verticalAlignment: TextInput.AlignVCenter
          color: Commons.Color.foreground
          font.family: root.uiFont
          font.pixelSize: Style.font.caption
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
            font.pixelSize: Style.font.caption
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
        spacing: Style.space(4)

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
            height: Style.space(28)
            width: composerActionTxt.implicitWidth + Style.space(12)
            radius: Style.space(4)
            color: composerActionBtn.modelData.accent
              ? Qt.rgba(Commons.Color.accent.r, Commons.Color.accent.g, Commons.Color.accent.b, 0.25)
              : Qt.rgba(Commons.Color.foreground.r, Commons.Color.foreground.g, Commons.Color.foreground.b, 0.1)
            border.width: 1
            border.color: composerActionBtn.modelData.accent
              ? Commons.Color.accent
              : Qt.rgba(Commons.Color.foreground.r, Commons.Color.foreground.g, Commons.Color.foreground.b, 0.25)

            Text {
              id: composerActionTxt
              anchors.centerIn: parent
              text: composerActionBtn.modelData.label
              color: composerActionBtn.modelData.accent ? Commons.Color.accent : Commons.Color.foreground
              font.family: root.uiFont
              font.pixelSize: Style.font.caption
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
  }
}
