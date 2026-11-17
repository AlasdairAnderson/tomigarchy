import QtQuick
import QtQuick.Controls
import qs.Commons as Commons
import "AvatarLoader.js" as Loader

Item {
  id: root

  property var controller: null
  property var snapshot: null
  property string uiFont: Commons.Style.font.family

  readonly property var providersList: root.snapshot && root.snapshot.engine && root.snapshot.engine.providers
    ? root.snapshot.engine.providers
    : []
  readonly property bool soundEnabled: root.controller ? !!root.controller.soundEnabled : false

  implicitHeight: settingsCol.implicitHeight

  Column {
    id: settingsCol
    width: parent.width
    spacing: Commons.Style.space(12)

    // ---------------------------------- Provider Instance Administration
    Column {
      width: parent.width
      spacing: Commons.Style.space(6)

      Text {
        text: "PROVIDERS"
        color: Commons.Color.muted
        font.family: root.uiFont
        font.pixelSize: Commons.Style.font.caption
        font.bold: true
      }

      Text {
        visible: root.providersList.length === 0
        text: "No provider instances reported by companion daemon."
        color: Commons.Color.muted
        font.family: root.uiFont
        font.pixelSize: Commons.Style.font.body
      }

      Repeater {
        model: root.providersList

        Rectangle {
          id: provCard
          required property var modelData
          readonly property string alertKind: Loader.providerAlertKind(modelData)
          readonly property bool isAlert: provCard.alertKind !== ""
          width: parent.width
          implicitHeight: provCol.implicitHeight + Commons.Style.space(12)
          radius: Commons.Style.cornerRadius > 0 ? Commons.Style.cornerRadius : Commons.Style.space(6)
          color: Commons.Util.alpha(Commons.Color.foreground, 0.04)
          border.width: 1
          border.color: provCard.isAlert
            ? Commons.Util.alpha(Commons.Color.urgent, 0.4)
            : Commons.Util.alpha(Commons.Color.foreground, 0.08)

          Column {
            id: provCol
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: Commons.Style.space(8)
            spacing: Commons.Style.space(4)

            Row {
              width: parent.width
              spacing: Commons.Style.space(8)

              Text {
                text: (modelData.label || (modelData.providerId || "Provider").toUpperCase()) + " (" + (modelData.setupMode === "managed" ? "Managed Auth" : "Existing CLI") + ")"
                color: Commons.Color.foreground
                font.family: root.uiFont
                font.pixelSize: Commons.Style.font.body
                font.bold: true
              }

              Rectangle {
                anchors.verticalCenter: parent.verticalCenter
                height: Commons.Style.space(18)
                width: pStatusText.implicitWidth + Commons.Style.space(8)
                radius: Commons.Style.space(4)
                color: provCard.isAlert
                  ? Commons.Util.alpha(Commons.Color.urgent, 0.2)
                  : (modelData.status === "ready"
                    ? Commons.Util.alpha(Commons.Color.accent, 0.2)
                    : Commons.Util.alpha(Commons.Color.foreground, 0.1))
                border.width: 1
                border.color: provCard.isAlert
                  ? Commons.Color.urgent
                  : (modelData.status === "ready" ? Commons.Color.accent : Commons.Color.muted)

                Text {
                  id: pStatusText
                  anchors.centerIn: parent
                  text: provCard.alertKind === "rate_limited"
                    ? "RATE LIMITED"
                    : (modelData.status ? modelData.status.toUpperCase() : "UNKNOWN")
                  color: provCard.isAlert
                    ? Commons.Color.urgent
                    : (modelData.status === "ready" ? Commons.Color.accent : Commons.Color.muted)
                  font.family: root.uiFont
                  font.pixelSize: Commons.Style.font.caption
                  font.bold: true
                }
              }
            }

            Text {
              visible: modelData.accountLabel !== undefined && modelData.accountLabel !== ""
              text: "Account: " + (modelData.accountLabel || "")
              color: Commons.Color.foreground
              font.family: root.uiFont
              font.pixelSize: Commons.Style.font.caption
            }

            Text {
              visible: modelData.message !== undefined && modelData.message !== ""
              text: modelData.message || ""
              color: Commons.Color.muted
              font.family: root.uiFont
              font.pixelSize: Commons.Style.font.caption
              wrapMode: Text.Wrap
              width: parent.width
            }

            // Provider interactive actions
            Row {
              id: providerActionsRow
              spacing: Commons.Style.space(6)
              visible: !!(root.snapshot && root.snapshot.engine && root.snapshot.engine.connected)
              readonly property string targetInstanceId: modelData.instanceId || modelData.providerId || ""
              readonly property string targetProviderId: modelData.providerId || "codex"

              Rectangle {
                visible: modelData.status !== "ready"
                height: Commons.Style.space(22)
                width: signInText.implicitWidth + Commons.Style.space(12)
                radius: Commons.Style.space(4)
                color: Commons.Color.accent

                Text {
                  id: signInText
                  anchors.centerIn: parent
                  text: "Sign In"
                  color: Commons.Color.background
                  font.family: root.uiFont
                  font.pixelSize: Commons.Style.font.caption
                  font.bold: true
                }

                MouseArea {
                  anchors.fill: parent
                  cursorShape: Qt.PointingHandCursor
                  onClicked: {
                    if (root.controller && typeof root.controller.authLogin === "function") {
                      root.controller.authLogin(providerActionsRow.targetInstanceId, providerActionsRow.targetProviderId)
                    }
                  }
                }
              }

              Rectangle {
                height: Commons.Style.space(22)
                width: switchModeText.implicitWidth + Commons.Style.space(12)
                radius: Commons.Style.space(4)
                color: Commons.Util.alpha(Commons.Color.foreground, 0.12)
                border.width: 1
                border.color: Commons.Util.alpha(Commons.Color.foreground, 0.2)

                Text {
                  id: switchModeText
                  anchors.centerIn: parent
                  text: modelData.setupMode === "managed" ? "Use Existing CLI" : "Use Managed Auth"
                  color: Commons.Color.foreground
                  font.family: root.uiFont
                  font.pixelSize: Commons.Style.font.caption
                }

                MouseArea {
                  anchors.fill: parent
                  cursorShape: Qt.PointingHandCursor
                  onClicked: {
                    if (root.controller && typeof root.controller.configureProvider === "function") {
                      root.controller.configureProvider(
                        modelData.setupMode === "managed" ? "existing" : "managed",
                        providerActionsRow.targetInstanceId,
                        providerActionsRow.targetProviderId
                      )
                    }
                  }
                }
              }

              Rectangle {
                visible: modelData.status === "ready"
                height: Commons.Style.space(22)
                width: logoutText.implicitWidth + Commons.Style.space(12)
                radius: Commons.Style.space(4)
                color: Commons.Util.alpha(Commons.Color.urgent, 0.15)
                border.width: 1
                border.color: Commons.Color.urgent

                Text {
                  id: logoutText
                  anchors.centerIn: parent
                  text: "Sign Out"
                  color: Commons.Color.urgent
                  font.family: root.uiFont
                  font.pixelSize: Commons.Style.font.caption
                  font.bold: true
                }

                MouseArea {
                  anchors.fill: parent
                  cursorShape: Qt.PointingHandCursor
                  onClicked: {
                    if (root.controller && typeof root.controller.authLogout === "function") {
                      root.controller.authLogout(providerActionsRow.targetInstanceId, providerActionsRow.targetProviderId)
                    }
                  }
                }
              }
            }
          }
        }
      }
    }

    Rectangle {
      width: parent.width
      height: 1
      color: Commons.Util.alpha(Commons.Color.foreground, 0.1)
    }

    // ---------------------------------- Opt-in Attention Sound Chime
    Column {
      width: parent.width
      spacing: Commons.Style.space(6)

      Text {
        text: "NOTIFICATIONS & AUDIO"
        color: Commons.Color.muted
        font.family: root.uiFont
        font.pixelSize: Commons.Style.font.caption
        font.bold: true
      }

      Rectangle {
        id: soundToggleRow
        objectName: "soundToggleRow"
        width: parent.width
        implicitHeight: soundRowContent.implicitHeight + Commons.Style.space(14)
        radius: Commons.Style.cornerRadius > 0 ? Commons.Style.cornerRadius : Commons.Style.space(6)
        color: Commons.Util.alpha(Commons.Color.foreground, 0.04)
        border.width: 1
        border.color: root.soundEnabled
          ? Commons.Util.alpha(Commons.Color.accent, 0.45)
          : Commons.Util.alpha(Commons.Color.foreground, 0.1)

        Row {
          id: soundRowContent
          anchors.left: parent.left
          anchors.right: parent.right
          anchors.verticalCenter: parent.verticalCenter
          anchors.margins: Commons.Style.space(8)
          spacing: Commons.Style.space(8)

          Column {
            width: parent.width - soundPill.width - Commons.Style.space(8)
            spacing: Commons.Style.space(2)

            Text {
              text: "Attention Sound Chime"
              color: Commons.Color.foreground
              font.family: root.uiFont
              font.pixelSize: Commons.Style.font.body
              font.bold: true
            }

            Text {
              text: "Play a subtle chime only when an approval or question arrives."
              color: Commons.Color.muted
              font.family: root.uiFont
              font.pixelSize: Commons.Style.font.caption
              wrapMode: Text.WordWrap
              width: parent.width
            }
          }

          Rectangle {
            id: soundPill
            anchors.verticalCenter: parent.verticalCenter
            height: Commons.Style.space(22)
            width: soundStateText.implicitWidth + Commons.Style.space(14)
            radius: Commons.Style.space(11)
            color: root.soundEnabled
              ? Commons.Color.accent
              : Commons.Util.alpha(Commons.Color.foreground, 0.1)
            border.width: 1
            border.color: root.soundEnabled
              ? Commons.Color.accent
              : Commons.Util.alpha(Commons.Color.foreground, 0.2)

            Text {
              id: soundStateText
              anchors.centerIn: parent
              text: root.soundEnabled ? "On" : "Off"
              color: root.soundEnabled ? Commons.Color.background : Commons.Color.foreground
              font.family: root.uiFont
              font.pixelSize: Commons.Style.font.caption
              font.bold: true
            }
          }
        }

        MouseArea {
          objectName: "soundToggleMouseArea"
          anchors.fill: parent
          cursorShape: Qt.PointingHandCursor
          onClicked: {
            if (root.controller && typeof root.controller.setSoundEnabled === "function") {
              root.controller.setSoundEnabled(!root.soundEnabled)
            }
          }
        }
      }
    }

    Rectangle {
      width: parent.width
      height: 1
      color: Commons.Util.alpha(Commons.Color.foreground, 0.1)
    }

    // ---------------------------------- External Developer Tool Command Overrides
    Column {
      width: parent.width
      spacing: Commons.Style.space(6)

      Text {
        text: "DEVELOPER TOOL OVERRIDES"
        color: Commons.Color.muted
        font.family: root.uiFont
        font.pixelSize: Commons.Style.font.caption
        font.bold: true
      }

      Repeater {
        model: [
          { key: "terminalCommand", label: "Terminal", placeholder: "Default (xdg-terminal-exec / $TERMINAL)" },
          { key: "editorCommand", label: "Editor", placeholder: "Default ($VISUAL / $EDITOR)" },
          { key: "fileManagerCommand", label: "File Manager", placeholder: "Default (xdg-open)" },
          { key: "diffCommand", label: "Diff Viewer", placeholder: "Optional (e.g. meld, code --diff)" }
        ]

        Column {
          required property var modelData
          width: parent.width
          spacing: Commons.Style.space(3)

          Text {
            text: modelData.label
            color: Commons.Color.foreground
            font.family: root.uiFont
            font.pixelSize: Commons.Style.font.caption
            font.bold: true
          }

          Rectangle {
            width: parent.width
            height: Commons.Style.space(26)
            radius: Commons.Style.space(4)
            color: Commons.Util.alpha(Commons.Color.background, 0.6)
            border.width: 1
            border.color: toolInput.activeFocus
              ? Commons.Color.accent
              : Commons.Util.alpha(Commons.Color.foreground, 0.2)

            TextInput {
              id: toolInput
              anchors.fill: parent
              anchors.margins: Commons.Style.space(4)
              verticalAlignment: TextInput.AlignVCenter
              color: Commons.Color.foreground
              font.family: root.uiFont
              font.pixelSize: Commons.Style.font.caption
              clip: true
              text: root.controller && root.controller[modelData.key] ? root.controller[modelData.key] : ""

              Text {
                text: modelData.placeholder
                color: Commons.Color.muted
                visible: !toolInput.text && !toolInput.activeFocus
                font.family: root.uiFont
                font.pixelSize: Commons.Style.font.caption
                anchors.verticalCenter: parent.verticalCenter
                elide: Text.ElideRight
                width: parent.width
              }

              function commitOverride() {
                if (root.controller && typeof root.controller.setToolOverride === "function") {
                  root.controller.setToolOverride(modelData.key, toolInput.text)
                }
              }

              onAccepted: commitOverride()
              onEditingFinished: commitOverride()
            }
          }
        }
      }
    }
  }
}
