import QtQuick
import QtQuick.Controls
import qs.Commons as Commons
import "ProviderHelpers.js" as ProviderHelpers

Item {
  id: root
  readonly property bool pickerOpen: workspaces.pickerOpen

  property var controller: null
  property var snapshot: null
  property int providerIssueCount: 0
  property string uiFont: Commons.Style.font.family
  property bool providersExpanded: providerIssueCount > 0
  property bool notificationsExpanded: false

  readonly property var providersList: root.snapshot && root.snapshot.engine && root.snapshot.engine.providers
    ? root.snapshot.engine.providers
    : []
  readonly property var sortedEnabledProviders: ProviderHelpers.sortProviders(root.providersList.filter(ProviderHelpers.isEnabled))
  readonly property var disabledProviders: root.providersList.filter(function(p) { return !ProviderHelpers.isEnabled(p) })
  property bool moreProvidersExpanded: false
  readonly property string defaultProviderInstanceId: root.snapshot && root.snapshot.settings && typeof root.snapshot.settings.defaultProviderInstanceId === "string"
    ? root.snapshot.settings.defaultProviderInstanceId
    : ""
  readonly property bool soundEnabled: root.controller ? !!root.controller.soundEnabled : false

  implicitHeight: settingsCol.implicitHeight

  Column {
    id: settingsCol
    width: parent.width
    spacing: Commons.Style.space(8)

    // ---------------------------------- Provider Instance Administration (Collapsible & Sorted)
    Column {
      id: providersSection
      visible: !workspaces.editing
      objectName: "providersSection"
      width: parent.width
      spacing: Commons.Style.space(6)

      CompanionInteractiveSurface {
        id: providersSectionToggle
        objectName: "providersSectionToggle"
        mouseAreaObjectName: "providersSectionToggleMouseArea"
        width: parent.width
        height: Commons.Style.space(24)
        radius: Commons.Style.cornerRadius > 0 ? Commons.Style.cornerRadius : Commons.Style.space(4)
        color: providersSectionToggle.pressed
          ? Commons.Util.alpha(Commons.Color.foreground, 0.12)
          : (providersSectionToggle.hovered
            ? Commons.Util.alpha(Commons.Color.foreground, 0.07)
            : "transparent")
        border.width: providersSectionToggle.showFocusRing ? 2 : 0
        border.color: Commons.Color.accent
        onClicked: root.providersExpanded = !root.providersExpanded

        Row {
          anchors.left: parent.left
          anchors.right: parent.right
          anchors.verticalCenter: parent.verticalCenter
          anchors.leftMargin: Commons.Style.space(2)
          anchors.rightMargin: Commons.Style.space(2)
          spacing: Commons.Style.space(6)

          Text {
            id: providersChevron
            objectName: "providersSectionChevron"
            text: root.providersExpanded ? "▾" : "▸"
            color: Commons.Util.alpha(Commons.Color.foreground, .76)
            font.family: root.uiFont
            font.pixelSize: Commons.Style.font.caption
            anchors.verticalCenter: parent.verticalCenter
          }

          Text {
            text: "PROVIDERS"
            color: Commons.Util.alpha(Commons.Color.foreground, .76)
            font.family: root.uiFont
            font.pixelSize: Commons.Style.font.caption
            anchors.verticalCenter: parent.verticalCenter
          }

          Rectangle {
            visible: root.providersExpanded
            objectName: "providersCountPill"
            height: Commons.Style.space(16)
            width: providersCountText.implicitWidth + Commons.Style.space(8)
            radius: height / 2
            color: Commons.Util.alpha(Commons.Color.foreground, 0.1)
            anchors.verticalCenter: parent.verticalCenter

            Text {
              id: providersCountText
              anchors.centerIn: parent
              text: String(root.sortedEnabledProviders.length)
              color: Commons.Color.muted
              font.family: root.uiFont
              font.pixelSize: Commons.Style.font.caption
              font.bold: true
            }
          }

          CompanionProviderIssueBadge {
            objectName: "providersHeaderIssueBadge"
            count: root.providerIssueCount
            filled: false
            uiFont: root.uiFont
            anchors.verticalCenter: parent.verticalCenter
          }
        }
      }

      Column {
        id: providersListContainer
        objectName: "providersListContainer"
        visible: root.providersExpanded
        width: parent.width
        spacing: Commons.Style.space(6)

        Text {
          visible: root.sortedEnabledProviders.length === 0
          text: root.disabledProviders.length ? "No enabled accounts." : "No provider instances reported by Tomigarchy Daemon."
          color: Commons.Color.muted
          font.family: root.uiFont
          font.pixelSize: Commons.Style.font.body
        }

        Repeater {
          id: providersRepeater
          objectName: "providersRepeater"
          model: root.sortedEnabledProviders

          Rectangle {
            id: provCard
            required property var modelData
            objectName: "providerCard_" + (modelData.instanceId || modelData.providerId || "")
            readonly property string alertKind: ProviderHelpers.providerAlertKind(modelData)
            readonly property bool isAlert: provCard.alertKind !== ""
            readonly property bool isReady: !provCard.isAlert && modelData.status === "ready"
            readonly property bool isInstalled: ProviderHelpers.isProviderInstalled(modelData)
            readonly property bool isDefault: root.defaultProviderInstanceId !== "" && modelData.instanceId === root.defaultProviderInstanceId
            readonly property string authMethodLabel: ProviderHelpers.formatAuthMethodLabel(modelData.authMethod)
            readonly property bool canSignIn: modelData.status !== "ready" && modelData.status !== "rate_limited"
            readonly property bool canSignOut: modelData.status === "ready" || modelData.status === "rate_limited"
            readonly property color statusToneColor: provCard.isAlert
              ? Commons.Color.urgent
              : (provCard.isReady ? Commons.Color.accent : Commons.Color.muted)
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
              id: providerHeader
              objectName: "providerHeader_" + modelData.instanceId
              width: parent.width
              spacing: Commons.Style.space(8)

              Text {
                objectName: "providerTitle_" + modelData.instanceId
                width: Math.max(0, providerHeader.width - providerStatus.width - providerHeader.spacing)
                elide: Text.ElideRight
                text: modelData.label || ProviderHelpers.formatProviderBadge(modelData.providerId || "Provider", modelData.instanceId || "")
                color: Commons.Color.foreground
                font.family: root.uiFont
                font.pixelSize: Commons.Style.font.body
                font.bold: true
              }

              Rectangle {
                id: providerStatus
                objectName: "providerStatus_" + modelData.instanceId
                anchors.verticalCenter: parent.verticalCenter
                height: Commons.Style.space(18)
                width: pStatusText.implicitWidth + Commons.Style.space(8)
                radius: Commons.Style.space(4)
                color: (provCard.isAlert || provCard.isReady)
                  ? Commons.Util.alpha(provCard.statusToneColor, 0.2)
                  : Commons.Util.alpha(Commons.Color.foreground, 0.1)
                border.width: 1
                border.color: provCard.statusToneColor

                Text {
                  id: pStatusText
                  anchors.centerIn: parent
                  text: provCard.alertKind === "rate_limited"
                    ? "RATE LIMITED"
                    : (modelData.status ? modelData.status.toUpperCase() : "UNKNOWN")
                  color: provCard.statusToneColor
                  font.family: root.uiFont
                  font.pixelSize: Commons.Style.font.caption
                  font.bold: true
                }
              }
            }

            // Instance metadata badges: Default, Instance ID, Auth Method
            Flow {
              objectName: "providerMeta_" + modelData.instanceId
              width: parent.width
              spacing: Commons.Style.space(4)

              Rectangle {
                objectName: "providerDefaultBadge_" + modelData.instanceId
                visible: provCard.isDefault
                height: Commons.Style.space(16)
                width: defaultBadgeText.implicitWidth + Commons.Style.space(8)
                radius: Commons.Style.space(3)
                color: Commons.Util.alpha(Commons.Color.accent, 0.18)
                border.width: 1
                border.color: Commons.Color.accent

                Text {
                  id: defaultBadgeText
                  anchors.centerIn: parent
                  text: "DEFAULT"
                  color: Commons.Color.accent
                  font.family: root.uiFont
                  font.pixelSize: Commons.Style.font.caption
                  font.bold: true
                }
              }

              Rectangle {
                visible: Boolean(modelData.instanceId)
                height: Commons.Style.space(16)
                width: instBadgeText.implicitWidth + Commons.Style.space(8)
                radius: Commons.Style.space(3)
                color: Commons.Util.alpha(Commons.Color.foreground, 0.08)

                Text {
                  id: instBadgeText
                  anchors.centerIn: parent
                  text: modelData.instanceId || ""
                  color: Commons.Color.muted
                  font.family: root.uiFont
                  font.pixelSize: Commons.Style.font.caption
                }
              }

              Rectangle {
                objectName: "providerAuthMethod_" + modelData.instanceId
                visible: provCard.authMethodLabel !== ""
                height: Commons.Style.space(16)
                width: authMethodText.implicitWidth + Commons.Style.space(8)
                radius: Commons.Style.space(3)
                color: Commons.Util.alpha(Commons.Color.foreground, 0.08)

                Text {
                  id: authMethodText
                  anchors.centerIn: parent
                  text: "Auth: " + provCard.authMethodLabel
                  color: Commons.Color.foreground
                  font.family: root.uiFont
                  font.pixelSize: Commons.Style.font.caption
                }
              }

              Rectangle {
                objectName: "providerInstalledBadge_" + modelData.instanceId
                visible: typeof modelData.installed === "boolean"
                height: Commons.Style.space(16)
                width: installedBadgeText.implicitWidth + Commons.Style.space(8)
                radius: Commons.Style.space(3)
                color: provCard.isInstalled
                  ? Commons.Util.alpha(Commons.Color.accent, 0.14)
                  : Commons.Util.alpha(Commons.Color.foreground, 0.06)
                border.width: 1
                border.color: provCard.isInstalled
                  ? Commons.Util.alpha(Commons.Color.accent, 0.45)
                  : Commons.Util.alpha(Commons.Color.foreground, 0.14)

                Text {
                  id: installedBadgeText
                  anchors.centerIn: parent
                  text: provCard.isInstalled ? "CLI Installed" : "CLI Not Installed"
                  color: provCard.isInstalled ? Commons.Color.accent : Commons.Color.muted
                  font.family: root.uiFont
                  font.pixelSize: Commons.Style.font.caption
                  font.bold: provCard.isInstalled
                }
              }
            }

            // Live Rate-Limit Countdown Banner
            CompanionRateLimitCountdown {
              objectName: "providerRateLimitCountdown_" + modelData.instanceId
              width: parent.width
              rateLimitResetAt: modelData.rateLimitResetAt || ""
              boxed: true
              uiFont: root.uiFont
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
            Flow {
              id: providerActionsRow
              width: parent.width
              spacing: Commons.Style.space(6)
              visible: !!(root.snapshot && root.snapshot.engine && root.snapshot.engine.connected)
              readonly property string targetInstanceId: modelData.instanceId || modelData.providerId || ""
              readonly property string targetProviderId: modelData.providerId || "codex"

              CompanionButton {
                objectName: "providerSignInBtn_" + providerActionsRow.targetInstanceId
                visible: provCard.canSignIn
                text: "Sign In"
                variant: "accent"
                compact: true
                buttonHeight: Commons.Style.space(22)
                horizontalPadding: Commons.Style.space(12)
                buttonRadius: Commons.Style.space(4)
                uiFont: root.uiFont
                onClicked: {
                  if (root.controller && typeof root.controller.authLogin === "function") {
                    root.controller.authLogin(providerActionsRow.targetInstanceId, providerActionsRow.targetProviderId)
                  }
                }
              }

              CompanionButton {
                objectName: "providerSignOutBtn_" + providerActionsRow.targetInstanceId
                visible: provCard.canSignOut
                text: "Sign Out"
                variant: "urgent"
                compact: true
                buttonHeight: Commons.Style.space(22)
                horizontalPadding: Commons.Style.space(12)
                buttonRadius: Commons.Style.space(4)
                uiFont: root.uiFont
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

        CompanionButton {
          objectName: "moreProvidersToggle"
          visible: root.disabledProviders.length > 0
          text: (root.moreProvidersExpanded ? "▾ " : "▸ ") + "More providers (" + root.disabledProviders.length + ")"
          variant: "subtle"
          uiFont: root.uiFont
          onClicked: root.moreProvidersExpanded = !root.moreProvidersExpanded
        }

        Repeater {
          model: root.moreProvidersExpanded ? root.disabledProviders : []
          Text {
            required property var modelData
            objectName: "disabledProvider_" + modelData.instanceId
            width: parent.width
            text: modelData.label || ProviderHelpers.formatProviderBadge(modelData.providerId, modelData.instanceId)
            textFormat: Text.PlainText
            elide: Text.ElideRight
            color: Commons.Color.muted
            font.family: root.uiFont
            font.pixelSize: Commons.Style.font.body
          }
        }
      }
    }

    WorkspaceSettings {
      id: workspaces
      width: parent.width
    }

    CompanionInteractiveSurface {
      visible: !workspaces.editing
      width: parent.width
      height: 26
      objectName: "notificationsToggle"
      color: Commons.Color.background
      onClicked: root.notificationsExpanded = !root.notificationsExpanded
      Text {
        anchors.verticalCenter: parent.verticalCenter
        text: (root.notificationsExpanded ? "▾  " : "▸  ") + "NOTIFICATIONS"
        font.family: root.uiFont
        font.pixelSize: Commons.Style.font.caption
        color: Commons.Util.alpha(Commons.Color.foreground, .76)
      }
    }

    Column {
      visible: !workspaces.editing && root.notificationsExpanded
      width: parent.width
      Rectangle {
        id: soundToggleRow
        objectName: "soundToggleRow"
        width: parent.width
        implicitHeight: soundRowContent.implicitHeight + Commons.Style.space(14)
        radius: Commons.Style.cornerRadius > 0 ? Commons.Style.cornerRadius : Commons.Style.space(6)
        activeFocusOnTab: true
        color: soundToggleMouse.pressed
          ? Commons.Util.alpha(Commons.Color.foreground, 0.12)
          : (soundToggleMouse.containsMouse
            ? Commons.Util.alpha(Commons.Color.foreground, 0.08)
            : Commons.Util.alpha(Commons.Color.foreground, 0.04))
        border.width: soundToggleRow.activeFocus ? 2 : 1
        border.color: soundToggleRow.activeFocus
          ? Commons.Color.accent
          : (soundToggleMouse.containsMouse
            ? (root.soundEnabled ? Commons.Color.accent : Commons.Util.alpha(Commons.Color.foreground, 0.24))
            : (root.soundEnabled
              ? Commons.Util.alpha(Commons.Color.accent, 0.45)
              : Commons.Util.alpha(Commons.Color.foreground, 0.1)))

        Behavior on color {
          ColorAnimation { duration: 100 }
        }
        Behavior on border.color {
          ColorAnimation { duration: 100 }
        }

        function toggleSound() {
          if (root.controller && typeof root.controller.setSoundEnabled === "function") {
            root.controller.setSoundEnabled(!root.soundEnabled)
          }
        }

        Keys.onReturnPressed: function(event) { soundToggleRow.toggleSound(); event.accepted = true }
        Keys.onEnterPressed: function(event) { soundToggleRow.toggleSound(); event.accepted = true }
        Keys.onSpacePressed: function(event) { soundToggleRow.toggleSound(); event.accepted = true }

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
              text: "Play a subtle chime only when an approval or question arrives (respects Do Not Disturb)."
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
          id: soundToggleMouse
          objectName: "soundToggleMouseArea"
          anchors.fill: parent
          hoverEnabled: true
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
      visible: !workspaces.editing
      width: parent.width
      height: 1
      color: Commons.Util.alpha(Commons.Color.foreground, 0.1)
    }

    // ---------------------------------- External Developer Tool Command Overrides
    Column {
      visible: !workspaces.editing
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

          CompanionTextInput {
            objectName: "toolOverrideInput_" + modelData.key
            width: parent.width
            uiFont: root.uiFont
            placeholder: modelData.placeholder
            highlightOnFocus: true
            syncExternalText: true
            externalText: root.controller && root.controller[modelData.key] ? root.controller[modelData.key] : ""
            onSubmitted: function(val) {
              if (root.controller && typeof root.controller.setToolOverride === "function") {
                root.controller.setToolOverride(modelData.key, val)
              }
            }
          }
        }
      }
    }
  }
}
