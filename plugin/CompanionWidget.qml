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
  property var _knownLiveAttentionIds: []
  property var _knownUnreadOutcomeKeys: []
  property bool _hasSeenConnectedSnapshot: false
  property int chimeTriggerCount: 0
  property int packSoundCooldownMs: 5000
  readonly property bool packSoundCooldownActive: packSoundCooldownTimer.running
  property int packSoundTriggerCount: 0
  property string lastPackSoundPath: ""
  property string lastPackSoundState: ""

  // Issue #62: Speech bubbles, urgency routing, focused-monitor detection, desktop DND, and completed-turn animation hook
  property var speechBubbles: []
  readonly property var speechBubblePartition: Helpers.partitionSpeechBubbles(root.speechBubbles, Helpers.MAX_VISIBLE_SPEECH_BUBBLES)
  readonly property var visibleSpeechBubbles: root.speechBubblePartition.visible
  readonly property int overflowSpeechBubbleCount: root.speechBubblePartition.overflowCount
  property int failedBubbleDurationMs: 8000
  property int completedBubbleDurationMs: 4000
  property int _bubbleSeq: 0
  property var _dismissedBubbleKeys: ({})
  property int _unresolvedBatchSeq: 0
  property var _unresolvedArrivalSeqByKey: ({})
  property string pendingFocusIntent: ""
  property string pendingFocusRequestId: ""
  property int focusRequestSeq: 0
  property var desktopNotificationsSent: []
  property int desktopNotificationCount: 0
  property int completedAnimationTriggerCount: 0
  property string lastCompletedAnimationSubjectId: ""
  property string focusedMonitorOverride: ""
  property var dndOverride: null
  property bool _polledDesktopDnd: false
  property bool desktopDoNotDisturb: false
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
  readonly property bool hasExpiringBubbles: {
    for (var i = 0; i < root.speechBubbles.length; i++) {
      if (root.speechBubbles[i] && root.speechBubbles[i].expiresAtMs > 0) return true
    }
    return false
  }

  signal completedTurnAnimationTriggered(string subjectId)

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

  // Avatar pack inventory
  property var availablePacks: []
  property string selectedAvatarId: "starter-sentinel"
  property var activeAvatarManifest: null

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
  property string petPhysicsMode: "perch"
  property string petPerchedEdge: "bottom"
  property bool petStrollEnabled: true
  property string terminalCommand: ""
  property string editorCommand: ""
  property string fileManagerCommand: ""
  property string diffCommand: ""
  property int petX: -1
  property int petY: -1
  property var petScreen: root.screen || (root.bar ? root.bar.screen : null) || (Quickshell.screens && Quickshell.screens.length > 0 ? Quickshell.screens[0] : null)
  readonly property alias petWindowItem: petLoader.item
  readonly property alias barButtonRef: button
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
    }
  }

  Timer {
    id: bubbleExpiryTimer
    interval: 250
    running: root.hasExpiringBubbles
    repeat: true
    onTriggered: root.pruneExpiredBubbles()
  }

  Timer {
    id: packSoundCooldownTimer
    interval: Math.max(0, root.packSoundCooldownMs)
    repeat: false
  }

  function runAudioProcess(script, tag, args) {
    if (Quickshell.env("TOMIGARCHY_DISABLE_AUDIO") === "1") {
      return
    }
    var proc = Qt.createQmlObject('import Quickshell.Io; Process {}', root)
    var cmd = ["bash", "-c", script]
    if (tag) cmd.push(tag)
    if (args && args.length > 0) cmd = cmd.concat(args)
    proc.command = cmd
    proc.onExited.connect(function() {
      proc.destroy()
    })
    proc.running = true
  }

  function playAvatarStateSound(stateKey, exactOnly) {
    var decision = Helpers.shouldPlayPackSound(
      root.soundsEnabled,
      root.activeAvatarManifest,
      stateKey,
      packSoundCooldownTimer.running,
      exactOnly === true
    )
    if (!decision.play) {
      return false
    }
    if (root.packSoundCooldownMs > 0) {
      packSoundCooldownTimer.interval = root.packSoundCooldownMs
      packSoundCooldownTimer.restart()
    }
    root.packSoundTriggerCount += 1
    root.lastPackSoundPath = decision.path
    root.lastPackSoundState = stateKey
    var script = 'SOUND="$1"; ' +
      'if [[ -r "$SOUND" ]] && command -v pw-play >/dev/null 2>&1; then pw-play "$SOUND" >/dev/null 2>&1; ' +
      'elif [[ -r "$SOUND" ]] && command -v paplay >/dev/null 2>&1; then paplay "$SOUND" >/dev/null 2>&1; fi; true'
    runAudioProcess(script, "play-avatar-sound", [decision.path])
    return true
  }

  onSnapshotChanged: evaluateSnapshotNotifications(root.snapshot)

  onIsDetachedOnFocusedMonitorChanged: {
    if (root.isDetachedOnFocusedMonitor) {
      root.syncLiveAttentionBubbles(root.snapshot)
    } else if (!root.detached) {
      root.speechBubbles = []
    }
  }

  function readDirectDndState() {
    if (typeof root.dndOverride === "boolean") {
      return root.dndOverride
    }
    if (Commons.IpcRegistry && typeof Commons.IpcRegistry.call === "function") {
      var res = Commons.IpcRegistry.call("notifications", "isDnd", [])
      if (res && res.ran) {
        return String(res.output || "").trim().toLowerCase() === "on"
      }
    }
    return null
  }

  function isDoNotDisturbActive() {
    var direct = root.readDirectDndState()
    return direct !== null ? direct : root._polledDesktopDnd
  }

  function probeDesktopDnd() {
    var direct = root.readDirectDndState()
    if (direct !== null) {
      root.desktopDoNotDisturb = direct
      return
    }
    if (Quickshell.env("TOMIGARCHY_PLUGIN_SMOKE_FIXTURE") === "1") {
      return
    }
    var proc = Qt.createQmlObject('import Quickshell.Io; Process {}', root)
    var collector = Qt.createQmlObject('import Quickshell.Io; StdioCollector { waitForEnd: true }', proc)
    proc.stdout = collector
    var quietPath = root.xdgStateHome + "/omarchy/notifications/quiet.json"
    var script = 'QUIET="$1"; ' +
      'if [[ -r "$QUIET" ]] && grep -q \'"dnd"[[:space:]]*:[[:space:]]*true\' "$QUIET" 2>/dev/null; then echo "on"; exit 0; fi; ' +
      'if command -v makoctl >/dev/null 2>&1 && makoctl mode 2>/dev/null | grep -qE "^(do-not-disturb|dnd)$"; then echo "on"; exit 0; fi; ' +
      'if command -v swaync-client >/dev/null 2>&1 && [[ "$(swaync-client -D 2>/dev/null || true)" == "true" ]]; then echo "on"; exit 0; fi; ' +
      'if command -v dunstctl >/dev/null 2>&1 && [[ "$(dunstctl is-paused 2>/dev/null || true)" == "true" ]]; then echo "on"; exit 0; fi; ' +
      'echo "off"'
    proc.command = ["bash", "-c", script, "dnd-probe", quietPath]
    proc.onExited.connect(function(code) {
      if (code === 0 && collector.text) {
        var on = String(collector.text).trim().toLowerCase() === "on"
        root._polledDesktopDnd = on
        root.desktopDoNotDisturb = on
      }
      proc.destroy()
    })
    proc.running = true
  }

  function makeBubbleRecord(event, expiresAtMs, existing) {
    var seq = existing ? existing.seq : (root._bubbleSeq += 1)
    var createdAtMs = existing ? existing.createdAtMs : Date.now()
    return {
      key: event.key,
      tier: event.tier,
      subjectId: event.subjectId,
      title: event.title,
      summary: event.summary,
      requestId: event.requestId || "",
      turnId: event.turnId || "",
      questionId: event.questionId || "",
      attentionKind: event.attentionKind || "",
      choices: event.choices || [],
      seq: seq,
      createdAtMs: createdAtMs,
      expiresAtMs: expiresAtMs || 0
    }
  }

  function isBubbleDismissed(key) {
    return !!(key && root._dismissedBubbleKeys && root._dismissedBubbleKeys[key] === true)
  }

  function syncLiveAttentionBubbles(data) {
    if (!root.isPrimaryNotificationOwner || !data || !data.engine || data.engine.connected === false || !root.isDetachedOnFocusedMonitor) {
      return
    }
    var liveEvents = Helpers.collectLiveAttentionEvents(data)
    var existingByKey = {}
    var nextBubbles = []
    for (var i = 0; i < root.speechBubbles.length; i++) {
      var b = root.speechBubbles[i]
      if (!b) continue
      existingByKey[b.key] = b
      if (b.tier !== "attention") {
        nextBubbles.push(b)
      }
    }
    for (var j = 0; j < liveEvents.length; j++) {
      var ev = liveEvents[j]
      if (root.isBubbleDismissed(ev.key)) continue
      nextBubbles.push(root.makeBubbleRecord(ev, 0, existingByKey[ev.key] || null))
    }
    root.speechBubbles = Helpers.sortSpeechBubbles(nextBubbles)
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

  function clearPendingFocus() {
    root.pendingFocusIntent = ""
    root.pendingFocusRequestId = ""
  }

  function requestCardFocus(intent, requestId) {
    root.pendingFocusIntent = intent ? String(intent) : ""
    root.pendingFocusRequestId = requestId ? String(requestId) : ""
    root.focusRequestSeq += 1
  }

  function clearBubbleChoicesFocus() {
    if (root.detached && petLoader.item && typeof petLoader.item.clearAllBubbleFocus === "function") {
      petLoader.item.clearAllBubbleFocus()
    }
  }

  function focusBubbleChoices() {
    if (root.detached && petLoader.item && typeof petLoader.item.focusFirstBubbleChoice === "function") {
      return petLoader.item.focusFirstBubbleChoice()
    }
    return false
  }

  function trackUnresolvedArrivalSeq(data) {
    var updated = Helpers.updateUnresolvedArrivalSeq(
      root._unresolvedArrivalSeqByKey,
      root._unresolvedBatchSeq,
      data,
      root.speechBubbles
    )
    root._unresolvedArrivalSeqByKey = updated.seqByKey
    root._unresolvedBatchSeq = updated.batchSeq
  }

  function handleGlobalHotkey() {
    var focusedBubble = (root.detached && petLoader.item && typeof petLoader.item.getFocusedBubbleInfo === "function")
      ? petLoader.item.getFocusedBubbleInfo()
      : null
    var unresolvedItems = Helpers.collectUnresolvedItems(
      root.snapshot,
      root._unresolvedArrivalSeqByKey,
      root.speechBubbles
    )
    var decision = Helpers.resolveGlobalHotkeyAction({
      detachedOnFocusedMonitor: root.isDetachedOnFocusedMonitor,
      overlayOpen: root.isSurfaceOverlayOpen(),
      visibleBubbles: root.visibleSpeechBubbles,
      focusedBubble: focusedBubble,
      unresolvedItems: unresolvedItems,
      inNewChatMenu: root.isInNewChatMenu()
    })

    if (decision.action === "focus_bubble") {
      if (root.detached && petLoader.item && typeof petLoader.item.focusBubbleChoiceByKey === "function" &&
          petLoader.item.focusBubbleChoiceByKey(decision.bubbleKey)) {
        return "focus_bubble"
      }
      decision = {
        action: "open_unresolved",
        subjectId: decision.subjectId,
        requestId: decision.requestId,
        bubbleKey: decision.bubbleKey
      }
    }

    if (decision.action === "open_unresolved" && decision.subjectId) {
      root.openUnresolvedChat(decision.subjectId, decision.requestId || "", decision.bubbleKey)
      return "open_unresolved"
    }

    if (decision.action === "close_card") {
      root.closeSurfaceOverlay()
      return "close_card"
    }

    root.clearBubbleChoicesFocus()
    root.goBackToMenu()
    root.activeTab = "chats"
    root.requestCardFocus("new_chat", "")
    root.openSurfaceOverlay()
    return "open_new_chat"
  }

  function pruneExpiredBubbles() {
    var now = Date.now()
    var kept = []
    var changed = false
    for (var i = 0; i < root.speechBubbles.length; i++) {
      var b = root.speechBubbles[i]
      if (!b) {
        changed = true
        continue
      }
      if (b.expiresAtMs > 0 && now >= b.expiresAtMs) {
        changed = true
      } else {
        kept.push(b)
      }
    }
    if (changed) {
      root.speechBubbles = Helpers.sortSpeechBubbles(kept)
    }
  }

  function dismissSpeechBubble(bubbleKey) {
    if (!bubbleKey) return
    var nextDismissed = cloneObj(root._dismissedBubbleKeys)
    nextDismissed[String(bubbleKey)] = true
    root._dismissedBubbleKeys = nextDismissed
    var kept = []
    for (var i = 0; i < root.speechBubbles.length; i++) {
      if (root.speechBubbles[i] && root.speechBubbles[i].key !== bubbleKey) {
        kept.push(root.speechBubbles[i])
      }
    }
    root.speechBubbles = Helpers.sortSpeechBubbles(kept)
  }

  function findSpeechBubble(bubbleKey) {
    if (!bubbleKey) return null
    for (var i = 0; i < root.speechBubbles.length; i++) {
      var b = root.speechBubbles[i]
      if (b && b.key === bubbleKey) return b
    }
    return null
  }

  function bubbleRequestId(bubbleKey) {
    var b = root.findSpeechBubble(bubbleKey)
    return b && b.requestId ? String(b.requestId) : ""
  }

  function dismissNonAttentionBubble(bubbleKey) {
    var b = root.findSpeechBubble(bubbleKey)
    if (b && b.tier !== "attention") {
      root.dismissSpeechBubble(bubbleKey)
    }
  }

  function openUnresolvedChat(subjectId, requestId, bubbleKey) {
    root.dismissNonAttentionBubble(bubbleKey)
    root.clearBubbleChoicesFocus()
    if (subjectId) {
      root.activeTab = "chats"
      root.openChat(subjectId)
      root.requestCardFocus("chat_response", requestId || "")
    }
    root.openSurfaceOverlay()
  }

  function openChatFromBubble(subjectId, bubbleKey) {
    root.openUnresolvedChat(subjectId, root.bubbleRequestId(bubbleKey), bubbleKey)
  }

  function openChatsMenuFromBubbleOverflow() {
    root.goBackToMenu()
    root.activeTab = "chats"
    root.openSurfaceOverlay()
  }

  function triggerCompletedTurnAnimation(subjectId) {
    root.completedAnimationTriggerCount += 1
    root.lastCompletedAnimationSubjectId = subjectId ? String(subjectId) : ""
    root.completedTurnAnimationTriggered(root.lastCompletedAnimationSubjectId)
  }

  function sendDesktopNotification(tier, event) {
    var payload = Helpers.formatDesktopNotification(tier, event)
    root.desktopNotificationCount += 1
    var nextLog = root.desktopNotificationsSent.slice()
    nextLog.push({
      tier: tier,
      subjectId: event && event.subjectId ? String(event.subjectId) : "",
      title: payload.title,
      body: payload.body,
      urgency: payload.urgency
    })
    root.desktopNotificationsSent = nextLog
    if (Quickshell.env("TOMIGARCHY_DISABLE_NOTIFICATIONS") === "1" || Quickshell.env("TOMIGARCHY_PLUGIN_SMOKE_FIXTURE") === "1") {
      return
    }
    var proc = Qt.createQmlObject('import Quickshell.Io; Process {}', root)
    proc.command = [
      "notify-send",
      "-a", "Tomigarchy",
      "-u", payload.urgency,
      "--",
      payload.title,
      payload.body
    ]
    proc.onExited.connect(function() {
      proc.destroy()
    })
    proc.running = true
  }

  function evaluateSnapshotNotifications(data) {
    if (!root.isPrimaryNotificationOwner || !data || !data.engine || data.engine.connected === false) {
      return
    }
    root.trackUnresolvedArrivalSeq(data)
    var liveAttentionEvents = Helpers.collectLiveAttentionEvents(data)
    var unreadOutcomeEvents = Helpers.collectUnreadOutcomeEvents(data)

    var nextAttentionIds = []
    var liveAttentionByKey = {}
    for (var i = 0; i < liveAttentionEvents.length; i++) {
      nextAttentionIds.push(liveAttentionEvents[i].requestId)
      liveAttentionByKey[liveAttentionEvents[i].key] = liveAttentionEvents[i]
    }
    var nextOutcomeKeys = []
    var unreadOutcomeByKey = {}
    for (var j = 0; j < unreadOutcomeEvents.length; j++) {
      nextOutcomeKeys.push(unreadOutcomeEvents[j].key)
      unreadOutcomeByKey[unreadOutcomeEvents[j].key] = unreadOutcomeEvents[j]
    }

    var dnd = root.isDoNotDisturbActive()
    root.desktopDoNotDisturb = dnd
    var onFocusedDetached = root.isDetachedOnFocusedMonitor

    if (!root._hasSeenConnectedSnapshot) {
      root._hasSeenConnectedSnapshot = true
      root._knownLiveAttentionIds = nextAttentionIds
      root._knownUnreadOutcomeKeys = nextOutcomeKeys
      if (onFocusedDetached) {
        root.syncLiveAttentionBubbles(data)
      }
      return
    }

    var newAttentionIds = Helpers.findAddedKeys(root._knownLiveAttentionIds, nextAttentionIds)
    var newOutcomeKeys = Helpers.findAddedKeys(root._knownUnreadOutcomeKeys, nextOutcomeKeys)
    root._knownLiveAttentionIds = nextAttentionIds
    root._knownUnreadOutcomeKeys = nextOutcomeKeys

    var newAttentionSet = {}
    for (var a = 0; a < newAttentionIds.length; a++) newAttentionSet[newAttentionIds[a]] = true
    var newOutcomeSet = {}
    for (var o = 0; o < newOutcomeKeys.length; o++) newOutcomeSet[newOutcomeKeys[o]] = true

    if (Helpers.shouldPlayAttentionChime(root.soundEnabled, dnd, newAttentionIds.length)) {
      root.playAttentionChime()
    }

    // Reconcile existing bubbles (drop resolved attention requests, acknowledged outcomes, expired or dismissed bubbles)
    var now = Date.now()
    var nextBubblesByKey = {}
    var existingList = root.speechBubbles || []
    for (var bIdx = 0; bIdx < existingList.length; bIdx++) {
      var existing = existingList[bIdx]
      if (!existing || !existing.key) continue
      if (root.isBubbleDismissed(existing.key)) continue
      if (existing.expiresAtMs > 0 && now >= existing.expiresAtMs) continue

      if (existing.tier === "attention") {
        var liveEv = liveAttentionByKey[existing.key]
        if (!liveEv) continue
        nextBubblesByKey[existing.key] = root.makeBubbleRecord(liveEv, 0, existing)
      } else {
        if (unreadOutcomeByKey[existing.key]) {
          nextBubblesByKey[existing.key] = existing
        }
      }
    }

    // Route newly arrived attention requests
    for (var na = 0; na < liveAttentionEvents.length; na++) {
      var attnEv = liveAttentionEvents[na]
      var isNewAttn = newAttentionSet[attnEv.requestId] === true
      if (isNewAttn) {
        var attnRoute = Helpers.resolveNotificationRoute("attention", onFocusedDetached, dnd)
        if (attnRoute.showBubble && !root.isBubbleDismissed(attnEv.key)) {
          nextBubblesByKey[attnEv.key] = root.makeBubbleRecord(attnEv, 0)
        }
        if (attnRoute.sendDesktopNotification) {
          root.sendDesktopNotification("attention", attnEv)
        }
      } else if (onFocusedDetached && !nextBubblesByKey[attnEv.key] && !root.isBubbleDismissed(attnEv.key)) {
        nextBubblesByKey[attnEv.key] = root.makeBubbleRecord(attnEv, 0)
      }
    }

    // Route newly arrived failed / completed turn outcomes
    for (var no = 0; no < unreadOutcomeEvents.length; no++) {
      var outEv = unreadOutcomeEvents[no]
      if (newOutcomeSet[outEv.key] !== true) continue
      var outRoute = Helpers.resolveNotificationRoute(outEv.tier, onFocusedDetached, dnd)
      if (outRoute.triggerCompletedAnimation) {
        root.triggerCompletedTurnAnimation(outEv.subjectId)
      }
      if (outRoute.showBubble && !root.isBubbleDismissed(outEv.key)) {
        var ttl = outEv.tier === "failed" ? root.failedBubbleDurationMs : root.completedBubbleDurationMs
        nextBubblesByKey[outEv.key] = root.makeBubbleRecord(outEv, now + ttl)
      }
      if (outRoute.sendDesktopNotification) {
        root.sendDesktopNotification(outEv.tier, outEv)
      }
    }

    var finalBubbles = []
    var bKeys = Object.keys(nextBubblesByKey)
    for (var k = 0; k < bKeys.length; k++) {
      finalBubbles.push(nextBubblesByKey[bKeys[k]])
    }
    root.speechBubbles = Helpers.sortSpeechBubbles(finalBubbles)
  }

  function playAttentionChime() {
    root.chimeTriggerCount += 1
    var script = 'SOUND="/usr/share/sounds/freedesktop/stereo/bell.oga"; ' +
      'if command -v canberra-gtk-play >/dev/null 2>&1; then canberra-gtk-play -i bell >/dev/null 2>&1; ' +
      'elif [[ -r "$SOUND" ]] && command -v pw-play >/dev/null 2>&1; then pw-play "$SOUND" >/dev/null 2>&1; ' +
      'elif [[ -r "$SOUND" ]] && command -v paplay >/dev/null 2>&1; then paplay "$SOUND" >/dev/null 2>&1; fi; true'
    runAudioProcess(script, "", [])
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
    root.companionActivityHint = Helpers.resolveActivityHint(data)
    root.companionState = Helpers.resolveCompanionState(data)
    root.companionSummary = Helpers.statusSummary(data)
    root.snapshot = data
    if (root.selectedChatId !== "" && data.revision !== prevRevision) {
      refreshOpenChatHistory()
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
      if (conf && conf.avatarPack && conf.avatarPack !== root.selectedAvatarId && !settingsSaveDebounceTimer.running) {
        root.selectedAvatarId = conf.avatarPack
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

  function selectAvatarPack(packId) {
    root.selectedAvatarId = packId
    root.refreshActiveAvatar()
    saveSettings()
  }

  function refreshActiveAvatar() {
    for (var i = 0; i < availablePacks.length; i++) {
      if (availablePacks[i].manifest.id === root.selectedAvatarId) {
        root.activeAvatarManifest = availablePacks[i].manifest
        return
      }
    }
    // Prefer bundled starter-sentinel fallback before first available pack
    for (var j = 0; j < availablePacks.length; j++) {
      if (availablePacks[j].manifest.id === Helpers.DEFAULT_FALLBACK_AVATAR_ID) {
        root.activeAvatarManifest = availablePacks[j].manifest
        return
      }
    }
    if (availablePacks.length > 0) {
      root.activeAvatarManifest = availablePacks[0].manifest
    }
  }

  function deleteAvatarPack(packId) {
    if (typeof packId !== "string" || packId.trim() === "" || packId === Helpers.DEFAULT_FALLBACK_AVATAR_ID) {
      return false
    }
    var targetPack = null
    for (var i = 0; i < root.availablePacks.length; i++) {
      var entry = root.availablePacks[i]
      if (entry && entry.manifest && entry.manifest.id === packId) {
        targetPack = entry
        break
      }
    }
    if (!targetPack || targetPack.isBundled === true) {
      return false
    }

    runCliJson("delete-avatar-pack", ["avatars", "delete", packId], function(code, parsed) {
      if (code !== 0 || !parsed || parsed.deleted !== true) {
        return
      }
      var fallbackId = (typeof parsed.fallbackAvatarId === "string" && parsed.fallbackAvatarId !== "")
        ? parsed.fallbackAvatarId
        : Helpers.DEFAULT_FALLBACK_AVATAR_ID

      var nextList = []
      for (var k = 0; k < root.availablePacks.length; k++) {
        var cur = root.availablePacks[k]
        if (!cur || !cur.manifest || cur.manifest.id !== packId) {
          nextList.push(cur)
        }
      }
      root.availablePacks = nextList

      if (root.selectedAvatarId === packId) {
        root.selectedAvatarId = fallbackId
        root.refreshActiveAvatar()
        settingsSaveDebounceTimer.stop()
        performSaveSettings()
      } else {
        root.refreshActiveAvatar()
      }
    })
    return true
  }

  function loadBundledStarter() {
    var starterDir = root.pluginSourceDir + "/avatars/starter"
    loadManifestFromDir(starterDir, true)
  }

  function verifyPackSoundsAndAdd(dirPath, validated, isBundled) {
    if (!validated.sounds || Object.keys(validated.sounds).length === 0) {
      addPack(validated, isBundled)
      return
    }
    var keys = Object.keys(validated.sounds)
    var paths = []
    for (var i = 0; i < keys.length; i++) {
      paths.push(validated.sounds[keys[i]])
    }
    var proc = Qt.createQmlObject('import Quickshell.Io; Process {}', root)
    var collector = Qt.createQmlObject('import Quickshell.Io; StdioCollector { waitForEnd: true }', proc)
    proc.stdout = collector
    var script = 'BASE=$(readlink -f -- "$1" 2>/dev/null || true); shift; for f in "$@"; do ' +
      'if [[ -n "$BASE" && -f "$f" ]]; then REAL=$(readlink -f -- "$f" 2>/dev/null || true); ' +
      'case "$REAL" in "$BASE"/*) SZ=$(stat -c %s -- "$REAL" 2>/dev/null || echo 999999); ' +
      'if [[ "$SZ" -le ' + Helpers.MAX_AVATAR_SOUND_BYTES + ' ]]; then echo "1"; else echo "0"; fi ;; ' +
      '*) echo "0" ;; esac; else echo "0"; fi; done'
    proc.command = ["bash", "-c", script, "verify", dirPath].concat(paths)
    proc.onExited.connect(function(code) {
      var allValid = false
      if (code === 0 && collector.text) {
        var lines = String(collector.text).trim().split("\n")
        if (lines.length === keys.length) {
          allValid = true
          for (var j = 0; j < keys.length; j++) {
            if (!lines[j] || lines[j].trim() !== "1") {
              allValid = false
              break
            }
          }
        }
      }
      if (allValid) {
        addPack(validated, isBundled)
      }
      proc.destroy()
    })
    proc.running = true
  }

  function loadManifestFromDir(dirPath, isBundled) {
    var proc = Qt.createQmlObject('import Quickshell.Io; Process {}', root)
    var collector = Qt.createQmlObject('import Quickshell.Io; StdioCollector { waitForEnd: true }', proc)
    proc.stdout = collector
    proc.command = ["cat", dirPath + "/avatar.json"]
    proc.onExited.connect(function(code) {
      if (code === 0 && collector.text) {
        var raw = Helpers.safeJsonParse(collector.text, null)
        var validated = Helpers.validateManifest(raw, dirPath)
        if (validated) {
          verifyPackSoundsAndAdd(dirPath, validated, isBundled)
        }
      }
      proc.destroy()
    })
    proc.running = true
  }

  function addPack(manifest, isBundled) {
    var list = root.availablePacks.slice()
    var effectiveBundled = Boolean(isBundled === true || manifest.id === Helpers.DEFAULT_FALLBACK_AVATAR_ID)
    for (var i = 0; i < list.length; i++) {
      if (list[i].manifest.id === manifest.id) {
        list[i] = { manifest: manifest, isBundled: Boolean(effectiveBundled || list[i].isBundled === true) }
        root.availablePacks = list
        refreshActiveAvatar()
        return
      }
    }
    list.push({ manifest: manifest, isBundled: effectiveBundled })
    root.availablePacks = list
    refreshActiveAvatar()
  }

  Process {
    id: userPackScanner
    command: [
      "bash", "-c",
      "mkdir -m 700 -p \"$0\" 2>/dev/null; for d in \"$0\"/*/; do [[ -f \"$d/avatar.json\" ]] && printf '%s\\n' \"${d%/}\"; done; true",
      root.userAvatarsDir
    ]
    stdout: SplitParser {
      onRead: function(line) {
        var dir = String(line || "").trim()
        if (dir !== "") {
          loadManifestFromDir(dir, false)
        }
      }
    }
  }

  function scanUserPacks() {
    loadBundledStarter()
    userPackScanner.running = true
  }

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
      anchors.centerIn: parent
      manifest: root.activeAvatarManifest
      stateName: root.companionState
      activityHint: root.companionActivityHint
      reducedMotion: root.reducedMotion
      targetSize: root.bar && root.bar.vertical ? Commons.Style.space(24) : Commons.Style.space(26)
      opacity: root.detached ? 0.35 : 1.0
      onStateSoundTriggered: function(stateKey, exactOnly) {
        root.playAvatarStateSound(stateKey, exactOnly)
      }
    }

    // Badge showing unread count or detached status
    CompanionBadge {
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
