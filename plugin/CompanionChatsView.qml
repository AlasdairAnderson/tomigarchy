import QtQuick
import QtQuick.Controls
import Quickshell
import qs.Commons as Commons
import "AvatarLoader.js" as Helpers
import "ChatListHelpers.js" as ChatHelpers
import "ProviderHelpers.js" as ProviderHelpers

Item {
  id: root

  property var controller: null
  property var snapshot: null
  property bool detached: false
  property string uiFont: Commons.Style.font.family
  property string selectedSubjectId: ""
  property bool _localNewThreadDrawerOpen: false
  readonly property bool newThreadDrawerOpen: root.controller && typeof root.controller.newThreadDrawerOpen === "boolean"
    ? root.controller.newThreadDrawerOpen
    : root._localNewThreadDrawerOpen
  property real conversationHeight: Commons.Style.space(500)

  // Issue #67: Search, filter & grouping state
  property bool searchBarForcedOpen: false
  property string searchQuery: ""
  property string groupMode: "priority" // "priority" | "workspace"

  function setNewThreadDrawerOpen(open) {
    var next = !!open
    root._localNewThreadDrawerOpen = next
    if (root.controller && typeof root.controller.setNewThreadDrawerOpen === "function") {
      root.controller.setNewThreadDrawerOpen(next)
    }
  }

  readonly property var subjectsList: Helpers.getActiveChats(root.snapshot)
  readonly property var filteredSubjects: ChatHelpers.filterActiveChats(root.subjectsList, root.searchQuery)
  readonly property var groupedSubjects: ChatHelpers.groupActiveChats(root.filteredSubjects, root.groupMode)
  readonly property bool searchBarVisible: ChatHelpers.shouldShowChatFilterBar(
    root.subjectsList.length,
    root.searchBarForcedOpen,
    root.searchQuery
  )
  readonly property bool hasDiffCommand: root.controller ? Boolean(root.controller.hasDiffCommand) : false

  readonly property var selectedSubject: Helpers.findSubjectById(root.subjectsList, root.selectedSubjectId)
    || Helpers.findSubjectById(root.snapshot && Array.isArray(root.snapshot.subjects) ? root.snapshot.subjects : [], root.selectedSubjectId)
  readonly property bool inConversationView: root.selectedSubjectId !== ""
  readonly property var providersList: root.snapshot && root.snapshot.engine && root.snapshot.engine.providers
    ? root.snapshot.engine.providers
    : []
  readonly property var unhealthyProvidersList: ProviderHelpers.unhealthyProviders(root.providersList)
  readonly property string providerAlertText: ProviderHelpers.providerAlertSummary(root.providersList)
  readonly property bool providerAlertVisible: root.unhealthyProvidersList.length > 0
  readonly property bool engineConnected: !!(root.snapshot && root.snapshot.engine && root.snapshot.engine.connected)
  readonly property bool chatMenuOpen: chatActionMenu.open
  readonly property string detailLastFocusedControl: detailView.lastFocusedControl
  readonly property bool newChatInputFocused: newThreadDrawer.primaryInputFocused

  function focusActiveChatResponse(preferredRequestId) {
    if (!root.inConversationView) return ""
    return detailView.focusResponseControl(preferredRequestId || "")
  }

  function openAndFocusNewChat() {
    root.setNewThreadDrawerOpen(true)
    return newThreadDrawer.focusPrimaryInput()
  }

  signal openSettingsRequested()
  signal selectSubjectRequested(string subjectId)
  signal clearSelectedSubjectRequested()
  signal closeRequested()

  function toggleSearchBar() {
    if (root.searchBarVisible && root.searchQuery.trim() === "" && root.subjectsList.length <= 3) {
      root.searchBarForcedOpen = false
    } else {
      root.searchBarForcedOpen = true
      chatSearchInput.focusInput()
    }
  }

  function setGroupMode(mode) {
    root.groupMode = (mode === "workspace") ? "workspace" : "priority"
  }

  function openChatMenu(subj, anchorItem) {
    if (!subj) return
    var yPos = Commons.Style.space(32)
    if (anchorItem) {
      var mapped = anchorItem.mapToItem(root, 0, anchorItem.height)
      if (mapped && typeof mapped.y === "number") {
        yPos = mapped.y
      }
    }
    chatActionMenu.openForSubject(subj, yPos)
  }

  function closeChatMenu() {
    chatActionMenu.closeMenu()
  }

  function handleListKey(key, modifiers) {
    if (root.inConversationView) return false
    if (key === Qt.Key_Escape && chatActionMenu.open) {
      chatActionMenu.closeMenu()
      return true
    }
    if (root.newThreadDrawerOpen || chatSearchInput.inputActiveFocus) {
      return false
    }
    var hasCtrlOrAlt = (modifiers & (Qt.ControlModifier | Qt.AltModifier)) !== 0
    if (!hasCtrlOrAlt && key === Qt.Key_Slash) {
      root.searchBarForcedOpen = true
      chatSearchInput.focusInput()
      return true
    }
    return false
  }

  implicitHeight: root.inConversationView
    ? root.conversationHeight
    : Math.max(listCol.implicitHeight, chatActionMenu.open ? Commons.Style.space(320) : 0)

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
    spacing: Commons.Style.space(8)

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
            onClicked: root.setNewThreadDrawerOpen(!root.newThreadDrawerOpen)
          }
        }

        // Search / Filter Toggle Button (also triggered by '/')
        Rectangle {
          id: searchToggleBtn
          objectName: "chatSearchToggleButton"
          height: Commons.Style.space(22)
          width: searchToggleText.implicitWidth + Commons.Style.space(12)
          radius: Commons.Style.cornerRadius > 0 ? Commons.Style.cornerRadius : Commons.Style.space(4)
          color: root.searchBarVisible
            ? Commons.Util.alpha(Commons.Color.accent, 0.2)
            : Commons.Util.alpha(Commons.Color.foreground, 0.08)
          border.width: 1
          border.color: root.searchBarVisible
            ? Commons.Color.accent
            : Commons.Util.alpha(Commons.Color.foreground, 0.15)

          Text {
            id: searchToggleText
            anchors.centerIn: parent
            text: "Filter /"
            color: root.searchBarVisible ? Commons.Color.accent : Commons.Color.foreground
            font.family: root.uiFont
            font.pixelSize: Commons.Style.font.caption
            font.bold: root.searchBarVisible
          }

          MouseArea {
            objectName: "chatSearchToggleMouseArea"
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onClicked: root.toggleSearchBar()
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
    CompanionNewChatDrawer {
      id: newThreadDrawer
      width: parent.width
      controller: root.controller
      providersList: root.providersList
      uiFont: root.uiFont
      open: root.newThreadDrawerOpen
      onCloseDrawerRequested: root.setNewThreadDrawerOpen(false)
      onChatResumed: function(subjectId) { root.selectSubjectRequested(subjectId) }
    }

    // ---------------------------------- Search, Filter & Grouping Bar
    Column {
      id: chatFilterBar
      objectName: "chatFilterBar"
      visible: root.searchBarVisible
      width: parent.width
      spacing: Commons.Style.space(6)

      Row {
        width: parent.width
        spacing: Commons.Style.space(6)

        CompanionTextInput {
          id: chatSearchInput
          objectName: "chatSearchInput"
          width: parent.width - (clearFilterBtn.visible ? (clearFilterBtn.width + Commons.Style.space(6)) : 0)
          uiFont: root.uiFont
          placeholder: "Filter by title, workspace, or account…"
          highlightOnFocus: true
          syncExternalText: true
          externalText: root.searchQuery
          onTextEdited: root.searchQuery = text
          onSubmitted: function(val) { root.searchQuery = val }
          onEscapePressed: {
            if (root.searchQuery !== "") {
              root.searchQuery = ""
              chatSearchInput.clear()
            } else {
              root.searchBarForcedOpen = false
            }
          }
        }

        Rectangle {
          id: clearFilterBtn
          objectName: "clearFilterButton"
          visible: root.searchQuery.trim() !== ""
          height: Commons.Style.space(26)
          width: Commons.Style.space(26)
          radius: Commons.Style.space(4)
          color: Commons.Util.alpha(Commons.Color.foreground, 0.1)
          border.width: 1
          border.color: Commons.Util.alpha(Commons.Color.foreground, 0.18)

          Text {
            anchors.centerIn: parent
            text: "✕"
            color: Commons.Color.foreground
            font.family: root.uiFont
            font.pixelSize: Commons.Style.font.caption
            font.bold: true
          }

          MouseArea {
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onClicked: {
              root.searchQuery = ""
              chatSearchInput.clear()
            }
          }
        }
      }

      Row {
        width: parent.width
        spacing: Commons.Style.space(6)

        Text {
          anchors.verticalCenter: parent.verticalCenter
          text: "Group:"
          color: Commons.Color.muted
          font.family: root.uiFont
          font.pixelSize: Commons.Style.font.caption
        }

        Repeater {
          model: [
            { id: "priority", label: "Priority (Flat)", btnName: "groupModePriorityBtn", mouseName: "groupModePriorityMouseArea" },
            { id: "workspace", label: "By Workspace", btnName: "groupModeWorkspaceBtn", mouseName: "groupModeWorkspaceMouseArea" }
          ]

          Rectangle {
            id: groupModePill
            required property var modelData
            readonly property bool selected: root.groupMode === modelData.id
            objectName: modelData.btnName
            height: Commons.Style.space(20)
            width: groupModePillTxt.implicitWidth + Commons.Style.space(12)
            radius: Commons.Style.space(4)
            color: groupModePill.selected
              ? Commons.Util.alpha(Commons.Color.accent, 0.22)
              : Commons.Util.alpha(Commons.Color.foreground, 0.06)
            border.width: 1
            border.color: groupModePill.selected
              ? Commons.Color.accent
              : Commons.Util.alpha(Commons.Color.foreground, 0.14)

            Text {
              id: groupModePillTxt
              anchors.centerIn: parent
              text: groupModePill.modelData.label
              color: groupModePill.selected ? Commons.Color.accent : Commons.Color.muted
              font.family: root.uiFont
              font.pixelSize: Commons.Style.font.caption
              font.bold: groupModePill.selected
            }

            MouseArea {
              objectName: groupModePill.modelData.mouseName
              anchors.fill: parent
              cursorShape: Qt.PointingHandCursor
              onClicked: root.setGroupMode(groupModePill.modelData.id)
            }
          }
        }

        Rectangle {
          id: filterHistoryLinkBtn
          objectName: "filterHistoryLinkButton"
          height: Commons.Style.space(20)
          width: filterHistoryLinkTxt.implicitWidth + Commons.Style.space(10)
          radius: Commons.Style.space(4)
          color: Commons.Util.alpha(Commons.Color.foreground, 0.06)
          border.width: 1
          border.color: Commons.Util.alpha(Commons.Color.foreground, 0.14)

          Text {
            id: filterHistoryLinkTxt
            anchors.centerIn: parent
            text: "History ↗"
            color: Commons.Color.accent
            font.family: root.uiFont
            font.pixelSize: Commons.Style.font.caption
            font.bold: true
          }

          MouseArea {
            objectName: "filterHistoryLinkMouseArea"
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onClicked: {
              if (typeof newThreadDrawer.openHistoricalSearch === "function") {
                newThreadDrawer.openHistoricalSearch(root.searchQuery)
              }
              if (!root.newThreadDrawerOpen) {
                root.setNewThreadDrawerOpen(true)
              }
            }
          }
        }
      }
    }

    // ---------------------------------- Empty States
    Text {
      objectName: "emptyActiveChatsText"
      visible: root.subjectsList.length === 0
      text: "No active chats."
      color: Commons.Color.muted
      font.family: root.uiFont
      font.pixelSize: Commons.Style.font.body
    }

    Text {
      objectName: "emptyFilterStateText"
      visible: root.subjectsList.length > 0 && root.filteredSubjects.length === 0
      width: parent.width
      text: "No chats match \"" + root.searchQuery.trim() + "\"."
      color: Commons.Color.muted
      font.family: root.uiFont
      font.pixelSize: Commons.Style.font.caption
      wrapMode: Text.WordWrap
    }

    // ---------------------------------- Grouped / Flat Active Chats List
    Repeater {
      model: root.groupedSubjects

      Column {
        id: groupSection
        required property var modelData
        objectName: "chatGroup_" + modelData.key
        width: parent.width
        spacing: Commons.Style.space(6)

        // Workspace Group Header (only in By Workspace mode)
        Row {
          visible: Boolean(groupSection.modelData.showHeader)
          objectName: "workspaceGroupHeader_" + groupSection.modelData.key
          width: parent.width
          spacing: Commons.Style.space(6)

          Text {
            text: String(groupSection.modelData.label || "Other").toUpperCase()
            color: Commons.Color.muted
            font.family: root.uiFont
            font.pixelSize: Commons.Style.font.caption
            font.bold: true
            anchors.verticalCenter: parent.verticalCenter
          }

          Rectangle {
            height: Commons.Style.space(16)
            width: groupCountTxt.implicitWidth + Commons.Style.space(8)
            radius: Commons.Style.space(8)
            color: Commons.Util.alpha(Commons.Color.foreground, 0.1)
            anchors.verticalCenter: parent.verticalCenter

            Text {
              id: groupCountTxt
              anchors.centerIn: parent
              text: String(groupSection.modelData.subjects ? groupSection.modelData.subjects.length : 0)
              color: Commons.Color.muted
              font.family: root.uiFont
              font.pixelSize: Commons.Style.font.caption
              font.bold: true
            }
          }
        }

        // Chat Cards within Group
        Repeater {
          model: groupSection.modelData.subjects

          Rectangle {
            id: subjectCard
            required property var modelData
            readonly property bool expanded: ChatHelpers.isChatCardExpanded(subjectCard.modelData)
            readonly property string urgencyTier: Helpers.chatUrgencyTier(subjectCard.modelData)
            readonly property string providerBadgeLabel: subjectCard.modelData && subjectCard.modelData.key
              ? ProviderHelpers.formatProviderBadge(subjectCard.modelData.key.providerId, subjectCard.modelData.key.providerInstanceId)
              : ""
            readonly property color urgencyAccentColor: urgencyTier === "attention" || urgencyTier === "failed"
              ? Commons.Color.urgent
              : Commons.Color.accent
            objectName: "chatCard_" + subjectCard.modelData.id
            width: parent.width
            implicitHeight: cardContent.implicitHeight + (subjectCard.expanded ? Commons.Style.space(14) : Commons.Style.space(10))
            radius: Commons.Style.cornerRadius > 0 ? Commons.Style.cornerRadius : Commons.Style.space(8)
            color: subjectCard.expanded
              ? Commons.Util.alpha(subjectCard.urgencyAccentColor, 0.07)
              : Commons.Util.alpha(Commons.Color.foreground, 0.04)
            border.width: 1
            border.color: subjectCard.expanded
              ? Commons.Util.alpha(subjectCard.urgencyAccentColor, 0.4)
              : Commons.Util.alpha(Commons.Color.foreground, 0.08)

            function openContextMenu() {
              root.openChatMenu(subjectCard.modelData, subjectCard)
            }

            // Left-click opens Single-Chat Conversation View; Right-click opens Per-Chat Action Menu
            MouseArea {
              id: cardOpenMouseArea
              objectName: "chatCardOpenMouseArea"
              anchors.fill: parent
              acceptedButtons: Qt.LeftButton | Qt.RightButton
              cursorShape: Qt.PointingHandCursor
              onClicked: function(mouse) {
                if (mouse && mouse.button === Qt.RightButton) {
                  subjectCard.openContextMenu()
                } else {
                  root.selectSubjectRequested(subjectCard.modelData.id)
                }
              }
            }

            Column {
              id: cardContent
              anchors.left: parent.left
              anchors.right: parent.right
              anchors.top: parent.top
              anchors.margins: subjectCard.expanded ? Commons.Style.space(7) : Commons.Style.space(5)
              spacing: subjectCard.expanded ? Commons.Style.space(6) : Commons.Style.space(3)

              // Row 1: Urgency Dot + Title + Inline Quick Actions (when expanded) + ⋯ Menu Button
              Row {
                id: cardTopRow
                width: parent.width
                spacing: Commons.Style.space(6)

                Rectangle {
                  width: Commons.Style.space(7)
                  height: Commons.Style.space(7)
                  radius: width / 2
                  anchors.verticalCenter: parent.verticalCenter
                  color: subjectCard.urgencyAccentColor
                }

                Text {
                  width: Math.max(
                    Commons.Style.space(60),
                    cardTopRow.width
                      - Commons.Style.space(7)
                      - cardRightControls.width
                      - Commons.Style.space(12)
                  )
                  anchors.verticalCenter: parent.verticalCenter
                  text: subjectCard.modelData ? (subjectCard.modelData.title || subjectCard.modelData.id) : ""
                  color: Commons.Color.foreground
                  font.family: root.uiFont
                  font.pixelSize: Commons.Style.font.body
                  font.bold: true
                  elide: Text.ElideRight
                }

                Row {
                  id: cardRightControls
                  anchors.verticalCenter: parent.verticalCenter
                  spacing: Commons.Style.space(4)

                  // Inline Resume/Acknowledge actions surfaced automatically on expanded cards
                  CompanionSubjectActions {
                    id: cardInlineActions
                    visible: subjectCard.expanded
                    controller: root.controller
                    subject: subjectCard.modelData
                    uiFont: root.uiFont
                  }

                  // Per-Chat (⋯) Overflow Action Menu Button
                  CompanionOverflowButton {
                    id: overflowMenuBtn
                    objectName: "chatMenuButton_" + subjectCard.modelData.id
                    mouseAreaObjectName: "chatMenuMouseArea_" + subjectCard.modelData.id
                    uiFont: root.uiFont
                    onClicked: root.openChatMenu(subjectCard.modelData, overflowMenuBtn)
                  }
                }
              }

              // Row 2: Compact Summary Metadata Line (Workspace · Provider · Urgency Status)
              Row {
                id: cardMetaRow
                width: parent.width
                spacing: Commons.Style.space(6)

                Text {
                  visible: Boolean(subjectCard.modelData && subjectCard.modelData.workspaceLabel)
                  text: subjectCard.modelData && subjectCard.modelData.workspaceLabel ? subjectCard.modelData.workspaceLabel : ""
                  color: Commons.Color.muted
                  font.family: root.uiFont
                  font.pixelSize: Commons.Style.font.caption
                  elide: Text.ElideRight
                  width: Math.min(implicitWidth, Commons.Style.space(120))
                  anchors.verticalCenter: parent.verticalCenter
                }

                Rectangle {
                  objectName: "chatCardProviderBadge_" + subjectCard.modelData.id
                  visible: subjectCard.providerBadgeLabel !== ""
                  height: Commons.Style.space(16)
                  width: Math.min(Commons.Style.space(140), providerBadgeText.implicitWidth + Commons.Style.space(8))
                  radius: Commons.Style.space(3)
                  anchors.verticalCenter: parent.verticalCenter
                  color: Commons.Util.alpha(Commons.Color.foreground, 0.08)
                  border.width: 1
                  border.color: Commons.Util.alpha(Commons.Color.foreground, 0.14)

                  Text {
                    id: providerBadgeText
                    anchors.centerIn: parent
                    width: Math.min(implicitWidth, parent.width - Commons.Style.space(6))
                    text: subjectCard.providerBadgeLabel
                    color: Commons.Color.foreground
                    font.family: root.uiFont
                    font.pixelSize: Commons.Style.font.caption
                    elide: Text.ElideRight
                  }
                }

                Rectangle {
                  height: Commons.Style.space(16)
                  width: statusPillText.implicitWidth + Commons.Style.space(8)
                  radius: Commons.Style.space(3)
                  anchors.verticalCenter: parent.verticalCenter
                  color: Commons.Util.alpha(subjectCard.urgencyAccentColor, 0.18)

                  Text {
                    id: statusPillText
                    anchors.centerIn: parent
                    text: ChatHelpers.urgencyTierLabel(subjectCard.urgencyTier)
                    color: subjectCard.urgencyAccentColor
                    font.family: root.uiFont
                    font.pixelSize: Commons.Style.font.caption
                    font.bold: true
                  }
                }
              }

              // Expanded-Only Inline Attention Request Controls (approval / answer)
              CompanionAttentionSection {
                id: inlineAttentionSection
                objectName: "chatCardAttentionSection_" + subjectCard.modelData.id
                visible: subjectCard.expanded && subjectCard.urgencyTier === "attention"
                width: parent.width
                controller: root.controller
                subjectId: subjectCard.modelData.id
                attentionList: subjectCard.modelData.attention || []
                uiFont: root.uiFont
              }
            }
          }
        }
      }
    }
  }

  // =========================================================================
  // Per-Chat (⋯) / Right-Click Action Menu Overlay
  // =========================================================================
  CompanionChatActionMenu {
    id: chatActionMenu
    objectName: "chatsListActionMenu"
    anchors.fill: parent
    controller: root.controller
    providersList: root.providersList
    hasDiffCommand: root.hasDiffCommand
    engineConnected: root.engineConnected
    uiFont: root.uiFont
  }
}
