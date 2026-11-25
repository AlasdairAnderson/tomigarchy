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
  property bool _localNewThreadDrawerOpen: false
  readonly property bool newThreadDrawerOpen: root.controller && typeof root.controller.newThreadDrawerOpen === "boolean"
    ? root.controller.newThreadDrawerOpen
    : root._localNewThreadDrawerOpen
  property real conversationHeight: Commons.Style.space(500)

  function setNewThreadDrawerOpen(open) {
    var next = !!open
    root._localNewThreadDrawerOpen = next
    if (root.controller && typeof root.controller.setNewThreadDrawerOpen === "function") {
      root.controller.setNewThreadDrawerOpen(next)
    }
  }

  readonly property var subjectsList: Helpers.getActiveChats(root.snapshot)
  readonly property var selectedSubject: Helpers.findSubjectById(root.subjectsList, root.selectedSubjectId)
    || Helpers.findSubjectById(root.snapshot && Array.isArray(root.snapshot.subjects) ? root.snapshot.subjects : [], root.selectedSubjectId)
  readonly property bool inConversationView: root.selectedSubjectId !== ""
  readonly property var providersList: root.snapshot && root.snapshot.engine && root.snapshot.engine.providers
    ? root.snapshot.engine.providers
    : []
  readonly property var unhealthyProvidersList: Helpers.unhealthyProviders(root.providersList)
  readonly property string providerAlertText: Helpers.providerAlertSummary(root.providersList)
  readonly property bool providerAlertVisible: root.unhealthyProvidersList.length > 0
  readonly property bool engineConnected: !!(root.snapshot && root.snapshot.engine && root.snapshot.engine.connected)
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
            onClicked: root.setNewThreadDrawerOpen(!root.newThreadDrawerOpen)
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
