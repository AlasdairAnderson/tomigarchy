import QtQuick
import QtQuick.Controls
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Wayland
import qs.Ui
import qs.Commons as Commons
import qs.Commons
import "AvatarLoader.js" as AvatarLoader
import "SessionState.js" as SessionState
import "ChatListHelpers.js" as ChatHelpers

Panel {
  id: root
  moduleName: "tomigarchy.companion"
  ipcTarget: "tomigarchy.companion"
  manageIpc: false

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  readonly property string homeDir: Quickshell.env("HOME") || "/home"
  readonly property string xdgStateHome: Quickshell.env("XDG_STATE_HOME") || (homeDir + "/.local/state")
  readonly property string xdgDataHome: Quickshell.env("XDG_DATA_HOME") || (homeDir + "/.local/share")
  readonly property string xdgConfigHome: Quickshell.env("XDG_CONFIG_HOME") || (homeDir + "/.config")

  readonly property string snapshotPath: xdgStateHome + "/tomigarchy/snapshot.json"
  readonly property string userAvatarsDir: xdgDataHome + "/tomigarchy/avatars"
  readonly property string settingsPath: xdgConfigHome + "/tomigarchy/companion-settings.json"

  // Resolved directory of this plugin component
  readonly property string pluginSourceDir: {
    var url = String(Qt.resolvedUrl(".")).replace(/\/$/, "")
    return url.replace(/^file:\/\//, "")
  }

  // Presentation snapshot state
  property var snapshot: null
  property string companionState: "stale"
  property string companionActivityHint: ""
  property string companionSummary: "Offline · Stale"

  // Focused-monitor & multi-monitor primary owner detection
  property string focusedMonitorOverride: ""
  readonly property string petScreenName: root.petScreen && root.petScreen.name ? String(root.petScreen.name) : ""
  readonly property string focusedMonitorName: {
    if (root.focusedMonitorOverride !== "") return root.focusedMonitorOverride
    if (Hyprland.focusedMonitor && Hyprland.focusedMonitor.name) return String(Hyprland.focusedMonitor.name)
    if (root.bar && root.bar.screen && root.bar.screen.name) return String(root.bar.screen.name)
    if (root.QsWindow.window && root.QsWindow.window.screen && root.QsWindow.window.screen.name) return String(root.QsWindow.window.screen.name)
    if (Quickshell.screens && Quickshell.screens.length === 1 && Quickshell.screens[0].name) return String(Quickshell.screens[0].name)
    return ""
  }
  readonly property bool isPrimaryNotificationOwner: {
    if (!Commons.IpcRegistry || typeof Commons.IpcRegistry.handlerFor !== "function") return true
    var active = Commons.IpcRegistry.handlerFor("tomigarchy.companion")
    return !active || active === companionIpc
  }
  readonly property bool isDetachedOnFocusedMonitor: root.detached && (
    root.focusedMonitorName !== ""
      ? (root.petScreenName !== "" && root.petScreenName === root.focusedMonitorName)
      : (!Quickshell.screens || Quickshell.screens.length <= 1)
  )

  // Deep Notification, Speech Bubble, DND, Audio & Hotkey Router (Issue #112)
  property alias speechBubbles: notificationRouter.speechBubbles
  readonly property var visibleSpeechBubbles: notificationRouter.visibleSpeechBubbles
  readonly property int overflowSpeechBubbleCount: notificationRouter.overflowSpeechBubbleCount
  property alias focusedBubbleKey: notificationRouter.focusedBubbleKey
  property alias focusedChoiceIndex: notificationRouter.focusedChoiceIndex
  property alias failedBubbleDurationMs: notificationRouter.failedBubbleDurationMs
  property alias completedBubbleDurationMs: notificationRouter.completedBubbleDurationMs
  property alias pendingFocusIntent: notificationRouter.pendingFocusIntent
  property alias pendingFocusRequestId: notificationRouter.pendingFocusRequestId
  property alias focusRequestSeq: notificationRouter.focusRequestSeq
  property alias desktopNotificationsSent: notificationRouter.desktopNotificationsSent
  property alias desktopNotificationCount: notificationRouter.desktopNotificationCount
  property alias chimeTriggerCount: notificationRouter.chimeTriggerCount
  property alias completedAnimationTriggerCount: notificationRouter.completedAnimationTriggerCount
  property alias lastCompletedAnimationSubjectId: notificationRouter.lastCompletedAnimationSubjectId
  property alias dndOverride: notificationRouter.dndOverride
  property alias desktopDoNotDisturb: notificationRouter.desktopDoNotDisturb
  property alias packSoundCooldownMs: notificationRouter.packSoundCooldownMs
  readonly property bool packSoundCooldownActive: notificationRouter.packSoundCooldownActive
  property alias packSoundTriggerCount: notificationRouter.packSoundTriggerCount
  property alias lastPackSoundPath: notificationRouter.lastPackSoundPath
  property alias lastPackSoundState: notificationRouter.lastPackSoundState

  signal completedTurnAnimationTriggered(string subjectId)

  CompanionNotificationRouter {
    id: notificationRouter
    snapshot: root.snapshot
    detached: root.detached
    isPrimaryNotificationOwner: root.isPrimaryNotificationOwner
    isDetachedOnFocusedMonitor: root.isDetachedOnFocusedMonitor
    soundEnabled: root.soundEnabled
    soundsEnabled: root.soundsEnabled
    activeAvatarManifest: root.activeAvatarManifest
    xdgStateHome: root.xdgStateHome
    isOverlayOpenFn: function() { return root.surfaceOverlayOpen }
    isInNewChatMenuFn: function() { return root.isInNewChatMenu() }
    onCompletedTurnAnimationTriggered: function(subjectId) {
      root.completedTurnAnimationTriggered(subjectId)
    }
    onSnoozeReminderDelivered: function(subjectId, snoozeId) {
      clientStore.markSnoozeDelivered(subjectId, snoozeId)
    }
    onOpenChatRequested: function(subjectId, requestId) {
      if (subjectId) {
        root.activeTab = "chats"
        root.openChat(subjectId)
      }
      root.openSurfaceOverlay()
    }
    onOpenNewChatRequested: {
      root.openNewSession()
      root.openSurfaceOverlay()
    }
    onCloseOverlayRequested: root.closeSurfaceOverlay()
    onOutcomesArrived: root.checkUserPacksHotReload(false)
  }

  // Deep Daemon Client, Chat/Draft/History/Detail Store & Settings Persistence (Issue #113)
  property alias activeTab: clientStore.activeTab
  readonly property string selectedSubjectId: clientStore.selectedSubjectId
  property alias selectedChatId: clientStore.selectedChatId
  property alias sessionGroupMode: clientStore.sessionGroupMode
  property alias sessionSortMode: clientStore.sessionSortMode
  property alias newSessionOpen: clientStore.newSessionOpen
  property alias newSessionDraft: clientStore.newSessionDraft
  readonly property bool hasNewSessionDraft: clientStore.hasNewSessionDraft
  property alias favouriteModels: clientStore.favouriteModels
  property alias defaultThinkingByModel: clientStore.defaultThinkingByModel
  readonly property var globalModelPreferences: clientStore.globalModelPreferences
  property alias pendingWorkspaceEditId: clientStore.pendingWorkspaceEditId
  property alias workspacesRevision: clientStore.workspacesRevision
  property alias defaultProviderInstanceId: clientStore.defaultProviderInstanceId
  readonly property string effectiveDefaultProviderInstanceId: clientStore.effectiveDefaultProviderInstanceId
  property alias draftsBySubjectId: clientStore.draftsBySubjectId
  property alias historyBySubjectId: clientStore.historyBySubjectId
  property alias detailsByKey: clientStore.detailsByKey
  property alias expandedDetailKeys: clientStore.expandedDetailKeys
  property alias userSettings: clientStore.userSettings
  property alias lastLaunchConfig: clientStore.lastLaunchConfig
  property alias scratchWorkspaceDir: clientStore.scratchWorkspaceDir
  property alias historicalSearchResults: clientStore.historicalSearchResults
  property alias historicalSearchLoading: clientStore.historicalSearchLoading
  property alias historicalSearchError: clientStore.historicalSearchError
  property alias historicalSearchQuery: clientStore.historicalSearchQuery
  property alias pendingActions: clientStore.pendingActions
  property alias inlineErrors: clientStore.inlineErrors
  property alias actionTimeoutMs: clientStore.actionTimeoutMs
  property alias confirmedHoldMs: clientStore.confirmedHoldMs
  property alias activeToast: clientStore.activeToast
  property alias toastInfoDurationMs: clientStore.toastInfoDurationMs
  property alias toastErrorDurationMs: clientStore.toastErrorDurationMs
  property bool _diffCommandTouched: false
  readonly property var activeChats: SessionState.getActiveChats(root.snapshot)
  readonly property bool hasDiffCommand: SessionState.hasConfiguredDiffCommand(root.userSettings)

  CompanionClientStore {
    id: clientStore
    pluginSourceDir: root.pluginSourceDir
    settingsPath: root.settingsPath
    snapshot: root.snapshot
    activeChats: root.activeChats
    hasDiffCommand: root.hasDiffCommand
    detached: root.detached
    cliJsonOverride: function(tag, args, onDone) { return root.runCliJson(tag, args, onDone) }
    dispatchCliOverride: function(actionArgs) { root.dispatchCli(actionArgs) }
    isOverlayOpenFn: function() { return root.surfaceOverlayOpen }
    buildSettingsUpdatesFn: function() {
      var updates = {
        avatarPack: root.selectedAvatarId,
        detached: root.detached,
        soundEnabled: root.soundEnabled,
        soundsEnabled: root.soundsEnabled,
        reducedMotion: root.reducedMotion,
        terminalCommand: root.terminalCommand,
        editorCommand: root.editorCommand,
        fileManagerCommand: root.fileManagerCommand,
        petX: root.petX,
        petY: root.petY,
        petScreenName: root.petScreen && root.petScreen.name ? root.petScreen.name : "",
        sessionGroupMode: root.sessionGroupMode,
        sessionSortMode: root.sessionSortMode
      }
      if (root._diffCommandTouched || root.diffCommand !== "") {
        updates.diffCommand = root.diffCommand
      }
      return updates
    }
    onSnapshotReloadRequested: snapshotView.reload()
    onSettingsLoaded: function(conf) { root.applyLoadedSettings(conf) }
    onSubjectSelected: function(subjectId) { root.selectSubject(subjectId) }
    onUserPacksHotReloadRequested: root.checkUserPacksHotReload(false)
  }

  // Avatar pack inventory & live hot-reload registry
  property alias availablePacks: avatarRegistry.availablePacks
  property alias selectedAvatarId: avatarRegistry.selectedAvatarId
  property alias activeAvatarManifest: avatarRegistry.activeAvatarManifest
  property int _lastSnapshotRunningCount: 0

  CompanionAvatarRegistry {
    id: avatarRegistry
    userAvatarsDir: root.userAvatarsDir
    pluginSourceDir: root.pluginSourceDir
    runCliJsonFn: root.runCliJson
    onSettingsSaveNeeded: function(immediate) {
      if (immediate) {
        root.performSaveSettings()
      } else {
        root.saveSettings()
      }
    }
  }

  // Dual surface & user settings state (Docked bar mode vs Detached desktop pet mode)
  readonly property var externalToolKeys: ["terminalCommand", "editorCommand", "fileManagerCommand", "diffCommand"]
  property bool detached: false
  property bool contextMenuOpen: false
  // soundEnabled: Attention Sound Chime UI toggle (Issue #65).
  // soundsEnabled: Opt-in avatar pack sound effects setting (Issue #70 / #73).
  property bool soundEnabled: false
  property bool soundsEnabled: false
  property bool reducedMotion: false
  property string terminalCommand: ""
  property string editorCommand: ""
  property string fileManagerCommand: ""
  property string diffCommand: ""
  property var detectedDeveloperTools: ({})
  property bool detectedDeveloperToolsLoaded: false
  property bool _detectToolsInFlight: false
  property int petX: -1
  property int petY: -1
  property var petScreen: root.screen || (root.bar ? root.bar.screen : null) || (Quickshell.screens && Quickshell.screens.length > 0 ? Quickshell.screens[0] : null)
  readonly property alias petWindowItem: petLoader.item
  readonly property alias barButtonRef: button
  readonly property alias barAvatarRef: barAvatar
  readonly property alias barBadgeRef: barBadge
  readonly property alias dockedQuickMenuRef: dockedQuickMenu

  onContextMenuOpenChanged: {
    if (!contextMenuOpen) {
      dockedQuickMenu.avatarSubmenuOpen = false
    }
  }

  readonly property string uiFont: bar ? bar.fontFamily : Commons.Style.font.family
  readonly property alias tooltipText: button.tooltipText

  readonly property int unreadCount: {
    if (!root.snapshot || !root.snapshot.aggregate || !root.snapshot.aggregate.counts) return 0
    var c = root.snapshot.aggregate.counts
    return (c.attention || 0) + (c.unreadOutcome || 0)
  }

  // ----------------------------------------------------------- IPC Routing
  ShellIpc {
    id: companionIpc
    target: "tomigarchy.companion"

    function open(): void { root.openSurfaceOverlay() }
    function close(): void {
      root.closeContextMenus()
      if (root.detached && petLoader.item) {
        petLoader.item.overlayOpen = false
      }
      root.close()
    }
    function show(): void { open() }
    function hide(): void { close() }
    function toggle(): void {
      root.closeContextMenus()
      if (root.detached && petLoader.item) {
        petLoader.item.overlayOpen = !petLoader.item.overlayOpen
      } else {
        root.toggle()
      }
    }
    function openNewChat(): void { root.openNewChat() }
    function focusBubbleChoices(): string {
      return root.focusBubbleChoices() ? "ok" : "none"
    }
    function hotkey(): string {
      return root.handleGlobalHotkey()
    }
    function detach(): void { root.detach() }
    function dock(): void { root.dock() }
    function toggleDetached(): void { root.toggleDetached() }
    function selectAvatar(id: string): void { root.selectAvatarPack(id) }
    function acknowledge(subjectId: string): void { root.acknowledgeSubject(subjectId) }
    function prompt(subjectId: string, text: string): void { root.promptSubject(subjectId, text) }
    function promptWithMode(subjectId: string, text: string, deliveryMode: string): void { root.promptSubject(subjectId, text, deliveryMode) }
    function stop(subjectId: string): void { root.stopSubject(subjectId) }
    function settle(subjectId: string): void { root.settleSubject(subjectId) }
    function unsettle(subjectId: string): void { root.unsettleSubject(subjectId) }
    function resume(subjectId: string, prompt: string): void { root.resumeSubject(subjectId, prompt) }
    function approve(subjectId: string, requestId: string, turnId: string, decision: string): void { root.approveSubject(subjectId, requestId, turnId, decision) }
    function answer(subjectId: string, requestId: string, turnId: string, text: string): void { root.answerSubject(subjectId, requestId, turnId, text) }
    function startThread(workspace: string, prompt: string): void { root.startThread(workspace, prompt) }
    // Preserve the original IPC arities; instance-aware calls have explicit names.
    function configureProvider(setupMode: string): void { root.configureProvider(setupMode, "", "") }
    function authLogin(): void { root.authLogin("", "") }
    function authLogout(): void { root.authLogout("", "") }
    function configureProviderInstance(setupMode: string, instanceId: string, providerId: string): void { root.configureProvider(setupMode, instanceId, providerId) }
    function authLoginInstance(instanceId: string, providerId: string): void { root.authLogin(instanceId, providerId) }
    function authLogoutInstance(instanceId: string, providerId: string): void { root.authLogout(instanceId, providerId) }
    function setProviderEnabled(instanceId: string, providerId: string, enabled: string): void {
      root.setProviderEnabled(instanceId, providerId, enabled === "true" || enabled === "1")
    }
    function openArtifact(subjectId: string, path: string): void { root.openArtifact(subjectId, path) }
    function openDiff(subjectId: string): void { root.openDiff(subjectId) }
    function fork(subjectId: string, instanceId: string, providerId: string): void { root.forkSubject(subjectId, instanceId, providerId) }
    function handoff(subjectId: string, text: string, instanceId: string, providerId: string, model: string, thinking: string): void {
      root.handoffSubject(subjectId, text, { instanceId: instanceId, providerId: providerId, model: model, thinking: thinking })
    }
  }

  // ------------------------------------------------------- State Ingestion
  FileView {
    id: snapshotView
    path: root.snapshotPath
    watchChanges: true
    printErrors: false
    onFileChanged: reload()
    onLoaded: root.parseSnapshot(text())
    onLoadFailed: root.handleSnapshotMissing()
  }

  Timer {
    id: snapshotPollTimer
    interval: 3000
    running: true
    repeat: true
    onTriggered: {
      snapshotView.reload()
      clientStore.reloadSettings()
      root.probeDesktopDnd()
      root.checkUserPacksHotReload(false)
    }
  }

  function playAvatarStateSound(stateKey, exactOnly) {
    return notificationRouter.playAvatarStateSound(stateKey, exactOnly)
  }

  function probeDesktopDnd() {
    notificationRouter.probeDesktopDnd()
  }

  function isDoNotDisturbActive() {
    return notificationRouter.isDoNotDisturbActive()
  }

  function closeContextMenus() {
    root.contextMenuOpen = false
    if (petLoader.item) {
      petLoader.item.contextMenuOpen = false
    }
  }

  function openSurfaceOverlay() {
    root.closeContextMenus()
    if (root.detached && petLoader.item) {
      if (typeof petLoader.item.focusOverlay === "function") {
        petLoader.item.focusOverlay()
      } else {
        petLoader.item.overlayOpen = true
      }
      if (typeof petLoader.item.primeKeyboardFocus === "function") {
        petLoader.item.primeKeyboardFocus()
      }
    } else if (root.detached && !root.isPrimaryNotificationOwner && Commons.IpcRegistry && typeof Commons.IpcRegistry.call === "function") {
      Commons.IpcRegistry.call("tomigarchy.companion", "open", [])
    } else {
      root.open()
    }
  }

  function closeSurfaceOverlay() {
    if (root.detached && petLoader.item) {
      petLoader.item.overlayOpen = false
    }
    if (root.opened) {
      root.close()
    }
  }

  readonly property bool surfaceOverlayOpen: (root.detached && petLoader.item)
    ? Boolean(petLoader.item.overlayOpen)
    : Boolean(root.opened)

  onSurfaceOverlayOpenChanged: {
    if (root.surfaceOverlayOpen) {
      clientStore.autoAcknowledgeIfViewingSelectedChat()
    }
  }

  function activeTrayContent() {
    if (root.detached && petLoader.item && petLoader.item.trayContentRef) {
      return petLoader.item.trayContentRef
    }
    if (panel && panel.loadedContent && panel.loadedContent.trayContentRef) {
      return panel.loadedContent.trayContentRef
    }
    return null
  }

  function isInNewChatMenu() {
    if (root.activeTab !== "chats" || root.selectedChatId !== "") return false
    return Boolean(root.newSessionOpen)
  }

  function clearPendingFocus() { notificationRouter.clearPendingFocus() }
  function requestCardFocus(intent, requestId) { notificationRouter.requestCardFocus(intent, requestId) }
  function clearBubbleChoicesFocus() { notificationRouter.clearBubbleChoicesFocus() }
  function setFocusedBubble(bubbleKey, choiceIndex) { return notificationRouter.setFocusedBubble(bubbleKey, choiceIndex) }
  function stepFocusedBubbleChoice(delta, bubbleKey) { return notificationRouter.stepFocusedBubbleChoice(delta, bubbleKey) }
  function focusBubbleChoices() { return notificationRouter.focusBubbleChoices("") }
  function handleGlobalHotkey() { return notificationRouter.handleGlobalHotkey() }
  function pruneExpiredBubbles() { notificationRouter.pruneExpiredBubbles() }
  function dismissSpeechBubble(bubbleKey) { notificationRouter.dismissSpeechBubble(bubbleKey) }
  function openUnresolvedChat(subjectId, requestId, bubbleKey) { notificationRouter.openUnresolvedChat(subjectId, requestId, bubbleKey) }
  function openChatFromBubble(subjectId, bubbleKey) { notificationRouter.openChatFromBubble(subjectId, bubbleKey) }

  function openChatsMenuFromBubbleOverflow() {
    root.goBackToMenu()
    root.activeTab = "chats"
    root.openSurfaceOverlay()
  }

  function handleSnapshotMissing() {
    root.snapshot = {
      schemaVersion: 1,
      revision: 0,
      generatedAt: new Date().toISOString(),
      engine: { mode: "managed-headless", connected: false, diagnostic: "Tomigarchy daemon offline" },
      aggregate: {
        priority: "idle",
        freshness: "stale",
        hasStaleSubjects: true,
        hasUnknownSubjects: false,
        counts: { total: 0, attention: 0, failed: 0, unreadOutcome: 0, running: 0, idle: 0, stale: 0, unknown: 0 }
      },
      subjects: []
    }
    root.companionState = "stale"
    root.companionActivityHint = ""
    root.companionSummary = "Offline · Stale"
  }

  function parseSnapshot(rawText) {
    var data = SessionState.safeJsonParse(rawText, null)
    if (!data || typeof data !== "object" || data.schemaVersion !== 1) {
      handleSnapshotMissing()
      return
    }
    var prevRevision = root.snapshot && typeof root.snapshot.revision === "number" ? root.snapshot.revision : -1
    var nextRunningCount = (data.aggregate && data.aggregate.counts && typeof data.aggregate.counts.running === "number")
      ? data.aggregate.counts.running
      : 0
    var turnSettled = data.revision !== prevRevision && nextRunningCount < root._lastSnapshotRunningCount
    root._lastSnapshotRunningCount = nextRunningCount
    root.companionActivityHint = AvatarLoader.resolveActivityHint(data)
    root.companionState = SessionState.resolveCompanionState(data)
    root.companionSummary = SessionState.statusSummary(data)
    root.snapshot = data
    if (root.selectedChatId !== "" && data.revision !== prevRevision) {
      refreshOpenChatHistory()
    }
    if (turnSettled) {
      root.checkUserPacksHotReload(false)
    }
  }

  // -------------------------------------------------- Settings Hydration
  function applyLoadedSettings(conf) {
    root._diffCommandTouched = false
    var configuredPack = conf && typeof conf.avatarPack === "string"
      ? AvatarLoader.normalizeAvatarPackId(conf.avatarPack)
      : ""
    if (configuredPack && configuredPack !== root.selectedAvatarId && !clientStore.settingsSaveInFlight) {
      root.selectedAvatarId = configuredPack
      root.refreshActiveAvatar()
    }
    if (conf && typeof conf.detached === "boolean" && conf.detached !== root.detached) {
      root.detached = conf.detached
    }
    if (conf && typeof conf.petX === "number") {
      root.petX = conf.petX
    }
    if (conf && typeof conf.petY === "number") {
      root.petY = conf.petY
    }
    if (conf && conf.petScreenName && Quickshell.screens) {
      for (var s = 0; s < Quickshell.screens.length; s++) {
        if (Quickshell.screens[s].name === conf.petScreenName) {
          root.petScreen = Quickshell.screens[s]
          break
        }
      }
    }
    if (conf && typeof conf.soundEnabled === "boolean") {
      root.soundEnabled = conf.soundEnabled
    }
    if (conf && typeof conf.soundsEnabled === "boolean") {
      root.soundsEnabled = conf.soundsEnabled
    }
    if (conf && typeof conf.reducedMotion === "boolean") {
      root.reducedMotion = conf.reducedMotion
    }
    if (conf && typeof conf.sessionGroupMode === "string") {
      root.sessionGroupMode = ChatHelpers.normalizeGroupMode(conf.sessionGroupMode)
    }
    if (conf && typeof conf.sessionSortMode === "string") {
      root.sessionSortMode = ChatHelpers.normalizeSortMode(conf.sessionSortMode)
    }
    for (var k = 0; k < root.externalToolKeys.length; k++) {
      var keyName = root.externalToolKeys[k]
      root[keyName] = (conf && typeof conf[keyName] === "string") ? conf[keyName] : ""
    }
  }

  function selectTab(tabName) { clientStore.selectTab(tabName) }
  function selectSubject(subjectId) { clientStore.selectSubject(subjectId) }
  function clearSelectedSubject() { clientStore.clearSelectedSubject() }
  function setSessionGroupMode(mode) { clientStore.setSessionGroupMode(mode) }
  function setSessionSortMode(mode) { clientStore.setSessionSortMode(mode) }
  function openNewSession() { clientStore.openNewSession() }
  function closeNewSession() { clientStore.closeNewSession() }
  function saveNewSessionDraft(draftObj, immediate) { clientStore.saveNewSessionDraft(draftObj, immediate) }
  function discardNewSessionDraft() { clientStore.discardNewSessionDraft() }
  function isFavouriteModel(instanceId, modelSlug) { return clientStore.isFavouriteModel(instanceId, modelSlug) }
  function toggleFavouriteModel(instanceId, modelSlug) { clientStore.toggleFavouriteModel(instanceId, modelSlug) }
  function getDefaultThinkingForModel(instanceId, modelSlug) { return clientStore.getDefaultThinkingForModel(instanceId, modelSlug) }
  function setDefaultThinkingForModel(instanceId, modelSlug, thinkingId) { clientStore.setDefaultThinkingForModel(instanceId, modelSlug, thinkingId) }
  function requestWorkspaceEdit(workspaceId) { clientStore.requestWorkspaceEdit(workspaceId) }
  function clearPendingWorkspaceEdit() { clientStore.clearPendingWorkspaceEdit() }
  function notifyWorkspacesChanged() { clientStore.notifyWorkspacesChanged() }
  function openWorkspaceSettings(workspaceId) {
    clientStore.requestWorkspaceEdit(workspaceId || "")
    root.openSettingsTab()
  }
  function saveSettings() { clientStore.saveSettings() }
  function performSaveSettings() { clientStore.performSaveSettings() }

  function openSettingsTab() {
    root.closeContextMenus()
    root.activeTab = "settings"
    if (root.detached) {
      root.dock()
    }
    root.open()
  }

  function openNewChat() {
    root.closeContextMenus()
    if (root.detached && !root.isPrimaryNotificationOwner && Commons.IpcRegistry && typeof Commons.IpcRegistry.call === "function") {
      Commons.IpcRegistry.call("tomigarchy.companion", "openNewChat", [])
      return
    }
    root.openNewSession()
    root.requestCardFocus("new_chat", "")
    root.openSurfaceOverlay()
  }

  function setSoundEnabled(enabled) {
    root.soundEnabled = !!enabled
    saveSettings()
  }

  function setToolOverride(key, value) {
    if (root.externalToolKeys.indexOf(key) === -1) return
    var trimmed = String(value || "").trim()
    root[key] = trimmed
    var patch = {}
    patch[key] = trimmed
    root.userSettings = SessionState.mergeSettingsPayload(root.userSettings, patch)
    if (key === "diffCommand") {
      root._diffCommandTouched = true
    }
    saveSettings()
  }

  function refreshDetectedDeveloperTools() {
    if (root._detectToolsInFlight) return
    root._detectToolsInFlight = true
    var ok = root.runCliJson("detect-tools", ["detect-tools"], function(code, parsed) {
      root._detectToolsInFlight = false
      if (code === 0 && parsed && parsed.ok === true && parsed.categories && typeof parsed.categories === "object") {
        root.detectedDeveloperTools = parsed.categories
        root.detectedDeveloperToolsLoaded = true
      }
    })
    if (!ok) {
      root._detectToolsInFlight = false
    }
  }

  function selectAvatarPack(packId) { avatarRegistry.selectAvatarPack(packId) }
  function refreshActiveAvatar() { avatarRegistry.refreshActiveAvatar() }
  function deleteAvatarPack(packId) { return avatarRegistry.deleteAvatarPack(packId) }
  function addPack(manifest, isBundled) { avatarRegistry.addPack(manifest, isBundled) }
  function checkUserPacksHotReload(forceRescan) { avatarRegistry.checkUserPacksHotReload(forceRescan) }
  function scanUserPacks() { avatarRegistry.scanUserPacks() }

  function updatePetPosition(x, y) {
    root.petX = Math.round(x)
    root.petY = Math.round(y)
    saveSettings()
  }

  function cyclePetScreen() {
    if (!Quickshell.screens || Quickshell.screens.length <= 1) return
    var curIdx = 0
    for (var i = 0; i < Quickshell.screens.length; i++) {
      if (root.petScreen && root.petScreen.name === Quickshell.screens[i].name) {
        curIdx = i
        break
      }
    }
    var nextIdx = (curIdx + 1) % Quickshell.screens.length
    root.petScreen = Quickshell.screens[nextIdx]
    saveSettings()
  }

  function detach() {
    root.closeContextMenus()
    root.detached = true
    root.activeTab = "chats"
    if (root.opened) root.close()
    saveSettings()
  }

  function dock() {
    root.closeContextMenus()
    root.detached = false
    if (petLoader.item) {
      petLoader.item.overlayOpen = false
    }
    saveSettings()
  }

  function toggleDetached() {
    if (root.detached) {
      dock()
    } else {
      detach()
    }
  }

  // ------------------------------------- Workspace Shortcut Runner & Client Forwarding
  property var localShortcutSpawnHook: null

  CompanionShortcutRunner {
    id: shortcutRunner
    terminalCommand: root.terminalCommand
    editorCommand: root.editorCommand
    fileManagerCommand: root.fileManagerCommand
    diffCommand: (root.diffCommand && root.diffCommand.trim() !== "")
      ? root.diffCommand.trim()
      : (root.userSettings && root.userSettings.diffCommand ? root.userSettings.diffCommand : "")
    hasDiffCommand: root.hasDiffCommand
    spawnHook: root.localShortcutSpawnHook
    queryWorkspaceDir: function(subjectId, onResolved) {
      root.runCliJson("workspace", ["workspace", subjectId], function(code, parsed) {
        if (code === 0 && parsed && parsed.ok === true && typeof parsed.workspaceDir === "string") {
          onResolved(parsed.workspaceDir, "")
        } else {
          var errMsg = parsed && parsed.error ? clientStore.formatUiError(parsed.error, "Workspace directory unavailable") : "Workspace directory unavailable"
          onResolved("", errMsg)
        }
      })
    }
    onLaunchSucceeded: function(msg) { root.showToast(msg, "success", "auto") }
    onLaunchFailed: function(msg) { root.showToast(msg, "error", "auto") }
  }

  function executeWorkspaceShortcut(subject, actionId) { shortcutRunner.execute(subject, actionId) }
  function runCliJson(tag, args, onDone) { return clientStore.executeRunCliJson(tag, args, onDone) }
  function dispatchCli(actionArgs) { clientStore.executeDispatchCli(actionArgs) }
  function dispatchAction(options) { return clientStore.dispatchAction(options) }
  function getPendingAction(subjectId, actionKey) { return clientStore.getPendingAction(subjectId, actionKey) }
  function isActionPending(subjectId, actionKey) { return clientStore.isActionPending(subjectId, actionKey) }
  function getInlineError(subjectId, scopeKey) { return clientStore.getInlineError(subjectId, scopeKey) }
  function setInlineError(subjectId, scopeKey, message) { clientStore.setInlineError(subjectId, scopeKey, message) }
  function clearInlineError(subjectId, scopeKey) { clientStore.clearInlineError(subjectId, scopeKey) }
  function showToast(message, kind, surface) { clientStore.showToast(message, kind, surface) }
  function dismissToast() { clientStore.dismissToast() }
  function getDraft(subjectId) { return clientStore.getDraft(subjectId) }
  function setDraft(subjectId, text) { clientStore.setDraft(subjectId, text) }
  function clearDraft(subjectId) { clientStore.clearDraft(subjectId) }
  function getHistoryState(subjectId) { return clientStore.getHistoryState(subjectId) }
  function openChat(subjectId) { clientStore.openChat(subjectId) }
  function goBackToMenu() { clientStore.goBackToMenu() }
  function cycleActiveChat(delta) { return clientStore.cycleActiveChat(delta) }
  function fetchChatHistory(subjectId, cursor, appendOlder) { clientStore.fetchChatHistory(subjectId, cursor, appendOlder) }
  function loadOlderTurns(subjectId) { clientStore.loadOlderTurns(subjectId) }
  function refreshOpenChatHistory() { clientStore.refreshOpenChatHistory() }
  function toggleDetail(target) { clientStore.toggleDetail(target) }
  function fetchDetail(target) { clientStore.fetchDetail(target) }
  function openArtifact(subjectId, relativePath) { clientStore.openArtifact(subjectId, relativePath) }
  function openDiff(subjectId) { clientStore.openDiff(subjectId) }
  function forkSubject(subjectId, targetInstanceId, targetProviderId) { clientStore.forkSubject(subjectId, targetInstanceId, targetProviderId) }
  function handoffSubject(subjectId, promptText, target, onResult) {
    clientStore.handoffSubject(subjectId, promptText, target, onResult)
  }
  function promoteSubject(subjectId, name, destinationDir, onResult) {
    clientStore.promoteSubject(subjectId, name, destinationDir, onResult)
  }
  function dismissRemediation(subjectId, requestId) { clientStore.dismissRemediation(subjectId, requestId) }
  function snoozeSubject(subjectId, mode, draft, onResult) { clientStore.snoozeSubject(subjectId, mode, draft, onResult) }
  function updateSnoozeDraft(subjectId, draft, onResult) { clientStore.updateSnoozeDraft(subjectId, draft, onResult) }
  function cancelSnooze(subjectId, onResult) { clientStore.cancelSnooze(subjectId, onResult) }
  function loadSnoozeDraft(subjectId, snoozeId, onResult) { clientStore.loadSnoozeDraft(subjectId, snoozeId, onResult) }
  function markSnoozeDelivered(subjectId, snoozeId, onResult) { clientStore.markSnoozeDelivered(subjectId, snoozeId, onResult) }
  function acknowledgeSubject(subjectId) { clientStore.acknowledgeSubject(subjectId) }
  function promptSubject(subjectId, text, deliveryMode, onResult) { clientStore.promptSubject(subjectId, text, deliveryMode, onResult) }
  function stopSubject(subjectId) { clientStore.stopSubject(subjectId) }
  function settleSubject(subjectId, onResult) { clientStore.settleSubject(subjectId, onResult) }
  function unsettleSubject(subjectId, onResult) { clientStore.unsettleSubject(subjectId, onResult) }
  function restoreSubject(subject, prompt, onResult) { clientStore.restoreSubject(subject, prompt, onResult) }
  function resumeSubject(subjectId, prompt, onResult) { clientStore.resumeSubject(subjectId, prompt, onResult) }
  function approveSubject(subjectId, requestId, turnId, decision, onResult) { clientStore.approveSubject(subjectId, requestId, turnId, decision, onResult) }
  function answerSubject(subjectId, requestId, turnId, answer, questionId, onResult) { clientStore.answerSubject(subjectId, requestId, turnId, answer, questionId, onResult) }
  function startThread(workspace, prompt) { clientStore.startThread(workspace, prompt) }
  function startNewChat(options, onResult) { return clientStore.startNewChat(options, onResult) }
  function generateAvatarPack(options, onResult) { clientStore.generateAvatarPack(options, onResult) }
  function loadNewChatContext(query) { clientStore.loadNewChatContext(query) }
  function searchHistoricalChats(query) { clientStore.searchHistoricalChats(query) }
  function configureProvider(setupMode, instanceId, providerId) { clientStore.configureProvider(setupMode, instanceId, providerId) }
  function setScratchCleanup(retention, deleteNonEmpty, onResult) { clientStore.setScratchCleanup(retention, deleteNonEmpty, onResult) }
  function authLogin(instanceId, providerId) { clientStore.authLogin(instanceId, providerId) }
  function authLogout(instanceId, providerId) { clientStore.authLogout(instanceId, providerId) }
  function setProviderEnabled(instanceId, providerId, enabled, onResult) {
    return clientStore.setProviderEnabled(instanceId, providerId, enabled, onResult)
  }

  Component.onCompleted: {
    scanUserPacks()
    clientStore.reloadSettings()
    snapshotView.reload()
    probeDesktopDnd()
  }

  // ---------------------------------------------------- Bar Widget Surface
  WidgetButton {
    id: button
    objectName: "dockedBarButton"
    anchors.fill: parent
    bar: root.bar
    labelVisible: false
    readonly property int slotSize: Math.max(
      Commons.Style.bar.iconSlot,
      barAvatar.targetSize + Commons.Style.space(6)
    )
    fixedWidth: vertical ? -1 : slotSize
    fixedHeight: vertical ? slotSize : -1
    tooltipText: (root.detached ? "Detached Tomigarchy · " : "Docked Tomigarchy · ") + root.companionSummary
    hasVisualContent: true

    property bool barPressFlash: false

    Timer {
      id: barPressFlashTimer
      interval: 80
      repeat: false
      onTriggered: button.barPressFlash = false
    }

    HoverHandler {
      id: barHoverHandler
    }

    Rectangle {
      id: barTactileCue
      objectName: "dockedBarTactileCue"
      anchors.fill: parent
      anchors.margins: Commons.Style.space(2)
      radius: Commons.Style.cornerRadius > 0 ? Commons.Style.cornerRadius : Commons.Style.space(4)
      color: button.barPressFlash
        ? Commons.Util.alpha(Commons.Color.accent, 0.24)
        : (barHoverHandler.hovered
          ? Commons.Util.alpha(Commons.Color.foreground, 0.1)
          : Commons.Util.alpha(Commons.Color.foreground, 0.0))
      border.width: (barHoverHandler.hovered || button.barPressFlash) ? 1 : 0
      border.color: button.barPressFlash
        ? Commons.Util.alpha(Commons.Color.accent, 0.55)
        : Commons.Util.alpha(Commons.Color.foreground, 0.18)

      Behavior on color {
        ColorAnimation { duration: 100 }
      }
      Behavior on border.color {
        ColorAnimation { duration: 100 }
      }
    }

    onPressed: function(b) {
      button.barPressFlash = true
      barPressFlashTimer.restart()
      if (b === Qt.RightButton) {
        if (root.opened) root.close()
        if (petLoader.item) {
          petLoader.item.overlayOpen = false
          petLoader.item.contextMenuOpen = false
        }
        root.contextMenuOpen = !root.contextMenuOpen
        return
      }
      if (b === Qt.LeftButton) {
        root.contextMenuOpen = false
        if (root.detached) {
          root.openSurfaceOverlay()
        } else {
          root.toggle()
        }
      }
    }

    CompanionAvatar {
      id: barAvatar
      objectName: "dockedBarAvatar"
      anchors.centerIn: parent
      manifest: root.activeAvatarManifest
      stateName: root.companionState
      activityHint: root.companionActivityHint
      reducedMotion: root.reducedMotion
      targetSize: Math.max(1, Math.min(button.barSize, button.vertical ? Commons.Style.space(24) : Commons.Style.space(26)))
      opacity: root.detached ? 0.35 : 1.0
      scale: button.barPressFlash ? 0.94 : 1.0
      Behavior on scale {
        NumberAnimation { duration: 70; easing.type: Easing.OutQuad }
      }
      onStateSoundTriggered: function(stateKey, exactOnly) {
        root.playAvatarStateSound(stateKey, exactOnly)
      }
    }

    // Badge showing unread count or detached status
    CompanionBadge {
      id: barBadge
      objectName: "dockedBarBadge"
      anchors.top: parent.top
      anchors.right: parent.right
      anchors.topMargin: Commons.Style.space(2)
      anchors.rightMargin: Commons.Style.space(2)
      count: root.unreadCount
      stateName: root.companionState
      fontFamily: root.uiFont
      dotOnly: root.unreadCount === 0 && root.detached
    }
  }

  // ---------------------------------------------------- Activity Tray Popup
  KeyboardPanel {
    id: panel
    yielding: !!loadedContent?.trayContentRef?.pickerOpen
    // A tiled native chooser may overlap the card itself.
    WlrLayershell.layer: yielding ? WlrLayer.Bottom : WlrLayer.Overlay
    anchorItem: button
    owner: root
    bar: root.bar
    open: root.opened && !root.detached
    focusTarget: panel.loadedContent
    contentWidth: panel.fittedContentWidth(Commons.Style.space(440))
    contentHeight: panel.fittedContentHeight(Math.min(Commons.Style.space(560), panel.loadedContentHeight > 0 ? panel.loadedContentHeight : Commons.Style.space(320)))

    content: Rectangle {
      id: traySurface
      readonly property alias trayContentRef: trayContent
      focus: true
      color: Commons.Color.popups ? Commons.Color.popups.background : Commons.Color.background
      radius: Commons.Style.cornerRadius
      border.width: 1
      border.color: Commons.Color.popups ? Commons.Color.popups.border : Commons.Util.alpha(Commons.Color.foreground, 0.12)
      implicitHeight: trayContent.implicitHeight + Commons.Style.space(24)

      onActiveFocusChanged: {
        if (activeFocus) trayContent.applyPendingFocus()
      }

      Component.onCompleted: {
        if (panel.open) trayContent.applyPendingFocus()
      }

      CompanionTrayContent {
        id: trayContent
        anchors.fill: parent
        anchors.margins: Commons.Style.space(12)
        focus: true
        controller: root
        onCloseRequested: root.close()
      }
    }
  }

  // --------------------------------------------- Docked Quick Context Menu
  QtObject {
    id: contextMenuOwner
    function close() { root.contextMenuOpen = false }
  }

  PopupCard {
    id: dockedContextMenuPopup
    anchorItem: button
    owner: contextMenuOwner
    bar: root.bar
    open: root.contextMenuOpen
    padding: Commons.Style.space(6)
    contentWidth: dockedContextMenuPopup.fittedContentWidth(Commons.Style.space(236))
    contentHeight: dockedContextMenuPopup.fittedContentHeight(dockedQuickMenu.implicitHeight)

    CompanionQuickContextMenu {
      id: dockedQuickMenu
      width: parent.width
      controller: root
      detached: root.detached
      screenCount: Quickshell.screens ? Quickshell.screens.length : 0
      uiFont: root.uiFont
      onCloseRequested: root.contextMenuOpen = false
    }
  }

  // ----------------------------------------- Detached Desktop Pet Window
  Loader {
    id: petLoader
    active: root.detached && root.isPrimaryNotificationOwner
    sourceComponent: CompanionPetWindow {
      controller: root
    }
  }
}
