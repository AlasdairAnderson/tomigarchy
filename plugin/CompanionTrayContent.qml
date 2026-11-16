import QtQuick
import QtQuick.Controls
import qs.Ui
import qs.Commons as Commons
import qs.Commons
import "AvatarLoader.js" as Loader

Item {
  id: root

  property var controller: null
  signal closeRequested()

  readonly property var snapshot: controller ? controller.snapshot : null
  readonly property string companionState: controller ? controller.companionState : "stale"
  readonly property string companionSummary: controller ? controller.companionSummary : "Offline · Stale"
  readonly property var activeAvatarManifest: controller ? controller.activeAvatarManifest : null
  readonly property var availablePacks: controller ? controller.availablePacks : []
  readonly property string selectedAvatarId: controller ? controller.selectedAvatarId : ""
  readonly property bool detached: controller ? controller.detached : false
  readonly property string uiFont: controller && controller.bar ? controller.bar.fontFamily : Style.font.family

  function submitThread(workspace, prompt) {
    if (controller && typeof controller.startThread === "function") {
      controller.startThread(workspace, prompt)
    }
  }

  function submitPrompt(subjectId, text, deliveryMode) {
    if (controller && typeof controller.promptSubject === "function") {
      controller.promptSubject(subjectId, text, deliveryMode)
    }
  }

  function submitStop(subjectId) {
    if (controller && typeof controller.stopSubject === "function") {
      controller.stopSubject(subjectId)
    }
  }

  property bool newThreadDrawerOpen: false

  implicitHeight: trayColumn.implicitHeight

  Flickable {
    anchors.fill: parent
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

            // Spacer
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

              // Provider interactive actions
              Row {
                spacing: Style.space(6)
                visible: root.snapshot && root.snapshot.engine && root.snapshot.engine.connected

                // Sign In / Re-auth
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

                // Switch Mode / Setup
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

                // Logout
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

      // ---------------------------- New Managed Thread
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

            // Workspace path input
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

            // Initial prompt & Launch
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
                  id: promptInput
                  anchors.fill: parent
                  anchors.margins: Style.space(4)
                  verticalAlignment: TextInput.AlignVCenter
                  color: Commons.Color.foreground
                  font.family: root.uiFont
                  font.pixelSize: Style.font.caption
                  clip: true
                  focus: false
                  text: ""

                  Text {
                    text: "Prompt (optional)"
                    color: Commons.Color.muted
                    visible: !promptInput.text && !promptInput.activeFocus
                    font.family: root.uiFont
                    font.pixelSize: Style.font.caption
                    anchors.verticalCenter: parent.verticalCenter
                  }

                  function triggerLaunch() {
                    root.submitThread(workspaceInput.text.trim(), promptInput.text.trim())
                    workspaceInput.text = ""
                    promptInput.text = ""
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
                  onClicked: promptInput.triggerLaunch()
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

      // -------------------------------- Watched Chats List
      Column {
        width: parent.width
        spacing: Style.space(8)

        Text {
          text: "WATCHED CHATS"
          color: Commons.Color.muted
          font.family: root.uiFont
          font.pixelSize: Style.font.caption
          font.bold: true
        }

        // Empty state
        Text {
          visible: !root.snapshot || !root.snapshot.subjects || root.snapshot.subjects.length === 0
          text: "No active or watched chats."
          color: Commons.Color.muted
          font.family: root.uiFont
          font.pixelSize: Style.font.body
        }

        Repeater {
          model: root.snapshot && root.snapshot.subjects ? root.snapshot.subjects : []

          Rectangle {
            id: subjectCard
            required property var modelData
            width: parent.width
            implicitHeight: cardContent.implicitHeight + Style.space(16)
            radius: Style.space(8)
            color: Qt.rgba(Commons.Color.foreground.r, Commons.Color.foreground.g, Commons.Color.foreground.b, 0.04)
            border.width: 1
            border.color: Qt.rgba(Commons.Color.foreground.r, Commons.Color.foreground.g, Commons.Color.foreground.b, 0.08)

            Column {
              id: cardContent
              anchors.left: parent.left
              anchors.right: parent.right
              anchors.top: parent.top
              anchors.margins: Style.space(8)
              spacing: Style.space(6)

              // Title + Action Buttons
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

                  // Stop Button for running chats
                  Rectangle {
                    id: stopBtn
                    visible: subjectCard.modelData.capabilities !== undefined && subjectCard.modelData.capabilities.indexOf("stop") !== -1
                    height: Style.space(24)
                    width: stopText.implicitWidth + Style.space(16)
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
                      onClicked: {
                        root.submitStop(subjectCard.modelData.id)
                      }
                    }
                  }

                  // Resume Button for historical subjects
                  Rectangle {
                    id: resumeBtn
                    visible: subjectCard.modelData.capabilities !== undefined && subjectCard.modelData.capabilities.indexOf("resume") !== -1
                    height: Style.space(24)
                    width: resumeText.implicitWidth + Style.space(16)
                    radius: Style.space(4)
                    color: Qt.rgba(Commons.Color.accent.r, Commons.Color.accent.g, Commons.Color.accent.b, 0.2)
                    border.width: 1
                    border.color: Commons.Color.accent

                    Text {
                      id: resumeText
                      anchors.centerIn: parent
                      text: "Resume"
                      color: Commons.Color.accent
                      font.family: root.uiFont
                      font.pixelSize: Style.font.caption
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

                  // Acknowledge Action Button for unread outcomes
                  Rectangle {
                    id: ackBtn
                    visible: Boolean(subjectCard.modelData && subjectCard.modelData.unreadOutcome && subjectCard.modelData.unreadOutcome.unread === true)
                    height: Style.space(24)
                    width: ackText.implicitWidth + Style.space(16)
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
                spacing: Style.space(4)

                // 1. Execution Badge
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
                    text: "Exec: " + subjectCard.modelData.execution
                    color: subjectCard.modelData.execution === "running" ? Commons.Color.accent : Commons.Color.foreground
                    font.family: root.uiFont
                    font.pixelSize: Style.font.caption
                  }
                }

                // 2. Attention Badge
                Rectangle {
                  property var liveAttn: (subjectCard.modelData.attention || []).filter(function(a) { return a.live })
                  visible: liveAttn.length > 0
                  height: Style.space(20)
                  width: attnText.implicitWidth + Style.space(8)
                  radius: Style.space(4)
                  color: Qt.rgba(Commons.Color.urgent.r, Commons.Color.urgent.g, Commons.Color.urgent.b, 0.25)
                  Text {
                    id: attnText
                    anchors.centerIn: parent
                    text: "Attention: " + (parent.liveAttn.length > 0 ? parent.liveAttn[0].kind : "")
                    color: Commons.Color.urgent
                    font.family: root.uiFont
                    font.pixelSize: Style.font.caption
                    font.bold: true
                  }
                }

                // 3. Unread Outcome Badge
                Rectangle {
                  visible: Boolean(subjectCard.modelData && subjectCard.modelData.unreadOutcome && subjectCard.modelData.unreadOutcome.unread)
                  height: Style.space(20)
                  width: unreadText.implicitWidth + Style.space(8)
                  radius: Style.space(4)
                  color: subjectCard.modelData.unreadOutcome && subjectCard.modelData.unreadOutcome.result === "failed"
                    ? Qt.rgba(Commons.Color.urgent.r, Commons.Color.urgent.g, Commons.Color.urgent.b, 0.2)
                    : Qt.rgba(0.06, 0.72, 0.50, 0.2)
                  Text {
                    id: unreadText
                    anchors.centerIn: parent
                    text: "Unread: " + (subjectCard.modelData.unreadOutcome ? subjectCard.modelData.unreadOutcome.result : "")
                    color: subjectCard.modelData.unreadOutcome && subjectCard.modelData.unreadOutcome.result === "failed"
                      ? Commons.Color.urgent
                      : Commons.Color.accent
                    font.family: root.uiFont
                    font.pixelSize: Style.font.caption
                  }
                }

                // 4. Coverage Badge
                Rectangle {
                  height: Style.space(20)
                  width: covText.implicitWidth + Style.space(8)
                  radius: Style.space(4)
                  color: Qt.rgba(Commons.Color.foreground.r, Commons.Color.foreground.g, Commons.Color.foreground.b, 0.08)
                  Text {
                    id: covText
                    anchors.centerIn: parent
                    text: "Coverage: " + subjectCard.modelData.coverage
                    color: Commons.Color.muted
                    font.family: root.uiFont
                    font.pixelSize: Style.font.caption
                  }
                }

                // 5. Freshness Badge
                Rectangle {
                  height: Style.space(20)
                  width: freshText.implicitWidth + Style.space(8)
                  radius: Style.space(4)
                  color: subjectCard.modelData.freshness === "stale"
                    ? Qt.rgba(Commons.Color.urgent.r, Commons.Color.urgent.g, Commons.Color.urgent.b, 0.2)
                    : Qt.rgba(Commons.Color.foreground.r, Commons.Color.foreground.g, Commons.Color.foreground.b, 0.08)
                  Text {
                    id: freshText
                    anchors.centerIn: parent
                    text: "Freshness: " + subjectCard.modelData.freshness
                    color: subjectCard.modelData.freshness === "stale" ? Commons.Color.urgent : Commons.Color.muted
                    font.family: root.uiFont
                    font.pixelSize: Style.font.caption
                  }
                }
              }

              // Actionable Attention Section
              Column {
                id: attnSection
                property var liveAttnList: (subjectCard.modelData.attention || []).filter(function(a) { return a.live })
                visible: liveAttnList.length > 0
                width: parent.width
                spacing: Style.space(6)

                Repeater {
                  model: attnSection.liveAttnList

                  Rectangle {
                    id: attnCard
                    required property var modelData
                    width: parent.width
                    implicitHeight: attnCardCol.implicitHeight + Style.space(12)
                    radius: Style.space(6)
                    color: Qt.rgba(Commons.Color.urgent.r, Commons.Color.urgent.g, Commons.Color.urgent.b, 0.08)
                    border.width: 1
                    border.color: Qt.rgba(Commons.Color.urgent.r, Commons.Color.urgent.g, Commons.Color.urgent.b, 0.3)

                    Column {
                      id: attnCardCol
                      anchors.left: parent.left
                      anchors.right: parent.right
                      anchors.top: parent.top
                      anchors.margins: Style.space(8)
                      spacing: Style.space(6)

                      Row {
                        width: parent.width
                        spacing: Style.space(6)

                        Text {
                          text: attnCard.modelData.kind === "answer" ? "QUESTION" : "APPROVAL REQUIRED"
                          color: Commons.Color.urgent
                          font.family: root.uiFont
                          font.pixelSize: Style.font.caption
                          font.bold: true
                        }

                        Text {
                          visible: attnCard.modelData.operation !== undefined && attnCard.modelData.operation !== ""
                          text: "• " + (attnCard.modelData.operation || "") + (attnCard.modelData.resource ? (" on " + attnCard.modelData.resource) : "")
                          color: Commons.Color.foreground
                          font.family: root.uiFont
                          font.pixelSize: Style.font.caption
                          elide: Text.ElideRight
                          width: parent.width - Style.space(140)
                        }
                      }

                      Text {
                        visible: attnCard.modelData.prompt !== undefined && attnCard.modelData.prompt !== ""
                        text: attnCard.modelData.prompt || ""
                        color: Commons.Color.foreground
                        font.family: root.uiFont
                        font.pixelSize: Style.font.body
                        wrapMode: Text.Wrap
                        width: parent.width
                      }

                      // Choices Buttons
                      Flow {
                        visible: attnCard.modelData.choices !== undefined && attnCard.modelData.choices.length > 0
                        width: parent.width
                        spacing: Style.space(6)

                        Repeater {
                          model: attnCard.modelData.choices || []

                          Rectangle {
                            id: choiceBtn
                            required property var modelData
                            height: Style.space(24)
                            width: choiceText.implicitWidth + Style.space(16)
                            radius: Style.space(4)
                            color: choiceBtn.modelData && choiceBtn.modelData.style === "urgent"
                              ? Qt.rgba(Commons.Color.urgent.r, Commons.Color.urgent.g, Commons.Color.urgent.b, 0.25)
                              : (choiceBtn.modelData && choiceBtn.modelData.style === "accent"
                                ? Commons.Color.accent
                                : Qt.rgba(Commons.Color.foreground.r, Commons.Color.foreground.g, Commons.Color.foreground.b, 0.15))
                            border.width: 1
                            border.color: choiceBtn.modelData && choiceBtn.modelData.style === "urgent"
                              ? Commons.Color.urgent
                              : (choiceBtn.modelData && choiceBtn.modelData.style === "accent" ? Commons.Color.accent : Qt.rgba(1, 1, 1, 0.1))

                            Text {
                              id: choiceText
                              anchors.centerIn: parent
                              text: choiceBtn.modelData ? choiceBtn.modelData.label : ""
                              color: choiceBtn.modelData && choiceBtn.modelData.style === "accent"
                                ? Commons.Color.background
                                : (choiceBtn.modelData && choiceBtn.modelData.style === "urgent" ? Commons.Color.urgent : Commons.Color.foreground)
                              font.family: root.uiFont
                              font.pixelSize: Style.font.caption
                              font.bold: true
                            }

                            MouseArea {
                              anchors.fill: parent
                              cursorShape: Qt.PointingHandCursor
                              onClicked: {
                                if (attnCard.modelData.kind === "answer") {
                                  if (root.controller && typeof root.controller.answerSubject === "function") {
                                    root.controller.answerSubject(
                                      subjectCard.modelData.id,
                                      attnCard.modelData.requestId,
                                      attnCard.modelData.turnId || "",
                                      choiceBtn.modelData.id,
                                      attnCard.modelData.questionId || ""
                                    )
                                  }
                                } else {
                                  if (root.controller && typeof root.controller.approveSubject === "function") {
                                    root.controller.approveSubject(
                                      subjectCard.modelData.id,
                                      attnCard.modelData.requestId,
                                      attnCard.modelData.turnId || "",
                                      choiceBtn.modelData.id
                                    )
                                  }
                                }
                              }
                            }
                          }
                        }
                      }

                      // Freeform Text Input
                      Row {
                        visible: attnCard.modelData.kind === "answer" && (!attnCard.modelData.choices || attnCard.modelData.choices.length === 0)
                        width: parent.width
                        spacing: Style.space(6)

                        Rectangle {
                          width: parent.width - submitBtn.width - Style.space(6)
                          height: Style.space(26)
                          radius: Style.space(4)
                          color: Qt.rgba(Commons.Color.background.r, Commons.Color.background.g, Commons.Color.background.b, 0.6)
                          border.width: 1
                          border.color: Qt.rgba(Commons.Color.foreground.r, Commons.Color.foreground.g, Commons.Color.foreground.b, 0.2)

                          TextInput {
                            id: answerInput
                            anchors.fill: parent
                            anchors.margins: Style.space(4)
                            verticalAlignment: TextInput.AlignVCenter
                            color: Commons.Color.foreground
                            font.family: root.uiFont
                            font.pixelSize: Style.font.caption
                            clip: true
                            focus: false

                            function triggerAnswer() {
                              if (answerInput.text.trim() !== "") {
                                if (root.controller && typeof root.controller.answerSubject === "function") {
                                  root.controller.answerSubject(
                                    subjectCard.modelData.id,
                                    attnCard.modelData.requestId,
                                    attnCard.modelData.turnId || "",
                                    answerInput.text.trim(),
                                    attnCard.modelData.questionId || ""
                                  )
                                }
                                answerInput.text = ""
                              }
                            }

                            onAccepted: triggerAnswer()
                          }
                        }

                        Rectangle {
                          id: submitBtn
                          height: Style.space(26)
                          width: submitText.implicitWidth + Style.space(12)
                          radius: Style.space(4)
                          color: Commons.Color.accent

                          Text {
                            id: submitText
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
                            onClicked: answerInput.triggerAnswer()
                          }
                        }
                      }
                    }
                  }
                }
              }

              // Prompt / Active Turn Steering & Queuing
              Row {
                id: promptRow
                visible: subjectCard.modelData.capabilities !== undefined && subjectCard.modelData.capabilities.indexOf("prompt") !== -1
                width: parent.width
                spacing: Style.space(6)

                Rectangle {
                  id: inputContainer
                  width: parent.width - promptButtonsRow.width - Style.space(6)
                  height: Style.space(26)
                  radius: Style.space(4)
                  color: Qt.rgba(Commons.Color.background.r, Commons.Color.background.g, Commons.Color.background.b, 0.4)
                  border.width: 1
                  border.color: Qt.rgba(Commons.Color.foreground.r, Commons.Color.foreground.g, Commons.Color.foreground.b, 0.15)

                  TextInput {
                    id: promptInput
                    anchors.fill: parent
                    anchors.margins: Style.space(4)
                    verticalAlignment: TextInput.AlignVCenter
                    color: Commons.Color.foreground
                    font.family: root.uiFont
                    font.pixelSize: Style.font.caption
                    clip: true

                    Text {
                      text: subjectCard.modelData.execution === "running" ? "Steer (Enter) or Queue (Shift+Enter)..." : "Prompt..."
                      color: Commons.Color.muted
                      visible: !promptInput.text && !promptInput.activeFocus
                      font.family: root.uiFont
                      font.pixelSize: Style.font.caption
                      anchors.verticalCenter: parent.verticalCenter
                    }

                    function triggerSteer() {
                      if (promptInput.text.trim() !== "") {
                        root.submitPrompt(subjectCard.modelData.id, promptInput.text.trim(), "steer")
                        promptInput.text = ""
                      }
                    }

                    function triggerQueue() {
                      if (promptInput.text.trim() !== "") {
                        root.submitPrompt(subjectCard.modelData.id, promptInput.text.trim(), "queue")
                        promptInput.text = ""
                      }
                    }

                    function triggerSend() {
                      if (promptInput.text.trim() !== "") {
                        root.submitPrompt(subjectCard.modelData.id, promptInput.text.trim())
                        promptInput.text = ""
                      }
                    }

                    Keys.onPressed: function(event) {
                      if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                        if (subjectCard.modelData.execution === "running") {
                          if (event.modifiers & Qt.ShiftModifier) {
                            promptInput.triggerQueue()
                          } else {
                            promptInput.triggerSteer()
                          }
                        } else {
                          promptInput.triggerSend()
                        }
                        event.accepted = true
                      }
                    }

                    onAccepted: {
                      if (subjectCard.modelData.execution === "running") {
                        promptInput.triggerSteer()
                      } else {
                        promptInput.triggerSend()
                      }
                    }
                  }
                }

                Row {
                  id: promptButtonsRow
                  spacing: Style.space(4)

                  // Steer button for running chats (Enter)
                  Rectangle {
                    id: steerBtn
                    visible: subjectCard.modelData.execution === "running"
                    height: Style.space(26)
                    width: steerText.implicitWidth + Style.space(12)
                    radius: Style.space(4)
                    color: Qt.rgba(Commons.Color.accent.r, Commons.Color.accent.g, Commons.Color.accent.b, 0.25)
                    border.width: 1
                    border.color: Commons.Color.accent

                    Text {
                      id: steerText
                      anchors.centerIn: parent
                      text: "Steer ↵"
                      color: Commons.Color.accent
                      font.family: root.uiFont
                      font.pixelSize: Style.font.caption
                      font.bold: true
                    }

                    MouseArea {
                      anchors.fill: parent
                      cursorShape: Qt.PointingHandCursor
                      onClicked: promptInput.triggerSteer()
                    }
                  }

                  // Queue button for running chats (Shift+Enter)
                  Rectangle {
                    id: queueBtn
                    visible: subjectCard.modelData.execution === "running"
                    height: Style.space(26)
                    width: queueText.implicitWidth + Style.space(12)
                    radius: Style.space(4)
                    color: Qt.rgba(Commons.Color.foreground.r, Commons.Color.foreground.g, Commons.Color.foreground.b, 0.1)
                    border.width: 1
                    border.color: Qt.rgba(Commons.Color.foreground.r, Commons.Color.foreground.g, Commons.Color.foreground.b, 0.25)

                    Text {
                      id: queueText
                      anchors.centerIn: parent
                      text: "Queue ⇧↵"
                      color: Commons.Color.foreground
                      font.family: root.uiFont
                      font.pixelSize: Style.font.caption
                      font.bold: true
                    }

                    MouseArea {
                      anchors.fill: parent
                      cursorShape: Qt.PointingHandCursor
                      onClicked: promptInput.triggerQueue()
                    }
                  }

                  // Send button for idle chats
                  Rectangle {
                    id: sendBtn
                    visible: subjectCard.modelData.execution !== "running"
                    height: Style.space(26)
                    width: sendText.implicitWidth + Style.space(12)
                    radius: Style.space(4)
                    color: Qt.rgba(Commons.Color.accent.r, Commons.Color.accent.g, Commons.Color.accent.b, 0.25)
                    border.width: 1
                    border.color: Commons.Color.accent

                    Text {
                      id: sendText
                      anchors.centerIn: parent
                      text: "Send"
                      color: Commons.Color.accent
                      font.family: root.uiFont
                      font.pixelSize: Style.font.caption
                      font.bold: true
                    }

                    MouseArea {
                      anchors.fill: parent
                      cursorShape: Qt.PointingHandCursor
                      onClicked: promptInput.triggerSend()
                    }
                  }
                }
              }
            }
          }
        }
      }
    }
  }
}
