import QtQuick
import QtQuick.Controls
import qs.Commons as Commons
import "ListHelpers.js" as ListHelpers
import "ProviderHelpers.js" as ProviderHelpers
import "DeveloperToolHelpers.js" as DeveloperToolHelpers

Item {
  id: root
  readonly property bool pickerOpen: workspaces.pickerOpen

  property var shell: null
  property var store: null
  property var snapshot: null
  property int providerIssueCount: 0
  property string uiFont: Commons.Style.font.family
  property bool providersExpanded: providerIssueCount > 0 || (sortedEnabledProviders.length === 0 && disabledProviders.length > 0)
  property bool notificationsExpanded: false
  property bool scratchCleanupExpanded: true
  property string openToolDropdownKey: ""
  property var customToolModeKeys: ({})
  property var authCodeStates: ({})

  function getAuthCodeState(instanceId, flowId) {
    var entry = root.authCodeStates[instanceId]
    if (!entry) return { flowId: flowId || "", draft: "", error: "", submitting: false }
    if (flowId && entry.flowId && entry.flowId !== flowId) {
      return { flowId: flowId, draft: "", error: "", submitting: false }
    }
    return entry
  }

  function updateAuthCodeState(instanceId, patch) {
    var next = {}
    for (var k in root.authCodeStates) {
      if (Object.prototype.hasOwnProperty.call(root.authCodeStates, k)) {
        next[k] = root.authCodeStates[k]
      }
    }
    if (patch === null) {
      delete next[instanceId]
    } else {
      var prev = next[instanceId] || { flowId: "", draft: "", error: "", submitting: false }
      var merged = {
        flowId: patch.flowId !== undefined ? patch.flowId : prev.flowId,
        draft: patch.draft !== undefined ? patch.draft : prev.draft,
        error: patch.error !== undefined ? patch.error : prev.error,
        submitting: patch.submitting !== undefined ? patch.submitting : prev.submitting
      }
      if (!merged.draft && !merged.error && !merged.submitting) {
        delete next[instanceId]
      } else {
        next[instanceId] = merged
      }
    }
    root.authCodeStates = next
  }

  function pruneStaleAuthCodeStates(providers) {
    var activeFlows = {}
    for (var i = 0; i < providers.length; i++) {
      var p = providers[i]
      if (!p) continue
      var id = p.instanceId || p.providerId || ""
      var inter = p.authInteraction
      if (id && inter && inter.type === "credentials" && inter.fields && inter.fields.length > 0) {
        activeFlows[id] = inter.flowId || ""
      }
    }
    var changed = false
    var next = {}
    for (var k in root.authCodeStates) {
      if (!Object.prototype.hasOwnProperty.call(root.authCodeStates, k)) continue
      var entry = root.authCodeStates[k]
      var liveFlow = activeFlows[k]
      if (liveFlow === undefined || (entry.flowId && liveFlow && entry.flowId !== liveFlow)) {
        changed = true
      } else {
        next[k] = entry
      }
    }
    if (changed) {
      root.authCodeStates = next
    }
  }

  readonly property var detectedDeveloperTools: root.shell && root.shell.detectedDeveloperTools
    ? root.shell.detectedDeveloperTools
    : ({})

  function setCustomToolMode(key, enabled) {
    var next = {}
    for (var k in root.customToolModeKeys) {
      if (Object.prototype.hasOwnProperty.call(root.customToolModeKeys, k)) {
        next[k] = root.customToolModeKeys[k]
      }
    }
    if (enabled) {
      next[key] = true
    } else {
      delete next[key]
    }
    root.customToolModeKeys = next
  }

  function handleEscape() {
    if (root.openToolDropdownKey !== "") {
      root.openToolDropdownKey = ""
      return true
    }
    return false
  }

  Keys.onEscapePressed: function(event) {
    if (root.handleEscape()) {
      event.accepted = true
    }
  }

  function requestToolDetectionRefresh() {
    if (root.shell && typeof root.shell.refreshDetectedDeveloperTools === "function") {
      root.shell.refreshDetectedDeveloperTools()
    }
  }

  Component.onCompleted: {
    if (root.visible) {
      root.requestToolDetectionRefresh()
    }
  }

  onVisibleChanged: {
    if (root.visible) {
      root.requestToolDetectionRefresh()
    } else {
      root.openToolDropdownKey = ""
    }
  }

  onShellChanged: {
    if (root.visible) {
      root.requestToolDetectionRefresh()
    }
  }

  readonly property var providersList: root.snapshot && root.snapshot.engine && root.snapshot.engine.providers
    ? root.snapshot.engine.providers
    : []
  onProvidersListChanged: root.pruneStaleAuthCodeStates(root.providersList)
  readonly property var sortedEnabledProviders: ProviderHelpers.sortProviders(root.providersList.filter(ProviderHelpers.isEnabled))
  readonly property var disabledProviders: root.providersList.filter(function(p) { return !ProviderHelpers.isEnabled(p) })
  property bool moreProvidersExpanded: false
  readonly property string defaultProviderInstanceId: root.snapshot && root.snapshot.settings && typeof root.snapshot.settings.defaultProviderInstanceId === "string"
    ? root.snapshot.settings.defaultProviderInstanceId
    : ""
  readonly property var scratchCleanupSettings: root.snapshot && root.snapshot.settings && root.snapshot.settings.scratchCleanup
    ? root.snapshot.settings.scratchCleanup
    : ({ retention: "never", deleteNonEmpty: false })
  readonly property string scratchCleanupRetention: {
    var raw = root.scratchCleanupSettings && root.scratchCleanupSettings.retention !== undefined
      ? String(root.scratchCleanupSettings.retention)
      : "never"
    return (raw === "7" || raw === "30" || raw === "60" || raw === "90") ? raw : "never"
  }
  readonly property bool scratchCleanupDeleteNonEmpty: Boolean(root.scratchCleanupSettings && root.scratchCleanupSettings.deleteNonEmpty === true)
  readonly property var scratchCleanupRetentionOptions: [
    { value: "never", label: "Never" },
    { value: "7", label: "7d" },
    { value: "30", label: "30d" },
    { value: "60", label: "60d" },
    { value: "90", label: "90d" }
  ]
  readonly property bool soundEnabled: root.shell ? !!root.shell.soundEnabled : false

  implicitHeight: settingsCol.implicitHeight

  component SettingsToggleRow: Rectangle {
    id: toggleCard
    property string title: ""
    property string description: ""
    property bool checked: false
    property color activeTone: Commons.Color.accent
    property string pillObjectName: ""
    property string stateTextObjectName: ""
    property string mouseAreaObjectName: ""
    signal toggled()

    width: parent.width
    implicitHeight: toggleRowContent.implicitHeight + Commons.Style.space(14)
    radius: Commons.Style.cornerRadius > 0 ? Commons.Style.cornerRadius : Commons.Style.space(6)
    activeFocusOnTab: true
    color: toggleCardMouse.pressed
      ? Commons.Util.alpha(Commons.Color.foreground, 0.12)
      : (toggleCardMouse.containsMouse
        ? Commons.Util.alpha(Commons.Color.foreground, 0.08)
        : Commons.Util.alpha(Commons.Color.foreground, 0.04))
    border.width: toggleCard.activeFocus ? 2 : 1
    border.color: toggleCard.activeFocus
      ? Commons.Color.accent
      : (toggleCardMouse.containsMouse
        ? (toggleCard.checked ? toggleCard.activeTone : Commons.Util.alpha(Commons.Color.foreground, 0.24))
        : (toggleCard.checked
          ? Commons.Util.alpha(toggleCard.activeTone, 0.45)
          : Commons.Util.alpha(Commons.Color.foreground, 0.1)))

    Behavior on color { ColorAnimation { duration: 100 } }
    Behavior on border.color { ColorAnimation { duration: 100 } }

    Keys.onReturnPressed: function(event) { toggleCard.toggled(); event.accepted = true }
    Keys.onEnterPressed: function(event) { toggleCard.toggled(); event.accepted = true }
    Keys.onSpacePressed: function(event) { toggleCard.toggled(); event.accepted = true }

    Row {
      id: toggleRowContent
      anchors.left: parent.left
      anchors.right: parent.right
      anchors.verticalCenter: parent.verticalCenter
      anchors.margins: Commons.Style.space(8)
      spacing: Commons.Style.space(8)

      Column {
        width: parent.width - togglePill.width - Commons.Style.space(8)
        spacing: Commons.Style.space(2)

        Text {
          text: toggleCard.title
          color: Commons.Color.foreground
          font.family: root.uiFont
          font.pixelSize: Commons.Style.font.body
          font.bold: true
        }

        Text {
          text: toggleCard.description
          color: Commons.Color.muted
          font.family: root.uiFont
          font.pixelSize: Commons.Style.font.caption
          wrapMode: Text.WordWrap
          width: parent.width
        }
      }

      Rectangle {
        id: togglePill
        objectName: toggleCard.pillObjectName
        anchors.verticalCenter: parent.verticalCenter
        height: Commons.Style.space(22)
        width: toggleStateText.implicitWidth + Commons.Style.space(14)
        radius: Commons.Style.space(11)
        color: toggleCard.checked
          ? toggleCard.activeTone
          : Commons.Util.alpha(Commons.Color.foreground, 0.1)
        border.width: 1
        border.color: toggleCard.checked
          ? toggleCard.activeTone
          : Commons.Util.alpha(Commons.Color.foreground, 0.2)

        Text {
          id: toggleStateText
          objectName: toggleCard.stateTextObjectName
          anchors.centerIn: parent
          text: toggleCard.checked ? "On" : "Off"
          color: toggleCard.checked ? Commons.Color.background : Commons.Color.foreground
          font.family: root.uiFont
          font.pixelSize: Commons.Style.font.caption
          font.bold: true
        }
      }
    }

    MouseArea {
      id: toggleCardMouse
      objectName: toggleCard.mouseAreaObjectName
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      onClicked: toggleCard.toggled()
    }
  }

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
          objectName: "providersEmptyStateText"
          visible: root.sortedEnabledProviders.length === 0
          width: parent.width
          wrapMode: Text.WordWrap
          text: root.disabledProviders.length > 0
            ? "No enabled accounts. Open More providers below to enable an account."
            : "No provider instances reported by Tomigarchy Daemon."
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
            readonly property var authInteraction: modelData.authInteraction && modelData.authInteraction.type === "credentials" && modelData.authInteraction.fields && modelData.authInteraction.fields.length > 0
              ? modelData.authInteraction
              : null
            readonly property bool hasCredentialsInteraction: provCard.authInteraction !== null
            readonly property var authInteractionField: provCard.hasCredentialsInteraction ? provCard.authInteraction.fields[0] : null
            readonly property bool canSignIn: !provCard.hasCredentialsInteraction && modelData.status !== "ready" && modelData.status !== "rate_limited"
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

            // Interactive authentication code entry (e.g. Antigravity OAuth code)
            Column {
              id: providerAuthInteractionBox
              objectName: "providerAuthInteraction_" + (modelData.instanceId || modelData.providerId || "")
              visible: provCard.hasCredentialsInteraction && !!(root.snapshot && root.snapshot.engine && root.snapshot.engine.connected)
              width: parent.width
              spacing: Commons.Style.space(4)
              readonly property string targetInstanceId: modelData.instanceId || modelData.providerId || ""
              readonly property string targetProviderId: modelData.providerId || "codex"
              readonly property string activeFlowId: provCard.authInteraction ? (provCard.authInteraction.flowId || "") : ""
              readonly property var authState: root.getAuthCodeState(providerAuthInteractionBox.targetInstanceId, providerAuthInteractionBox.activeFlowId)
              readonly property bool submitting: Boolean(providerAuthInteractionBox.authState.submitting)
              readonly property string errorText: providerAuthInteractionBox.authState.error || ""

              function submitAuthCode() {
                if (providerAuthInteractionBox.submitting || !provCard.authInteractionField) return
                var targetId = providerAuthInteractionBox.targetInstanceId
                var targetProvId = providerAuthInteractionBox.targetProviderId
                var flowId = providerAuthInteractionBox.activeFlowId
                var codeValue = String(providerAuthCodeInput.text || "").trim()
                if (!codeValue) {
                  root.updateAuthCodeState(targetId, { flowId: flowId, error: "Paste the authentication code first." })
                  return
                }
                if (!root.store || typeof root.store.authRespond !== "function") return
                root.updateAuthCodeState(targetId, { flowId: flowId, error: "", submitting: true })
                var dispatched = root.store.authRespond(
                  {
                    instanceId: targetId,
                    providerId: targetProvId,
                    fieldName: provCard.authInteractionField.name || "code",
                    value: codeValue,
                    flowId: flowId,
                    interactionId: provCard.authInteraction.interactionId || ""
                  },
                  function(ok, errMsg) {
                    if (ok) {
                      root.updateAuthCodeState(targetId, null)
                    } else {
                      root.updateAuthCodeState(targetId, {
                        flowId: flowId,
                        submitting: false,
                        error: errMsg || "Could not submit authentication code."
                      })
                    }
                  }
                )
                if (dispatched === false) {
                  root.updateAuthCodeState(targetId, { flowId: flowId, submitting: false })
                }
              }

              CompanionTextInput {
                id: providerAuthCodeInput
                objectName: "providerAuthCodeInput_" + providerAuthInteractionBox.targetInstanceId
                width: parent.width
                placeholder: provCard.authInteractionField && provCard.authInteractionField.label
                  ? provCard.authInteractionField.label
                  : "Paste authentication code"
                secret: !!(provCard.authInteractionField && provCard.authInteractionField.secret === true)
                highlightOnFocus: true
                uiFont: root.uiFont
                Component.onCompleted: {
                  var draft = providerAuthInteractionBox.authState.draft
                  if (typeof draft === "string" && draft.length > 0) {
                    providerAuthCodeInput.text = draft
                  }
                }
                onTextEdited: {
                  root.updateAuthCodeState(providerAuthInteractionBox.targetInstanceId, {
                    flowId: providerAuthInteractionBox.activeFlowId,
                    draft: providerAuthCodeInput.text,
                    error: ""
                  })
                }
                onSubmitted: providerAuthInteractionBox.submitAuthCode()
              }

              Text {
                objectName: "providerAuthError_" + providerAuthInteractionBox.targetInstanceId
                visible: providerAuthInteractionBox.errorText !== ""
                text: providerAuthInteractionBox.errorText
                color: Commons.Color.urgent
                font.family: root.uiFont
                font.pixelSize: Commons.Style.font.caption
                wrapMode: Text.Wrap
                width: parent.width
              }

              Row {
                spacing: Commons.Style.space(6)

                CompanionButton {
                  objectName: "providerAuthSubmitBtn_" + providerAuthInteractionBox.targetInstanceId
                  text: providerAuthInteractionBox.submitting ? "Submitting…" : "Submit Code"
                  variant: "accent"
                  compact: true
                  enabled: !providerAuthInteractionBox.submitting && String(providerAuthCodeInput.text || "").trim() !== ""
                  buttonHeight: Commons.Style.space(22)
                  horizontalPadding: Commons.Style.space(12)
                  buttonRadius: Commons.Style.space(4)
                  uiFont: root.uiFont
                  onClicked: providerAuthInteractionBox.submitAuthCode()
                }

                CompanionButton {
                  objectName: "providerAuthCancelBtn_" + providerAuthInteractionBox.targetInstanceId
                  text: "Cancel"
                  variant: "subtle"
                  compact: true
                  enabled: !providerAuthInteractionBox.submitting
                  buttonHeight: Commons.Style.space(22)
                  horizontalPadding: Commons.Style.space(10)
                  buttonRadius: Commons.Style.space(4)
                  uiFont: root.uiFont
                  onClicked: {
                    root.updateAuthCodeState(providerAuthInteractionBox.targetInstanceId, null)
                    providerAuthCodeInput.clear()
                    if (root.store && typeof root.store.authCancel === "function") {
                      root.store.authCancel(providerAuthInteractionBox.targetInstanceId, providerAuthInteractionBox.targetProviderId)
                    }
                  }
                }
              }
            }

            // Provider interactive actions
            Item {
              id: providerActionsRow
              width: parent.width
              implicitHeight: Math.max(providerPrimaryActions.implicitHeight, providerDisableBtn.implicitHeight)
              visible: !!(root.snapshot && root.snapshot.engine && root.snapshot.engine.connected)
              readonly property string targetInstanceId: modelData.instanceId || modelData.providerId || ""
              readonly property string targetProviderId: modelData.providerId || "codex"

              Row {
                id: providerPrimaryActions
                anchors.left: parent.left
                anchors.verticalCenter: parent.verticalCenter
                spacing: Commons.Style.space(6)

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
                    if (root.store && typeof root.store.authLogin === "function") {
                      root.store.authLogin(providerActionsRow.targetInstanceId, providerActionsRow.targetProviderId)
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
                    if (root.store && typeof root.store.authLogout === "function") {
                      root.store.authLogout(providerActionsRow.targetInstanceId, providerActionsRow.targetProviderId)
                    }
                  }
                }
              }

              CompanionButton {
                id: providerDisableBtn
                objectName: "providerDisableBtn_" + providerActionsRow.targetInstanceId
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                text: "Disable"
                variant: "ghost"
                bold: false
                compact: true
                buttonHeight: Commons.Style.space(22)
                horizontalPadding: Commons.Style.space(8)
                buttonRadius: Commons.Style.space(4)
                uiFont: root.uiFont
                onClicked: {
                  if (root.store && typeof root.store.setProviderEnabled === "function") {
                    root.store.setProviderEnabled(providerActionsRow.targetInstanceId, providerActionsRow.targetProviderId, false)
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
          Item {
            id: disabledRow
            required property var modelData
            objectName: "disabledProviderRow_" + modelData.instanceId
            readonly property string targetInstanceId: modelData.instanceId || modelData.providerId || ""
            readonly property string targetProviderId: modelData.providerId || "codex"
            width: parent.width
            implicitHeight: Math.max(disabledLabel.implicitHeight, providerEnableBtn.implicitHeight) + Commons.Style.space(4)

            Text {
              id: disabledLabel
              objectName: "disabledProvider_" + disabledRow.modelData.instanceId
              anchors.left: parent.left
              anchors.verticalCenter: parent.verticalCenter
              width: Math.max(0, parent.width - (providerEnableBtn.visible ? providerEnableBtn.width + Commons.Style.space(8) : 0))
              text: disabledRow.modelData.label || ProviderHelpers.formatProviderBadge(disabledRow.modelData.providerId, disabledRow.modelData.instanceId)
              textFormat: Text.PlainText
              elide: Text.ElideRight
              color: Commons.Color.muted
              font.family: root.uiFont
              font.pixelSize: Commons.Style.font.body
            }

            CompanionButton {
              id: providerEnableBtn
              objectName: "providerEnableBtn_" + disabledRow.targetInstanceId
              visible: !!(root.snapshot && root.snapshot.engine && root.snapshot.engine.connected)
              anchors.right: parent.right
              anchors.verticalCenter: parent.verticalCenter
              text: "Enable"
              variant: "subtle"
              compact: true
              buttonHeight: Commons.Style.space(22)
              horizontalPadding: Commons.Style.space(10)
              buttonRadius: Commons.Style.space(4)
              uiFont: root.uiFont
              onClicked: {
                if (root.store && typeof root.store.setProviderEnabled === "function") {
                  root.store.setProviderEnabled(disabledRow.targetInstanceId, disabledRow.targetProviderId, true)
                }
              }
            }
          }
        }
      }
    }

    WorkspaceSettings {
      id: workspaces
      objectName: "workspaceSettings"
      width: parent.width
      store: root.store
      providersList: root.providersList
    }

    // ---------------------------------- Scratch Folder Cleanup (Scratch-only retention)
    CompanionInteractiveSurface {
      visible: !workspaces.editing
      width: parent.width
      height: 26
      objectName: "scratchCleanupToggle"
      color: Commons.Color.background
      onClicked: root.scratchCleanupExpanded = !root.scratchCleanupExpanded
      Text {
        anchors.verticalCenter: parent.verticalCenter
        text: (root.scratchCleanupExpanded ? "▾  " : "▸  ") + "SCRATCH CLEANUP"
        font.family: root.uiFont
        font.pixelSize: Commons.Style.font.caption
        color: Commons.Util.alpha(Commons.Color.foreground, .76)
      }
    }

    Column {
      id: scratchCleanupSection
      objectName: "scratchCleanupSection"
      visible: !workspaces.editing && root.scratchCleanupExpanded
      width: parent.width
      spacing: Commons.Style.space(8)

      Rectangle {
        width: parent.width
        implicitHeight: scratchRetentionCol.implicitHeight + Commons.Style.space(14)
        radius: Commons.Style.cornerRadius > 0 ? Commons.Style.cornerRadius : Commons.Style.space(6)
        color: Commons.Util.alpha(Commons.Color.foreground, 0.04)
        border.width: 1
        border.color: Commons.Util.alpha(Commons.Color.foreground, 0.1)

        Column {
          id: scratchRetentionCol
          anchors.left: parent.left
          anchors.right: parent.right
          anchors.verticalCenter: parent.verticalCenter
          anchors.margins: Commons.Style.space(8)
          spacing: Commons.Style.space(6)

          Text {
            text: "Remove archived Scratch folders"
            color: Commons.Color.foreground
            font.family: root.uiFont
            font.pixelSize: Commons.Style.font.body
            font.bold: true
          }

          Text {
            width: parent.width
            text: "Applies only to archived managed Scratch folders. Git project folders and legacy shared Scratch data are never affected."
            color: Commons.Color.muted
            font.family: root.uiFont
            font.pixelSize: Commons.Style.font.caption
            wrapMode: Text.WordWrap
          }

          Row {
            id: scratchRetentionRow
            objectName: "scratchRetentionRow"
            width: parent.width
            spacing: Commons.Style.space(4)

            Repeater {
              model: root.scratchCleanupRetentionOptions

              CompanionButton {
                id: retentionBtn
                required property var modelData
                objectName: "scratchRetentionOption_" + modelData.value
                mouseAreaObjectName: "scratchRetentionMouse_" + modelData.value
                text: modelData.label
                compact: true
                buttonHeight: Commons.Style.space(24)
                horizontalPadding: Commons.Style.space(8)
                active: root.scratchCleanupRetention === modelData.value
                variant: active ? "accent" : "neutral"
                onClicked: {
                  if (root.store && typeof root.store.setScratchCleanup === "function") {
                    root.store.setScratchCleanup(modelData.value, undefined)
                  }
                }
              }
            }
          }
        }
      }

      SettingsToggleRow {
        id: scratchDeleteNonEmptyRow
        objectName: "scratchDeleteNonEmptyRow"
        pillObjectName: "scratchDeleteNonEmptyPill"
        stateTextObjectName: "scratchDeleteNonEmptyStateText"
        mouseAreaObjectName: "scratchDeleteNonEmptyMouseArea"
        title: "Delete folders containing files"
        description: "Off by default: only empty folders are removed. Deleted files cannot be recovered; conversation history stays in Historic."
        checked: root.scratchCleanupDeleteNonEmpty
        activeTone: Commons.Color.urgent
        onToggled: {
          if (root.store && typeof root.store.setScratchCleanup === "function") {
            root.store.setScratchCleanup(undefined, !root.scratchCleanupDeleteNonEmpty)
          }
        }
      }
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
      SettingsToggleRow {
        id: soundToggleRow
        objectName: "soundToggleRow"
        mouseAreaObjectName: "soundToggleMouseArea"
        title: "Attention Sound Chime"
        description: "Play a subtle chime only when an approval or question arrives (respects Do Not Disturb)."
        checked: root.soundEnabled
        activeTone: Commons.Color.accent
        onToggled: {
          if (root.shell && typeof root.shell.setSoundEnabled === "function") {
            root.shell.setSoundEnabled(!root.soundEnabled)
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

    // ---------------------------------- Developer Tools (Device-Detected Inline Dropdowns)
    Column {
      id: developerToolsSection
      objectName: "developerToolsSection"
      visible: !workspaces.editing
      width: parent.width
      spacing: Commons.Style.space(8)

      Text {
        text: "DEVELOPER TOOLS"
        color: Commons.Color.muted
        font.family: root.uiFont
        font.pixelSize: Commons.Style.font.caption
        font.bold: true
      }

      Repeater {
        id: developerToolsRepeater
        model: DeveloperToolHelpers.DEVELOPER_TOOL_CATEGORIES

        Column {
          id: toolRowRoot
          required property var modelData
          objectName: "toolOverrideRow_" + modelData.key
          width: parent.width
          spacing: Commons.Style.space(4)

          readonly property var categoryInfo: DeveloperToolHelpers.getCategoryInfo(root.detectedDeveloperTools, modelData.key)
          readonly property var rawValue: {
            if (modelData.key === "terminalCommand") return root.shell ? (root.shell.terminalCommand || "") : ""
            if (modelData.key === "editorCommand") return root.shell ? (root.shell.editorCommand || "") : ""
            if (modelData.key === "fileManagerCommand") return root.shell ? (root.shell.fileManagerCommand || "") : ""
            if (modelData.key === "diffCommand") {
              if (root.shell && root.shell.diffCommand && root.shell.diffCommand !== "") {
                return root.shell.diffCommand
              }
              if (root.store && root.store.userSettings && ListHelpers.isList(root.store.userSettings.diffCommand)) {
                return root.store.userSettings.diffCommand
              }
              return root.shell ? (root.shell.diffCommand || "") : ""
            }
            return ""
          }
          readonly property bool isForcedCustom: Boolean(root.customToolModeKeys && root.customToolModeKeys[modelData.key])
          readonly property var selection: DeveloperToolHelpers.resolveSelectionState(
            modelData,
            toolRowRoot.categoryInfo,
            toolRowRoot.rawValue,
            toolRowRoot.isForcedCustom
          )
          readonly property bool dropdownOpen: root.openToolDropdownKey === modelData.key

          // Inline label + dropdown trigger
          Row {
            id: inlineToolRow
            width: parent.width
            spacing: Commons.Style.space(8)

            Text {
              id: toolRowLabel
              objectName: "toolOverrideLabel_" + toolRowRoot.modelData.key
              width: Commons.Style.space(102)
              anchors.verticalCenter: parent.verticalCenter
              text: toolRowRoot.modelData.label
              color: Commons.Color.foreground
              font.family: root.uiFont
              font.pixelSize: Commons.Style.font.caption
              font.bold: true
              elide: Text.ElideRight
            }

            CompanionInteractiveSurface {
              id: dropdownTrigger
              objectName: "toolDropdownTrigger_" + toolRowRoot.modelData.key
              mouseAreaObjectName: "toolDropdownMouseArea_" + toolRowRoot.modelData.key
              width: Math.max(0, inlineToolRow.width - toolRowLabel.width - inlineToolRow.spacing)
              height: Commons.Style.space(28)
              radius: Commons.Style.space(4)
              color: dropdownTrigger.pressed
                ? Commons.Util.alpha(Commons.Color.foreground, 0.12)
                : (dropdownTrigger.hovered
                  ? Commons.Util.alpha(Commons.Color.foreground, 0.08)
                  : Commons.Util.alpha(Commons.Color.background, 0.6))
              border.width: (dropdownTrigger.showFocusRing || toolRowRoot.dropdownOpen) ? 1.5 : 1
              border.color: (dropdownTrigger.showFocusRing || toolRowRoot.dropdownOpen)
                ? Commons.Color.accent
                : Commons.Util.alpha(Commons.Color.foreground, 0.2)
              onClicked: {
                var opening = !toolRowRoot.dropdownOpen
                root.openToolDropdownKey = opening ? toolRowRoot.modelData.key : ""
                if (opening) {
                  dropdownTrigger.forceActiveFocus()
                }
              }
              Keys.onEscapePressed: function(event) {
                if (root.handleEscape()) {
                  event.accepted = true
                }
              }

              Row {
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                anchors.leftMargin: Commons.Style.space(8)
                anchors.rightMargin: Commons.Style.space(8)
                spacing: Commons.Style.space(6)

                Text {
                  objectName: "toolDropdownTriggerText_" + toolRowRoot.modelData.key
                  width: Math.max(0, parent.width - triggerChevron.implicitWidth - parent.spacing)
                  anchors.verticalCenter: parent.verticalCenter
                  text: toolRowRoot.selection.triggerLabel
                  color: toolRowRoot.selection.mode === "default"
                    ? Commons.Color.muted
                    : Commons.Color.foreground
                  font.family: root.uiFont
                  font.pixelSize: Commons.Style.font.caption
                  font.bold: toolRowRoot.selection.mode !== "default"
                  elide: Text.ElideRight
                }

                Text {
                  id: triggerChevron
                  anchors.verticalCenter: parent.verticalCenter
                  text: toolRowRoot.dropdownOpen ? "▴" : "▾"
                  color: Commons.Color.muted
                  font.family: root.uiFont
                  font.pixelSize: Commons.Style.font.caption
                }
              }
            }
          }

          // In-flow dropdown menu (safe inside Wayland/Quickshell popups & overlays)
          Rectangle {
            id: dropdownMenu
            objectName: "toolDropdownMenu_" + toolRowRoot.modelData.key
            visible: toolRowRoot.dropdownOpen
            width: parent.width
            implicitHeight: visible ? (dropdownOptionsCol.implicitHeight + Commons.Style.space(8)) : 0
            radius: Commons.Style.space(6)
            color: Commons.Util.alpha(Commons.Color.background, 0.92)
            border.width: 1
            border.color: Commons.Util.alpha(Commons.Color.foreground, 0.16)

            Column {
              id: dropdownOptionsCol
              anchors.left: parent.left
              anchors.right: parent.right
              anchors.top: parent.top
              anchors.margins: Commons.Style.space(4)
              spacing: Commons.Style.space(2)

              // 1. System Default / None (Disabled)
              CompanionInteractiveSurface {
                id: defaultOption
                objectName: "toolDropdownOption_" + toolRowRoot.modelData.key + "_default"
                mouseAreaObjectName: "toolDropdownOptionMouse_" + toolRowRoot.modelData.key + "_default"
                readonly property bool selected: toolRowRoot.selection.mode === "default"
                width: parent.width
                height: Commons.Style.space(26)
                radius: Commons.Style.space(4)
                color: defaultOption.pressed
                  ? Commons.Util.alpha(defaultOption.selected ? Commons.Color.accent : Commons.Color.foreground, 0.2)
                  : (defaultOption.hovered
                    ? Commons.Util.alpha(defaultOption.selected ? Commons.Color.accent : Commons.Color.foreground, 0.1)
                    : (defaultOption.selected ? Commons.Util.alpha(Commons.Color.accent, 0.1) : "transparent"))
                onClicked: {
                  root.setCustomToolMode(toolRowRoot.modelData.key, false)
                  root.openToolDropdownKey = ""
                  if (root.shell && typeof root.shell.setToolOverride === "function") {
                    root.shell.setToolOverride(toolRowRoot.modelData.key, "")
                  }
                }
                Keys.onEscapePressed: function(event) {
                  if (root.handleEscape()) {
                    event.accepted = true
                  }
                }

                Row {
                  anchors.left: parent.left
                  anchors.right: parent.right
                  anchors.verticalCenter: parent.verticalCenter
                  anchors.leftMargin: Commons.Style.space(8)
                  anchors.rightMargin: Commons.Style.space(8)
                  spacing: Commons.Style.space(6)

                  Text {
                    id: defaultOptionCheck
                    anchors.verticalCenter: parent.verticalCenter
                    text: defaultOption.selected ? "✓" : " "
                    color: Commons.Color.accent
                    font.family: root.uiFont
                    font.pixelSize: Commons.Style.font.caption
                    font.bold: true
                    width: Commons.Style.space(12)
                  }

                  Text {
                    id: defaultOptionLabel
                    objectName: "toolDropdownDefaultLabel_" + toolRowRoot.modelData.key
                    anchors.verticalCenter: parent.verticalCenter
                    text: toolRowRoot.modelData.defaultLabel
                    color: defaultOption.selected ? Commons.Color.accent : Commons.Color.foreground
                    font.family: root.uiFont
                    font.pixelSize: Commons.Style.font.caption
                    font.bold: defaultOption.selected
                  }

                  Text {
                    objectName: "toolDropdownDefaultHint_" + toolRowRoot.modelData.key
                    visible: toolRowRoot.categoryInfo.defaultHint !== ""
                    anchors.verticalCenter: parent.verticalCenter
                    text: "(" + toolRowRoot.categoryInfo.defaultHint + ")"
                    color: Commons.Color.muted
                    font.family: root.uiFont
                    font.pixelSize: Commons.Style.font.caption
                    elide: Text.ElideRight
                    width: Math.max(0, parent.width - defaultOptionCheck.width - defaultOptionLabel.implicitWidth - parent.spacing * 2)
                  }
                }
              }

              // 2. Detected installed tools
              Repeater {
                model: toolRowRoot.categoryInfo.tools

                CompanionInteractiveSurface {
                  id: toolOption
                  required property var modelData
                  objectName: "toolDropdownOption_" + toolRowRoot.modelData.key + "_" + modelData.id
                  mouseAreaObjectName: "toolDropdownOptionMouse_" + toolRowRoot.modelData.key + "_" + modelData.id
                  readonly property bool selected: toolRowRoot.selection.mode === "tool"
                    && toolRowRoot.selection.matchedTool !== null
                    && toolRowRoot.selection.matchedTool.id === modelData.id
                  width: parent.width
                  height: Commons.Style.space(26)
                  radius: Commons.Style.space(4)
                  color: toolOption.pressed
                    ? Commons.Util.alpha(toolOption.selected ? Commons.Color.accent : Commons.Color.foreground, 0.2)
                    : (toolOption.hovered
                      ? Commons.Util.alpha(toolOption.selected ? Commons.Color.accent : Commons.Color.foreground, 0.1)
                      : (toolOption.selected ? Commons.Util.alpha(Commons.Color.accent, 0.1) : "transparent"))
                  onClicked: {
                    root.setCustomToolMode(toolRowRoot.modelData.key, false)
                    root.openToolDropdownKey = ""
                    if (root.shell && typeof root.shell.setToolOverride === "function") {
                      root.shell.setToolOverride(toolRowRoot.modelData.key, toolOption.modelData.command)
                    }
                  }
                  Keys.onEscapePressed: function(event) {
                    if (root.handleEscape()) {
                      event.accepted = true
                    }
                  }

                  Row {
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.leftMargin: Commons.Style.space(8)
                    anchors.rightMargin: Commons.Style.space(8)
                    spacing: Commons.Style.space(6)

                    Text {
                      anchors.verticalCenter: parent.verticalCenter
                      text: toolOption.selected ? "✓" : " "
                      color: Commons.Color.accent
                      font.family: root.uiFont
                      font.pixelSize: Commons.Style.font.caption
                      font.bold: true
                      width: Commons.Style.space(12)
                    }

                    Text {
                      anchors.verticalCenter: parent.verticalCenter
                      width: Math.max(0, parent.width - Commons.Style.space(18))
                      text: toolOption.modelData.label || toolOption.modelData.command
                      color: toolOption.selected ? Commons.Color.accent : Commons.Color.foreground
                      font.family: root.uiFont
                      font.pixelSize: Commons.Style.font.caption
                      font.bold: toolOption.selected
                      elide: Text.ElideRight
                    }
                  }
                }
              }

              // 3. Custom command fallback
              CompanionInteractiveSurface {
                id: customOption
                objectName: "toolDropdownOption_" + toolRowRoot.modelData.key + "_custom"
                mouseAreaObjectName: "toolDropdownOptionMouse_" + toolRowRoot.modelData.key + "_custom"
                readonly property bool selected: toolRowRoot.selection.mode === "custom"
                width: parent.width
                height: Commons.Style.space(26)
                radius: Commons.Style.space(4)
                color: customOption.pressed
                  ? Commons.Util.alpha(customOption.selected ? Commons.Color.accent : Commons.Color.foreground, 0.2)
                  : (customOption.hovered
                    ? Commons.Util.alpha(customOption.selected ? Commons.Color.accent : Commons.Color.foreground, 0.1)
                    : (customOption.selected ? Commons.Util.alpha(Commons.Color.accent, 0.1) : "transparent"))
                onClicked: {
                  root.setCustomToolMode(toolRowRoot.modelData.key, true)
                  root.openToolDropdownKey = ""
                  customInput.focusInput()
                }
                Keys.onEscapePressed: function(event) {
                  if (root.handleEscape()) {
                    event.accepted = true
                  }
                }

                Row {
                  anchors.left: parent.left
                  anchors.right: parent.right
                  anchors.verticalCenter: parent.verticalCenter
                  anchors.leftMargin: Commons.Style.space(8)
                  anchors.rightMargin: Commons.Style.space(8)
                  spacing: Commons.Style.space(6)

                  Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: customOption.selected ? "✓" : " "
                    color: Commons.Color.accent
                    font.family: root.uiFont
                    font.pixelSize: Commons.Style.font.caption
                    font.bold: true
                    width: Commons.Style.space(12)
                  }

                  Text {
                    anchors.verticalCenter: parent.verticalCenter
                    width: Math.max(0, parent.width - Commons.Style.space(18))
                    text: "Custom command…"
                    color: customOption.selected ? Commons.Color.accent : Commons.Color.muted
                    font.family: root.uiFont
                    font.pixelSize: Commons.Style.font.caption
                    font.bold: customOption.selected
                    elide: Text.ElideRight
                  }
                }
              }
            }
          }

          // Inline custom command input (revealed only when Custom command… is active)
          CompanionTextInput {
            id: customInput
            objectName: "toolOverrideInput_" + toolRowRoot.modelData.key
            visible: toolRowRoot.selection.mode === "custom"
            width: parent.width
            uiFont: root.uiFont
            placeholder: toolRowRoot.modelData.customPlaceholder
            highlightOnFocus: true
            syncExternalText: true
            externalText: toolRowRoot.selection.customText
            onSubmitted: function(val) {
              // The displayed array is lossy. Enter alone must not turn it into shell text.
              if (toolRowRoot.selection.isArrayValue && val === toolRowRoot.selection.customText) return
              var trimmed = String(val || "").trim()
              if (trimmed === "") {
                root.setCustomToolMode(toolRowRoot.modelData.key, false)
              } else if (DeveloperToolHelpers.findMatchingTool(toolRowRoot.categoryInfo.tools, trimmed)) {
                root.setCustomToolMode(toolRowRoot.modelData.key, false)
              }
              if (root.shell && typeof root.shell.setToolOverride === "function") {
                root.shell.setToolOverride(toolRowRoot.modelData.key, trimmed)
              }
            }
            onEscapePressed: {
              if (toolRowRoot.selection.customText === "") {
                root.setCustomToolMode(toolRowRoot.modelData.key, false)
              }
            }
          }
        }
      }
    }
  }
}
