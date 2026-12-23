import QtQuick
import qs.Commons as Commons
import "AvatarLoader.js" as Helpers
import "ProviderHelpers.js" as ProviderHelpers
import "SessionPresentation.js" as Presentation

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
  property bool _explicitModelSelection: false
  property bool _syncingPrompt: false
  property bool launching: false
  property string launchError: ""
  property bool workspaceMenuOpen: false
  property bool modelMenuOpen: false

  signal backRequested()
  signal closeRequested()
  signal openSettingsRequested()
  signal openWorkspaceSettingsRequested(string workspaceId)

  readonly property var pickerProviders: Array.isArray(root.providersList)
    ? root.providersList.filter(ProviderHelpers.isPickerVisibleProvider)
    : []
  readonly property var favouriteModelsList: root.controller && Array.isArray(root.controller.favouriteModels)
    ? root.controller.favouriteModels
    : []
  readonly property var defaultThinkingMap: root.controller && root.controller.defaultThinkingByModel
    ? root.controller.defaultThinkingByModel
    : ({})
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

  readonly property var selectedProviderObj: root.findProviderByInstanceId(root.selectedInstanceId)
  readonly property bool selectionDisabled: ProviderHelpers.isInstanceDisabled(root.providersList, root.selectedInstanceId)
  readonly property bool accountUnconfigured: root.selectedProviderObj !== null && !ProviderHelpers.isConfigured(root.selectedProviderObj)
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
  readonly property bool accountErrored: root.selectedProviderObj !== null && ProviderHelpers.isProviderErrorStatus(root.selectedProviderObj)
  readonly property bool noEnabledAccounts: Array.isArray(root.providersList) && root.providersList.length > 0 && root.pickerProviders.length === 0
  readonly property var selectedModelEntry: root.selectedProviderObj
    ? ProviderHelpers.findModelEntry(root.selectedProviderObj, root.selectedModel)
    : null
  readonly property bool modelUnsupported: {
    if (!root.selectedProviderObj || root.selectionDisabled || root.accountUnconfigured) return false
    var slug = root.selectedModel.trim()
    if (!slug) return false
    var rawModels = ProviderHelpers.isList(root.selectedProviderObj.models) ? root.selectedProviderObj.models : []
    if (rawModels.length === 0) return false
    return root.selectedModelEntry === null
  }
  readonly property bool thinkingUnsupported: {
    if (!root.selectedModelEntry) return false
    var t = root.selectedThinking.trim()
    if (!t) return false
    var levels = root.selectedModelEntry.thinkingLevels || []
    for (var i = 0; i < levels.length; i++) {
      if (levels[i] && levels[i].id === t) return false
    }
    return true
  }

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

  readonly property bool workspaceOverridesFavourites: ProviderHelpers.hasWorkspaceFavouriteOverride(root.matchedWorkspaceEntry)
  readonly property string workspaceThinkingOverride: ProviderHelpers.workspaceThinkingOverride(root.matchedWorkspaceEntry)
  readonly property var effectiveFavouriteModels: ProviderHelpers.effectiveFavouriteModels(
    root.matchedWorkspaceEntry,
    root.favouriteModelsList
  )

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
    var rawModel = root.selectedModel.trim()
    if (rawModel !== "") {
      var modelText = root.selectedModelEntry && root.selectedModelEntry.label
        ? String(root.selectedModelEntry.label)
        : ProviderHelpers.formatShortModelName(rawModel, root.selectedProviderObj ? root.selectedProviderObj.providerId : "")
      parts.push(modelText)
    }
    var rawThinking = root.selectedThinking.trim()
    if (rawThinking !== "") {
      var levels = root.selectedModelEntry && root.selectedModelEntry.thinkingLevels ? root.selectedModelEntry.thinkingLevels : []
      parts.push(ProviderHelpers.formatThinkingLabel(rawThinking, levels))
    }
    return parts.length > 0 ? parts.join(" · ") : "Default"
  }

  readonly property string blockingReason: {
    if (root.selectionDisabled) {
      return "Account '" + (root.selectedAccountDisplayName || root.selectedInstanceId) + "' is disabled. Choose an enabled account or Reset."
    }
    if (root.accountUnconfigured) {
      return "Account '" + (root.selectedAccountDisplayName || root.selectedInstanceId) + "' is unconfigured. Open Settings, choose another account, or Reset."
    }
    if (root.accountMissing) {
      return "Saved account '" + root.selectedInstanceId + "' is unavailable. Choose an enabled account or Reset."
    }
    if (root.accountUnavailable) {
      return "Account '" + (root.selectedAccountDisplayName || root.selectedInstanceId) + "' is unavailable. Open Settings, choose another account, or Reset."
    }
    if (root.accountErrored) {
      var summary = ProviderHelpers.providerErrorSummary(root.selectedProviderObj)
      return "Account '" + (root.selectedAccountDisplayName || root.selectedInstanceId) + "' cannot launch" + (summary ? (" (" + summary + ")") : "") + ". Open Settings, choose another account, or Reset."
    }
    if (root.noEnabledAccounts) {
      return "No enabled, configured provider accounts are available. Open Settings to configure an account."
    }
    if (root.modelUnsupported) {
      return "Model '" + root.selectedModel + "' is not available on '" + (root.selectedAccountDisplayName || root.selectedInstanceId) + "'. Choose another model or Reset."
    }
    if (root.thinkingUnsupported) {
      return "Thinking level '" + root.selectedThinking + "' is not supported by this model. Choose a supported level or Reset."
    }
    if (root.workspaceMissing) {
      return "Workspace folder '" + root.workspaceDisplayName + "' is missing. Choose another workspace, Change folder, or Reset."
    }
    return ""
  }

  readonly property bool showBannerSettingsAction: root.selectionDisabled || root.accountUnconfigured || root.accountUnavailable || root.accountErrored || root.noEnabledAccounts
  readonly property bool showBannerChangeFolderAction: !root.showBannerSettingsAction && root.workspaceMissing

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

  function findProviderByInstanceId(instanceId) {
    var id = String(instanceId || "").trim()
    if (!id || !Array.isArray(root.providersList)) return null
    for (var i = 0; i < root.providersList.length; i++) {
      var p = root.providersList[i]
      if (p && (p.instanceId === id || p.providerId === id)) return p
    }
    return null
  }

  function resolveDefaultInstanceId() {
    if (root.configuredDefaultInstanceId !== "") return root.configuredDefaultInstanceId
    if (root.pickerProviders.length > 0) {
      var first = root.pickerProviders[0]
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

  function syncEffectiveThinkingIfUnset() {
    if (root._explicitModelSelection) return
    var prov = root.selectedProviderObj
    if (!prov || !ProviderHelpers.isPickerVisibleProvider(prov)) return
    var slug = root.selectedModel.trim()
    if (!slug) return
    var nextThinking = ProviderHelpers.resolveEffectiveThinkingForModel(
      prov,
      slug,
      root.defaultThinkingMap,
      root.workspaceThinkingOverride
    )
    if (root.selectedThinking !== nextThinking) {
      root.selectedThinking = nextThinking
    }
  }

  function _applyDraft(draft) {
    if (!draft) return
    root._userTouched = true
    root._explicitModelSelection = draft.explicitModelSelection === true
    root.pendingLaunch = null
    root.workspaceId = draft.workspaceId || ""
    root.workspacePath = draft.workspacePath || ""
    root.workspaceName = draft.workspaceName || ""
    root.selectedInstanceId = draft.providerInstanceId || ""
    root.selectedModel = draft.model || ""
    root.selectedThinking = draft.thinking || ""
    root._setPromptInternal(draft.prompt || "")
    root.syncWorkspaceSelection()
    root.syncEffectiveThinkingIfUnset()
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
      thinking: root.selectedThinking.trim(),
      explicitModelSelection: root._explicitModelSelection
    }, immediate === true)
  }

  function prefillFromLastLaunch() {
    if (root._userTouched || root.hasSavedDraft) return
    root._explicitModelSelection = false
    var cfg = root.lastLaunchConfig
    root.workspaceId = (cfg && cfg.workspaceId) ? cfg.workspaceId : ""
    root.workspacePath = (cfg && cfg.cwd) ? cfg.cwd : ""
    root.workspaceName = (cfg && cfg.projectTitle) ? cfg.projectTitle : ""
    root.syncWorkspaceSelection()
    var lastInstId = (cfg && cfg.providerInstanceId) ? String(cfg.providerInstanceId).trim() : ""
    var useLastInst = lastInstId !== "" && !ProviderHelpers.isInstanceDisabled(root.providersList, lastInstId)
    var instId = useLastInst ? lastInstId : root.resolveDefaultInstanceId()
    root.selectedInstanceId = instId
    var reqModel = (useLastInst && cfg && cfg.model) ? cfg.model : ""
    var reqThinking = (useLastInst && cfg && cfg.thinking) ? cfg.thinking : ""
    var prov = root.findProviderByInstanceId(instId)
    if (prov && ProviderHelpers.isPickerVisibleProvider(prov)) {
      var candidateModel = reqModel !== "" ? reqModel : ProviderHelpers.defaultModelForProvider(prov)
      var useWsOverride = root.workspaceThinkingOverride !== ""
      var hasGlobalDefault = !useWsOverride && ProviderHelpers.savedDefaultThinking(root.defaultThinkingMap, instId, candidateModel) !== ""
      var preferConfigured = useWsOverride || hasGlobalDefault
      var target = ProviderHelpers.buildHandoffTarget(
        prov,
        reqModel,
        preferConfigured ? "" : reqThinking,
        root.defaultThinkingMap,
        root.workspaceThinkingOverride
      )
      root.selectedModel = reqModel !== "" ? reqModel : (target && target.model ? target.model : "")
      root.selectedThinking = preferConfigured
        ? (target && target.thinking ? target.thinking : "")
        : (reqThinking !== "" ? reqThinking : (target && target.thinking ? target.thinking : ""))
    } else {
      root.selectedModel = reqModel
      root.selectedThinking = reqThinking
    }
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
      root._explicitModelSelection = false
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
    root.syncWorkspaceSelection()
    root.syncEffectiveThinkingIfUnset()
    root.persistDraft(true)
  }

  function resetSelections() {
    root.workspaceMenuOpen = false
    root.modelMenuOpen = false
    root.launchError = ""
    root.pendingLaunch = null
    root._userTouched = true
    root._explicitModelSelection = false
    root.workspaceId = ""
    root.workspacePath = ""
    root.workspaceName = ""
    var defId = root.resolveDefaultInstanceId()
    root.selectedInstanceId = defId
    var defProv = root.findProviderByInstanceId(defId)
    if (defProv && ProviderHelpers.isPickerVisibleProvider(defProv)) {
      var target = ProviderHelpers.buildHandoffTarget(defProv, "", "", root.defaultThinkingMap, "")
      root.selectedModel = target && target.model ? target.model : ""
      root.selectedThinking = target && target.thinking ? target.thinking : ""
    } else {
      root.selectedModel = ""
      root.selectedThinking = ""
    }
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
        root._explicitModelSelection = false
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
    var safeThinking = root.selectedThinking.trim()
    if (safeThinking !== "" && root.selectedModelEntry && !ProviderHelpers.isThinkingLevelSupported(root.selectedModelEntry, safeThinking)) {
      safeThinking = ""
    }
    var payload = {
      mode: ws === "" ? "blank" : "custom",
      workspace: ws,
      workspaceId: ws === "" ? "" : root.workspaceId.trim(),
      providerInstanceId: root.selectedInstanceId.trim(),
      model: root.selectedModel.trim(),
      thinking: safeThinking,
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
    if (root.open && !root._userTouched && !root.hasSavedDraft && (root.selectedInstanceId === "" || root.selectionDisabled)) {
      root.prefillFromLastLaunch()
    }
  }

  onDefaultThinkingMapChanged: {
    if (root.open && !root._userTouched && !root.hasSavedDraft) {
      root.prefillFromLastLaunch()
    } else if (root.open && root.workspaceThinkingOverride === "") {
      root.syncEffectiveThinkingIfUnset()
    }
  }

  onWorkspaceThinkingOverrideChanged: {
    if (root.open) {
      root.syncEffectiveThinkingIfUnset()
    }
  }

  property bool _notifyingWorkspacesChange: false

  Connections {
    target: root.controller
    ignoreUnknownSignals: true
    function onWorkspacesRevisionChanged() {
      if (root.open && !root._notifyingWorkspacesChange) {
        workspaces.request("list")
      }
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
    checkPath: root.matchedWorkspaceEntry ? "" : root.workspacePath.trim()
    onLoadedChanged: {
      if (!loaded) return
      root.syncWorkspaceSelection()
      if (root.open) {
        root.syncEffectiveThinkingIfUnset()
      }
      if (root.pendingLaunch) {
        var queued = root.pendingLaunch
        root.pendingLaunch = null
        if (root.isCurrentWorkspaceAvailable() && root.blockingReason === "" && root.workspacePath.trim() !== "") {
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
    onSaved: {
      if (root.controller && typeof root.controller.notifyWorkspacesChanged === "function") {
        root._notifyingWorkspacesChange = true
        root.controller.notifyWorkspacesChanged()
        root._notifyingWorkspacesChange = false
      }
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
              text: root.workspacePath.trim() === "" ? Presentation.SCRATCH_ICON : "\uf07b"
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
          readonly property bool invalidAccount: root.selectionDisabled || root.accountUnconfigured || root.accountMissing || root.accountUnavailable || root.accountErrored || root.noEnabledAccounts || root.modelUnsupported || root.thinkingUnsupported
          readonly property string selectedProviderIconId: root.selectedProviderObj && root.selectedProviderObj.providerId ? String(root.selectedProviderObj.providerId) : ""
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

            CompanionProviderIcon {
              visible: modelBtn.selectedProviderIconId !== ""
              providerId: modelBtn.selectedProviderIconId
              tintColor: modelBtn.invalidAccount ? Commons.Color.urgent : Commons.Color.accent
              iconSize: Commons.Style.space(12)
              anchors.verticalCenter: parent.verticalCenter
            }

            Text {
              objectName: "newSessionModelLabel"
              anchors.verticalCenter: parent.verticalCenter
              width: Math.max(0, parent.width - Commons.Style.space(16) - (modelBtn.selectedProviderIconId !== "" ? (Commons.Style.space(12) + Commons.Style.space(6)) : 0))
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

    // Workspace dropdown panel (opens below Workspace control; icon + name only, no paths)
    Rectangle {
      id: workspaceMenu
      objectName: "newSessionWorkspaceMenu"
      visible: root.workspaceMenuOpen
      width: Math.max(workspaceCol.width, Math.min(parent.width, Commons.Style.space(260)))
      readonly property real maxListHeight: Commons.Style.space(220)
      implicitHeight: visible ? (Math.min(maxListHeight, workspaceMenuCol.implicitHeight) + Commons.Style.space(12)) : 0
      radius: Commons.Style.space(6)
      color: Commons.Color.popups ? Commons.Color.popups.background : Commons.Color.background
      border.width: 1
      border.color: Commons.Color.popups ? Commons.Color.popups.border : Commons.Util.alpha(Commons.Color.foreground, 0.2)
      clip: true

      Flickable {
        anchors.fill: parent
        anchors.margins: Commons.Style.space(6)
        contentWidth: width
        contentHeight: workspaceMenuCol.implicitHeight
        clip: true
        boundsBehavior: Flickable.StopAtBounds

        Column {
          id: workspaceMenuCol
          width: parent.width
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

          // No project (Scratch) entry with doodle-page icon and name only
          Rectangle {
            objectName: "newSessionNoProjectBtn"
            readonly property bool isSelected: root.workspacePath.trim() === ""
            width: parent.width
            height: Commons.Style.space(26)
            radius: Commons.Style.space(4)
            color: isSelected
              ? Commons.Util.alpha(Commons.Color.accent, 0.18)
              : (noProjectMouse.containsMouse ? Commons.Util.alpha(Commons.Color.foreground, 0.08) : "transparent")

            Row {
              anchors.fill: parent
              anchors.leftMargin: Commons.Style.space(8)
              anchors.rightMargin: Commons.Style.space(8)
              spacing: Commons.Style.space(6)

              Text {
                anchors.verticalCenter: parent.verticalCenter
                text: Presentation.SCRATCH_ICON
                color: parent.parent.isSelected ? Commons.Color.accent : Commons.Color.muted
                font.family: root.uiFont
                font.pixelSize: Commons.Style.font.caption
              }

              Text {
                anchors.verticalCenter: parent.verticalCenter
                width: Math.max(0, parent.width - Commons.Style.space(20))
                text: "No project"
                color: parent.parent.isSelected ? Commons.Color.foreground : Commons.Color.muted
                font.family: root.uiFont
                font.pixelSize: Commons.Style.font.caption
                font.bold: parent.parent.isSelected
                elide: Text.ElideRight
              }
            }

            MouseArea {
              id: noProjectMouse
              objectName: "newSessionNoProjectMouseArea"
              anchors.fill: parent
              hoverEnabled: true
              cursorShape: Qt.PointingHandCursor
              onClicked: root.selectWorkspace("", "")
            }
          }

          Repeater {
            model: workspaces.entries

            Rectangle {
              id: wsOptRow
              required property var modelData
              readonly property bool isAvailable: Boolean(modelData && modelData.available)
              readonly property bool isSelected: modelData && (root.workspaceId === modelData.id || root.workspacePath.trim() === modelData.path)
              objectName: "newSessionWorkspaceOption_" + (modelData.id || modelData.name)
              width: parent.width
              height: Commons.Style.space(28)
              radius: Commons.Style.space(4)
              color: wsOptRow.isSelected
                ? Commons.Util.alpha(wsOptRow.isAvailable ? Commons.Color.accent : Commons.Color.urgent, 0.18)
                : (wsOptMouse.containsMouse && wsOptRow.isAvailable ? Commons.Util.alpha(Commons.Color.foreground, 0.08) : "transparent")

              MouseArea {
                id: wsOptMouse
                objectName: "newSessionWorkspaceOptionMouse_" + (wsOptRow.modelData.id || wsOptRow.modelData.name)
                anchors.fill: parent
                hoverEnabled: true
                enabled: wsOptRow.isAvailable
                cursorShape: wsOptRow.isAvailable ? Qt.PointingHandCursor : Qt.ArrowCursor
                onClicked: {
                  if (!wsOptRow.isAvailable) return
                  root.selectWorkspace(wsOptRow.modelData.path, wsOptRow.modelData.name, wsOptRow.modelData.id)
                }
              }

              Row {
                anchors.left: parent.left
                anchors.right: wsChangeFolderBtn.visible ? wsChangeFolderBtn.left : parent.right
                anchors.leftMargin: Commons.Style.space(8)
                anchors.rightMargin: Commons.Style.space(6)
                anchors.verticalCenter: parent.verticalCenter
                spacing: Commons.Style.space(6)

                WorkspaceIcon {
                  entry: wsOptRow.modelData
                  width: Commons.Style.space(16)
                  height: Commons.Style.space(16)
                  anchors.verticalCenter: parent.verticalCenter
                  opacity: wsOptRow.isAvailable ? 1.0 : 0.65
                }

                Text {
                  objectName: "newSessionWorkspaceOptionLabel_" + (wsOptRow.modelData.id || wsOptRow.modelData.name)
                  anchors.verticalCenter: parent.verticalCenter
                  width: Math.max(0, parent.width - Commons.Style.space(22))
                  text: wsOptRow.modelData.name
                  color: !wsOptRow.isAvailable
                    ? Commons.Color.urgent
                    : (wsOptRow.isSelected ? Commons.Color.foreground : Commons.Color.muted)
                  font.family: root.uiFont
                  font.pixelSize: Commons.Style.font.caption
                  font.bold: wsOptRow.isSelected
                  elide: Text.ElideRight
                  maximumLineCount: 1
                }
              }

              CompanionButton {
                id: wsChangeFolderBtn
                objectName: "newSessionWorkspaceChangeFolder_" + (wsOptRow.modelData.id || wsOptRow.modelData.name)
                mouseAreaObjectName: "newSessionWorkspaceChangeFolderMouse_" + (wsOptRow.modelData.id || wsOptRow.modelData.name)
                visible: !wsOptRow.isAvailable
                anchors.right: parent.right
                anchors.rightMargin: Commons.Style.space(4)
                anchors.verticalCenter: parent.verticalCenter
                text: "Change folder"
                variant: "subtle"
                compact: true
                buttonHeight: Commons.Style.space(20)
                horizontalPadding: Commons.Style.space(6)
                buttonRadius: Commons.Style.space(4)
                uiFont: root.uiFont
                onClicked: {
                  root.workspaceMenuOpen = false
                  root.openWorkspaceSettingsRequested(wsOptRow.modelData.id || "")
                }
              }
            }
          }
        }
      }
    }

    // Model dropdown panel (full width below both controls; shared CompanionModelPicker)
    Item {
      id: modelMenu
      objectName: "newSessionModelMenu"
      visible: root.modelMenuOpen
      width: parent.width
      implicitHeight: visible
        ? (root.pickerProviders.length > 0 ? sharedModelPicker.implicitHeight : noAccountsPanel.implicitHeight)
        : 0

      CompanionModelPicker {
        id: sharedModelPicker
        objectName: "newSessionModelPicker"
        visible: root.modelMenuOpen && root.pickerProviders.length > 0
        width: parent.width
        providers: root.pickerProviders
        selectedInstanceId: root.selectedInstanceId
        selectedModel: root.selectedModel
        selectedThinking: root.selectedThinking
        showFavourites: true
        favouriteModels: root.effectiveFavouriteModels
        defaultThinkingByModel: root.defaultThinkingMap
        workspaceThinkingOverride: root.workspaceThinkingOverride
        showProviderErrors: true
        allowSettingsShortcut: true
        uiFont: root.uiFont
        onSelectionChanged: function(target) {
          if (!target) return
          root._userTouched = true
          root._explicitModelSelection = true
          root.pendingLaunch = null
          root.selectedInstanceId = target.instanceId || ""
          root.selectedModel = target.model || ""
          root.selectedThinking = target.thinking || ""
          root.launchError = ""
          root.persistDraft(true)
        }
        onThinkingSelected: function(instanceId, modelSlug, thinkingId) {
          if (root.workspaceThinkingOverride !== "") return
          if (root.controller && typeof root.controller.setDefaultThinkingForModel === "function") {
            root.controller.setDefaultThinkingForModel(instanceId, modelSlug, thinkingId)
          }
        }
        onFavouriteToggled: function(instanceId, modelSlug) {
          if (root.workspaceOverridesFavourites && root.matchedWorkspaceEntry) {
            var nextFavs = Helpers.withToggledFavouriteModel(root.effectiveFavouriteModels, instanceId, modelSlug)
            workspaces.request("set-favourites", {
              id: root.matchedWorkspaceEntry.id,
              favouriteModelsOverride: nextFavs
            })
            return
          }
          if (root.controller && typeof root.controller.toggleFavouriteModel === "function") {
            root.controller.toggleFavouriteModel(instanceId, modelSlug)
          }
        }
        onOpenSettingsRequested: {
          root.modelMenuOpen = false
          root.openSettingsRequested()
        }
      }

      Rectangle {
        id: noAccountsPanel
        objectName: "newSessionNoAccountsPanel"
        visible: root.modelMenuOpen && root.pickerProviders.length === 0
        width: parent.width
        implicitHeight: noAccountsRow.implicitHeight + Commons.Style.space(12)
        radius: Commons.Style.space(6)
        color: Commons.Color.popups ? Commons.Color.popups.background : Commons.Color.background
        border.width: 1
        border.color: Commons.Color.popups ? Commons.Color.popups.border : Commons.Util.alpha(Commons.Color.foreground, 0.2)

        Row {
          id: noAccountsRow
          anchors.left: parent.left
          anchors.right: parent.right
          anchors.verticalCenter: parent.verticalCenter
          anchors.margins: Commons.Style.space(6)
          spacing: Commons.Style.space(8)

          Text {
            width: Math.max(0, parent.width - noAccountsSettingsBtn.width - parent.spacing)
            anchors.verticalCenter: parent.verticalCenter
            text: "No enabled, configured provider accounts."
            color: Commons.Color.muted
            font.family: root.uiFont
            font.pixelSize: Commons.Style.font.caption
            wrapMode: Text.WordWrap
          }

          CompanionButton {
            id: noAccountsSettingsBtn
            objectName: "newSessionNoAccountsSettingsBtn"
            mouseAreaObjectName: "newSessionNoAccountsSettingsMouseArea"
            anchors.verticalCenter: parent.verticalCenter
            text: "Open Settings"
            variant: "subtle"
            active: true
            compact: true
            buttonHeight: Commons.Style.space(22)
            horizontalPadding: Commons.Style.space(8)
            buttonRadius: Commons.Style.space(4)
            uiFont: root.uiFont
            onClicked: {
              root.modelMenuOpen = false
              root.openSettingsRequested()
            }
          }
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
      implicitHeight: visible ? (Math.max(errorText.implicitHeight, bannerActionBtn.visible ? bannerActionBtn.height : 0) + Commons.Style.space(12)) : 0
      radius: Commons.Style.space(4)
      color: Commons.Util.alpha(Commons.Color.urgent, 0.14)
      border.width: 1
      border.color: Commons.Util.alpha(Commons.Color.urgent, 0.5)

      Text {
        id: errorText
        objectName: "newChatErrorText"
        anchors.left: parent.left
        anchors.right: bannerActionBtn.visible ? bannerActionBtn.left : parent.right
        anchors.verticalCenter: parent.verticalCenter
        anchors.margins: Commons.Style.space(6)
        wrapMode: Text.WordWrap
        text: errorBanner.activeMessage
        color: Commons.Color.urgent
        font.family: root.uiFont
        font.pixelSize: Commons.Style.font.caption
      }

      CompanionButton {
        id: bannerActionBtn
        objectName: root.showBannerChangeFolderAction ? "newSessionBannerChangeFolderBtn" : "newSessionBannerOpenSettingsBtn"
        mouseAreaObjectName: root.showBannerChangeFolderAction ? "newSessionBannerChangeFolderMouseArea" : "newSessionBannerOpenSettingsMouseArea"
        visible: root.blockingReason !== "" && (root.showBannerChangeFolderAction || root.showBannerSettingsAction)
        anchors.right: parent.right
        anchors.rightMargin: Commons.Style.space(6)
        anchors.verticalCenter: parent.verticalCenter
        text: root.showBannerChangeFolderAction ? "Change folder" : "Open Settings"
        variant: "subtle"
        active: true
        compact: true
        buttonHeight: Commons.Style.space(22)
        horizontalPadding: Commons.Style.space(8)
        buttonRadius: Commons.Style.space(4)
        uiFont: root.uiFont
        onClicked: {
          if (root.showBannerChangeFolderAction) {
            root.openWorkspaceSettingsRequested(root.matchedWorkspaceEntry ? root.matchedWorkspaceEntry.id : "")
          } else {
            root.openSettingsRequested()
          }
        }
      }
    }
  }
}
