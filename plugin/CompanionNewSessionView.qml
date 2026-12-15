import QtQuick
import qs.Commons as Commons
import "AvatarLoader.js" as Helpers
import "ProviderHelpers.js" as ProviderHelpers

FocusScope {
  id: root
  objectName: "newSessionView"
  focus: true

  property var controller: null
  property var providersList: []
  property bool detached: false
  property bool open: false
  property string uiFont: Commons.Style.font.family

  // Draft & form state
  readonly property bool pickerOpen: workspaces.pickerOpen
  property string promptText: ""
  property string workspaceId: ""
  property string workspacePath: ""
  property string workspaceName: ""
  property var pendingLaunch: null
  property string selectedInstanceId: ""
  property string selectedModel: ""
  property string selectedThinking: ""
  property bool _userTouched: false
  property bool _syncingPrompt: false
  property bool launching: false
  property string launchError: ""
  property bool workspaceMenuOpen: false
  property bool modelMenuOpen: false

  signal backRequested()
  signal closeRequested()

  readonly property var enabledProviders: Array.isArray(root.providersList)
    ? root.providersList.filter(ProviderHelpers.isEnabled)
    : []
  readonly property var lastLaunchConfig: root.controller && root.controller.lastLaunchConfig
    ? root.controller.lastLaunchConfig
    : null
  readonly property var savedDraft: root.controller && root.controller.newSessionDraft
    ? root.controller.newSessionDraft
    : null
  readonly property bool hasSavedDraft: root.savedDraft !== null
  readonly property string configuredDefaultInstanceId: {
    if (root.controller && typeof root.controller.effectiveDefaultProviderInstanceId === "string") {
      return root.controller.effectiveDefaultProviderInstanceId.trim()
    }
    if (root.controller && typeof root.controller.defaultProviderInstanceId === "string") {
      return root.controller.defaultProviderInstanceId.trim()
    }
    return ""
  }

  readonly property var selectedProviderObj: {
    var id = root.selectedInstanceId.trim()
    if (!id || !Array.isArray(root.providersList)) return null
    for (var i = 0; i < root.providersList.length; i++) {
      var p = root.providersList[i]
      if (p && (p.instanceId === id || p.providerId === id)) return p
    }
    return null
  }
  readonly property bool selectionDisabled: ProviderHelpers.isInstanceDisabled(root.providersList, root.selectedInstanceId)
  readonly property bool accountMissing: {
    var id = root.selectedInstanceId.trim()
    if (!id) return false
    if (!Array.isArray(root.providersList) || root.providersList.length === 0) return false
    return root.selectedProviderObj === null
  }
  readonly property bool accountUnavailable: {
    if (!root.selectedProviderObj) return false
    if (root.selectedProviderObj.installed === false) return true
    var st = String(root.selectedProviderObj.status || "").toLowerCase()
    return st === "unavailable"
  }
  readonly property bool noEnabledAccounts: Array.isArray(root.providersList) && root.providersList.length > 0 && root.enabledProviders.length === 0

  readonly property var matchedWorkspaceEntry: {
    if (!Array.isArray(workspaces.entries)) return null
    var id = root.workspaceId.trim()
    if (id) {
      for (var j = 0; j < workspaces.entries.length; j++) {
        if (workspaces.entries[j] && workspaces.entries[j].id === id) return workspaces.entries[j]
      }
    }
    var p = root.workspacePath.trim()
    if (!p) return null
    for (var i = 0; i < workspaces.entries.length; i++) {
      if (workspaces.entries[i] && workspaces.entries[i].path === p) return workspaces.entries[i]
    }
    return null
  }

  readonly property bool workspaceMissing: {
    var p = root.workspacePath.trim()
    if (!p) return false
    if (!workspaces.loaded) return false
    if (root.matchedWorkspaceEntry) return !root.matchedWorkspaceEntry.available
    if (workspaces.checkedPath === p && workspaces.checkedPathAvailable !== null) {
      return !workspaces.checkedPathAvailable
    }
    return false
  }

  readonly property string workspaceDisplayName: {
    var p = root.workspacePath.trim()
    if (!p) return "No project"
    if (root.matchedWorkspaceEntry && root.matchedWorkspaceEntry.name) {
      return String(root.matchedWorkspaceEntry.name)
    }
    if (root.workspaceName.trim() !== "") return root.workspaceName.trim()
    var segs = p.replace(/\/+$/, "").split("/")
    return segs[segs.length - 1] || p
  }

  readonly property string selectedAccountDisplayName: {
    if (root.selectedProviderObj) {
      return ProviderHelpers.formatProviderDisplayLabel(root.selectedProviderObj)
    }
    var id = root.selectedInstanceId.trim()
    if (id) {
      return ProviderHelpers.formatProviderBadge("", id) || id
    }
    return ""
  }

  readonly property string modelSummaryLabel: {
    var parts = []
    if (root.selectedAccountDisplayName !== "") parts.push(root.selectedAccountDisplayName)
    if (root.selectedModel.trim() !== "") parts.push(root.selectedModel.trim())
    if (root.selectedThinking.trim() !== "") parts.push(root.selectedThinking.trim())
    return parts.length > 0 ? parts.join(" · ") : "Default"
  }

  readonly property string blockingReason: {
    if (root.selectionDisabled) {
      return "Account '" + (root.selectedAccountDisplayName || root.selectedInstanceId) + "' is disabled. Choose an enabled account or Reset."
    }
    if (root.accountMissing) {
      return "Saved account '" + root.selectedInstanceId + "' is unavailable. Choose an enabled account or Reset."
    }
    if (root.accountUnavailable) {
      return "Account '" + (root.selectedAccountDisplayName || root.selectedInstanceId) + "' is unavailable. Choose another account or Reset."
    }
    if (root.noEnabledAccounts) {
      return "No enabled provider accounts are available. Enable an account in Settings."
    }
    if (root.workspaceMissing) {
      return "Workspace folder '" + root.workspaceDisplayName + "' is missing. Choose another workspace, Change folder in Settings, or Reset."
    }
    return ""
  }

  readonly property bool hasPromptText: root.promptText.trim().length > 0
  readonly property bool workspaceCheckPending: {
    var p = root.workspacePath.trim()
    if (!p) return false
    if (!workspaces.loaded) return true
    if (root.matchedWorkspaceEntry) return false
    return workspaces.checkedPath !== p
  }
  readonly property bool canLaunch: !root.launching && root.pendingLaunch === null && root.hasPromptText && root.blockingReason === "" && !root.workspaceCheckPending
  readonly property bool primaryInputFocused: Boolean(promptEdit && (promptEdit.activeFocus || promptEdit.focus))

  function focusPrimaryInput() {
    if (!promptEdit) return false
    promptEdit.focus = true
    promptEdit.forceActiveFocus()
    return true
  }

  function resolveDefaultInstanceId() {
    if (root.configuredDefaultInstanceId !== "") return root.configuredDefaultInstanceId
    if (root.enabledProviders.length > 0) {
      var first = root.enabledProviders[0]
      return first ? (first.instanceId || first.providerId || "") : ""
    }
    return ""
  }

  function _setPromptInternal(val) {
    var next = typeof val === "string" ? val : ""
    root.promptText = next
    if (promptEdit && promptEdit.text !== next) {
      root._syncingPrompt = true
      promptEdit.text = next
      root._syncingPrompt = false
    }
  }

  function findWorkspaceEntry(id, path) {
    if (!Array.isArray(workspaces.entries)) return null
    var cleanId = String(id || "").trim()
    if (cleanId) {
      for (var j = 0; j < workspaces.entries.length; j++) {
        if (workspaces.entries[j] && workspaces.entries[j].id === cleanId) return workspaces.entries[j]
      }
    }
    var cleanPath = String(path || "").trim()
    if (!cleanPath) return null
    for (var i = 0; i < workspaces.entries.length; i++) {
      if (workspaces.entries[i] && workspaces.entries[i].path === cleanPath) return workspaces.entries[i]
    }
    return null
  }

  function isCurrentWorkspaceAvailable() {
    var p = root.workspacePath.trim()
    if (!p) return true
    var entry = root.findWorkspaceEntry(root.workspaceId, p)
    if (entry) return Boolean(entry.available)
    if (workspaces.checkedPath === p && workspaces.checkedPathAvailable !== null) {
      return Boolean(workspaces.checkedPathAvailable)
    }
    return false
  }

  function syncWorkspaceSelection() {
    var entry = root.findWorkspaceEntry(root.workspaceId, root.workspacePath)
    if (entry) {
      root.workspaceId = entry.id || ""
      root.workspacePath = entry.path || ""
      root.workspaceName = entry.name || ""
    }
  }

  function _applyDraft(draft) {
    if (!draft) return
    root._userTouched = true
    root.pendingLaunch = null
    root.workspaceId = draft.workspaceId || ""
    root.workspacePath = draft.workspacePath || ""
    root.workspaceName = draft.workspaceName || ""
    root.selectedInstanceId = draft.providerInstanceId || ""
    root.selectedModel = draft.model || ""
    root.selectedThinking = draft.thinking || ""
    root._setPromptInternal(draft.prompt || "")
    root.syncWorkspaceSelection()
  }

  function persistDraft(immediate) {
    if (!root.controller || typeof root.controller.saveNewSessionDraft !== "function") return
    root.controller.saveNewSessionDraft({
      prompt: root.promptText,
      workspaceId: root.workspaceId.trim(),
      workspacePath: root.workspacePath.trim(),
      workspaceName: root.workspaceName.trim(),
      providerInstanceId: root.selectedInstanceId.trim(),
      model: root.selectedModel.trim(),
      thinking: root.selectedThinking.trim()
    }, immediate === true)
  }

  function prefillFromLastLaunch() {
    if (root._userTouched || root.hasSavedDraft) return
    var cfg = root.lastLaunchConfig
    root.workspaceId = (cfg && cfg.workspaceId) ? cfg.workspaceId : ""
    root.workspacePath = (cfg && cfg.cwd) ? cfg.cwd : ""
    root.workspaceName = (cfg && cfg.projectTitle) ? cfg.projectTitle : ""
    root.selectedInstanceId = (cfg && cfg.providerInstanceId)
      ? cfg.providerInstanceId
      : root.resolveDefaultInstanceId()
    root.selectedModel = (cfg && cfg.model) ? cfg.model : ""
    root.selectedThinking = (cfg && cfg.thinking) ? cfg.thinking : ""
    root._setPromptInternal("")
    root.syncWorkspaceSelection()
  }

  function hydrateOnOpen() {
    root.workspaceMenuOpen = false
    root.modelMenuOpen = false
    root.launchError = ""
    root.launching = false
    root.pendingLaunch = null

    var draft = root.savedDraft
    if (draft) {
      root._applyDraft(draft)
    } else {
      root._userTouched = false
      root.prefillFromLastLaunch()
    }
  }

  function selectWorkspace(path, name, id) {
    root._userTouched = true
    root.pendingLaunch = null
    root.workspaceId = id || ""
    root.workspacePath = path || ""
    root.workspaceName = name || ""
    root.launchError = ""
    root.workspaceMenuOpen = false
    root.persistDraft(true)
  }

  function resetSelections() {
    root.workspaceMenuOpen = false
    root.modelMenuOpen = false
    root.launchError = ""
    root.pendingLaunch = null
    root._userTouched = true
    root.workspaceId = ""
    root.workspacePath = ""
    root.workspaceName = ""
    root.selectedInstanceId = root.resolveDefaultInstanceId()
    root.selectedModel = ""
    root.selectedThinking = ""
    root.persistDraft(true)
  }

  function _dispatchLaunch(payload) {
    if (!root.controller || typeof root.controller.startNewChat !== "function") return
    root.launching = true
    var started = root.controller.startNewChat(payload, function(ok, errMsg) {
      root.launching = false
      if (ok) {
        root.launchError = ""
        root._userTouched = false
        root._setPromptInternal("")
      } else {
        root.launchError = errMsg || "Could not start session."
        root.persistDraft(true)
      }
    })
    if (started === false) {
      root.launching = false
    }
  }

  function submitNewSession() {
    if (!root.canLaunch) return
    var trimmedPrompt = root.promptText.trim()
    if (trimmedPrompt === "") return

    root.workspaceMenuOpen = false
    root.modelMenuOpen = false
    root.launchError = ""

    var ws = root.workspacePath.trim()
    var payload = {
      mode: ws === "" ? "blank" : "custom",
      workspace: ws,
      workspaceId: ws === "" ? "" : root.workspaceId.trim(),
      providerInstanceId: root.selectedInstanceId.trim(),
      model: root.selectedModel.trim(),
      thinking: root.selectedThinking.trim(),
      prompt: trimmedPrompt
    }

    if (ws !== "") {
      root.pendingLaunch = payload
      workspaces.request("list", { checkPath: ws })
      return
    }
    root._dispatchLaunch(payload)
  }

  onOpenChanged: {
    if (root.open) {
      root.hydrateOnOpen()
    } else {
      root.workspaceMenuOpen = false
      root.modelMenuOpen = false
    }
  }

  onSavedDraftChanged: {
    if (root.open && !root._userTouched && root.savedDraft) {
      root._applyDraft(root.savedDraft)
    }
  }

  onLastLaunchConfigChanged: {
    if (root.open && !root._userTouched && !root.hasSavedDraft) {
      root.prefillFromLastLaunch()
    }
  }

  onConfiguredDefaultInstanceIdChanged: {
    if (root.open && !root._userTouched && !root.hasSavedDraft) {
      root.prefillFromLastLaunch()
    }
  }

  onProvidersListChanged: {
    if (root.open && !root._userTouched && !root.hasSavedDraft && root.selectedInstanceId === "") {
      root.prefillFromLastLaunch()
    }
  }

  Keys.onEscapePressed: function(event) {
    if (root.workspaceMenuOpen || root.modelMenuOpen) {
      root.workspaceMenuOpen = false
      root.modelMenuOpen = false
      event.accepted = true
      return
    }
    root.backRequested()
    event.accepted = true
  }

  WorkspaceRegistry {
    id: workspaces
    visible: root.open
    checkPath: root.workspacePath.trim()
    onLoadedChanged: {
      if (!loaded) return
      root.syncWorkspaceSelection()
      if (root.pendingLaunch) {
        var queued = root.pendingLaunch
        root.pendingLaunch = null
        if (root.isCurrentWorkspaceAvailable() && !root.selectionDisabled && !root.accountMissing && !root.accountUnavailable && !root.noEnabledAccounts && root.workspacePath.trim() !== "") {
          queued.workspace = root.workspacePath.trim()
          queued.workspaceId = root.workspaceId.trim()
          root._dispatchLaunch(queued)
        }
      }
    }
    onSelected: function(entry) {
      if (!entry) return
      root.selectWorkspace(entry.path, entry.name, entry.id)
    }
    onErrorChanged: {
      if (error) {
        root.pendingLaunch = null
        root.launchError = error
      }
    }
  }

  component SelectorButton: CompanionInteractiveSurface {
    id: selBtn
    property bool menuOpen: false
    property bool invalid: false
    height: Commons.Style.space(30)
    radius: Commons.Style.space(4)
    color: selBtn.pressed
      ? Commons.Util.alpha(Commons.Color.foreground, 0.16)
      : (selBtn.hovered || selBtn.menuOpen
        ? Commons.Util.alpha(Commons.Color.foreground, 0.1)
        : Commons.Util.alpha(Commons.Color.foreground, 0.05))
    border.width: 1
    border.color: selBtn.invalid
      ? Commons.Color.urgent
      : ((selBtn.menuOpen || selBtn.showFocusRing)
        ? Commons.Color.accent
        : Commons.Util.alpha(Commons.Color.foreground, 0.16))
  }

  FontMetrics {
    id: promptMetrics
    font.family: root.uiFont
    font.pixelSize: Commons.Style.font.caption
  }

  Column {
    id: pageCol
    anchors.left: parent.left
    anchors.right: parent.right
    anchors.top: parent.top
    spacing: Commons.Style.space(10)

    // Detached surface chrome (matches CompanionChatDetailView)
    Row {
      id: detachedActions
      anchors.right: parent.right
      visible: root.detached
      height: visible ? implicitHeight : 0
      spacing: Commons.Style.space(6)
      CompanionSurfaceToggleButton { controller: root.controller; detached: root.detached; dockOnly: true; uiFont: root.uiFont }
      CompanionCloseButton { uiFont: root.uiFont; onCloseRequested: root.closeRequested() }
    }

    // Header Row: ← Sessions | New Session | Reset
    Item {
      id: headerRow
      width: parent.width
      implicitHeight: Math.max(backBtn.height, resetBtn.height, Commons.Style.space(26))

      CompanionButton {
        id: backBtn
        objectName: "newSessionBackButton"
        mouseAreaObjectName: "newSessionBackMouseArea"
        anchors.left: parent.left
        anchors.verticalCenter: parent.verticalCenter
        text: "← Sessions"
        variant: "subtle"
        compact: true
        buttonHeight: Commons.Style.space(24)
        horizontalPadding: Commons.Style.space(10)
        buttonRadius: Commons.Style.space(4)
        uiFont: root.uiFont
        onClicked: root.backRequested()
      }

      Text {
        objectName: "newSessionTitleText"
        anchors.centerIn: parent
        width: Math.max(0, headerRow.width - backBtn.width - resetBtn.width - Commons.Style.space(16))
        horizontalAlignment: Text.AlignHCenter
        text: "New Session"
        color: Commons.Color.foreground
        font.family: root.uiFont
        font.pixelSize: Commons.Style.font.body
        font.bold: true
        elide: Text.ElideRight
      }

      CompanionButton {
        id: resetBtn
        objectName: "newSessionResetButton"
        mouseAreaObjectName: "newSessionResetMouseArea"
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        text: "Reset"
        variant: "subtle"
        compact: true
        buttonHeight: Commons.Style.space(24)
        horizontalPadding: Commons.Style.space(10)
        buttonRadius: Commons.Style.space(4)
        uiFont: root.uiFont
        onClicked: root.resetSelections()
      }
    }

    // Single-row Workspace (left) & Model (right) selectors (even at 360px)
    Row {
      id: selectorRow
      objectName: "newSessionSelectorRow"
      width: parent.width
      spacing: Commons.Style.space(8)

      // Left: WORKSPACE
      Column {
        id: workspaceCol
        width: Math.floor((selectorRow.width - selectorRow.spacing) * 0.42)
        spacing: Commons.Style.space(4)

        Text {
          text: "WORKSPACE"
          color: Commons.Color.muted
          font.family: root.uiFont
          font.pixelSize: Commons.Style.font.caption
          font.bold: true
        }

        SelectorButton {
          id: workspaceBtn
          objectName: "newSessionWorkspaceButton"
          mouseAreaObjectName: "newSessionWorkspaceMouseArea"
          width: parent.width
          menuOpen: root.workspaceMenuOpen
          invalid: root.workspaceMissing
          onClicked: {
            var next = !root.workspaceMenuOpen
            root.modelMenuOpen = false
            root.workspaceMenuOpen = next
          }

          Row {
            anchors.fill: parent
            anchors.leftMargin: Commons.Style.space(8)
            anchors.rightMargin: Commons.Style.space(8)
            spacing: Commons.Style.space(6)

            Text {
              visible: root.workspacePath.trim() === "" || !root.matchedWorkspaceEntry
              anchors.verticalCenter: parent.verticalCenter
              text: root.workspacePath.trim() === "" ? "\uf040" : "\uf07b"
              color: root.workspaceMissing ? Commons.Color.urgent : Commons.Color.accent
              font.family: root.uiFont
              font.pixelSize: Commons.Style.font.caption
            }

            Loader {
              visible: root.workspacePath.trim() !== "" && root.matchedWorkspaceEntry !== null
              active: visible
              anchors.verticalCenter: parent.verticalCenter
              sourceComponent: Component {
                WorkspaceIcon {
                  entry: root.matchedWorkspaceEntry
                  width: Commons.Style.space(16)
                  height: Commons.Style.space(16)
                }
              }
            }

            Text {
              objectName: "newSessionWorkspaceLabel"
              anchors.verticalCenter: parent.verticalCenter
              width: Math.max(0, parent.width - Commons.Style.space(34))
              text: root.workspaceDisplayName
              color: root.workspaceMissing ? Commons.Color.urgent : Commons.Color.foreground
              font.family: root.uiFont
              font.pixelSize: Commons.Style.font.caption
              elide: Text.ElideRight
            }

            Text {
              anchors.verticalCenter: parent.verticalCenter
              text: root.workspaceMenuOpen ? "▴" : "▾"
              color: Commons.Color.muted
              font.family: root.uiFont
              font.pixelSize: Commons.Style.font.caption
            }
          }
        }
      }

      // Right: MODEL
      Column {
        id: modelCol
        width: selectorRow.width - workspaceCol.width - selectorRow.spacing
        spacing: Commons.Style.space(4)

        Text {
          text: "MODEL"
          color: Commons.Color.muted
          font.family: root.uiFont
          font.pixelSize: Commons.Style.font.caption
          font.bold: true
        }

        SelectorButton {
          id: modelBtn
          objectName: "newSessionModelButton"
          mouseAreaObjectName: "newSessionModelMouseArea"
          readonly property bool invalidAccount: root.selectionDisabled || root.accountMissing || root.accountUnavailable || root.noEnabledAccounts
          width: parent.width
          menuOpen: root.modelMenuOpen
          invalid: modelBtn.invalidAccount
          onClicked: {
            var next = !root.modelMenuOpen
            root.workspaceMenuOpen = false
            root.modelMenuOpen = next
          }

          Row {
            anchors.fill: parent
            anchors.leftMargin: Commons.Style.space(8)
            anchors.rightMargin: Commons.Style.space(8)
            spacing: Commons.Style.space(6)

            Text {
              objectName: "newSessionModelLabel"
              anchors.verticalCenter: parent.verticalCenter
              width: Math.max(0, parent.width - Commons.Style.space(16))
              text: root.modelSummaryLabel
              color: modelBtn.invalidAccount ? Commons.Color.urgent : Commons.Color.foreground
              font.family: root.uiFont
              font.pixelSize: Commons.Style.font.caption
              elide: Text.ElideRight
            }

            Text {
              anchors.verticalCenter: parent.verticalCenter
              text: root.modelMenuOpen ? "▴" : "▾"
              color: Commons.Color.muted
              font.family: root.uiFont
              font.pixelSize: Commons.Style.font.caption
            }
          }
        }
      }
    }

    // Workspace dropdown panel (opens below Workspace control)
    Rectangle {
      id: workspaceMenu
      objectName: "newSessionWorkspaceMenu"
      visible: root.workspaceMenuOpen
      width: Math.max(workspaceCol.width, Math.min(parent.width, Commons.Style.space(220)))
      implicitHeight: visible ? (workspaceMenuCol.implicitHeight + Commons.Style.space(12)) : 0
      radius: Commons.Style.space(6)
      color: Commons.Color.popups ? Commons.Color.popups.background : Commons.Color.background
      border.width: 1
      border.color: Commons.Color.popups ? Commons.Color.popups.border : Commons.Util.alpha(Commons.Color.foreground, 0.2)

      Column {
        id: workspaceMenuCol
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.margins: Commons.Style.space(6)
        spacing: Commons.Style.space(4)

        CompanionButton {
          objectName: "newSessionAddWorkspaceBtn"
          mouseAreaObjectName: "newSessionAddWorkspaceMouseArea"
          width: parent.width
          text: "+ Add Workspace"
          variant: "subtle"
          compact: true
          disabled: workspaces.busy
          uiFont: root.uiFont
          onClicked: workspaces.choose(false)
        }

        CompanionButton {
          objectName: "newSessionNoProjectBtn"
          mouseAreaObjectName: "newSessionNoProjectMouseArea"
          width: parent.width
          text: "No project"
          variant: "subtle"
          active: root.workspacePath.trim() === ""
          compact: true
          uiFont: root.uiFont
          onClicked: root.selectWorkspace("", "")
        }

        Repeater {
          model: workspaces.entries

          CompanionButton {
            required property var modelData
            objectName: "newSessionWorkspaceOption_" + (modelData.id || modelData.name)
            width: parent.width
            text: modelData.name + (modelData.available ? "" : " · Unavailable")
            variant: "subtle"
            active: root.workspacePath.trim() === modelData.path
            disabled: !modelData.available
            compact: true
            elideMode: Text.ElideRight
            uiFont: root.uiFont
            onClicked: {
              if (!modelData.available) return
              root.selectWorkspace(modelData.path, modelData.name, modelData.id)
            }
          }
        }
      }
    }

    // Model dropdown panel (full width below both controls; #127 replaces internals with shared picker)
    Rectangle {
      id: modelMenu
      objectName: "newSessionModelMenu"
      visible: root.modelMenuOpen
      width: parent.width
      implicitHeight: visible ? (modelMenuCol.implicitHeight + Commons.Style.space(12)) : 0
      radius: Commons.Style.space(6)
      color: Commons.Color.popups ? Commons.Color.popups.background : Commons.Color.background
      border.width: 1
      border.color: Commons.Color.popups ? Commons.Color.popups.border : Commons.Util.alpha(Commons.Color.foreground, 0.2)

      Column {
        id: modelMenuCol
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.margins: Commons.Style.space(6)
        spacing: Commons.Style.space(6)

        Text {
          text: "ACCOUNT"
          color: Commons.Color.muted
          font.family: root.uiFont
          font.pixelSize: Commons.Style.font.caption
          font.bold: true
        }

        Flow {
          visible: root.enabledProviders.length > 0
          width: parent.width
          spacing: Commons.Style.space(4)

          Repeater {
            model: root.enabledProviders

            CompanionButton {
              required property var modelData
              readonly property string instId: modelData.instanceId || modelData.providerId || ""
              text: modelData.label || ProviderHelpers.formatProviderBadge(modelData.providerId, modelData.instanceId)
              variant: "subtle"
              active: root.selectedInstanceId === instId
              bold: root.selectedInstanceId === instId
              compact: true
              buttonHeight: Commons.Style.space(22)
              horizontalPadding: Commons.Style.space(10)
              buttonRadius: Commons.Style.space(4)
              uiFont: root.uiFont
              mouseAreaObjectName: "launchProviderChip_" + instId
              onClicked: {
                var prevInst = root.selectedInstanceId
                root._userTouched = true
                root.selectedInstanceId = instId
                if (prevInst !== instId) {
                  root.selectedThinking = ""
                  if (root.lastLaunchConfig && root.selectedModel === root.lastLaunchConfig.model) {
                    root.selectedModel = ""
                  }
                }
                root.launchError = ""
                root.persistDraft(true)
              }
            }
          }
        }

        Text {
          visible: root.enabledProviders.length === 0
          text: "No enabled provider accounts."
          color: Commons.Color.muted
          font.family: root.uiFont
          font.pixelSize: Commons.Style.font.caption
        }

        CompanionTextInput {
          id: modelInput
          objectName: "newChatModelInput"
          width: parent.width
          uiFont: root.uiFont
          syncExternalText: true
          externalText: root.selectedModel
          placeholder: "Model (provider default)"
          onTextEdited: {
            root._userTouched = true
            root.selectedModel = text
            root.launchError = ""
            root.persistDraft(false)
          }
          onSubmitted: root.submitNewSession()
        }

        CompanionTextInput {
          id: thinkingInput
          objectName: "newChatThinkingInput"
          width: parent.width
          uiFont: root.uiFont
          syncExternalText: true
          externalText: root.selectedThinking
          placeholder: "Thinking level (model default)"
          onTextEdited: {
            root._userTouched = true
            root.selectedThinking = text
            root.launchError = ""
            root.persistDraft(false)
          }
          onSubmitted: root.submitNewSession()
        }
      }
    }

    // Prompt Row: 1-3 line auto-growing, scrollable prompt input + Launch CTA
    Row {
      id: promptRow
      width: parent.width
      spacing: Commons.Style.space(6)

      Rectangle {
        id: promptContainer
        objectName: "newSessionPromptContainer"
        readonly property real lineHeightPx: Math.max(12, Math.ceil(promptMetrics.lineSpacing))
        readonly property real verticalPad: Commons.Style.space(12)
        readonly property real minBoxHeight: lineHeightPx + verticalPad
        readonly property real maxBoxHeight: (lineHeightPx * 3) + verticalPad
        width: parent.width - launchBtn.width - promptRow.spacing
        height: Math.min(maxBoxHeight, Math.max(minBoxHeight, promptEdit.contentHeight + verticalPad))
        radius: Commons.Style.space(4)
        color: Commons.Util.alpha(Commons.Color.background, 0.6)
        border.width: promptEdit.activeFocus ? 2 : 1
        border.color: promptEdit.activeFocus
          ? Commons.Color.accent
          : Commons.Util.alpha(Commons.Color.foreground, 0.18)

        Flickable {
          id: promptFlickable
          objectName: "newSessionPromptFlickable"
          anchors.fill: parent
          anchors.margins: Commons.Style.space(6)
          contentWidth: width
          contentHeight: promptEdit.contentHeight
          clip: true
          flickableDirection: Flickable.VerticalFlick
          boundsBehavior: Flickable.StopAtBounds

          TextEdit {
            id: promptEdit
            objectName: "newChatPromptInput"
            width: promptFlickable.width
            color: Commons.Color.foreground
            selectionColor: Commons.Util.alpha(Commons.Color.accent, 0.35)
            selectedTextColor: Commons.Color.foreground
            font.family: root.uiFont
            font.pixelSize: Commons.Style.font.caption
            wrapMode: TextEdit.Wrap
            enabled: !root.launching

            onTextChanged: {
              if (root._syncingPrompt) return
              root._userTouched = true
              root.pendingLaunch = null
              root.promptText = promptEdit.text
              root.launchError = ""
              root.persistDraft(false)
            }

            onCursorRectangleChanged: {
              if (cursorRectangle.y < promptFlickable.contentY) {
                promptFlickable.contentY = cursorRectangle.y
              } else if (cursorRectangle.y + cursorRectangle.height > promptFlickable.contentY + promptFlickable.height) {
                promptFlickable.contentY = Math.max(0, cursorRectangle.y + cursorRectangle.height - promptFlickable.height)
              }
            }

            Keys.onPressed: function(event) {
              if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                event.accepted = true
                if (event.modifiers & Qt.ShiftModifier) {
                  promptEdit.insert(promptEdit.cursorPosition, "\n")
                } else {
                  root.submitNewSession()
                }
              }
            }

            Text {
              text: "What would you like to do?"
              color: Commons.Color.muted
              visible: promptEdit.text.length === 0
              font.family: root.uiFont
              font.pixelSize: Commons.Style.font.caption
              elide: Text.ElideRight
              width: parent.width
            }
          }
        }
      }

      CompanionButton {
        id: launchBtn
        objectName: "newChatLaunchButton"
        mouseAreaObjectName: "newChatLaunchMouseArea"
        anchors.bottom: promptContainer.bottom
        text: "Launch ↵"
        busy: root.launching
        busyText: "Launching..."
        variant: "accent"
        compact: true
        disabled: !root.canLaunch
        buttonHeight: Commons.Style.space(28)
        horizontalPadding: Commons.Style.space(14)
        buttonRadius: Commons.Style.space(4)
        opacity: root.canLaunch ? 1.0 : 0.45
        uiFont: root.uiFont
        onClicked: root.submitNewSession()
      }
    }

    Text {
      objectName: "newSessionPromptHint"
      width: parent.width
      text: "Shift+Enter for a new line"
      color: Commons.Color.muted
      font.family: root.uiFont
      font.pixelSize: Commons.Style.font.caption
    }

    // Inline Validation / Launch Error Banner
    Rectangle {
      id: errorBanner
      objectName: "newSessionErrorBanner"
      readonly property string activeMessage: root.blockingReason !== "" ? root.blockingReason : root.launchError
      visible: activeMessage !== ""
      width: parent.width
      implicitHeight: visible ? (errorText.implicitHeight + Commons.Style.space(12)) : 0
      radius: Commons.Style.space(4)
      color: Commons.Util.alpha(Commons.Color.urgent, 0.14)
      border.width: 1
      border.color: Commons.Util.alpha(Commons.Color.urgent, 0.5)

      Text {
        id: errorText
        objectName: "newChatErrorText"
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        anchors.margins: Commons.Style.space(6)
        wrapMode: Text.WordWrap
        text: errorBanner.activeMessage
        color: Commons.Color.urgent
        font.family: root.uiFont
        font.pixelSize: Commons.Style.font.caption
      }
    }
  }
}
