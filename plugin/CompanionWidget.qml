import QtQuick
import QtQuick.Controls
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import qs.Ui
import qs.Commons as Commons
import qs.Commons
import "AvatarLoader.js" as Helpers
import "PetPhysics.js" as Physics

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
    isOverlayOpenFn: function() { return root.isSurfaceOverlayOpen() }
    isInNewChatMenuFn: function() { return root.isInNewChatMenu() }
    onCompletedTurnAnimationTriggered: function(subjectId) {
      root.completedTurnAnimationTriggered(subjectId)
    }
    onOpenChatRequested: function(subjectId, requestId) {
      if (subjectId) {
        root.activeTab = "chats"
        root.openChat(subjectId)
      }
      root.openSurfaceOverlay()
    }
    onOpenNewChatRequested: {
      root.goBackToMenu()
      root.activeTab = "chats"
      root.openSurfaceOverlay()
    }
    onCloseOverlayRequested: root.closeSurfaceOverlay()
    onOutcomesArrived: root.checkUserPacksHotReload(false)
  }

  // Asymmetric navigation & drill-down state
  property string activeTab: "chats"
  property string selectedSubjectId: ""

  // Issue #56 & #60: Strictly in-memory active chat navigation, per-chat drafts, paginated history, and inspection details
  property string selectedChatId: ""
  property var draftsBySubjectId: ({})
  property var historyBySubjectId: ({})
  property var pendingHistoryRefreshBySubject: ({})
  property var detailsByKey: ({})
  property var expandedDetailKeys: ({})
  property var userSettings: ({})
  property bool _diffCommandTouched: false
  readonly property var activeChats: Helpers.getActiveChats(root.snapshot)
  readonly property bool hasDiffCommand: Helpers.hasConfiguredDiffCommand(root.userSettings)

  // Issue #61: Strictly in-memory New chat launch defaults & historical search results
  property var lastLaunchConfig: null
  property string scratchWorkspaceDir: ""
  property var historicalSearchResults: []
  property bool historicalSearchLoading: false
  property string historicalSearchError: ""
  property string historicalSearchQuery: ""
  property int _historicalRequestSeq: 0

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
        settingsSaveDebounceTimer.stop()
        root.performSaveSettings()
      } else {
        root.saveSettings()
      }
    }
  }

  // Dual surface & user settings state (Docked bar mode vs Detached desktop pet mode)
  readonly property var externalToolKeys: ["terminalCommand", "editorCommand", "fileManagerCommand", "diffCommand"]
  property bool detached: false
  property bool petLocked: false
  property bool newThreadDrawerOpen: false
  property bool contextMenuOpen: false
  // soundEnabled: Attention Sound Chime UI toggle (Issue #65).
  // soundsEnabled: Opt-in avatar pack sound effects setting (Issue #70 / #73).
  property bool soundEnabled: false
  property bool soundsEnabled: false
  property bool reducedMotion: false
  property string petPhysicsMode: "free"
  property string petPerchedEdge: "bottom"
  property bool petStrollEnabled: false
  property string terminalCommand: ""
  property string editorCommand: ""
  property string fileManagerCommand: ""
  property string diffCommand: ""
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
    function openArtifact(subjectId: string, path: string): void { root.openArtifact(subjectId, path) }
    function openDiff(subjectId: string): void { root.openDiff(subjectId) }
    function fork(subjectId: string, instanceId: string, providerId: string): void { root.forkSubject(subjectId, instanceId, providerId) }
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
      settingsView.reload()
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

  function isSurfaceOverlayOpen() {
    if (root.detached && petLoader.item) {
      return Boolean(petLoader.item.overlayOpen)
    }
    return Boolean(root.opened)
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
    var tray = root.activeTrayContent()
    return Boolean(tray && tray.newThreadDrawerOpen)
  }

  function clearPendingFocus() { notificationRouter.clearPendingFocus() }
  function requestCardFocus(intent, requestId) { notificationRouter.requestCardFocus(intent, requestId) }
  function clearBubbleChoicesFocus() { notificationRouter.clearBubbleChoicesFocus() }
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
    var data = Helpers.safeJsonParse(rawText, null)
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
    root.companionActivityHint = Helpers.resolveActivityHint(data)
    root.companionState = Helpers.resolveCompanionState(data)
    root.companionSummary = Helpers.statusSummary(data)
    root.snapshot = data
    if (root.selectedChatId !== "" && data.revision !== prevRevision) {
      refreshOpenChatHistory()
    }
    if (turnSettled) {
      root.checkUserPacksHotReload(false)
    }
  }

  // ---------------------------------------------------- Avatar Pack Loader
  FileView {
    id: settingsView
    path: root.settingsPath
    watchChanges: true
    printErrors: false
    onFileChanged: reload()
    onLoadFailed: {
      root.userSettings = ({})
    }
    onLoaded: {
      if (settingsSaveDebounceTimer.running || root._settingsSaveSeq > root._settingsSavedSeq) {
        return
      }
      var conf = Helpers.safeJsonParse(text(), {})
      root.userSettings = (conf && typeof conf === "object" && !Array.isArray(conf)) ? conf : ({})
      root._diffCommandTouched = false
      var configuredPack = conf && typeof conf.avatarPack === "string"
        ? Helpers.normalizeAvatarPackId(conf.avatarPack)
        : ""
      if (configuredPack && configuredPack !== root.selectedAvatarId && !settingsSaveDebounceTimer.running) {
        root.selectedAvatarId = configuredPack
        root.refreshActiveAvatar()
      }
      if (conf && typeof conf.detached === "boolean" && conf.detached !== root.detached) {
        root.detached = conf.detached
      }
      if (conf && typeof conf.petLocked === "boolean") {
        root.petLocked = conf.petLocked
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
      if (conf && Physics.isValidPetPhysicsMode(conf.petPhysicsMode)) {
        root.petPhysicsMode = conf.petPhysicsMode
      }
      if (conf && Physics.isValidPetPerchedEdge(conf.petPerchedEdge)) {
        root.petPerchedEdge = conf.petPerchedEdge
      }
      if (conf && typeof conf.petStrollEnabled === "boolean") {
        root.petStrollEnabled = conf.petStrollEnabled
      }
      for (var k = 0; k < root.externalToolKeys.length; k++) {
        var keyName = root.externalToolKeys[k]
        root[keyName] = (conf && typeof conf[keyName] === "string") ? conf[keyName] : ""
      }
    }
  }

  function selectTab(tabName) {
    root.activeTab = Helpers.resolveEffectiveTab(root.detached, tabName)
  }

  function selectSubject(subjectId) {
    root.selectedSubjectId = subjectId || ""
    root.openChat(root.selectedSubjectId)
    if (root.selectedSubjectId !== "") {
      root.activeTab = "chats"
    }
  }

  function clearSelectedSubject() {
    root.selectedSubjectId = ""
    root.goBackToMenu()
  }

  function openSettingsTab() {
    root.closeContextMenus()
    root.activeTab = "settings"
    if (root.detached) {
      root.dock()
    }
    root.open()
  }

  function setNewThreadDrawerOpen(open) {
    root.newThreadDrawerOpen = !!open
  }

  function openNewChat() {
    root.closeContextMenus()
    if (root.detached && !root.isPrimaryNotificationOwner && Commons.IpcRegistry && typeof Commons.IpcRegistry.call === "function") {
      Commons.IpcRegistry.call("tomigarchy.companion", "openNewChat", [])
      return
    }
    root.activeTab = "chats"
    root.clearSelectedSubject()
    root.newThreadDrawerOpen = true
    root.openSurfaceOverlay()
  }

  function setPetLocked(locked) {
    root.petLocked = !!locked
    saveSettings()
  }

  function togglePetLocked() {
    setPetLocked(!root.petLocked)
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
    root.userSettings = Helpers.mergeSettingsPayload(root.userSettings, patch)
    if (key === "diffCommand") {
      root._diffCommandTouched = true
    }
    saveSettings()
  }

  function selectAvatarPack(packId) { avatarRegistry.selectAvatarPack(packId) }
  function refreshActiveAvatar() { avatarRegistry.refreshActiveAvatar() }
  function deleteAvatarPack(packId) { return avatarRegistry.deleteAvatarPack(packId) }
  function addPack(manifest, isBundled) { avatarRegistry.addPack(manifest, isBundled) }
  function checkUserPacksHotReload(forceRescan) { avatarRegistry.checkUserPacksHotReload(forceRescan) }
  function scanUserPacks() { avatarRegistry.scanUserPacks() }

  property int _settingsSaveSeq: 0
  property int _settingsSavedSeq: 0

  Timer {
    id: settingsSaveDebounceTimer
    interval: 80
    repeat: false
    onTriggered: root.performSaveSettings()
  }

  function saveSettings() {
    root._settingsSaveSeq += 1
    settingsSaveDebounceTimer.restart()
  }

  function performSaveSettings() {
    settingsSaveDebounceTimer.stop()
    var saveSeq = root._settingsSaveSeq
    // Enforce 0700 dir and 0600 file permissions matching ADR-0004 while preserving user keys on disk (e.g. diffCommand arrays)
    var updates = {
      avatarPack: root.selectedAvatarId,
      detached: root.detached,
      petLocked: root.petLocked,
      soundEnabled: root.soundEnabled,
      soundsEnabled: root.soundsEnabled,
      reducedMotion: root.reducedMotion,
      petPhysicsMode: Physics.normalizePetPhysicsMode(root.petPhysicsMode),
      petPerchedEdge: Physics.normalizePetPerchedEdge(root.petPerchedEdge),
      petStrollEnabled: root.petStrollEnabled,
      terminalCommand: root.terminalCommand,
      editorCommand: root.editorCommand,
      fileManagerCommand: root.fileManagerCommand,
      petX: root.petX,
      petY: root.petY,
      petScreenName: root.petScreen && root.petScreen.name ? root.petScreen.name : ""
    }
    if (root._diffCommandTouched || root.diffCommand !== "") {
      updates.diffCommand = root.diffCommand
    }
    var merged = Helpers.mergeSettingsPayload(root.userSettings, updates)
    root.userSettings = merged
    var updatesPayload = JSON.stringify(updates)
    var fallbackPayload = JSON.stringify(merged)
    var proc = Qt.createQmlObject('import Quickshell.Io; Process {}', root)
    var script = 'mkdir -m 700 -p "$(dirname "$0")" 2>/dev/null && chmod 700 "$(dirname "$0")" 2>/dev/null && ' +
      'if command -v node >/dev/null 2>&1; then ' +
      'node -e \'const fs=require("node:fs");const p=process.argv[1],u=JSON.parse(process.argv[2]);let c={};try{const d=JSON.parse(fs.readFileSync(p,"utf8"));if(d&&typeof d==="object"&&!Array.isArray(d))c=d;}catch{}const m=Object.assign({},c,u);const t=p+"."+process.pid+".tmp";fs.writeFileSync(t,JSON.stringify(m)+"\\n",{mode:0o600});fs.renameSync(t,p);\' "$0" "$1"; ' +
      'else (umask 077 && printf \'%s\\n\' "$2" > "$0"); fi'
    proc.command = ["bash", "-c", script, root.settingsPath, updatesPayload, fallbackPayload]
    proc.onExited.connect(function(code) {
      proc.destroy()
      if (saveSeq > root._settingsSavedSeq) {
        root._settingsSavedSeq = saveSeq
      }
      if (!settingsSaveDebounceTimer.running && root._settingsSaveSeq <= root._settingsSavedSeq) {
        settingsView.reload()
      }
    })
    proc.running = true
  }

  function updatePetPosition(x, y, perchedEdge) {
    root.petX = Math.round(x)
    root.petY = Math.round(y)
    if (Physics.isValidPetPerchedEdge(perchedEdge)) {
      root.petPerchedEdge = perchedEdge
    }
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

  // ------------------------------------------------- Command Dispatcher & History
  readonly property string cliRunnerScript: 'PLUGIN_DIR="$1"; shift; ' +
    'if command -v tomigarchy >/dev/null 2>&1; then tomigarchy companion "$@"; ' +
    'elif [[ -x "$HOME/.local/bin/tomigarchy" ]]; then "$HOME/.local/bin/tomigarchy" companion "$@"; ' +
    'elif [[ -x "$PLUGIN_DIR/../bin/tomigarchy" ]]; then "$PLUGIN_DIR/../bin/tomigarchy" companion "$@"; ' +
    'elif [[ -x "$PLUGIN_DIR/bin/tomigarchy" ]]; then "$PLUGIN_DIR/bin/tomigarchy" companion "$@"; ' +
    'elif command -v tomigarchy-companion >/dev/null 2>&1; then tomigarchy-companion "$@"; ' +
    'elif [[ -x "$HOME/.local/bin/tomigarchy-companion" ]]; then "$HOME/.local/bin/tomigarchy-companion" "$@"; ' +
    'elif [[ -x "$PLUGIN_DIR/../bin/tomigarchy-companion" ]]; then "$PLUGIN_DIR/../bin/tomigarchy-companion" "$@"; ' +
    'elif [[ -x "$PLUGIN_DIR/bin/tomigarchy-companion" ]]; then "$PLUGIN_DIR/bin/tomigarchy-companion" "$@"; fi'

  function cloneObj(src) {
    var out = {}
    if (src && typeof src === "object") {
      var keys = Object.keys(src)
      for (var i = 0; i < keys.length; i++) {
        out[keys[i]] = src[keys[i]]
      }
    }
    return out
  }

  function getDraft(subjectId) {
    if (!subjectId || !root.draftsBySubjectId) return ""
    var val = root.draftsBySubjectId[subjectId]
    return typeof val === "string" ? val : ""
  }

  function setDraft(subjectId, text) {
    if (!subjectId) return
    root.draftsBySubjectId = Helpers.withUpdatedDraft(root.draftsBySubjectId, subjectId, text)
  }

  function clearDraft(subjectId) {
    setDraft(subjectId, "")
  }

  function getHistoryState(subjectId) {
    if (!subjectId || !root.historyBySubjectId || !root.historyBySubjectId[subjectId]) {
      return { entries: [], nextCursor: null, hasMore: false, olderLoaded: false, loading: false, loadingOlder: false, error: "" }
    }
    return root.historyBySubjectId[subjectId]
  }

  function openChat(subjectId) {
    var id = subjectId ? String(subjectId) : ""
    root.selectedChatId = id
    root.selectedSubjectId = id
    settingsView.reload()
    if (id !== "") {
      fetchChatHistory(id, "", false)
    }
  }

  function goBackToMenu() {
    root.selectedChatId = ""
    root.selectedSubjectId = ""
  }

  function cycleActiveChat(delta) {
    var nextId = Helpers.nextWrappedChatId(root.activeChats || [], root.selectedChatId, delta)
    if (!nextId) return ""
    openChat(nextId)
    return nextId
  }

  function fetchChatHistory(subjectId, cursor, appendOlder) {
    if (!subjectId) return
    var curMap = cloneObj(root.historyBySubjectId)
    var existing = curMap[subjectId] || { entries: [], nextCursor: null, hasMore: false, olderLoaded: false, loading: false, loadingOlder: false, error: "" }
    if (existing.loading || existing.loadingOlder) {
      if (!appendOlder) {
        var queued = cloneObj(root.pendingHistoryRefreshBySubject)
        queued[subjectId] = true
        root.pendingHistoryRefreshBySubject = queued
      }
      return
    }

    curMap[subjectId] = {
      entries: existing.entries || [],
      nextCursor: existing.nextCursor !== undefined ? existing.nextCursor : null,
      hasMore: Boolean(existing.hasMore),
      olderLoaded: Boolean(existing.olderLoaded),
      loading: !appendOlder,
      loadingOlder: Boolean(appendOlder),
      error: ""
    }
    root.historyBySubjectId = curMap

    var args = ["history", subjectId]
    if (cursor && String(cursor).trim() !== "") {
      args.push("--cursor=" + String(cursor).trim())
    }

    var proc = Qt.createQmlObject('import Quickshell.Io; Process {}', root)
    var collector = Qt.createQmlObject('import Quickshell.Io; StdioCollector { waitForEnd: true }', proc)
    proc.stdout = collector
    proc.command = ["bash", "-c", root.cliRunnerScript, "history", root.pluginSourceDir].concat(args)
    proc.onExited.connect(function(code) {
      var parsed = code === 0 && collector.text ? Helpers.safeJsonParse(collector.text, null) : null
      var nextMap = cloneObj(root.historyBySubjectId)
      var prevState = nextMap[subjectId] || { entries: [], nextCursor: null, hasMore: false, olderLoaded: false, loading: false, loadingOlder: false, error: "" }
      if (parsed && parsed.ok === true && parsed.history && Array.isArray(parsed.history.entries)) {
        var prevEntries = prevState.entries || []
        var olderWasLoaded = Boolean(appendOlder || prevState.olderLoaded)
        var merged = Helpers.mergeHistoryEntries(
          prevEntries,
          parsed.history.entries,
          Boolean(appendOlder),
          Boolean(prevState.olderLoaded)
        )
        var keepOlderPagination = !appendOlder && prevState.olderLoaded && prevEntries.length > 0 && merged.length > parsed.history.entries.length
        nextMap[subjectId] = {
          entries: merged,
          nextCursor: keepOlderPagination ? prevState.nextCursor : (parsed.history.nextCursor || null),
          hasMore: keepOlderPagination ? Boolean(prevState.hasMore) : Boolean(parsed.history.hasMore),
          olderLoaded: olderWasLoaded,
          loading: false,
          loadingOlder: false,
          error: ""
        }
      } else {
        var errMsg = parsed && parsed.error ? String(parsed.error) : (code !== 0 ? "Failed to load chat history" : "Unavailable")
        nextMap[subjectId] = {
          entries: prevState.entries || [],
          nextCursor: prevState.nextCursor !== undefined ? prevState.nextCursor : null,
          hasMore: Boolean(prevState.hasMore),
          olderLoaded: Boolean(prevState.olderLoaded),
          loading: false,
          loadingOlder: false,
          error: errMsg
        }
      }
      root.historyBySubjectId = nextMap
      proc.destroy()

      if (root.pendingHistoryRefreshBySubject && root.pendingHistoryRefreshBySubject[subjectId]) {
        var nextPending = cloneObj(root.pendingHistoryRefreshBySubject)
        delete nextPending[subjectId]
        root.pendingHistoryRefreshBySubject = nextPending
        if (root.selectedChatId === subjectId) {
          fetchChatHistory(subjectId, "", false)
        }
      }
    })
    proc.running = true
  }

  function loadOlderTurns(subjectId) {
    if (!subjectId) return
    var state = getHistoryState(subjectId)
    if (!state.hasMore || !state.nextCursor || state.loadingOlder) return
    fetchChatHistory(subjectId, state.nextCursor, true)
  }

  function refreshOpenChatHistory() {
    if (!root.selectedChatId) return
    fetchChatHistory(root.selectedChatId, "", false)
  }

  function toggleDetail(target) {
    if (!target || !target.subjectId) return
    var key = Helpers.detailCacheKey(target)
    var nextExpanded = Helpers.withToggledKey(root.expandedDetailKeys, key)
    root.expandedDetailKeys = nextExpanded
    if (nextExpanded[key] === true) {
      fetchDetail(target)
    }
  }

  function fetchDetail(target) {
    if (!target || !target.subjectId) return
    var key = Helpers.detailCacheKey(target)
    var curMap = cloneObj(root.detailsByKey)
    var existing = curMap[key] || { loading: false, error: "", detail: null }
    if (existing.loading) return

    curMap[key] = {
      loading: true,
      error: "",
      detail: existing.detail || null
    }
    root.detailsByKey = curMap

    var args = ["detail", String(target.subjectId)]
    if (target.itemId && String(target.itemId).trim() !== "") {
      args.push("--item-id=" + String(target.itemId).trim())
    }
    if (target.requestId && String(target.requestId).trim() !== "") {
      args.push("--request-id=" + String(target.requestId).trim())
    }
    if (target.turnId && String(target.turnId).trim() !== "") {
      args.push("--turn-id=" + String(target.turnId).trim())
    }

    var proc = Qt.createQmlObject('import Quickshell.Io; Process {}', root)
    var collector = Qt.createQmlObject('import Quickshell.Io; StdioCollector { waitForEnd: true }', proc)
    proc.stdout = collector
    proc.command = ["bash", "-c", root.cliRunnerScript, "detail", root.pluginSourceDir].concat(args)
    proc.onExited.connect(function(code) {
      var parsed = code === 0 && collector.text ? Helpers.safeJsonParse(collector.text, null) : null
      var nextMap = cloneObj(root.detailsByKey)
      var prev = nextMap[key] || { loading: false, error: "", detail: null }
      if (parsed && parsed.ok === true && parsed.detail && typeof parsed.detail === "object") {
        nextMap[key] = {
          loading: false,
          error: "",
          detail: parsed.detail
        }
      } else {
        var errMsg = parsed && parsed.error ? String(parsed.error) : "Failed to load details"
        nextMap[key] = {
          loading: false,
          error: errMsg,
          detail: prev.detail || null
        }
      }
      root.detailsByKey = nextMap
      proc.destroy()
    })
    proc.running = true
  }

  function openArtifact(subjectId, relativePath) {
    if (!subjectId || !Helpers.isSafeRelativePath(relativePath)) return
    dispatchCli(["open-artifact", subjectId, relativePath])
  }

  // Daemon-backed open-diff (used by IPC, detail header button, and inline diff blocks)
  function openDiff(subjectId) {
    if (!subjectId || !root.hasDiffCommand) return
    dispatchCli(["open-diff", subjectId])
  }

  function forkSubject(subjectId, targetInstanceId, targetProviderId) {
    if (!subjectId) return
    var args = ["fork", String(subjectId)]
    if (targetInstanceId && String(targetInstanceId).trim() !== "") {
      args.push("--instance=" + String(targetInstanceId).trim())
    }
    if (targetProviderId && String(targetProviderId).trim() !== "") {
      args.push("--provider=" + String(targetProviderId).trim())
    }
    dispatchCli(args)
  }

  function dismissRemediation(subjectId, requestId) {
    if (!subjectId) return
    var args = ["dismiss-remediation", String(subjectId)]
    if (requestId && String(requestId).trim() !== "") {
      args.push("--request-id=" + String(requestId).trim())
    }
    dispatchCli(args)
  }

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
          onResolved(parsed.workspaceDir)
        }
      })
    }
  }

  function executeWorkspaceShortcut(subject, actionId) {
    shortcutRunner.execute(subject, actionId)
  }

  function dispatchCli(actionArgs) {
    var proc = Qt.createQmlObject('import Quickshell.Io; Process {}', root)
    proc.command = ["bash", "-c", root.cliRunnerScript, "dispatch", root.pluginSourceDir].concat(actionArgs)
    proc.onExited.connect(function(code) {
      proc.destroy()
      snapshotView.reload()
    })
    proc.running = true
  }

  function acknowledgeSubject(subjectId) {
    if (!subjectId) return
    dispatchCli(["acknowledge", subjectId])
  }

  function promptSubject(subjectId, text, deliveryMode) {
    if (!subjectId || !text) return
    clearDraft(subjectId)
    var args = ["prompt", subjectId, text]
    if (deliveryMode === "queue") {
      args.push("--queue")
    } else if (deliveryMode === "steer") {
      args.push("--steer")
    }
    dispatchCli(args)
  }

  function stopSubject(subjectId) {
    if (!subjectId) return
    dispatchCli(["stop", subjectId])
  }

  function runCliJson(tag, args, onDone) {
    var proc = Qt.createQmlObject('import Quickshell.Io; Process {}', root)
    var collector = Qt.createQmlObject('import Quickshell.Io; StdioCollector { waitForEnd: true }', proc)
    proc.stdout = collector
    proc.command = ["bash", "-c", root.cliRunnerScript, tag, root.pluginSourceDir].concat(args)
    proc.onExited.connect(function(code) {
      var parsed = code === 0 && collector.text ? Helpers.safeJsonParse(collector.text, null) : null
      proc.destroy()
      onDone(code, parsed)
    })
    proc.running = true
  }

  function formatUiError(rawError, fallback) {
    var text = rawError !== undefined && rawError !== null ? String(rawError).trim() : ""
    if (text === "") return fallback
    return text
      .replace(/\bThreads\b/g, "Chats")
      .replace(/\bthreads\b/g, "chats")
      .replace(/\bThread\b/g, "Chat")
      .replace(/\bthread\b/g, "chat")
  }

  function dispatchCliWithResult(tag, args, fallbackError, onResult) {
    if (typeof onResult !== "function") {
      dispatchCli(args)
      return
    }
    runCliJson(tag, args, function(code, parsed) {
      var ok = Boolean(code === 0 && parsed && parsed.ok === true)
      var errMsg = ok
        ? ""
        : formatUiError(parsed && parsed.error ? parsed.error : "", fallbackError)
      snapshotView.reload()
      onResult(ok, errMsg)
    })
  }

  function resumeSubject(subjectId, prompt, onResult) {
    if (!subjectId) return
    if (prompt) clearDraft(subjectId)
    var args = ["resume", subjectId]
    if (prompt) args.push(prompt)
    dispatchCliWithResult("resume", args, "Could not resume chat", onResult)
  }

  function approveSubject(subjectId, requestId, turnId, decision) {
    if (!subjectId || !requestId) {
      console.warn("[CompanionWidget] approveSubject missing required argument:", subjectId, requestId)
      return
    }
    dispatchCli(["approve", subjectId, requestId, turnId || "", decision || "accept"])
  }

  function answerSubject(subjectId, requestId, turnId, answer, questionId) {
    if (!subjectId || !requestId || !answer) {
      console.warn("[CompanionWidget] answerSubject missing required argument:", subjectId, requestId, answer)
      return
    }
    var args = ["answer", subjectId, requestId, turnId || "", answer]
    if (questionId) {
      args.push("--question-id=" + questionId)
    }
    dispatchCli(args)
  }

  function startThread(workspace, prompt) {
    var args = ["start"]
    if (workspace && workspace.trim() !== "") {
      args.push("--workspace=" + workspace.trim())
    }
    if (prompt && prompt.trim() !== "") {
      args.push("--prompt=" + prompt.trim())
    }
    dispatchCli(args)
  }

  function startNewChat(options, onResult) {
    var opts = options && typeof options === "object" ? options : {}
    var mode = opts.mode ? String(opts.mode).trim() : ""
    var prompt = opts.prompt ? String(opts.prompt).trim() : ""
    var args = ["start"]

    if (mode === "blank") {
      args.push("--blank")
      if (prompt !== "") {
        args.push("--prompt=" + prompt)
      }
    } else {
      if (mode === "same-as-last") {
        args.push("--same-as-last")
      }
      var workspace = opts.workspace ? String(opts.workspace).trim() : ""
      var providerId = opts.providerId ? String(opts.providerId).trim() : ""
      var providerInstanceId = opts.providerInstanceId ? String(opts.providerInstanceId).trim() : ""
      var model = opts.model ? String(opts.model).trim() : ""

      if (workspace !== "") {
        args.push("--workspace=" + workspace)
      }
      if (providerId !== "") {
        args.push("--provider=" + providerId)
      }
      if (providerInstanceId !== "") {
        args.push("--instance=" + providerInstanceId)
      }
      if (model !== "") {
        args.push("--model=" + model)
      }
      if (prompt !== "") {
        args.push("--prompt=" + prompt)
      }
    }

    dispatchCliWithResult("start", args, "Could not start chat", onResult)
  }

  function generateAvatarPack(options, onResult) {
    var opts = options && typeof options === "object" ? options : {}
    var prompt = opts.prompt ? String(opts.prompt).trim() : ""
    if (prompt === "") {
      if (typeof onResult === "function") {
        onResult(false, "Describe your Tomigarchy character before generating.")
      }
      return
    }
    var args = ["avatars", "generate", "--prompt=" + prompt]
    if (opts.displayName && String(opts.displayName).trim() !== "") {
      args.push("--name=" + String(opts.displayName).trim())
    }
    if (opts.preset && String(opts.preset).trim() !== "") {
      args.push("--preset=" + String(opts.preset).trim())
    }
    if (opts.artStyle && String(opts.artStyle).trim() !== "") {
      args.push("--art-style=" + String(opts.artStyle).trim())
    }
    if (opts.frameWidth !== undefined && opts.frameWidth !== null && Number(opts.frameWidth) > 0) {
      args.push("--frame-width=" + String(opts.frameWidth))
    }
    if (opts.frameHeight !== undefined && opts.frameHeight !== null && Number(opts.frameHeight) > 0) {
      args.push("--frame-height=" + String(opts.frameHeight))
    }
    if (opts.fps !== undefined && opts.fps !== null && Number(opts.fps) > 0) {
      args.push("--fps=" + String(opts.fps))
    }
    if (opts.rowSet && String(opts.rowSet).trim() !== "") {
      args.push("--row-set=" + String(opts.rowSet).trim())
    }
    if (opts.seedFromOmarchyTheme === true) {
      args.push("--seed-theme")
      if (opts.themePalette && typeof opts.themePalette === "object") {
        args.push("--theme-palette=" + JSON.stringify(opts.themePalette))
      }
    }

    runCliJson("avatar-generate", args, function(code, parsed) {
      var ok = Boolean(code === 0 && parsed && parsed.ok === true && parsed.result)
      if (!ok) {
        var errMsg = formatUiError(
          parsed && parsed.error ? parsed.error : "",
          "Could not start Tomigarchy Builder chat"
        )
        if (typeof onResult === "function") {
          onResult(false, errMsg)
        }
        return
      }
      var res = parsed.result
      var subjectId = typeof res.subjectId === "string" ? res.subjectId.trim() : ""
      if (!subjectId && res.subjectKey && typeof res.subjectKey === "object") {
        var k = res.subjectKey
        if (k.environmentId && k.kind && k.providerId && k.providerInstanceId && k.nativeId) {
          subjectId = k.environmentId + ":" + k.kind + ":" + k.providerId + ":" + k.providerInstanceId + ":" + k.nativeId
        }
      }
      snapshotView.reload()
      if (subjectId !== "") {
        root.selectSubject(subjectId)
      }
      root.checkUserPacksHotReload(false)
      if (typeof onResult === "function") {
        onResult(true, "")
      }
    })
  }

  function runHistoricalQuery(subcmd, query, onSuccess, fallbackError) {
    var q = typeof query === "string" ? query.trim() : ""
    root.historicalSearchQuery = q
    root.historicalSearchLoading = true
    root.historicalSearchError = ""
    root._historicalRequestSeq += 1
    var seq = root._historicalRequestSeq

    var args = [subcmd]
    if (q !== "") {
      args.push("--query=" + q)
    }

    runCliJson(subcmd, args, function(code, parsed) {
      if (seq === root._historicalRequestSeq) {
        if (parsed && parsed.ok === true && onSuccess(parsed)) {
          root.historicalSearchError = ""
        } else {
          root.historicalSearchError = formatUiError(
            parsed && parsed.error ? parsed.error : "",
            code !== 0 ? fallbackError : "Unavailable"
          )
        }
        root.historicalSearchLoading = false
      }
    })
  }

  function loadNewChatContext(query) {
    runHistoricalQuery(
      "new-thread-context",
      query,
      function(parsed) {
        if (!parsed.context) return false
        root.lastLaunchConfig = Helpers.normalizeLastLaunchConfig(parsed.context.lastLaunch)
        root.scratchWorkspaceDir = typeof parsed.context.scratchWorkspaceDir === "string"
          ? parsed.context.scratchWorkspaceDir
          : ""
        root.historicalSearchResults = Array.isArray(parsed.context.historicalThreads)
          ? parsed.context.historicalThreads
          : []
        return true
      },
      "Could not load launch options"
    )
  }

  function searchHistoricalChats(query) {
    runHistoricalQuery(
      "historical",
      query,
      function(parsed) {
        if (!parsed.historical || !Array.isArray(parsed.historical.threads)) return false
        root.historicalSearchResults = parsed.historical.threads
        return true
      },
      "Search failed"
    )
  }

  function dispatchProviderAuth(subArgs, instanceId, providerId) {
    var args = ["auth"].concat(subArgs)
    if (instanceId && String(instanceId).trim() !== "") {
      args.push("--instance-id=" + String(instanceId).trim())
    }
    if (providerId && String(providerId).trim() !== "") {
      args.push("--provider-id=" + String(providerId).trim())
    }
    dispatchCli(args)
  }

  function configureProvider(setupMode, instanceId, providerId) {
    dispatchProviderAuth(["setup", setupMode === "managed" ? "managed" : "existing"], instanceId, providerId)
  }

  function authLogin(instanceId, providerId) {
    dispatchProviderAuth(["login"], instanceId, providerId)
  }

  function authLogout(instanceId, providerId) {
    dispatchProviderAuth(["logout"], instanceId, providerId)
  }

  Component.onCompleted: {
    scanUserPacks()
    settingsView.reload()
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

    onPressed: function(b) {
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
