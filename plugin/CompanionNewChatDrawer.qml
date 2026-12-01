import QtQuick
import qs.Commons as Commons
import "AvatarLoader.js" as Helpers
import "ProviderHelpers.js" as ProviderHelpers

Rectangle {
  id: root
  objectName: "newChatDrawer"

  property var controller: null
  property var providersList: []
  property string uiFont: Commons.Style.font.family
  property bool open: false

  property string newChatMode: "same-as-last"
  property string selectedLaunchInstanceId: ""
  property bool _userEditedLaunchFields: false
  property bool launchingNewChat: false
  property string newChatError: ""
  property string historicalResumeError: ""
  property string resumingHistoricalId: ""

  readonly property var lastLaunchConfig: root.controller && root.controller.lastLaunchConfig
    ? root.controller.lastLaunchConfig
    : null
  readonly property string lastLaunchSummary: Helpers.formatLaunchSummary(root.lastLaunchConfig)
  readonly property var historicalChats: root.controller && Array.isArray(root.controller.historicalSearchResults)
    ? root.controller.historicalSearchResults
    : []
  readonly property bool historicalSearchLoading: Boolean(root.controller && root.controller.historicalSearchLoading)
  readonly property string historicalSearchError: root.controller && typeof root.controller.historicalSearchError === "string"
    ? root.controller.historicalSearchError
    : ""

  signal closeDrawerRequested()
  signal chatResumed(string subjectId)

  readonly property bool primaryInputFocused: Boolean(newChatPromptInput && newChatPromptInput.inputFocused)

  function focusPrimaryInput() {
    if (!newChatPromptInput) return false
    newChatPromptInput.focusInput()
    return true
  }

  visible: root.open
  implicitHeight: visible ? (newThreadCol.implicitHeight + Commons.Style.space(16)) : 0
  radius: Commons.Style.cornerRadius > 0 ? Commons.Style.cornerRadius : Commons.Style.space(6)
  color: Commons.Util.alpha(Commons.Color.foreground, 0.04)
  border.width: 1
  border.color: Commons.Util.alpha(Commons.Color.foreground, 0.08)

  function syncLaunchFieldsFromLast() {
    if (root._userEditedLaunchFields) return
    var cfg = root.lastLaunchConfig
    if (workspaceInput) {
      workspaceInput.text = (cfg && cfg.cwd) ? cfg.cwd : ""
    }
    if (modelInput) {
      modelInput.text = (cfg && cfg.model) ? cfg.model : ""
    }
    root.selectedLaunchInstanceId = (cfg && cfg.providerInstanceId) ? cfg.providerInstanceId : ""
  }

  function openHistoricalSearch(query) {
    var q = typeof query === "string" ? query.trim() : ""
    if (historicalSearchInput) {
      historicalSearchInput.text = q
    }
    if (root.open) {
      if (root.controller && typeof root.controller.searchHistoricalChats === "function") {
        root.controller.searchHistoricalChats(q)
      }
    }
  }

  onLastLaunchConfigChanged: syncLaunchFieldsFromLast()

  onNewChatModeChanged: {
    root.newChatError = ""
  }

  onOpenChanged: {
    if (root.open) {
      root.newChatMode = "same-as-last"
      root._userEditedLaunchFields = false
      root.launchingNewChat = false
      root.newChatError = ""
      root.historicalResumeError = ""
      root.resumingHistoricalId = ""
      syncLaunchFieldsFromLast()
      if (root.controller && typeof root.controller.loadNewChatContext === "function") {
        root.controller.loadNewChatContext(historicalSearchInput ? historicalSearchInput.text : "")
      }
    }
  }

  function submitNewChat() {
    if (root.launchingNewChat) return
    var promptText = newChatPromptInput ? newChatPromptInput.text.trim() : ""
    root.newChatError = ""

    var payload
    if (root.newChatMode === "blank") {
      if (promptText === "") {
        root.newChatError = "Enter a prompt to start a blank chat."
        return
      }
      payload = {
        mode: "blank",
        prompt: promptText
      }
    } else {
      var ws = workspaceInput ? workspaceInput.text.trim() : ""
      if (ws === "" && !root.lastLaunchConfig) {
        root.newChatError = "Enter a workspace directory or switch to Blank."
        return
      }
      var mod = modelInput ? modelInput.text.trim() : ""
      var inst = root.selectedLaunchInstanceId ? root.selectedLaunchInstanceId.trim() : ""
      payload = {
        mode: "same-as-last",
        workspace: ws,
        providerInstanceId: inst,
        model: mod,
        prompt: promptText
      }
    }

    if (root.controller && typeof root.controller.startNewChat === "function") {
      root.launchingNewChat = true
      root.controller.startNewChat(payload, function(ok, errMsg) {
        root.launchingNewChat = false
        if (ok) {
          root.newChatError = ""
          if (newChatPromptInput) newChatPromptInput.clear()
          root.closeDrawerRequested()
        } else {
          root.newChatError = errMsg || "Could not start chat."
        }
      })
    }
  }

  function resumeHistoricalChat(subjectId, canResume) {
    if (!subjectId || canResume === false || root.resumingHistoricalId !== "") return
    root.historicalResumeError = ""
    if (!root.controller || typeof root.controller.resumeSubject !== "function") return
    root.resumingHistoricalId = subjectId
    root.controller.resumeSubject(subjectId, "", function(ok, errMsg) {
      root.resumingHistoricalId = ""
      if (ok) {
        root.historicalResumeError = ""
        root.closeDrawerRequested()
        root.chatResumed(subjectId)
      } else {
        root.historicalResumeError = errMsg || "Could not resume chat."
      }
    })
  }

  Timer {
    id: historicalSearchDebounce
    interval: 120
    repeat: false
    onTriggered: {
      if (root.controller && typeof root.controller.searchHistoricalChats === "function") {
        root.controller.searchHistoricalChats(historicalSearchInput ? historicalSearchInput.text : "")
      }
    }
  }

  component SelectablePill: Rectangle {
    id: pill
    property bool selected: false
    property string labelText: ""
    property string mouseAreaObjectName: ""
    signal clicked()

    implicitWidth: pillText.implicitWidth + Commons.Style.space(10)
    radius: Commons.Style.space(4)
    color: selected
      ? Commons.Util.alpha(Commons.Color.accent, 0.22)
      : Commons.Util.alpha(Commons.Color.foreground, 0.06)
    border.width: 1
    border.color: selected
      ? Commons.Color.accent
      : Commons.Util.alpha(Commons.Color.foreground, 0.14)

    Text {
      id: pillText
      anchors.centerIn: parent
      text: pill.labelText
      color: pill.selected ? Commons.Color.accent : Commons.Color.foreground
      font.family: root.uiFont
      font.pixelSize: Commons.Style.font.caption
      font.bold: pill.selected
    }

    MouseArea {
      objectName: pill.mouseAreaObjectName
      anchors.fill: parent
      cursorShape: Qt.PointingHandCursor
      onClicked: pill.clicked()
    }
  }

  Column {
    id: newThreadCol
    anchors.left: parent.left
    anchors.right: parent.right
    anchors.top: parent.top
    anchors.margins: Commons.Style.space(8)
    spacing: Commons.Style.space(8)

    // Mode selector: Same as last (preselected) vs Blank (scratch workspace)
    Row {
      id: newChatModeRow
      width: parent.width
      spacing: Commons.Style.space(6)

      Repeater {
        model: [
          { id: "same-as-last", label: "Same as last", objName: "newChatModeSameAsLast" },
          { id: "blank", label: "Blank", objName: "newChatModeBlank" }
        ]

        SelectablePill {
          required property var modelData
          objectName: modelData.objName
          mouseAreaObjectName: modelData.objName + "MouseArea"
          height: Commons.Style.space(24)
          width: Math.floor((newChatModeRow.width - Commons.Style.space(6)) / 2)
          selected: root.newChatMode === modelData.id
          labelText: modelData.label
          onClicked: root.newChatMode = modelData.id
        }
      }
    }

    // Same as last mode summary + inline adjustments
    Column {
      id: sameAsLastSection
      visible: root.newChatMode === "same-as-last"
      width: parent.width
      spacing: Commons.Style.space(6)

      Text {
        objectName: "lastLaunchSummaryText"
        width: parent.width
        text: root.lastLaunchSummary !== ""
          ? ("Last: " + root.lastLaunchSummary)
          : "No previous launch yet — set a workspace or choose Blank."
        color: Commons.Color.muted
        font.family: root.uiFont
        font.pixelSize: Commons.Style.font.caption
        elide: Text.ElideRight
      }

      CompanionTextInput {
        id: workspaceInput
        objectName: "newChatWorkspaceInput"
        width: parent.width
        uiFont: root.uiFont
        placeholder: "Workspace directory (e.g. ~/projects/my-app)"
        onTextEdited: {
          root._userEditedLaunchFields = true
          root.newChatError = ""
        }
        onSubmitted: root.submitNewChat()
      }

      // Optional inline provider instance pills
      Flow {
        visible: root.providersList.length > 0
        width: parent.width
        spacing: Commons.Style.space(4)

        Repeater {
          model: root.providersList

          SelectablePill {
            required property var modelData
            readonly property string instId: modelData.instanceId || modelData.providerId || ""
            height: Commons.Style.space(20)
            width: implicitWidth
            selected: root.selectedLaunchInstanceId === instId
            labelText: modelData.label || ProviderHelpers.formatProviderBadge(modelData.providerId, modelData.instanceId)
            mouseAreaObjectName: "launchProviderChip_" + instId
            onClicked: {
              var prevInst = root.selectedLaunchInstanceId
              root._userEditedLaunchFields = true
              root.selectedLaunchInstanceId = instId
              if (prevInst !== instId && root.lastLaunchConfig && modelInput && modelInput.text === root.lastLaunchConfig.model) {
                modelInput.text = ""
              }
            }
          }
        }
      }

      CompanionTextInput {
        id: modelInput
        objectName: "newChatModelInput"
        width: parent.width
        uiFont: root.uiFont
        placeholder: "Model (optional, defaults to last or provider default)"
        onTextEdited: root._userEditedLaunchFields = true
        onSubmitted: root.submitNewChat()
      }
    }

    // Blank mode helper copy (uses default provider + isolated Tomigarchy scratch workspace)
    Text {
      id: blankModeHint
      objectName: "blankModeHintText"
      visible: root.newChatMode === "blank"
      width: parent.width
      wrapMode: Text.WordWrap
      text: "Starts with the default provider in an isolated Tomigarchy scratch workspace."
      color: Commons.Color.muted
      font.family: root.uiFont
      font.pixelSize: Commons.Style.font.caption
    }

    // Prompt input + Launch CTA
    Row {
      width: parent.width
      spacing: Commons.Style.space(6)

      CompanionTextInput {
        id: newChatPromptInput
        objectName: "newChatPromptInput"
        width: parent.width - launchBtn.width - Commons.Style.space(6)
        uiFont: root.uiFont
        placeholder: root.newChatMode === "blank" ? "Ask anything (required)..." : "Prompt (optional)"
        onTextEdited: root.newChatError = ""
        onSubmitted: root.submitNewChat()
      }

      Rectangle {
        id: launchBtn
        objectName: "newChatLaunchButton"
        readonly property bool blankPromptEmpty: root.newChatMode === "blank" && newChatPromptInput.text.trim() === ""
        width: launchText.implicitWidth + Commons.Style.space(16)
        height: Commons.Style.space(26)
        radius: Commons.Style.space(4)
        color: (blankPromptEmpty || root.launchingNewChat)
          ? Commons.Util.alpha(Commons.Color.accent, 0.35)
          : Commons.Color.accent

        Text {
          id: launchText
          anchors.centerIn: parent
          text: root.launchingNewChat ? "Launching..." : "Launch"
          color: Commons.Color.background
          font.family: root.uiFont
          font.pixelSize: Commons.Style.font.caption
          font.bold: true
        }

        MouseArea {
          objectName: "newChatLaunchMouseArea"
          anchors.fill: parent
          enabled: !root.launchingNewChat
          cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
          onClicked: root.submitNewChat()
        }
      }
    }

    Text {
      objectName: "newChatErrorText"
      visible: root.newChatError !== ""
      width: parent.width
      wrapMode: Text.WordWrap
      text: root.newChatError
      color: Commons.Color.urgent
      font.family: root.uiFont
      font.pixelSize: Commons.Style.font.caption
    }

    // Divider before Historical Chat Resume Search
    Rectangle {
      width: parent.width
      height: 1
      color: Commons.Util.alpha(Commons.Color.foreground, 0.1)
    }

    // Searchable Historical Chat Resumption
    Column {
      id: historicalResumeSection
      objectName: "historicalResumeSection"
      width: parent.width
      spacing: Commons.Style.space(6)

      Text {
        text: "RESUME HISTORICAL CHAT"
        color: Commons.Color.muted
        font.family: root.uiFont
        font.pixelSize: Commons.Style.font.caption
        font.bold: true
      }

      CompanionTextInput {
        id: historicalSearchInput
        objectName: "historicalSearchInput"
        width: parent.width
        uiFont: root.uiFont
        placeholder: "Search by title or workspace..."
        onTextChanged: if (root.open) historicalSearchDebounce.restart()
        onSubmitted: {
          historicalSearchDebounce.stop()
          if (root.controller && typeof root.controller.searchHistoricalChats === "function") {
            root.controller.searchHistoricalChats(historicalSearchInput.text)
          }
        }
      }

      Text {
        visible: root.historicalSearchLoading || root.historicalSearchError !== "" || root.historicalChats.length === 0
        width: parent.width
        wrapMode: Text.WordWrap
        color: root.historicalSearchError !== "" ? Commons.Color.urgent : Commons.Color.muted
        font.family: root.uiFont
        font.pixelSize: Commons.Style.font.caption
        text: {
          if (root.historicalSearchLoading) return "Searching historical chats..."
          if (root.historicalSearchError !== "") return root.historicalSearchError
          return "No matching historical chats."
        }
      }

      Text {
        objectName: "historicalResumeErrorText"
        visible: root.historicalResumeError !== ""
        width: parent.width
        wrapMode: Text.WordWrap
        color: Commons.Color.urgent
        font.family: root.uiFont
        font.pixelSize: Commons.Style.font.caption
        text: root.historicalResumeError
      }

      Repeater {
        model: root.historicalChats

        Rectangle {
          id: historicalRow
          required property var modelData
          required property int index
          readonly property bool resumable: historicalRow.modelData.canResume !== false
          readonly property bool isResuming: root.resumingHistoricalId === historicalRow.modelData.id
          objectName: "historicalResultRow_" + index
          width: parent.width
          implicitHeight: histRowContent.implicitHeight + Commons.Style.space(10)
          radius: Commons.Style.space(4)
          color: Commons.Util.alpha(Commons.Color.foreground, 0.05)
          border.width: 1
          border.color: Commons.Util.alpha(Commons.Color.foreground, 0.1)

          Row {
            id: histRowContent
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            anchors.margins: Commons.Style.space(6)
            spacing: Commons.Style.space(6)

            Column {
              width: Math.max(0, parent.width - resumeHistBtn.width - Commons.Style.space(6))
              spacing: Commons.Style.space(2)

              Text {
                width: parent.width
                text: historicalRow.modelData.title || historicalRow.modelData.id
                color: Commons.Color.foreground
                font.family: root.uiFont
                font.pixelSize: Commons.Style.font.caption
                font.bold: true
                elide: Text.ElideRight
              }

              Text {
                width: parent.width
                text: {
                  var parts = []
                  if (historicalRow.modelData.workspaceLabel) parts.push(historicalRow.modelData.workspaceLabel)
                  var badge = ProviderHelpers.formatProviderBadge(
                    historicalRow.modelData.providerId,
                    historicalRow.modelData.providerInstanceId
                  )
                  if (badge) parts.push(badge)
                  return parts.join(" · ")
                }
                visible: text !== ""
                color: Commons.Color.muted
                font.family: root.uiFont
                font.pixelSize: Commons.Style.font.caption
                elide: Text.ElideRight
              }
            }

            Rectangle {
              id: resumeHistBtn
              anchors.verticalCenter: parent.verticalCenter
              height: Commons.Style.space(22)
              width: resumeHistTxt.implicitWidth + Commons.Style.space(12)
              radius: Commons.Style.space(4)
              color: historicalRow.resumable
                ? Commons.Util.alpha(Commons.Color.accent, 0.2)
                : Commons.Util.alpha(Commons.Color.foreground, 0.06)
              border.width: 1
              border.color: historicalRow.resumable
                ? Commons.Color.accent
                : Commons.Util.alpha(Commons.Color.foreground, 0.16)
              opacity: historicalRow.resumable ? 1.0 : 0.55

              Text {
                id: resumeHistTxt
                anchors.centerIn: parent
                text: historicalRow.isResuming
                  ? "Resuming..."
                  : (historicalRow.resumable ? "Resume" : "Unavailable")
                color: historicalRow.resumable ? Commons.Color.accent : Commons.Color.muted
                font.family: root.uiFont
                font.pixelSize: Commons.Style.font.caption
                font.bold: historicalRow.resumable
              }

              MouseArea {
                objectName: "resumeHistoricalMouseArea_" + historicalRow.index
                anchors.fill: parent
                enabled: historicalRow.resumable && root.resumingHistoricalId === ""
                cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                onClicked: root.resumeHistoricalChat(historicalRow.modelData.id, historicalRow.resumable)
              }
            }
          }
        }
      }
    }
  }
}
