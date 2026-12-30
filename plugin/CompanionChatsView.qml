import QtQuick
import QtQuick.Controls
import Quickshell
import qs.Commons as Commons
import "SessionState.js" as SessionState
import "ChatListHelpers.js" as ChatHelpers
import "ProviderHelpers.js" as ProviderHelpers
import "SessionPresentation.js" as SessionPresentation

Item {
  id: root
  readonly property bool pickerOpen: detailView.pickerOpen || promoteDialog.pickerOpen

  property var controller: null
  property var snapshot: null
  property bool detached: false
  property string uiFont: Commons.Style.font.family
  property string selectedSubjectId: ""
  readonly property bool inNewSessionView: Boolean(root.controller && root.controller.newSessionOpen)
  readonly property bool hasNewSessionDraft: Boolean(root.controller && root.controller.hasNewSessionDraft)
  property real conversationHeight: Commons.Style.space(500)

  // Issue #67 / #126 / #158: Search, filter, grouping & sorting state
  property string sessionFilter: "active" // "active" | "historic" | "all"
  property string statusFilter: "any" // "any" | "approval" | "question" | "failed" | "unread" | "running" | "idle"
  property bool filterPopoverOpen: false
  property string searchQuery: ""
  readonly property string groupMode: root.controller
    ? ChatHelpers.normalizeGroupMode(root.controller.sessionGroupMode)
    : "none"
  readonly property string sortMode: root.controller
    ? ChatHelpers.normalizeSortMode(root.controller.sessionSortMode)
    : "recent"

  function openNewSession() {
    if (root.controller && typeof root.controller.openNewSession === "function") {
      root.controller.openNewSession()
    }
  }

  function closeNewSession() {
    if (root.controller && typeof root.controller.closeNewSession === "function") {
      root.controller.closeNewSession()
    }
  }

  function discardNewSessionDraft() {
    if (root.controller && typeof root.controller.discardNewSessionDraft === "function") {
      root.controller.discardNewSessionDraft()
    }
  }

  property var workspaceEntriesOverride: null
  readonly property string scratchWorkspaceDir: root.controller && root.controller.scratchWorkspaceDir
    ? root.controller.scratchWorkspaceDir
    : ""
  readonly property var workspaceContext: ({
    entries: root.workspaceEntriesOverride !== null ? root.workspaceEntriesOverride : workspaceRegistry.entries,
    scratchDir: root.scratchWorkspaceDir
  })

  readonly property var subjectsList: SessionState.getSessionsByFilter(root.snapshot, root.sessionFilter)
  readonly property var filteredSubjects: ChatHelpers.filterSessions(root.subjectsList, {
    query: root.searchQuery,
    statusFilter: root.statusFilter,
    providers: root.providersList,
    workspaceContext: root.workspaceContext
  })
  readonly property var groupedSubjects: ChatHelpers.groupSessions(root.filteredSubjects, {
    groupMode: root.groupMode,
    sortMode: root.sortMode,
    providers: root.providersList,
    workspaceContext: root.workspaceContext
  })
  readonly property bool hasNonDefaultFilter: root.sessionFilter !== "active"
    || root.statusFilter !== "any"
    || root.groupMode !== "none"
    || root.sortMode !== "recent"
  readonly property bool hasDiffCommand: root.controller ? Boolean(root.controller.hasDiffCommand) : false

  readonly property var selectedSubject: SessionState.findSubjectById(root.subjectsList, root.selectedSubjectId)
    || SessionState.findSubjectById(root.snapshot && Array.isArray(root.snapshot.subjects) ? root.snapshot.subjects : [], root.selectedSubjectId)
  readonly property bool inConversationView: root.selectedSubjectId !== ""
  readonly property bool inDetailOrDraftView: root.inConversationView || root.inNewSessionView
  readonly property var providersList: root.snapshot && root.snapshot.engine && root.snapshot.engine.providers
    ? root.snapshot.engine.providers
    : []
  property int providerIssueCount: 0
  readonly property bool detachedSettingsBadgeHovered: detachedSettingsIssueBadge.badgeHovered
  readonly property bool engineConnected: !!(root.snapshot && root.snapshot.engine && root.snapshot.engine.connected)
  readonly property bool chatMenuOpen: chatActionMenu.open
  readonly property string detailLastFocusedControl: detailView.lastFocusedControl
  readonly property bool newChatInputFocused: detailView.newSessionInputFocused

  function focusActiveChatResponse(preferredRequestId) {
    if (!root.inConversationView) return ""
    return detailView.focusResponseControl(preferredRequestId || "")
  }

  function openAndFocusNewChat() {
    root.filterPopoverOpen = false
    root.openNewSession()
    return detailView.focusNewSessionInput()
  }

  signal openSettingsRequested()
  signal selectSubjectRequested(string subjectId)
  signal clearSelectedSubjectRequested()
  signal closeRequested()

  function setSessionFilter(mode) {
    root.sessionFilter = ChatHelpers.normalizeSessionFilter(mode)
  }

  function setStatusFilter(mode) {
    root.statusFilter = ChatHelpers.normalizeStatusFilter(mode)
  }

  property real filterMenuY: Commons.Style.space(62)

  function toggleFilterPopover() {
    if (!root.filterPopoverOpen && filterPopoverBtn) {
      var mapped = filterPopoverBtn.mapToItem(root, 0, filterPopoverBtn.height)
      if (mapped && typeof mapped.y === "number") {
        root.filterMenuY = mapped.y + Commons.Style.space(8)
      }
    }
    root.filterPopoverOpen = !root.filterPopoverOpen
  }

  function closeFilterPopover() {
    root.filterPopoverOpen = false
  }

  function setGroupMode(mode) {
    if (root.controller && typeof root.controller.setSessionGroupMode === "function") {
      root.controller.setSessionGroupMode(ChatHelpers.normalizeGroupMode(mode))
    }
  }

  function setSortMode(mode) {
    if (root.controller && typeof root.controller.setSessionSortMode === "function") {
      root.controller.setSessionSortMode(ChatHelpers.normalizeSortMode(mode))
    }
  }

  function restoreHistoricSession(subj) {
    if (!subj || !root.controller) return
    if (typeof root.controller.restoreSubject === "function") {
      root.controller.restoreSubject(subj)
    }
  }

  function openChatMenu(subj, anchorItem) {
    if (!subj) return
    root.filterPopoverOpen = false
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
    if (root.inDetailOrDraftView) return false
    if (key === Qt.Key_Escape && chatActionMenu.open) {
      chatActionMenu.closeMenu()
      return true
    }
    if (key === Qt.Key_Escape && root.filterPopoverOpen) {
      root.filterPopoverOpen = false
      return true
    }
    if (chatSearchInput.inputActiveFocus) {
      return false
    }
    var hasCtrlOrAlt = (modifiers & (Qt.ControlModifier | Qt.AltModifier)) !== 0
    if (!hasCtrlOrAlt && key === Qt.Key_Slash) {
      chatSearchInput.focusInput()
      return true
    }
    return false
  }

  implicitHeight: root.inDetailOrDraftView
    ? root.conversationHeight
    : Math.max(
        listCol.implicitHeight,
        chatActionMenu.open ? Commons.Style.space(320) : 0,
        root.filterPopoverOpen ? (root.filterMenuY + filterPopover.implicitHeight + Commons.Style.space(8)) : 0
      )

  property bool _notifyingWorkspacesChange: false

  WorkspaceRegistry {
    id: workspaceRegistry
    visible: root.visible
  }

  Connections {
    target: root.controller
    ignoreUnknownSignals: true
    function onWorkspacesRevisionChanged() {
      if (root.visible && !root._notifyingWorkspacesChange) {
        workspaceRegistry.request("list")
      }
    }
  }

  // =========================================================================
  // Session Detail & New Session Draft View (Docked & Detached)
  // =========================================================================
  CompanionChatDetailView {
    id: detailView
    visible: root.inDetailOrDraftView
    width: parent.width
    height: root.conversationHeight
    controller: root.controller
    subject: root.selectedSubject
    subjectId: root.selectedSubjectId
    draftMode: root.inNewSessionView && !root.inConversationView
    providersList: root.providersList
    workspaceContext: root.workspaceContext
    detached: root.detached
    uiFont: root.uiFont
    onBackRequested: {
      if (root.inNewSessionView && !root.inConversationView) {
        root.closeNewSession()
      } else {
        root.clearSelectedSubjectRequested()
      }
    }
    onCloseRequested: root.closeRequested()
    onOpenSettingsRequested: root.openSettingsRequested()
    onPromoteRequested: function(subj) { promoteDialog.openForSubject(subj) }
  }

  // =========================================================================
  // Active Chats List View
  // =========================================================================
  Column {
    id: listCol
    visible: !root.inDetailOrDraftView
    width: parent.width
    spacing: Commons.Style.space(8)

    // ---------------------------------- Compact Operational Header
    Column {
      id: compactHeader
      objectName: "compactHeader"
      width: parent.width
      spacing: Commons.Style.space(6)

      // Detached-only top window chrome strip so SESSIONS + New Session stays clean & single-row
      Row {
        id: detachedChromeRow
        objectName: "detachedChromeRow"
        visible: root.detached
        width: parent.width
        spacing: Commons.Style.space(6)

        CompanionConnectionBadge {
          id: detachedConnBadge
          anchors.verticalCenter: parent.verticalCenter
          connected: root.engineConnected
          uiFont: root.uiFont
        }

        Item {
          width: Math.max(
            0,
            parent.width
              - detachedConnBadge.width
              - (detachedSettingsIssueBadge.visible ? (detachedSettingsIssueBadge.width + Commons.Style.space(6)) : 0)
              - (screenSwitchBtn.visible ? (screenSwitchBtn.width + Commons.Style.space(6)) : 0)
              - detachedSurfaceToggleBtn.width
              - detachedCloseBtn.width
              - Commons.Style.space(18)
          )
          height: 1
        }

        CompanionProviderIssueBadge {
          id: detachedSettingsIssueBadge
          objectName: "detachedSettingsIssueBadge"
          mouseAreaObjectName: "detachedSettingsIssueBadgeMouseArea"
          visible: root.detached && root.providerIssueCount > 0
          anchors.verticalCenter: parent.verticalCenter
          count: root.providerIssueCount
          prefix: "\uf013 ⚠ "
          clickable: true
          filled: false
          badgeHeight: Commons.Style.space(18)
          uiFont: root.uiFont
          onClicked: root.openSettingsRequested()
        }

        CompanionButton {
          id: screenSwitchBtn
          objectName: "detachedScreenSwitchButton"
          visible: root.detached && Quickshell.screens && Quickshell.screens.length > 1
          anchors.verticalCenter: parent.verticalCenter
          text: "Screen: " + (root.controller && root.controller.petScreen && root.controller.petScreen.name ? root.controller.petScreen.name : "Display")
          variant: "subtle"
          bold: false
          compact: true
          elideMode: Text.ElideRight
          buttonHeight: Commons.Style.space(20)
          horizontalPadding: Commons.Style.space(8)
          buttonRadius: Commons.Style.cornerRadius > 0 ? Commons.Style.cornerRadius : Commons.Style.space(4)
          width: Math.min(Commons.Style.space(110), implicitWidth)
          uiFont: root.uiFont
          onClicked: {
            if (root.controller && typeof root.controller.cyclePetScreen === "function") {
              root.controller.cyclePetScreen()
            }
          }
        }

        CompanionSurfaceToggleButton {
          id: detachedSurfaceToggleBtn
          objectName: "detachedSurfaceToggleButton"
          anchors.verticalCenter: parent.verticalCenter
          controller: root.controller
          detached: root.detached
          dockOnly: true
          uiFont: root.uiFont
        }

        CompanionCloseButton {
          id: detachedCloseBtn
          anchors.verticalCenter: parent.verticalCenter
          uiFont: root.uiFont
          onCloseRequested: root.closeRequested()
        }
      }

      // Row 1: Inline SESSIONS heading + + New Session CTA (consistent on Docked & Detached)
      Row {
        id: compactTitleRow
        objectName: "compactHeaderActions"
        width: parent.width
        spacing: Commons.Style.space(6)

        Text {
          id: activeChatsHeading
          text: "SESSIONS"
          color: Commons.Color.muted
          font.family: root.uiFont
          font.pixelSize: Commons.Style.font.caption
          font.bold: true
          anchors.verticalCenter: parent.verticalCenter
        }

        Item {
          width: Math.max(
            0,
            parent.width
              - activeChatsHeading.implicitWidth
              - newChatBtn.width
              - Commons.Style.space(12)
          )
          height: 1
        }

        CompanionButton {
          id: newChatBtn
          objectName: "newChatButton"
          mouseAreaObjectName: "newChatMouseArea"
          anchors.verticalCenter: parent.verticalCenter
          text: "+ New Session"
          variant: "subtle"
          active: false
          compact: true
          buttonHeight: Commons.Style.space(22)
          horizontalPadding: Commons.Style.space(12)
          buttonRadius: Commons.Style.cornerRadius > 0 ? Commons.Style.cornerRadius : Commons.Style.space(4)
          width: Math.min(parent.width, implicitWidth)
          uiFont: root.uiFont
          onClicked: root.openAndFocusNewChat()
        }
      }
    }

    // ---------------------------------- Saved New Session Draft Banner (Issue #128)
    Rectangle {
      id: resumeDraftBanner
      objectName: "resumeDraftBanner"
      visible: root.hasNewSessionDraft
      width: parent.width
      implicitHeight: visible ? (draftBannerRow.implicitHeight + Commons.Style.space(12)) : 0
      radius: Commons.Style.cornerRadius > 0 ? Commons.Style.cornerRadius : Commons.Style.space(6)
      color: Commons.Util.alpha(Commons.Color.accent, 0.08)
      border.width: 1
      border.color: Commons.Util.alpha(Commons.Color.accent, 0.35)

      Row {
        id: draftBannerRow
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        anchors.leftMargin: Commons.Style.space(8)
        anchors.rightMargin: Commons.Style.space(8)
        spacing: Commons.Style.space(6)

        Text {
          objectName: "resumeDraftLabel"
          anchors.verticalCenter: parent.verticalCenter
          width: Math.max(
            Commons.Style.space(40),
            draftBannerRow.width - resumeDraftBtn.width - discardDraftBtn.width - (draftBannerRow.spacing * 2)
          )
          text: {
            var d = root.controller && root.controller.newSessionDraft ? root.controller.newSessionDraft : null
            var snippet = d && typeof d.prompt === "string" ? d.prompt.replace(/\s+/g, " ").trim() : ""
            return snippet !== "" ? ("Draft: " + snippet) : "Unfinished draft"
          }
          color: Commons.Color.foreground
          font.family: root.uiFont
          font.pixelSize: Commons.Style.font.caption
          elide: Text.ElideRight
        }

        CompanionButton {
          id: resumeDraftBtn
          objectName: "resumeDraftButton"
          mouseAreaObjectName: "resumeDraftMouseArea"
          anchors.verticalCenter: parent.verticalCenter
          text: "Resume draft"
          variant: "accent"
          compact: true
          buttonHeight: Commons.Style.space(22)
          horizontalPadding: Commons.Style.space(8)
          buttonRadius: Commons.Style.space(4)
          uiFont: root.uiFont
          onClicked: root.openAndFocusNewChat()
        }

        CompanionButton {
          id: discardDraftBtn
          objectName: "discardDraftButton"
          mouseAreaObjectName: "discardDraftMouseArea"
          anchors.verticalCenter: parent.verticalCenter
          text: "Discard"
          variant: "subtle"
          compact: true
          buttonHeight: Commons.Style.space(22)
          horizontalPadding: Commons.Style.space(8)
          buttonRadius: Commons.Style.space(4)
          uiFont: root.uiFont
          onClicked: root.discardNewSessionDraft()
        }
      }
    }

    // ---------------------------------- Row 2: Search Bar + Filter Popover Trigger
    Column {
      id: chatFilterBar
      objectName: "chatFilterBar"
      width: parent.width
      spacing: Commons.Style.space(6)

      Row {
        width: parent.width
        spacing: Commons.Style.space(6)

        CompanionTextInput {
          id: chatSearchInput
          objectName: "chatSearchInput"
          width: Math.max(
            Commons.Style.space(80),
            parent.width
              - (clearFilterBtn.visible ? (clearFilterBtn.width + Commons.Style.space(6)) : 0)
              - filterPopoverBtn.width
              - Commons.Style.space(6)
          )
          uiFont: root.uiFont
          placeholder: "Search sessions…"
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
              root.filterPopoverOpen = false
            }
          }
        }

        CompanionButton {
          id: clearFilterBtn
          objectName: "clearFilterButton"
          visible: root.searchQuery.trim() !== ""
          text: "✕"
          variant: "subtle"
          compact: true
          buttonHeight: Commons.Style.space(26)
          width: Commons.Style.space(26)
          horizontalPadding: 0
          buttonRadius: Commons.Style.space(4)
          uiFont: root.uiFont
          onClicked: {
            root.searchQuery = ""
            chatSearchInput.clear()
          }
        }

        CompanionButton {
          id: filterPopoverBtn
          objectName: "sessionFilterPopoverButton"
          mouseAreaObjectName: "sessionFilterPopoverMouseArea"
          text: ChatHelpers.filterTriggerLabel(root.sessionFilter, root.statusFilter) + " ▾"
          variant: "subtle"
          active: root.filterPopoverOpen || root.hasNonDefaultFilter
          bold: root.filterPopoverOpen || root.hasNonDefaultFilter
          compact: true
          buttonHeight: Commons.Style.space(26)
          horizontalPadding: Commons.Style.space(10)
          buttonRadius: Commons.Style.cornerRadius > 0 ? Commons.Style.cornerRadius : Commons.Style.space(4)
          uiFont: root.uiFont
          onClicked: root.toggleFilterPopover()
        }
      }
    }

    // ---------------------------------- Empty States
    Text {
      objectName: "emptyActiveChatsText"
      visible: root.subjectsList.length === 0
      text: root.sessionFilter === "historic"
        ? "No historic sessions."
        : (root.sessionFilter === "all" ? "No sessions yet." : "No active sessions.")
      color: Commons.Color.muted
      font.family: root.uiFont
      font.pixelSize: Commons.Style.font.body
    }

    Text {
      objectName: "emptyFilterStateText"
      visible: root.subjectsList.length > 0 && root.filteredSubjects.length === 0
      width: parent.width
      text: ChatHelpers.emptyFilterMessage(root.searchQuery, root.statusFilter)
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

        // Section Header (Needs you, Other sessions, or Workspace Group)
        Row {
          visible: Boolean(groupSection.modelData.showHeader)
          objectName: String(groupSection.modelData.headerObjectName || "")
          width: parent.width
          spacing: Commons.Style.space(6)

          Text {
            text: String(groupSection.modelData.headerText || "")
            color: groupSection.modelData.accentHeader
              ? Commons.Color.accent
              : Commons.Color.muted
            font.family: root.uiFont
            font.pixelSize: Commons.Style.font.caption
            font.bold: true
            anchors.verticalCenter: parent.verticalCenter
          }

          Rectangle {
            visible: Boolean(groupSection.modelData.showCount)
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
            property bool forceHovered: false
            readonly property bool isHistoric: SessionState.isHistoricSession(subjectCard.modelData)
            readonly property bool canRestore: SessionState.canRestoreSubject(subjectCard.modelData)
            readonly property bool expanded: ChatHelpers.isChatCardExpanded(subjectCard.modelData)
            readonly property string urgencyTier: SessionState.chatUrgencyTier(subjectCard.modelData)
            readonly property var statusInfo: SessionPresentation.resolveSessionStatus(subjectCard.modelData, root.providersList)
            readonly property string statusKind: subjectCard.statusInfo.kind
            readonly property string statusLabel: subjectCard.statusInfo.label
            readonly property color statusColor: SessionPresentation.resolveStatusColor(subjectCard.statusInfo.tone, Commons.Color)
            readonly property var workspaceInfo: SessionPresentation.resolveSessionWorkspace(
              subjectCard.modelData,
              root.workspaceContext
            )
            readonly property string subtitleText: SessionPresentation.formatSessionSubtitle(
              subjectCard.modelData,
              subjectCard.workspaceInfo,
              { detail: false }
            )
            readonly property bool hasResumeCap: SessionState.hasCapability(subjectCard.modelData, "resume")
            readonly property bool menuOpenForCard: Boolean(
              chatActionMenu.open && chatActionMenu.subject && subjectCard.modelData &&
              chatActionMenu.subject.id === subjectCard.modelData.id
            )
            readonly property bool pointerHovered: cardHoverHandler.hovered
              || cardOpenMouseArea.containsMouse
              || overflowMenuBtn.hovered
              || historicRestoreBtn.hovered
            readonly property bool keyboardFocused: subjectCard.activeFocus
              || overflowMenuBtn.activeFocus
              || historicRestoreBtn.activeFocus
            readonly property bool actionsRevealed: subjectCard.pointerHovered
              || subjectCard.keyboardFocused
              || subjectCard.menuOpenForCard
              || subjectCard.forceHovered
            objectName: "chatCard_" + subjectCard.modelData.id
            activeFocusOnTab: true
            width: parent.width
            implicitHeight: cardContent.implicitHeight + Commons.Style.space(18)
            radius: Commons.Style.cornerRadius > 0 ? Commons.Style.cornerRadius : Commons.Style.space(8)
            color: cardOpenMouseArea.pressed
              ? Commons.Util.alpha(Commons.Color.foreground, 0.12)
              : (subjectCard.actionsRevealed
                ? Commons.Util.alpha(Commons.Color.foreground, 0.08)
                : Commons.Util.alpha(Commons.Color.foreground, 0.04))
            border.width: subjectCard.activeFocus ? 2 : 1
            border.color: subjectCard.activeFocus
              ? Commons.Color.accent
              : (subjectCard.actionsRevealed
                ? Commons.Util.alpha(Commons.Color.foreground, 0.22)
                : Commons.Util.alpha(Commons.Color.foreground, 0.08))

            Accessible.role: Accessible.ListItem
            Accessible.name: (subjectCard.modelData ? (subjectCard.modelData.title || subjectCard.modelData.id) : "")
              + ", " + subjectCard.statusLabel

            Behavior on color {
              ColorAnimation { duration: 100 }
            }
            Behavior on border.color {
              ColorAnimation { duration: 100 }
            }

            Keys.onPressed: function(event) {
              if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space) {
                root.selectSubjectRequested(subjectCard.modelData.id)
                event.accepted = true
              } else if (event.key === Qt.Key_Menu || (event.key === Qt.Key_F10 && (event.modifiers & Qt.ShiftModifier))) {
                subjectCard.openContextMenu()
                event.accepted = true
              }
            }

            function openContextMenu() {
              root.openChatMenu(subjectCard.modelData, subjectCard)
            }

            // HoverHandler stays true even as pointer moves onto child buttons (⋯ / Restore)
            HoverHandler {
              id: cardHoverHandler
            }

            // Left-click opens Single-Chat Conversation View; Right-click opens Per-Chat Action Menu
            MouseArea {
              id: cardOpenMouseArea
              objectName: "chatCardOpenMouseArea"
              anchors.fill: parent
              hoverEnabled: true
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
              anchors.leftMargin: Commons.Style.space(12)
              anchors.rightMargin: Commons.Style.space(12)
              anchors.topMargin: Commons.Style.space(9)
              spacing: Commons.Style.space(8)

              // Main Row: Leading Workspace/Scratch Icon + Title/Subtitle + Trailing Status Icon (+ Hover/Focus Word & ⋯)
              Row {
                id: cardMainRow
                width: parent.width
                spacing: Commons.Style.space(10)

                Item {
                  id: leadingIconBox
                  objectName: "chatCardWorkspaceIcon_" + subjectCard.modelData.id
                  width: Commons.Style.space(18)
                  height: Commons.Style.space(18)
                  anchors.verticalCenter: parent.verticalCenter
                  Accessible.role: Accessible.Graphic
                  Accessible.name: subjectCard.workspaceInfo.accessibleName

                  WorkspaceIcon {
                    anchors.centerIn: parent
                    width: Commons.Style.space(18)
                    height: width
                    entry: subjectCard.workspaceInfo.iconEntry
                  }
                }

                Column {
                  id: cardTextCol
                  width: Math.max(
                    Commons.Style.space(60),
                    cardMainRow.width
                      - leadingIconBox.width
                      - cardRightControls.width
                      - (cardMainRow.spacing * 2)
                  )
                  anchors.verticalCenter: parent.verticalCenter
                  spacing: Commons.Style.space(2)

                  Text {
                    objectName: "chatCardTitle_" + subjectCard.modelData.id
                    width: parent.width
                    text: subjectCard.modelData ? (subjectCard.modelData.title || subjectCard.modelData.id) : ""
                    textFormat: Text.PlainText
                    color: Commons.Color.foreground
                    font.family: root.uiFont
                    font.pixelSize: Commons.Style.font.body
                    font.bold: true
                    elide: Text.ElideRight
                    maximumLineCount: 1
                  }

                  Text {
                    id: cardSubtitleText
                    objectName: "chatCardSubtitle_" + subjectCard.modelData.id
                    visible: subjectCard.subtitleText !== ""
                    width: parent.width
                    text: subjectCard.subtitleText
                    textFormat: Text.PlainText
                    color: Commons.Color.muted
                    font.family: root.uiFont
                    font.pixelSize: Commons.Style.font.caption
                    elide: Text.ElideRight
                    maximumLineCount: 1
                  }
                }

                Row {
                  id: cardRightControls
                  anchors.verticalCenter: parent.verticalCenter
                  spacing: Commons.Style.space(6)

                  // Inline Restore button on Historic cards (revealed on hover/focus, collapsed at rest)
                  CompanionButton {
                    id: historicRestoreBtn
                    objectName: "restoreSessionBtn_" + subjectCard.modelData.id
                    mouseAreaObjectName: "restoreSessionMouseArea_" + subjectCard.modelData.id
                    visible: subjectCard.isHistoric && subjectCard.actionsRevealed
                    anchors.verticalCenter: parent.verticalCenter
                    text: subjectCard.canRestore ? "Restore" : "Unavailable"
                    disabled: !subjectCard.canRestore
                    variant: "subtle"
                    active: subjectCard.canRestore
                    bold: subjectCard.canRestore
                    compact: true
                    buttonHeight: Commons.Style.space(20)
                    horizontalPadding: Commons.Style.space(8)
                    buttonRadius: Commons.Style.space(4)
                    uiFont: root.uiFont
                    onClicked: root.restoreHistoricSession(subjectCard.modelData)
                  }

                  // Inline Resume actions if a non-historic card exposes resume capability
                  CompanionSubjectActions {
                    id: cardInlineActions
                    visible: subjectCard.expanded && !subjectCard.isHistoric && subjectCard.hasResumeCap
                    anchors.verticalCenter: parent.verticalCenter
                    controller: root.controller
                    subject: subjectCard.modelData
                    uiFont: root.uiFont
                  }

                  // Status word (hidden at rest, revealed on hover or keyboard focus)
                  Text {
                    id: statusLabelText
                    objectName: "chatCardStatusLabel_" + subjectCard.modelData.id
                    visible: subjectCard.actionsRevealed
                    anchors.verticalCenter: parent.verticalCenter
                    text: subjectCard.statusLabel
                    textFormat: Text.PlainText
                    color: Commons.Color.muted
                    font.family: root.uiFont
                    font.pixelSize: Commons.Style.font.caption
                  }

                  // Compact static theme-coloured Nerd Font status icon
                  Item {
                    id: statusIconBox
                    objectName: "chatCardStatusIcon_" + subjectCard.modelData.id
                    width: Math.max(Commons.Style.space(16), Math.ceil(statusIconGlyph.implicitWidth))
                    height: Commons.Style.space(18)
                    anchors.verticalCenter: parent.verticalCenter
                    Accessible.role: Accessible.StaticText
                    Accessible.name: subjectCard.statusLabel

                    Text {
                      id: statusIconGlyph
                      objectName: "chatCardStatusGlyph_" + subjectCard.modelData.id
                      anchors.verticalCenter: parent.verticalCenter
                      x: subjectCard.actionsRevealed
                        ? Math.round((parent.width - width) / 2)
                        : Math.max(0, parent.width - width)
                      text: subjectCard.statusInfo.glyph
                      textFormat: Text.PlainText
                      color: subjectCard.statusColor
                      font.family: Commons.Style.font.family
                      font.pixelSize: Commons.Style.space(15)
                    }
                  }

                  // Per-Session (⋯) Overflow Action Menu Button (collapsed at rest, revealed on hover/focus)
                  CompanionOverflowButton {
                    id: overflowMenuBtn
                    objectName: "chatMenuButton_" + subjectCard.modelData.id
                    mouseAreaObjectName: "chatMenuMouseArea_" + subjectCard.modelData.id
                    visible: subjectCard.actionsRevealed
                    anchors.verticalCenter: parent.verticalCenter
                    uiFont: root.uiFont
                    Accessible.role: Accessible.Button
                    Accessible.name: "Session actions"
                    onClicked: root.openChatMenu(subjectCard.modelData, overflowMenuBtn)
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
  // Floating Right-Aligned Session Filter Dropdown Overlay
  // =========================================================================
  Item {
    id: filterPopoverOverlay
    visible: root.filterPopoverOpen && !root.inDetailOrDraftView
    anchors.fill: parent
    z: 45

    MouseArea {
      anchors.fill: parent
      acceptedButtons: Qt.LeftButton | Qt.RightButton
      onClicked: root.closeFilterPopover()
    }

    Rectangle {
      id: filterPopover
      objectName: "sessionFilterPopover"
      visible: filterPopoverOverlay.visible
      readonly property bool twoColumnLayout: parent.width >= Commons.Style.space(286)
      width: twoColumnLayout
        ? Math.min(parent.width, Commons.Style.space(296))
        : Math.min(parent.width, Commons.Style.space(196))
      implicitHeight: filterMenuBody.implicitHeight + Commons.Style.space(10)
      height: implicitHeight
      anchors.right: parent.right
      y: root.filterMenuY
      radius: Commons.Style.cornerRadius > 0 ? Commons.Style.cornerRadius : Commons.Style.space(6)
      color: Commons.Color.popups ? Commons.Color.popups.background : Commons.Color.background
      border.width: 1
      border.color: Commons.Color.popups ? Commons.Color.popups.border : Commons.Util.alpha(Commons.Color.foreground, 0.2)

      MouseArea {
        anchors.fill: parent
        acceptedButtons: Qt.LeftButton | Qt.RightButton
      }

      component FilterMenuSection: Column {
        id: menuSection
        property string heading: ""
        property var options: []
        property string currentValue: ""
        signal optionSelected(string optionId)

        width: parent.width
        spacing: Commons.Style.space(2)

        Text {
          text: menuSection.heading
          color: Commons.Color.muted
          font.family: root.uiFont
          font.pixelSize: Commons.Style.font.caption
          font.bold: true
          leftPadding: Commons.Style.space(8)
          topPadding: Commons.Style.space(3)
          bottomPadding: Commons.Style.space(2)
        }

        Repeater {
          model: menuSection.options

          Rectangle {
            id: menuRow
            required property var modelData
            readonly property bool selected: menuSection.currentValue === modelData.id
            objectName: modelData.btnName
            width: parent.width
            height: Commons.Style.space(24)
            radius: Commons.Style.space(4)
            color: menuRowMouse.pressed
              ? Commons.Util.alpha(Commons.Color.accent, 0.24)
              : (menuRowMouse.containsMouse
                ? Commons.Util.alpha(Commons.Color.foreground, 0.08)
                : (menuRow.selected
                  ? Commons.Util.alpha(Commons.Color.accent, 0.14)
                  : "transparent"))

            Behavior on color {
              ColorAnimation { duration: 100 }
            }

            Row {
              anchors.fill: parent
              anchors.leftMargin: Commons.Style.space(8)
              anchors.rightMargin: Commons.Style.space(8)
              spacing: Commons.Style.space(6)

              Text {
                id: menuCheckTxt
                width: Commons.Style.space(12)
                anchors.verticalCenter: parent.verticalCenter
                text: menuRow.selected ? "✓" : ""
                color: Commons.Color.accent
                font.family: root.uiFont
                font.pixelSize: Commons.Style.font.caption
                font.bold: true
              }

              Text {
                width: Math.max(0, parent.width - menuCheckTxt.width - parent.spacing)
                anchors.verticalCenter: parent.verticalCenter
                text: menuRow.modelData.label
                color: menuRow.selected ? Commons.Color.accent : Commons.Color.foreground
                font.family: root.uiFont
                font.pixelSize: Commons.Style.font.caption
                font.bold: menuRow.selected
                elide: Text.ElideRight
              }
            }

            MouseArea {
              id: menuRowMouse
              objectName: menuRow.modelData.mouseName
              anchors.fill: parent
              hoverEnabled: true
              cursorShape: Qt.PointingHandCursor
              onClicked: menuSection.optionSelected(menuRow.modelData.id)
            }
          }
        }
      }

      Item {
        id: filterMenuBody
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.margins: Commons.Style.space(5)
        implicitHeight: filterPopover.twoColumnLayout
          ? Math.max(leftFilterCol.implicitHeight, rightFilterCol.implicitHeight)
          : (leftFilterCol.implicitHeight + Commons.Style.space(9) + rightFilterCol.implicitHeight)
        height: implicitHeight

        readonly property real colGap: Commons.Style.space(9)
        readonly property real leftColWidth: filterPopover.twoColumnLayout
          ? Math.floor((width - colGap) * 0.45)
          : width
        readonly property real rightColWidth: filterPopover.twoColumnLayout
          ? (width - colGap - leftColWidth)
          : width

        Column {
          id: leftFilterCol
          x: 0
          y: 0
          width: filterMenuBody.leftColWidth
          spacing: Commons.Style.space(4)

          FilterMenuSection {
            heading: "SHOW"
            currentValue: root.sessionFilter
            options: [
              { id: "active", label: "Active", btnName: "sessionFilterActiveBtn", mouseName: "sessionFilterActiveMouseArea" },
              { id: "historic", label: "Historic", btnName: "sessionFilterHistoricBtn", mouseName: "sessionFilterHistoricMouseArea" },
              { id: "all", label: "All", btnName: "sessionFilterAllBtn", mouseName: "sessionFilterAllMouseArea" }
            ]
            onOptionSelected: function(optionId) { root.setSessionFilter(optionId) }
          }

          Rectangle {
            width: parent.width
            height: 1
            color: Commons.Util.alpha(Commons.Color.foreground, 0.1)
          }

          FilterMenuSection {
            heading: "STATUS"
            currentValue: root.statusFilter
            options: ChatHelpers.STATUS_FILTER_OPTIONS
            onOptionSelected: function(optionId) { root.setStatusFilter(optionId) }
          }
        }

        // Divider between Filter columns (vertical in 2-col, horizontal in narrow 1-col)
        Rectangle {
          x: filterPopover.twoColumnLayout ? (filterMenuBody.leftColWidth + Commons.Style.space(4)) : 0
          y: filterPopover.twoColumnLayout ? Commons.Style.space(2) : (leftFilterCol.implicitHeight + Commons.Style.space(4))
          width: filterPopover.twoColumnLayout ? 1 : filterMenuBody.width
          height: filterPopover.twoColumnLayout ? Math.max(0, filterMenuBody.height - Commons.Style.space(4)) : 1
          color: Commons.Util.alpha(Commons.Color.foreground, 0.1)
        }

        Column {
          id: rightFilterCol
          x: filterPopover.twoColumnLayout ? (filterMenuBody.leftColWidth + filterMenuBody.colGap) : 0
          y: filterPopover.twoColumnLayout ? 0 : (leftFilterCol.implicitHeight + filterMenuBody.colGap)
          width: filterMenuBody.rightColWidth
          spacing: Commons.Style.space(4)

          FilterMenuSection {
            heading: "GROUP"
            currentValue: root.groupMode
            options: [
              { id: "none", label: "Ungrouped", btnName: "groupModeNoneBtn", mouseName: "groupModeNoneMouseArea" },
              { id: "workspace", label: "By Workspace", btnName: "groupModeWorkspaceBtn", mouseName: "groupModeWorkspaceMouseArea" }
            ]
            onOptionSelected: function(optionId) { root.setGroupMode(optionId) }
          }

          Rectangle {
            width: parent.width
            height: 1
            color: Commons.Util.alpha(Commons.Color.foreground, 0.1)
          }

          FilterMenuSection {
            heading: "SORT"
            currentValue: root.sortMode
            options: [
              { id: "recent", label: "Recent activity", btnName: "sortModeRecentBtn", mouseName: "sortModeRecentMouseArea" },
              { id: "oldest", label: "Oldest activity", btnName: "sortModeOldestBtn", mouseName: "sortModeOldestMouseArea" },
              { id: "title", label: "Title A–Z", btnName: "sortModeTitleBtn", mouseName: "sortModeTitleMouseArea" },
              { id: "priority", label: "Priority", btnName: "sortModePriorityBtn", mouseName: "sortModePriorityMouseArea" }
            ]
            onOptionSelected: function(optionId) { root.setSortMode(optionId) }
          }
        }
      }
    }
  }

  // =========================================================================
  // Per-Session (⋯) / Right-Click Action Menu Overlay
  // =========================================================================
  CompanionChatActionMenu {
    id: chatActionMenu
    objectName: "chatsListActionMenu"
    anchors.fill: parent
    controller: root.controller
    providersList: root.providersList
    hasDiffCommand: root.hasDiffCommand
    engineConnected: root.engineConnected
    scratchWorkspaceDir: root.scratchWorkspaceDir
    uiFont: root.uiFont
    onPromoteRequested: function(subj) { promoteDialog.openForSubject(subj) }
  }

  // =========================================================================
  // Turn Scratch Session into Project Dialog
  // =========================================================================
  CompanionPromoteProjectDialog {
    id: promoteDialog
    objectName: "promoteProjectDialog"
    anchors.fill: parent
    controller: root.controller
    scratchWorkspaceDir: root.scratchWorkspaceDir
    uiFont: root.uiFont
    onPromoted: {
      workspaceRegistry.request("list")
      if (root.controller && typeof root.controller.notifyWorkspacesChanged === "function") {
        root._notifyingWorkspacesChange = true
        root.controller.notifyWorkspacesChanged()
        root._notifyingWorkspacesChange = false
      }
    }
  }
}
