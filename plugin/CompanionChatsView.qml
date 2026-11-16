import QtQuick
import QtQuick.Controls
import Quickshell
import qs.Commons as Commons
import "AvatarLoader.js" as Loader

Item {
  id: root

  property var controller: null
  property var snapshot: null
  property bool detached: false
  property string uiFont: Commons.Style.font.family
  property string selectedSubjectId: ""
  property bool newThreadDrawerOpen: false

  readonly property var subjectsList: root.snapshot && root.snapshot.subjects ? root.snapshot.subjects : []
  readonly property var selectedSubject: Loader.findSubjectById(root.subjectsList, root.selectedSubjectId)
  readonly property bool inConversationView: root.selectedSubjectId !== ""
  readonly property var providersList: root.snapshot && root.snapshot.engine && root.snapshot.engine.providers
    ? root.snapshot.engine.providers
    : []
  readonly property var unhealthyProvidersList: Loader.unhealthyProviders(root.providersList)
  readonly property string providerAlertText: Loader.providerAlertSummary(root.providersList)
  readonly property bool providerAlertVisible: root.unhealthyProvidersList.length > 0
  readonly property bool engineConnected: !!(root.snapshot && root.snapshot.engine && root.snapshot.engine.connected)

  signal openSettingsRequested()
  signal selectSubjectRequested(string subjectId)
  signal clearSelectedSubjectRequested()
  signal closeRequested()

  function submitThread(workspace, prompt) {
    if (controller && typeof controller.startThread === "function") {
      controller.startThread(workspace, prompt)
    }
  }

  function submitPrompt(subjectId, text) {
    if (controller && typeof controller.promptSubject === "function") {
      controller.promptSubject(subjectId, text)
    }
  }

  implicitHeight: root.inConversationView ? detailView.implicitHeight : listCol.implicitHeight

  // =========================================================================
  // Single-Chat Conversation View (Drill-Down on Docked & Detached)
  // =========================================================================
  CompanionChatDetailView {
    id: detailView
    visible: root.inConversationView
    width: parent.width
    controller: root.controller
    subject: root.selectedSubject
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
    Row {
      id: compactHeader
      width: parent.width
      spacing: Commons.Style.space(6)

      Text {
        text: "ACTIVE CHATS"
        color: Commons.Color.muted
        font.family: root.uiFont
        font.pixelSize: Commons.Style.font.caption
        font.bold: true
        anchors.verticalCenter: parent.verticalCenter
      }

      // Compact Connection Badge when Detached (Docked displays it in Hero)
      Rectangle {
        visible: root.detached
        anchors.verticalCenter: parent.verticalCenter
        height: Commons.Style.space(18)
        width: detachedConnText.implicitWidth + Commons.Style.space(10)
        radius: Commons.Style.space(9)
        color: root.engineConnected
          ? Commons.Util.alpha(Commons.Color.accent, 0.2)
          : Commons.Util.alpha(Commons.Color.urgent, 0.2)
        border.width: 1
        border.color: root.engineConnected ? Commons.Color.accent : Commons.Color.urgent

        Text {
          id: detachedConnText
          anchors.centerIn: parent
          text: root.engineConnected ? "Connected" : "Offline"
          font.family: root.uiFont
          font.pixelSize: Commons.Style.font.caption
          color: root.engineConnected ? Commons.Color.accent : Commons.Color.urgent
        }
      }

      Item {
        width: Math.max(0, parent.width - headerLeftWidth() - headerActionsRow.width - Commons.Style.space(12))
        height: 1
        function headerLeftWidth() {
          return Commons.Style.space(82) + (root.detached ? (detachedConnText.implicitWidth + Commons.Style.space(16)) : 0)
        }
      }

      Row {
        id: headerActionsRow
        spacing: Commons.Style.space(6)
        anchors.verticalCenter: parent.verticalCenter

        // + New Chat Launcher
        Rectangle {
          id: newChatBtn
          objectName: "newChatButton"
          height: Commons.Style.space(22)
          width: newChatText.implicitWidth + Commons.Style.space(12)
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
          width: screenSwitchText.implicitWidth + Commons.Style.space(12)
          radius: Commons.Style.cornerRadius > 0 ? Commons.Style.cornerRadius : Commons.Style.space(4)
          color: Commons.Util.alpha(Commons.Color.foreground, 0.08)
          border.width: 1
          border.color: Commons.Util.alpha(Commons.Color.foreground, 0.18)

          Text {
            id: screenSwitchText
            anchors.centerIn: parent
            text: "Screen: " + (root.controller && root.controller.petScreen && root.controller.petScreen.name ? root.controller.petScreen.name : "Display")
            color: Commons.Color.foreground
            font.family: root.uiFont
            font.pixelSize: Commons.Style.font.caption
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
        Rectangle {
          id: surfaceToggleBtn
          objectName: "surfaceToggleButton"
          height: Commons.Style.space(22)
          width: surfaceToggleText.implicitWidth + Commons.Style.space(12)
          radius: Commons.Style.cornerRadius > 0 ? Commons.Style.cornerRadius : Commons.Style.space(4)
          color: root.detached
            ? Commons.Util.alpha(Commons.Color.accent, 0.2)
            : Commons.Util.alpha(Commons.Color.foreground, 0.08)
          border.width: 1
          border.color: root.detached
            ? Commons.Color.accent
            : Commons.Util.alpha(Commons.Color.foreground, 0.15)

          Text {
            id: surfaceToggleText
            anchors.centerIn: parent
            text: root.detached ? "Dock to Bar" : "Detach to Desktop"
            font.family: root.uiFont
            font.pixelSize: Commons.Style.font.caption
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

        // Close Overlay button (Detached only)
        Rectangle {
          visible: root.detached
          height: Commons.Style.space(22)
          width: Commons.Style.space(22)
          radius: width / 2
          color: Commons.Util.alpha(Commons.Color.foreground, 0.1)

          Text {
            anchors.centerIn: parent
            text: "✕"
            color: Commons.Color.foreground
            font.family: root.uiFont
            font.pixelSize: Commons.Style.font.caption
          }

          MouseArea {
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onClicked: root.closeRequested()
          }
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

    // ---------------------------------- + New Chat Composer Drawer
    Rectangle {
      id: newThreadDrawer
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
        spacing: Commons.Style.space(6)

        Rectangle {
          width: parent.width
          height: Commons.Style.space(26)
          radius: Commons.Style.space(4)
          color: Commons.Util.alpha(Commons.Color.background, 0.6)
          border.width: 1
          border.color: Commons.Util.alpha(Commons.Color.foreground, 0.2)

          TextInput {
            id: workspaceInput
            anchors.fill: parent
            anchors.margins: Commons.Style.space(4)
            verticalAlignment: TextInput.AlignVCenter
            color: Commons.Color.foreground
            font.family: root.uiFont
            font.pixelSize: Commons.Style.font.caption
            clip: true
            focus: false
            text: ""

            Text {
              text: "Workspace directory (e.g. ~/projects/my-app)"
              color: Commons.Color.muted
              visible: !workspaceInput.text && !workspaceInput.activeFocus
              font.family: root.uiFont
              font.pixelSize: Commons.Style.font.caption
              anchors.verticalCenter: parent.verticalCenter
            }
          }
        }

        Row {
          width: parent.width
          spacing: Commons.Style.space(6)

          Rectangle {
            width: parent.width - launchBtn.width - Commons.Style.space(6)
            height: Commons.Style.space(26)
            radius: Commons.Style.space(4)
            color: Commons.Util.alpha(Commons.Color.background, 0.6)
            border.width: 1
            border.color: Commons.Util.alpha(Commons.Color.foreground, 0.2)

            TextInput {
              id: newChatPromptInput
              anchors.fill: parent
              anchors.margins: Commons.Style.space(4)
              verticalAlignment: TextInput.AlignVCenter
              color: Commons.Color.foreground
              font.family: root.uiFont
              font.pixelSize: Commons.Style.font.caption
              clip: true
              focus: false
              text: ""

              Text {
                text: "Prompt (optional)"
                color: Commons.Color.muted
                visible: !newChatPromptInput.text && !newChatPromptInput.activeFocus
                font.family: root.uiFont
                font.pixelSize: Commons.Style.font.caption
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
              anchors.fill: parent
              cursorShape: Qt.PointingHandCursor
              onClicked: newChatPromptInput.triggerLaunch()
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
          Row {
            width: parent.width

            Column {
              width: parent.width - actionButtons.width - (actionButtons.width > 0 ? Commons.Style.space(8) : 0)
              spacing: Commons.Style.space(2)

              Text {
                text: subjectCard.modelData.title || subjectCard.modelData.id
                color: Commons.Color.foreground
                font.family: root.uiFont
                font.pixelSize: Commons.Style.font.body
                font.bold: true
                elide: Text.ElideRight
                width: parent.width
              }

              Text {
                visible: subjectCard.modelData.workspaceLabel !== undefined && subjectCard.modelData.workspaceLabel !== ""
                text: subjectCard.modelData.workspaceLabel || ""
                color: Commons.Color.muted
                font.family: root.uiFont
                font.pixelSize: Commons.Style.font.caption
                elide: Text.ElideRight
                width: parent.width
              }
            }

            Row {
              id: actionButtons
              spacing: Commons.Style.space(6)

              Rectangle {
                id: resumeBtn
                visible: subjectCard.modelData.capabilities !== undefined && subjectCard.modelData.capabilities.indexOf("resume") !== -1
                height: Commons.Style.space(24)
                width: resumeText.implicitWidth + Commons.Style.space(16)
                radius: Commons.Style.space(4)
                color: Commons.Util.alpha(Commons.Color.accent, 0.2)
                border.width: 1
                border.color: Commons.Color.accent

                Text {
                  id: resumeText
                  anchors.centerIn: parent
                  text: "Resume"
                  color: Commons.Color.accent
                  font.family: root.uiFont
                  font.pixelSize: Commons.Style.font.caption
                  font.bold: true
                }

                MouseArea {
                  anchors.fill: parent
                  cursorShape: Qt.PointingHandCursor
                  onClicked: {
                    if (root.controller && typeof root.controller.resumeSubject === "function") {
                      root.controller.resumeSubject(subjectCard.modelData.id)
                    }
                  }
                }
              }

              Rectangle {
                id: ackBtn
                visible: !!(subjectCard.modelData.unreadOutcome && subjectCard.modelData.unreadOutcome.unread === true)
                height: Commons.Style.space(24)
                width: ackText.implicitWidth + Commons.Style.space(16)
                radius: Commons.Style.space(4)
                color: Commons.Color.accent

                Text {
                  id: ackText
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
                  onClicked: {
                    if (root.controller && typeof root.controller.acknowledgeSubject === "function") {
                      root.controller.acknowledgeSubject(subjectCard.modelData.id)
                    }
                  }
                }
              }
            }
          }

          // Badges Row
          Flow {
            width: parent.width
            spacing: Commons.Style.space(4)

            Rectangle {
              height: Commons.Style.space(20)
              width: execText.implicitWidth + Commons.Style.space(8)
              radius: Commons.Style.space(4)
              color: subjectCard.modelData.execution === "running"
                ? Commons.Util.alpha(Commons.Color.accent, 0.25)
                : Commons.Util.alpha(Commons.Color.foreground, 0.08)
              Text {
                id: execText
                anchors.centerIn: parent
                text: "Exec: " + subjectCard.modelData.execution
                color: subjectCard.modelData.execution === "running" ? Commons.Color.accent : Commons.Color.foreground
                font.family: root.uiFont
                font.pixelSize: Commons.Style.font.caption
              }
            }

            Rectangle {
              property var liveAttn: (subjectCard.modelData.attention || []).filter(function(a) { return a.live })
              visible: liveAttn.length > 0
              height: Commons.Style.space(20)
              width: attnText.implicitWidth + Commons.Style.space(8)
              radius: Commons.Style.space(4)
              color: Commons.Util.alpha(Commons.Color.urgent, 0.25)
              Text {
                id: attnText
                anchors.centerIn: parent
                text: "Attention: " + (parent.liveAttn.length > 0 ? parent.liveAttn[0].kind : "")
                color: Commons.Color.urgent
                font.family: root.uiFont
                font.pixelSize: Commons.Style.font.caption
                font.bold: true
              }
            }

            Rectangle {
              visible: !!(subjectCard.modelData.unreadOutcome && subjectCard.modelData.unreadOutcome.unread)
              height: Commons.Style.space(20)
              width: unreadText.implicitWidth + Commons.Style.space(8)
              radius: Commons.Style.space(4)
              color: subjectCard.modelData.unreadOutcome && subjectCard.modelData.unreadOutcome.result === "failed"
                ? Commons.Util.alpha(Commons.Color.urgent, 0.2)
                : Commons.Util.alpha(Commons.Color.accent, 0.2)
              Text {
                id: unreadText
                anchors.centerIn: parent
                text: "Unread: " + (subjectCard.modelData.unreadOutcome ? subjectCard.modelData.unreadOutcome.result : "")
                color: subjectCard.modelData.unreadOutcome && subjectCard.modelData.unreadOutcome.result === "failed"
                  ? Commons.Color.urgent
                  : Commons.Color.accent
                font.family: root.uiFont
                font.pixelSize: Commons.Style.font.caption
              }
            }

            Rectangle {
              height: Commons.Style.space(20)
              width: covText.implicitWidth + Commons.Style.space(8)
              radius: Commons.Style.space(4)
              color: Commons.Util.alpha(Commons.Color.foreground, 0.08)
              Text {
                id: covText
                anchors.centerIn: parent
                text: "Coverage: " + subjectCard.modelData.coverage
                color: Commons.Color.muted
                font.family: root.uiFont
                font.pixelSize: Commons.Style.font.caption
              }
            }

            Rectangle {
              height: Commons.Style.space(20)
              width: freshText.implicitWidth + Commons.Style.space(8)
              radius: Commons.Style.space(4)
              color: subjectCard.modelData.freshness === "stale"
                ? Commons.Util.alpha(Commons.Color.urgent, 0.2)
                : Commons.Util.alpha(Commons.Color.foreground, 0.08)
              Text {
                id: freshText
                anchors.centerIn: parent
                text: "Freshness: " + subjectCard.modelData.freshness
                color: subjectCard.modelData.freshness === "stale" ? Commons.Color.urgent : Commons.Color.muted
                font.family: root.uiFont
                font.pixelSize: Commons.Style.font.caption
              }
            }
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
          Row {
            visible: subjectCard.modelData.capabilities !== undefined && subjectCard.modelData.capabilities.indexOf("prompt") !== -1
            width: parent.width
            spacing: Commons.Style.space(6)

            Rectangle {
              width: parent.width - sendBtn.width - Commons.Style.space(6)
              height: Commons.Style.space(26)
              radius: Commons.Style.space(4)
              color: Commons.Util.alpha(Commons.Color.background, 0.4)
              border.width: 1
              border.color: Commons.Util.alpha(Commons.Color.foreground, 0.15)

              TextInput {
                id: promptInput
                anchors.fill: parent
                anchors.margins: Commons.Style.space(4)
                verticalAlignment: TextInput.AlignVCenter
                color: Commons.Color.foreground
                font.family: root.uiFont
                font.pixelSize: Commons.Style.font.caption
                clip: true

                function triggerPrompt() {
                  if (promptInput.text.trim() !== "") {
                    root.submitPrompt(subjectCard.modelData.id, promptInput.text.trim())
                    promptInput.text = ""
                  }
                }

                onAccepted: triggerPrompt()
              }
            }

            Rectangle {
              id: sendBtn
              height: Commons.Style.space(26)
              width: sendText.implicitWidth + Commons.Style.space(12)
              radius: Commons.Style.space(4)
              color: Commons.Util.alpha(Commons.Color.accent, 0.25)
              border.width: 1
              border.color: Commons.Color.accent

              Text {
                id: sendText
                anchors.centerIn: parent
                text: subjectCard.modelData.execution === "running" ? "Steer" : "Send"
                color: Commons.Color.accent
                font.family: root.uiFont
                font.pixelSize: Commons.Style.font.caption
                font.bold: true
              }

              MouseArea {
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                onClicked: promptInput.triggerPrompt()
              }
            }
          }
        }
      }
    }
  }
}
