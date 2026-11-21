import QtQuick
import QtQuick.Controls
import Quickshell
import Quickshell.Io
import qs.Ui
import qs.Commons as Commons
import qs.Commons
import "AvatarLoader.js" as Loader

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
  readonly property string settingsPath: xdgConfigHome + "/tomigarchy/settings.json"

  // Resolved directory of this plugin component
  readonly property string pluginSourceDir: {
    var url = String(Qt.resolvedUrl(".")).replace(/\/$/, "")
    return url.replace(/^file:\/\//, "")
  }

  // Presentation snapshot state
  property var snapshot: null
  property string companionState: "stale"
  property string companionSummary: "Offline · Stale"
  property bool newThreadDrawerOpen: false

  // Issue #56 & #60: Strictly in-memory active chat navigation, per-chat drafts, paginated history, and inspection details
  property string selectedChatId: ""
  property var draftsBySubjectId: ({})
  property var historyBySubjectId: ({})
  property var pendingHistoryRefreshBySubject: ({})
  property var detailsByKey: ({})
  property var expandedDetailKeys: ({})
  property var userSettings: ({})
  readonly property var activeChats: Loader.getActiveChats(root.snapshot)
  readonly property bool hasDiffCommand: Loader.hasConfiguredDiffCommand(root.userSettings)

  // Avatar pack inventory
  property var availablePacks: []
  property string selectedAvatarId: "starter-sentinel"
  property var activeAvatarManifest: null

  // Dual surface state (Docked bar mode vs Detached desktop pet mode)
  property bool detached: false
  property int petX: -1
  property int petY: -1
  property var petScreen: root.screen || (root.bar ? root.bar.screen : null) || (Quickshell.screens && Quickshell.screens.length > 0 ? Quickshell.screens[0] : null)

  readonly property string uiFont: bar ? bar.fontFamily : Style.font.family
  readonly property alias tooltipText: button.tooltipText

  readonly property int unreadCount: {
    if (!root.snapshot || !root.snapshot.aggregate || !root.snapshot.aggregate.counts) return 0
    var c = root.snapshot.aggregate.counts
    return (c.attention || 0) + (c.unreadOutcome || 0)
  }

  // ----------------------------------------------------------- IPC Routing
  ShellIpc {
    target: "tomigarchy.companion"

    function open(): void {
      if (root.detached && petLoader.item) {
        petLoader.item.overlayOpen = true
      } else {
        root.open()
      }
    }
    function close(): void {
      if (root.detached && petLoader.item) {
        petLoader.item.overlayOpen = false
      }
      root.close()
    }
    function show(): void { open() }
    function hide(): void { close() }
    function toggle(): void {
      if (root.detached && petLoader.item) {
        petLoader.item.overlayOpen = !petLoader.item.overlayOpen
      } else {
        root.toggle()
      }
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
    function configureProvider(setupMode: string): void { root.configureProvider(setupMode) }
    function authLogin(): void { root.authLogin() }
    function authLogout(): void { root.authLogout() }
    function openArtifact(subjectId: string, path: string): void { root.openArtifact(subjectId, path) }
    function openDiff(subjectId: string): void { root.openDiff(subjectId) }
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
    onTriggered: snapshotView.reload()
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
    root.companionSummary = "Offline · Stale"
  }

  function parseSnapshot(rawText) {
    var data = Loader.safeJsonParse(rawText, null)
    if (!data || typeof data !== "object" || data.schemaVersion !== 1) {
      handleSnapshotMissing()
      return
    }
    var prevRevision = root.snapshot && typeof root.snapshot.revision === "number" ? root.snapshot.revision : -1
    root.snapshot = data
    root.companionState = Loader.resolveCompanionState(data)
    root.companionSummary = Loader.statusSummary(data)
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
      var conf = Loader.safeJsonParse(text(), {})
      root.userSettings = (conf && typeof conf === "object" && !Array.isArray(conf)) ? conf : ({})
      if (conf && conf.avatarPack && conf.avatarPack !== root.selectedAvatarId) {
        root.selectedAvatarId = conf.avatarPack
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
    }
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
    // Fall back to first available pack
    if (availablePacks.length > 0) {
      root.activeAvatarManifest = availablePacks[0].manifest
    }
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
      'if [[ "$SZ" -le ' + Loader.MAX_AVATAR_SOUND_BYTES + ' ]]; then echo "1"; else echo "0"; fi ;; ' +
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
        var raw = Loader.safeJsonParse(collector.text, null)
        var validated = Loader.validateManifest(raw, dirPath)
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
    for (var i = 0; i < list.length; i++) {
      if (list[i].manifest.id === manifest.id) {
        list[i] = { manifest: manifest, isBundled: isBundled }
        root.availablePacks = list
        refreshActiveAvatar()
        return
      }
    }
    list.push({ manifest: manifest, isBundled: isBundled })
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

  Timer {
    id: settingsSaveDebounceTimer
    interval: 80
    repeat: false
    onTriggered: root.performSaveSettings()
  }

  function saveSettings() {
    settingsSaveDebounceTimer.restart()
  }

  function performSaveSettings() {
    // Enforce 0700 dir and 0600 file permissions matching ADR-0004 while preserving user keys on disk (e.g. diffCommand)
    var updates = {
      avatarPack: root.selectedAvatarId,
      detached: root.detached,
      petX: root.petX,
      petY: root.petY,
      petScreenName: root.petScreen && root.petScreen.name ? root.petScreen.name : ""
    }
    var merged = Loader.mergeSettingsPayload(root.userSettings, updates)
    root.userSettings = merged
    var updatesPayload = JSON.stringify(updates)
    var fallbackPayload = JSON.stringify(merged)
    var proc = Qt.createQmlObject('import Quickshell.Io; Process {}', root)
    var script = 'mkdir -m 700 -p "$(dirname "$0")" 2>/dev/null && ' +
      'if command -v node >/dev/null 2>&1; then ' +
      'node -e \'const fs=require("node:fs");const p=process.argv[1],u=JSON.parse(process.argv[2]);let c={};try{const d=JSON.parse(fs.readFileSync(p,"utf8"));if(d&&typeof d==="object"&&!Array.isArray(d))c=d;}catch{}const m=Object.assign({},c,u);const t=p+"."+process.pid+".tmp";fs.writeFileSync(t,JSON.stringify(m)+"\\n",{mode:0o600});fs.renameSync(t,p);\' "$0" "$1"; ' +
      'else (umask 077 && printf \'%s\\n\' "$2" > "$0"); fi'
    proc.command = ["bash", "-c", script, root.settingsPath, updatesPayload, fallbackPayload]
    proc.onExited.connect(function(code) {
      proc.destroy()
    })
    proc.running = true
  }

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
    root.detached = true
    if (root.opened) root.close()
    saveSettings()
  }

  function dock() {
    root.detached = false
    if (petLoader.item) petLoader.item.overlayOpen = false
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
    root.draftsBySubjectId = Loader.withUpdatedDraft(root.draftsBySubjectId, subjectId, text)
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
    if (id !== "") {
      fetchChatHistory(id, "", false)
    }
  }

  function goBackToMenu() {
    root.selectedChatId = ""
  }

  function cycleActiveChat(delta) {
    var nextId = Loader.nextWrappedChatId(root.activeChats || [], root.selectedChatId, delta)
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
      var parsed = code === 0 && collector.text ? Loader.safeJsonParse(collector.text, null) : null
      var nextMap = cloneObj(root.historyBySubjectId)
      var prevState = nextMap[subjectId] || { entries: [], nextCursor: null, hasMore: false, olderLoaded: false, loading: false, loadingOlder: false, error: "" }
      if (parsed && parsed.ok === true && parsed.history && Array.isArray(parsed.history.entries)) {
        var prevEntries = prevState.entries || []
        var olderWasLoaded = Boolean(appendOlder || prevState.olderLoaded)
        var merged = Loader.mergeHistoryEntries(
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

  function reloadUserSettings() {
    settingsView.reload()
  }

  function isDetailExpanded(target) {
    if (!target || !target.subjectId || !root.expandedDetailKeys) return false
    var key = Loader.detailCacheKey(target)
    return root.expandedDetailKeys[key] === true
  }

  function getDetailState(target) {
    if (!target || !target.subjectId || !root.detailsByKey) {
      return { loading: false, error: "", detail: null }
    }
    var key = Loader.detailCacheKey(target)
    return root.detailsByKey[key] || { loading: false, error: "", detail: null }
  }

  function toggleDetail(target) {
    if (!target || !target.subjectId) return
    var key = Loader.detailCacheKey(target)
    var nextExpanded = cloneObj(root.expandedDetailKeys)
    if (nextExpanded[key] === true) {
      delete nextExpanded[key]
      root.expandedDetailKeys = nextExpanded
      return
    }
    nextExpanded[key] = true
    root.expandedDetailKeys = nextExpanded
    fetchDetail(target)
  }

  function fetchDetail(target) {
    if (!target || !target.subjectId) return
    var key = Loader.detailCacheKey(target)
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
      var parsed = code === 0 && collector.text ? Loader.safeJsonParse(collector.text, null) : null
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
    if (!subjectId || !Loader.isSafeRelativePath(relativePath)) return
    dispatchCli(["open-artifact", subjectId, relativePath])
  }

  function openDiff(subjectId) {
    if (!subjectId || !root.hasDiffCommand) return
    dispatchCli(["open-diff", subjectId])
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

  function resumeSubject(subjectId, prompt) {
    if (!subjectId) return
    if (prompt) clearDraft(subjectId)
    var args = ["resume", subjectId]
    if (prompt) args.push(prompt)
    dispatchCli(args)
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

  function configureProvider(setupMode) {
    dispatchCli(["auth", "setup", setupMode === "managed" ? "managed" : "existing"])
  }

  function authLogin() {
    dispatchCli(["auth", "login"])
  }

  function authLogout() {
    dispatchCli(["auth", "logout"])
  }

  Component.onCompleted: {
    scanUserPacks()
    settingsView.reload()
    snapshotView.reload()
  }

  // ---------------------------------------------------- Bar Widget Surface
  WidgetButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    tooltipText: root.detached
      ? ("Detached Tomigarchy · Click to dock to bar")
      : ("Docked Tomigarchy · " + root.companionSummary)
    hasVisualContent: true

    onPressed: function(b) {
      if (root.detached) {
        root.dock()
      } else {
        root.toggle()
      }
    }

    CompanionAvatar {
      anchors.centerIn: parent
      manifest: root.activeAvatarManifest
      stateName: root.companionState
      targetSize: root.bar && root.bar.vertical ? 24 : 26
      opacity: root.detached ? 0.35 : 1.0
    }

    // Badge showing unread count or detached status
    CompanionBadge {
      anchors.top: parent.top
      anchors.right: parent.right
      anchors.topMargin: 2
      anchors.rightMargin: 2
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
    contentWidth: panel.fittedContentWidth(Style.space(440))
    contentHeight: panel.fittedContentHeight(Math.min(Style.space(560), panel.loadedContentHeight > 0 ? panel.loadedContentHeight : Style.space(320)))

    content: Rectangle {
      id: traySurface
      focus: true
      color: Commons.Color.popups ? Commons.Color.popups.background : Commons.Color.background
      radius: Commons.Style.cornerRadius
      border.width: 1
      border.color: Commons.Color.popups ? Commons.Color.popups.border : Qt.rgba(1, 1, 1, 0.12)
      implicitHeight: trayContent.implicitHeight + Style.space(24)

      onActiveFocusChanged: {
        if (activeFocus) trayContent.forceActiveFocus()
      }

      Component.onCompleted: {
        if (panel.open) trayContent.forceActiveFocus()
      }

      CompanionTrayContent {
        id: trayContent
        anchors.fill: parent
        anchors.margins: Style.space(12)
        focus: true
        controller: root
        onCloseRequested: root.close()
      }
    }
  }

  // ----------------------------------------- Detached Desktop Pet Window
  Loader {
    id: petLoader
    active: root.detached
    sourceComponent: CompanionPetWindow {
      controller: root
    }
  }
}
