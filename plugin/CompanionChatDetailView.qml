import QtQuick
import QtQuick.Controls
import qs.Commons as Commons

Item {
  id: root

  property var controller: null
  property var subject: null
  property bool detached: false
  property string uiFont: Commons.Style.font.family

  readonly property string backButtonText: "← Back to Chats"
  readonly property var liveAttentionList: subject && subject.attention
    ? subject.attention.filter(function(a) { return a && a.live })
    : []

  signal backRequested()
  signal closeRequested()

  function triggerBack() {
    root.backRequested()
  }

  implicitHeight: detailCol.implicitHeight

  Column {
    id: detailCol
    width: parent.width
    spacing: Commons.Style.space(10)

    // ---------------------------------- Top Navigation Bar (Back + Surface Action)
    Row {
      width: parent.width
      spacing: Commons.Style.space(8)

      Rectangle {
        id: backBtn
        objectName: "backToChatsButton"
        height: Commons.Style.space(24)
        width: backText.implicitWidth + Commons.Style.space(14)
        radius: Commons.Style.cornerRadius > 0 ? Commons.Style.cornerRadius : Commons.Style.space(4)
        color: Commons.Util.alpha(Commons.Color.foreground, 0.08)
        border.width: 1
        border.color: Commons.Util.alpha(Commons.Color.foreground, 0.18)
        anchors.verticalCenter: parent.verticalCenter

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
          objectName: "backToChatsMouseArea"
          anchors.fill: parent
          cursorShape: Qt.PointingHandCursor
          onClicked: root.triggerBack()
        }
      }

      Item {
        width: Math.max(0, parent.width - backBtn.width - detachedRightActions.width - Commons.Style.space(16))
        height: 1
      }

      Row {
        id: detachedRightActions
        visible: root.detached
        spacing: Commons.Style.space(6)
        anchors.verticalCenter: parent.verticalCenter

        Rectangle {
          height: Commons.Style.space(22)
          width: dockQuickText.implicitWidth + Commons.Style.space(12)
          radius: Commons.Style.cornerRadius > 0 ? Commons.Style.cornerRadius : Commons.Style.space(4)
          color: Commons.Util.alpha(Commons.Color.accent, 0.2)
          border.width: 1
          border.color: Commons.Color.accent

          Text {
            id: dockQuickText
            anchors.centerIn: parent
            text: "Dock to Bar"
            color: Commons.Color.accent
            font.family: root.uiFont
            font.pixelSize: Commons.Style.font.caption
            font.bold: true
          }

          MouseArea {
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onClicked: {
              if (root.controller && typeof root.controller.dock === "function") {
                root.controller.dock()
              }
            }
          }
        }

        Rectangle {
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

    // ---------------------------------- Missing Subject Fallback
    Rectangle {
      visible: !root.subject
      width: parent.width
      implicitHeight: missingText.implicitHeight + Commons.Style.space(16)
      radius: Commons.Style.cornerRadius > 0 ? Commons.Style.cornerRadius : Commons.Style.space(6)
      color: Commons.Util.alpha(Commons.Color.foreground, 0.04)
      border.width: 1
      border.color: Commons.Util.alpha(Commons.Color.foreground, 0.1)

      Text {
        id: missingText
        anchors.fill: parent
        anchors.margins: Commons.Style.space(8)
        text: "This chat is no longer in the active companion snapshot."
        color: Commons.Color.muted
        font.family: root.uiFont
        font.pixelSize: Commons.Style.font.body
        wrapMode: Text.WordWrap
      }
    }

    // ---------------------------------- Chat Header & Metadata
    Rectangle {
      visible: !!root.subject
      width: parent.width
      implicitHeight: headerCol.implicitHeight + Commons.Style.space(16)
      radius: Commons.Style.cornerRadius > 0 ? Commons.Style.cornerRadius : Commons.Style.space(6)
      color: Commons.Util.alpha(Commons.Color.foreground, 0.04)
      border.width: 1
      border.color: Commons.Util.alpha(Commons.Color.foreground, 0.1)

      Column {
        id: headerCol
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.margins: Commons.Style.space(8)
        spacing: Commons.Style.space(6)

        Row {
          width: parent.width
          spacing: Commons.Style.space(8)

          Column {
            width: parent.width - detailActions.width - (detailActions.width > 0 ? Commons.Style.space(8) : 0)
            spacing: Commons.Style.space(2)

            Text {
              text: root.subject ? (root.subject.title || root.subject.id) : ""
              color: Commons.Color.foreground
              font.family: root.uiFont
              font.pixelSize: Commons.Style.font.body
              font.bold: true
              elide: Text.ElideRight
              width: parent.width
            }

            Text {
              visible: !!(root.subject && root.subject.workspaceLabel !== undefined && root.subject.workspaceLabel !== "")
              text: root.subject && root.subject.workspaceLabel ? root.subject.workspaceLabel : ""
              color: Commons.Color.muted
              font.family: root.uiFont
              font.pixelSize: Commons.Style.font.caption
              elide: Text.ElideRight
              width: parent.width
            }
          }

          Row {
            id: detailActions
            spacing: Commons.Style.space(6)

            Rectangle {
              visible: !!(root.subject && root.subject.capabilities !== undefined && root.subject.capabilities.indexOf("resume") !== -1)
              height: Commons.Style.space(24)
              width: resumeDetailText.implicitWidth + Commons.Style.space(14)
              radius: Commons.Style.cornerRadius > 0 ? Commons.Style.cornerRadius : Commons.Style.space(4)
              color: Commons.Util.alpha(Commons.Color.accent, 0.2)
              border.width: 1
              border.color: Commons.Color.accent

              Text {
                id: resumeDetailText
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
                  if (root.subject && root.controller && typeof root.controller.resumeSubject === "function") {
                    root.controller.resumeSubject(root.subject.id)
                  }
                }
              }
            }

            Rectangle {
              visible: !!(root.subject && root.subject.unreadOutcome && root.subject.unreadOutcome.unread === true)
              height: Commons.Style.space(24)
              width: ackDetailText.implicitWidth + Commons.Style.space(14)
              radius: Commons.Style.cornerRadius > 0 ? Commons.Style.cornerRadius : Commons.Style.space(4)
              color: Commons.Color.accent

              Text {
                id: ackDetailText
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
                  if (root.subject && root.controller && typeof root.controller.acknowledgeSubject === "function") {
                    root.controller.acknowledgeSubject(root.subject.id)
                  }
                }
              }
            }
          }
        }

        // Status Badges
        Flow {
          width: parent.width
          spacing: Commons.Style.space(4)

          Rectangle {
            visible: !!(root.subject && root.subject.key && root.subject.key.providerId)
            height: Commons.Style.space(20)
            width: provBadgeText.implicitWidth + Commons.Style.space(8)
            radius: Commons.Style.space(4)
            color: Commons.Util.alpha(Commons.Color.foreground, 0.08)
            Text {
              id: provBadgeText
              anchors.centerIn: parent
              text: root.subject && root.subject.key
                ? (String(root.subject.key.providerId || "").toUpperCase() + (root.subject.key.providerInstanceId ? (":" + root.subject.key.providerInstanceId) : ""))
                : ""
              color: Commons.Color.foreground
              font.family: root.uiFont
              font.pixelSize: Commons.Style.font.caption
            }
          }

          Rectangle {
            height: Commons.Style.space(20)
            width: execDetailText.implicitWidth + Commons.Style.space(8)
            radius: Commons.Style.space(4)
            color: root.subject && root.subject.execution === "running"
              ? Commons.Util.alpha(Commons.Color.accent, 0.25)
              : Commons.Util.alpha(Commons.Color.foreground, 0.08)
            Text {
              id: execDetailText
              anchors.centerIn: parent
              text: "Exec: " + (root.subject ? root.subject.execution : "unknown")
              color: root.subject && root.subject.execution === "running" ? Commons.Color.accent : Commons.Color.foreground
              font.family: root.uiFont
              font.pixelSize: Commons.Style.font.caption
            }
          }

          Rectangle {
            visible: !!(root.subject && root.subject.unreadOutcome && root.subject.unreadOutcome.unread)
            height: Commons.Style.space(20)
            width: unreadDetailText.implicitWidth + Commons.Style.space(8)
            radius: Commons.Style.space(4)
            color: root.subject && root.subject.unreadOutcome && root.subject.unreadOutcome.result === "failed"
              ? Commons.Util.alpha(Commons.Color.urgent, 0.2)
              : Commons.Util.alpha(Commons.Color.accent, 0.2)
            Text {
              id: unreadDetailText
              anchors.centerIn: parent
              text: "Unread: " + (root.subject && root.subject.unreadOutcome ? root.subject.unreadOutcome.result : "")
              color: root.subject && root.subject.unreadOutcome && root.subject.unreadOutcome.result === "failed"
                ? Commons.Color.urgent
                : Commons.Color.accent
              font.family: root.uiFont
              font.pixelSize: Commons.Style.font.caption
            }
          }

          Rectangle {
            height: Commons.Style.space(20)
            width: freshDetailText.implicitWidth + Commons.Style.space(8)
            radius: Commons.Style.space(4)
            color: root.subject && root.subject.freshness === "stale"
              ? Commons.Util.alpha(Commons.Color.urgent, 0.2)
              : Commons.Util.alpha(Commons.Color.foreground, 0.08)
            Text {
              id: freshDetailText
              anchors.centerIn: parent
              text: "Freshness: " + (root.subject ? root.subject.freshness : "unknown")
              color: root.subject && root.subject.freshness === "stale" ? Commons.Color.urgent : Commons.Color.muted
              font.family: root.uiFont
              font.pixelSize: Commons.Style.font.caption
            }
          }
        }
      }
    }

    // ---------------------------------- Conversation Status Pane
    Rectangle {
      visible: !!root.subject
      width: parent.width
      implicitHeight: convPaneCol.implicitHeight + Commons.Style.space(16)
      radius: Commons.Style.cornerRadius > 0 ? Commons.Style.cornerRadius : Commons.Style.space(6)
      color: Commons.Util.alpha(Commons.Color.background, 0.45)
      border.width: 1
      border.color: Commons.Util.alpha(Commons.Color.foreground, 0.08)

      Column {
        id: convPaneCol
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.margins: Commons.Style.space(8)
        spacing: Commons.Style.space(6)

        Text {
          text: "CONVERSATION"
          color: Commons.Color.muted
          font.family: root.uiFont
          font.pixelSize: Commons.Style.font.caption
          font.bold: true
        }

        Text {
          width: parent.width
          wrapMode: Text.WordWrap
          color: Commons.Color.foreground
          font.family: root.uiFont
          font.pixelSize: Commons.Style.font.body
          text: {
            if (!root.subject) return ""
            if (root.liveAttentionList.length > 0) {
              return "Waiting on your response to proceed with the current turn."
            }
            if (root.subject.execution === "running") {
              return "Agent turn in progress" + (root.subject.currentTurnId ? (" (" + root.subject.currentTurnId + ")") : "") + "."
            }
            if (root.subject.unreadOutcome && root.subject.unreadOutcome.unread) {
              return "Last turn finished with status: " + root.subject.unreadOutcome.result + "."
            }
            return "Chat is idle and ready for your next prompt."
          }
        }
      }
    }

    // ---------------------------------- Live Attention Requests
    CompanionAttentionSection {
      visible: !!root.subject && root.liveAttentionList.length > 0
      width: parent.width
      controller: root.controller
      subjectId: root.subject ? root.subject.id : ""
      attentionList: root.subject && root.subject.attention ? root.subject.attention : []
      uiFont: root.uiFont
    }

    // ---------------------------------- Prompt / Steer Composer
    Row {
      visible: !!root.subject && root.subject.capabilities !== undefined && root.subject.capabilities.indexOf("prompt") !== -1
      width: parent.width
      spacing: Commons.Style.space(6)

      Rectangle {
        width: parent.width - detailSendBtn.width - Commons.Style.space(6)
        height: Commons.Style.space(28)
        radius: Commons.Style.space(4)
        color: Commons.Util.alpha(Commons.Color.background, 0.5)
        border.width: 1
        border.color: Commons.Util.alpha(Commons.Color.foreground, 0.18)

        TextInput {
          id: detailPromptInput
          anchors.fill: parent
          anchors.margins: Commons.Style.space(4)
          verticalAlignment: TextInput.AlignVCenter
          color: Commons.Color.foreground
          font.family: root.uiFont
          font.pixelSize: Commons.Style.font.caption
          clip: true

          Text {
            text: root.subject && root.subject.execution === "running" ? "Steer active turn..." : "Send a message..."
            color: Commons.Color.muted
            visible: !detailPromptInput.text && !detailPromptInput.activeFocus
            font.family: root.uiFont
            font.pixelSize: Commons.Style.font.caption
            anchors.verticalCenter: parent.verticalCenter
          }

          function triggerPrompt() {
            if (detailPromptInput.text.trim() !== "" && root.subject && root.controller && typeof root.controller.promptSubject === "function") {
              root.controller.promptSubject(root.subject.id, detailPromptInput.text.trim())
              detailPromptInput.text = ""
            }
          }

          onAccepted: triggerPrompt()
        }
      }

      Rectangle {
        id: detailSendBtn
        height: Commons.Style.space(28)
        width: detailSendText.implicitWidth + Commons.Style.space(14)
        radius: Commons.Style.space(4)
        color: Commons.Util.alpha(Commons.Color.accent, 0.25)
        border.width: 1
        border.color: Commons.Color.accent

        Text {
          id: detailSendText
          anchors.centerIn: parent
          text: root.subject && root.subject.execution === "running" ? "Steer" : "Send"
          color: Commons.Color.accent
          font.family: root.uiFont
          font.pixelSize: Commons.Style.font.caption
          font.bold: true
        }

        MouseArea {
          anchors.fill: parent
          cursorShape: Qt.PointingHandCursor
          onClicked: detailPromptInput.triggerPrompt()
        }
      }
    }
  }
}
