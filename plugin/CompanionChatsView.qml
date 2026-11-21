import QtQuick
import QtQuick.Controls
import Quickshell
import qs.Commons as Commons
import "AvatarLoader.js" as Helpers

Item {
  id: root

  property var controller: null
  property var snapshot: null
  property bool detached: false
  property string uiFont: Commons.Style.font.family
  property string selectedSubjectId: ""
  property bool newThreadDrawerOpen: false
  property string newChatMode: "same-as-last"
  property string selectedLaunchInstanceId: ""
  property bool _userEditedLaunchFields: false
  property real conversationHeight: Commons.Style.space(500)

  readonly property var subjectsList: Helpers.getActiveChats(root.snapshot)
  readonly property var selectedSubject: Helpers.findSubjectById(root.subjectsList, root.selectedSubjectId)
    || Helpers.findSubjectById(root.snapshot && Array.isArray(root.snapshot.subjects) ? root.snapshot.subjects : [], root.selectedSubjectId)
  readonly property bool inConversationView: root.selectedSubjectId !== ""
  readonly property var providersList: root.snapshot && root.snapshot.engine && root.snapshot.engine.providers
    ? root.snapshot.engine.providers
    : []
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
  readonly property var unhealthyProvidersList: Helpers.unhealthyProviders(root.providersList)
  readonly property string providerAlertText: Helpers.providerAlertSummary(root.providersList)
  readonly property bool providerAlertVisible: root.unhealthyProvidersList.length > 0
  readonly property bool engineConnected: !!(root.snapshot && root.snapshot.engine && root.snapshot.engine.connected)

  signal openSettingsRequested()
  signal selectSubjectRequested(string subjectId)
  signal clearSelectedSubjectRequested()
  signal closeRequested()

  function syncLaunchFieldsFromLast() {
    if (root._userEditedLaunchFields) return
    var cfg = root.lastLaunchConfig
    if (!cfg) return
    if (workspaceInput && cfg.cwd) {
      workspaceInput.text = cfg.cwd
    }
    if (modelInput && cfg.model) {
      modelInput.text = cfg.model
    }
    if (cfg.providerInstanceId) {
      root.selectedLaunchInstanceId = cfg.providerInstanceId
    }
  }

  onLastLaunchConfigChanged: syncLaunchFieldsFromLast()

  onNewThreadDrawerOpenChanged: {
    if (root.newThreadDrawerOpen) {
      root.newChatMode = "same-as-last"
      root._userEditedLaunchFields = false
      syncLaunchFieldsFromLast()
      if (root.controller && typeof root.controller.loadNewChatContext === "function") {
        root.controller.loadNewChatContext(historicalSearchInput ? historicalSearchInput.text : "")
      }
    }
  }

  function submitNewChat() {
    var promptText = newChatPromptInput ? newChatPromptInput.text.trim() : ""
    if (root.newChatMode === "blank") {
      if (controller && typeof controller.startNewChat === "function") {
        controller.startNewChat({
          mode: "blank",
          prompt: promptText
        })
      }
      if (newChatPromptInput) newChatPromptInput.clear()
      root.newThreadDrawerOpen = false
      return
    }

    var ws = workspaceInput ? workspaceInput.text.trim() : ""
    var mod = modelInput ? modelInput.text.trim() : ""
    var inst = root.selectedLaunchInstanceId ? root.selectedLaunchInstanceId.trim() : ""
    if (controller && typeof controller.startNewChat === "function") {
      controller.startNewChat({
        mode: "same-as-last",
        workspace: ws,
        providerInstanceId: inst,
        model: mod,
        prompt: promptText
      })
    } else if (controller && typeof controller.startThread === "function") {
      controller.startThread(ws, promptText)
    }
    if (newChatPromptInput) newChatPromptInput.clear()
    root.newThreadDrawerOpen = false
  }

  function submitThread(workspace, prompt) {
    if (controller && typeof controller.startThread === "function") {
      controller.startThread(workspace, prompt)
    }
  }

  function resumeHistoricalChat(subjectId) {
    if (!subjectId) return
    var promptText = newChatPromptInput ? newChatPromptInput.text.trim() : ""
    if (controller && typeof controller.resumeSubject === "function") {
      controller.resumeSubject(subjectId, promptText)
    }
    if (newChatPromptInput) newChatPromptInput.clear()
    root.newThreadDrawerOpen = false
    root.selectSubjectRequested(subjectId)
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

  implicitHeight: root.inConversationView ? root.conversationHeight : listCol.implicitHeight

  // =========================================================================
  // Single-Chat Conversation View (Drill-Down on Docked & Detached)
  // =========================================================================
  CompanionChatDetailView {
    id: detailView
    visible: root.inConversationView
    width: parent.width
    height: root.conversationHeight
    controller: root.controller
    subject: root.selectedSubject
    subjectId: root.selectedSubjectId
    detached: root.detached
    uiFont: root.uiFont
    onBackRequested: root.clearSelectedSubjectRequested()
    onCloseRequested: root.closeRequested()
  }

  // =========================================================================
  // Active Chats List View
  // =========================================================================
  Column {
    id: listCol
    visible: !root.inConversationView
    width: parent.width
    spacing: Commons.Style.space(10)

    // ---------------------------------- Compact Operational Header
    Column {
      id: compactHeader
      objectName: "compactHeader"
      width: parent.width
      spacing: Commons.Style.space(6)

      Row {
        id: compactTitleRow
        width: parent.width
        spacing: Commons.Style.space(6)

        Text {
          id: activeChatsHeading
          text: "ACTIVE CHATS"
          color: Commons.Color.muted
          font.family: root.uiFont
          font.pixelSize: Commons.Style.font.caption
          font.bold: true
          anchors.verticalCenter: parent.verticalCenter
        }

        // Compact Connection Badge when Detached (Docked displays it in Hero)
        CompanionConnectionBadge {
          id: detachedConnBadge
          visible: root.detached
          anchors.verticalCenter: parent.verticalCenter
          connected: root.engineConnected
          uiFont: root.uiFont
        }

        Item {
          width: Math.max(
            0,
            parent.width
              - activeChatsHeading.implicitWidth
              - (root.detached ? (detachedConnBadge.width + Commons.Style.space(6)) : 0)
              - (root.detached ? (detachedCloseBtn.width + Commons.Style.space(6)) : 0)
              - Commons.Style.space(6)
          )
          height: 1
        }

        // Close Overlay button (Detached only)
        CompanionCloseButton {
          id: detachedCloseBtn
          visible: root.detached
          anchors.verticalCenter: parent.verticalCenter
          uiFont: root.uiFont
          onCloseRequested: root.closeRequested()
        }
      }

      Flow {
        id: headerActionsRow
        objectName: "compactHeaderActions"
        width: parent.width
        spacing: Commons.Style.space(6)

        // + New Chat Launcher
        Rectangle {
          id: newChatBtn
          objectName: "newChatButton"
          height: Commons.Style.space(22)
          width: Math.min(parent.width, newChatText.implicitWidth + Commons.Style.space(12))
          radius: Commons.Style.cornerRadius > 0 ? Commons.Style.cornerRadius : Commons.Style.space(4)
          color: root.newThreadDrawerOpen
            ? Commons.Util.alpha(Commons.Color.accent, 0.2)
            : Commons.Util.alpha(Commons.Color.foreground, 0.08)
          border.width: 1
          border.color: root.newThreadDrawerOpen
            ? Commons.Color.accent
            : Commons.Util.alpha(Commons.Color.foreground, 0.15)

          Text {
            id: newChatText
            anchors.centerIn: parent
            text: root.newThreadDrawerOpen ? "Hide" : "+ New Chat"
            color: root.newThreadDrawerOpen ? Commons.Color.accent : Commons.Color.foreground
            font.family: root.uiFont
            font.pixelSize: Commons.Style.font.caption
            font.bold: true
          }

          MouseArea {
            objectName: "newChatMouseArea"
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onClicked: root.newThreadDrawerOpen = !root.newThreadDrawerOpen
          }
        }

        // Multi-monitor Screen Switcher (Detached only, multi-monitor)
        Rectangle {
          id: screenSwitchBtn
          objectName: "detachedScreenSwitchButton"
          visible: root.detached && Quickshell.screens && Quickshell.screens.length > 1
          height: Commons.Style.space(22)
          width: Math.min(parent.width, screenSwitchText.implicitWidth + Commons.Style.space(12))
          radius: Commons.Style.cornerRadius > 0 ? Commons.Style.cornerRadius : Commons.Style.space(4)
          color: Commons.Util.alpha(Commons.Color.foreground, 0.08)
          border.width: 1
          border.color: Commons.Util.alpha(Commons.Color.foreground, 0.18)

          Text {
            id: screenSwitchText
            anchors.centerIn: parent
            width: Math.min(implicitWidth, parent.width - Commons.Style.space(12))
            text: "Screen: " + (root.controller && root.controller.petScreen && root.controller.petScreen.name ? root.controller.petScreen.name : "Display")
            color: Commons.Color.foreground
            font.family: root.uiFont
            font.pixelSize: Commons.Style.font.caption
            elide: Text.ElideRight
          }

          MouseArea {
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onClicked: {
              if (root.controller && typeof root.controller.cyclePetScreen === "function") {
                root.controller.cyclePetScreen()
              }
            }
          }
        }

        // Surface Detach / Dock Toggle
        CompanionSurfaceToggleButton {
          id: surfaceToggleBtn
          objectName: "surfaceToggleButton"
          width: Math.min(parent.width, implicitWidth)
          controller: root.controller
          detached: root.detached
          uiFont: root.uiFont
        }
      }
    }

    // ---------------------------------- Conditional Provider Alert Banner
    Rectangle {
      id: providerAlertBanner
      objectName: "providerAlertBanner"
      visible: root.providerAlertVisible
      width: parent.width
      implicitHeight: alertRow.implicitHeight + Commons.Style.space(12)
      radius: Commons.Style.cornerRadius > 0 ? Commons.Style.cornerRadius : Commons.Style.space(6)
      color: Commons.Util.alpha(Commons.Color.urgent, 0.14)
      border.width: 1
      border.color: Commons.Color.urgent

      Row {
        id: alertRow
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        anchors.margins: Commons.Style.space(8)
        spacing: Commons.Style.space(6)

        Text {
          text: "⚠"
          color: Commons.Color.urgent
          font.family: root.uiFont
          font.pixelSize: Commons.Style.font.caption
          font.bold: true
          anchors.verticalCenter: parent.verticalCenter
        }

        Text {
          width: parent.width - Commons.Style.space(24)
          text: root.providerAlertText
          color: Commons.Color.urgent
          font.family: root.uiFont
          font.pixelSize: Commons.Style.font.caption
          font.bold: true
          wrapMode: Text.WordWrap
          anchors.verticalCenter: parent.verticalCenter
        }
      }

      MouseArea {
        objectName: "providerAlertMouseArea"
        anchors.fill: parent
        cursorShape: Qt.PointingHandCursor
        onClicked: root.openSettingsRequested()
      }
    }

    // ---------------------------------- + New Chat Composer & Historical Resume Drawer
    Rectangle {
      id: newThreadDrawer
      objectName: "newChatDrawer"
      visible: root.newThreadDrawerOpen
      width: parent.width
      implicitHeight: visible ? (newThreadCol.implicitHeight + Commons.Style.space(16)) : 0
      radius: Commons.Style.cornerRadius > 0 ? Commons.Style.cornerRadius : Commons.Style.space(6)
      color: Commons.Util.alpha(Commons.Color.foreground, 0.04)
      border.width: 1
      border.color: Commons.Util.alpha(Commons.Color.foreground, 0.08)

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

            Rectangle {
              required property var modelData
              readonly property bool selected: root.newChatMode === modelData.id
              objectName: modelData.objName
              height: Commons.Style.space(24)
              width: Math.floor((newChatModeRow.width - Commons.Style.space(6)) / 2)
              radius: Commons.Style.space(4)
              color: selected
                ? Commons.Util.alpha(Commons.Color.accent, 0.22)
                : Commons.Util.alpha(Commons.Color.foreground, 0.06)
              border.width: 1
              border.color: selected
                ? Commons.Color.accent
                : Commons.Util.alpha(Commons.Color.foreground, 0.14)

              Text {
                anchors.centerIn: parent
                text: modelData.label
                color: selected ? Commons.Color.accent : Commons.Color.foreground
                font.family: root.uiFont
                font.pixelSize: Commons.Style.font.caption
                font.bold: selected
              }

              MouseArea {
                objectName: modelData.objName + "MouseArea"
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                onClicked: root.newChatMode = modelData.id
              }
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
            onTextEdited: root._userEditedLaunchFields = true
            onSubmitted: root.submitNewChat()
          }

          // Optional inline provider instance pills
          Flow {
            visible: root.providersList.length > 0
            width: parent.width
            spacing: Commons.Style.space(4)

            Repeater {
              model: root.providersList

              Rectangle {
                required property var modelData
                readonly property string instId: modelData.instanceId || modelData.providerId || ""
                readonly property bool isChosen: root.selectedLaunchInstanceId === instId
                height: Commons.Style.space(20)
                width: provChipText.implicitWidth + Commons.Style.space(10)
                radius: Commons.Style.space(4)
                color: isChosen
                  ? Commons.Util.alpha(Commons.Color.accent, 0.22)
                  : Commons.Util.alpha(Commons.Color.foreground, 0.06)
                border.width: 1
                border.color: isChosen
                  ? Commons.Color.accent
                  : Commons.Util.alpha(Commons.Color.foreground, 0.14)

                Text {
                  id: provChipText
                  anchors.centerIn: parent
                  text: modelData.label || Helpers.formatProviderBadge(modelData.providerId, modelData.instanceId)
                  color: isChosen ? Commons.Color.accent : Commons.Color.foreground
                  font.family: root.uiFont
                  font.pixelSize: Commons.Style.font.caption
                  font.bold: isChosen
                }

                MouseArea {
                  objectName: "launchProviderChip_" + instId
                  anchors.fill: parent
                  cursorShape: Qt.PointingHandCursor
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
            placeholder: root.newChatMode === "blank" ? "Ask anything..." : "Prompt (optional)"
            onSubmitted: root.submitNewChat()
          }

          Rectangle {
            id: launchBtn
            objectName: "newChatLaunchButton"
            width: launchText.implicitWidth + Commons.Style.space(16)
            height: Commons.Style.space(26)
            radius: Commons.Style.space(4)
            color: Commons.Color.accent

            Text {
              id: launchText
              anchors.centerIn: parent
              text: "Launch"
              color: Commons.Color.background
              font.family: root.uiFont
              font.pixelSize: Commons.Style.font.caption
              font.bold: true
            }

            MouseArea {
              objectName: "newChatLaunchMouseArea"
              anchors.fill: parent
              cursorShape: Qt.PointingHandCursor
              onClicked: root.submitNewChat()
            }
          }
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
            onTextChanged: if (root.newThreadDrawerOpen) historicalSearchDebounce.restart()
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

          Repeater {
            model: root.historicalChats

            Rectangle {
              id: historicalRow
              required property var modelData
              required property int index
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
                      var badge = Helpers.formatProviderBadge(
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
                  color: Commons.Util.alpha(Commons.Color.accent, 0.2)
                  border.width: 1
                  border.color: Commons.Color.accent

                  Text {
                    id: resumeHistTxt
                    anchors.centerIn: parent
                    text: "Resume"
                    color: Commons.Color.accent
                    font.family: root.uiFont
                    font.pixelSize: Commons.Style.font.caption
                    font.bold: true
                  }

                  MouseArea {
                    objectName: "resumeHistoricalMouseArea_" + historicalRow.index
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.resumeHistoricalChat(historicalRow.modelData.id)
                  }
                }
              }
            }
          }
        }
      }
    }

    // ---------------------------------- Empty State
    Text {
      visible: root.subjectsList.length === 0
      text: "No active chats in companion snapshot."
      color: Commons.Color.muted
      font.family: root.uiFont
      font.pixelSize: Commons.Style.font.body
    }

    // ---------------------------------- Active Chats Cards
    Repeater {
      model: root.subjectsList

      Rectangle {
        id: subjectCard
        required property var modelData
        width: parent.width
        implicitHeight: cardContent.implicitHeight + Commons.Style.space(16)
        radius: Commons.Style.cornerRadius > 0 ? Commons.Style.cornerRadius : Commons.Style.space(8)
        color: Commons.Util.alpha(Commons.Color.foreground, 0.04)
        border.width: 1
        border.color: Commons.Util.alpha(Commons.Color.foreground, 0.08)

        // Card background click opens Single-Chat Conversation View
        MouseArea {
          id: cardOpenMouseArea
          objectName: "chatCardOpenMouseArea"
          anchors.fill: parent
          cursorShape: Qt.PointingHandCursor
          onClicked: root.selectSubjectRequested(subjectCard.modelData.id)
        }

        Column {
          id: cardContent
          anchors.left: parent.left
          anchors.right: parent.right
          anchors.top: parent.top
          anchors.margins: Commons.Style.space(8)
          spacing: Commons.Style.space(6)

          // Title + Action Buttons
          CompanionSubjectHeader {
            width: parent.width
            controller: root.controller
            subject: subjectCard.modelData
            uiFont: root.uiFont
          }

          // Badges Row (includes ADR-0006 provider/profile badge)
          CompanionSubjectBadges {
            width: parent.width
            subject: subjectCard.modelData
            showAttentionBadge: true
            showCoverageBadge: true
            uiFont: root.uiFont
          }

          // Actionable Attention Section
          CompanionAttentionSection {
            width: parent.width
            controller: root.controller
            subjectId: subjectCard.modelData.id
            attentionList: subjectCard.modelData.attention || []
            uiFont: root.uiFont
          }

          // Prompt / Active Turn Steering
          CompanionPromptComposer {
            width: parent.width
            controller: root.controller
            subject: subjectCard.modelData
            showPlaceholder: false
            uiFont: root.uiFont
          }
        }
      }
    }
  }
}
