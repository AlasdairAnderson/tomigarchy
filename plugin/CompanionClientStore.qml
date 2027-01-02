import QtQuick
import Quickshell
import Quickshell.Io
import "ListHelpers.js" as ListHelpers
import "SessionState.js" as SessionState
import "ChatListHelpers.js" as ChatHelpers
import "ProviderHelpers.js" as ProviderHelpers

// Deep daemon client, in-memory chat/draft/history/detail store, and atomic settings persistence module.
QtObject {
  id: store

  // Inputs wired from CompanionWidget (or defaults when used standalone)
  property string pluginSourceDir: ""
  property string settingsPath: ""
  property var snapshot: null
  property var activeChats: []
  property bool hasDiffCommand: false
  property bool detached: false

  // Navigation & UI state owned by the store (single source of truth; no child-view local* fallbacks)
  property string activeTab: "chats"
  property string selectedChatId: ""
  readonly property string selectedSubjectId: store.selectedChatId
  property string sessionGroupMode: "none"
  property string sessionSortMode: "recent"
  property bool newSessionOpen: false
  property var newSessionDraft: null
  readonly property bool hasNewSessionDraft: store.newSessionDraft !== null
  property bool newSessionDraftTouchedLocally: false
  property var favouriteModels: []
  property var defaultThinkingByModel: ({})
  property bool modelPreferencesTouchedLocally: false
  readonly property var globalModelPreferences: ({
    favouriteModels: store.favouriteModels,
    defaultThinkingByModel: store.defaultThinkingByModel
  })
  property string pendingWorkspaceEditId: ""
  property int workspacesRevision: 0
  property string defaultProviderInstanceId: ""
  readonly property string effectiveDefaultProviderInstanceId: {
    var explicit = store.defaultProviderInstanceId.trim()
    if (explicit !== "") return explicit
    if (store.snapshot && store.snapshot.settings && typeof store.snapshot.settings.defaultProviderInstanceId === "string") {
      return store.snapshot.settings.defaultProviderInstanceId.trim()
    }
    return ""
  }

  // Strictly in-memory chat drafts, paginated history, inspection details, and New chat / historical state
  property var draftsBySubjectId: ({})
  property var _loadedSnoozeDraftBySubjectId: ({})
  property var _clearedSentSnoozeBySubjectId: ({})
  property var historyBySubjectId: ({})
  property var pendingHistoryRefreshBySubject: ({})
  property var detailsByKey: ({})
  property var expandedDetailKeys: ({})
  property var lastLaunchConfig: null
  property string scratchWorkspaceDir: ""
  property var historicalSearchResults: []
  property bool historicalSearchLoading: false
  property string historicalSearchError: ""
  property string historicalSearchQuery: ""
  property int _historicalRequestSeq: 0

  // Settings save state
  readonly property var retiredSettingsKeys: ["petLocked", "petPhysicsMode", "petPerchedEdge", "petStrollEnabled"]
  property var userSettings: ({})
  property var buildSettingsUpdatesFn: null
  property int _settingsSaveSeq: 0
  property int _settingsSavedSeq: 0
  property bool _settingsSaveActive: false
  property bool _settingsSaveQueued: false
  property var _pendingDiffSubjects: []
  property bool _settingsSaveFailed: false
  readonly property bool settingsSaveInFlight: settingsSaveDebounceTimer.running || _settingsSaveActive || _settingsSaveQueued || _settingsSaveSeq > _settingsSavedSeq

  // Action lifecycle, inline errors, and overlay toast state (Issue #104 / #106)
  property var pendingActions: ({})
  property var inlineErrors: ({})
  property int actionTimeoutMs: 10000
  property int confirmedHoldMs: 1500
  property var activeToast: null
  property int toastInfoDurationMs: 2500
  property int toastErrorDurationMs: 6000
  property int _toastSeq: 0
  property int _actionSeq: 0
  property var _actionTimers: ({})

  // Optional test/host seam overrides for CLI execution
  property var cliJsonOverride: null
  property var dispatchCliOverride: null
  property var isOverlayOpenFn: null

  // Outbound signals
  signal snapshotReloadRequested()
  signal settingsLoaded(var conf)
  signal subjectSelected(string subjectId)
  signal userPacksHotReloadRequested()

  property Timer toastDismissTimer: Timer {
    interval: store.toastInfoDurationMs
    repeat: false
    onTriggered: store.activeToast = null
  }

  onSnapshotChanged: {
    if (store.snapshot) {
      store.defaultProviderInstanceId = (store.snapshot.settings && typeof store.snapshot.settings.defaultProviderInstanceId === "string")
        ? store.snapshot.settings.defaultProviderInstanceId.trim()
        : ""
    }
    store.reconcileConfirmedActionsFromSnapshot()
    store.reconcileSentAutoSendFromSnapshot()
    store.autoAcknowledgeIfViewingSelectedChat()
  }

  property FileView settingsView: FileView {
    path: store.settingsPath
    watchChanges: true
    printErrors: false
    onFileChanged: reload()
    onLoadFailed: {
      store.userSettings = ({})
    }
    onLoaded: {
      if (store.settingsSaveInFlight) {
        return
      }
      var conf = SessionState.safeJsonParse(text(), {})
      var parsed = (conf && typeof conf === "object" && !ListHelpers.isList(conf)) ? conf : ({})
      store.userSettings = parsed
      if (!store.newSessionDraftTouchedLocally) {
        store.newSessionDraft = SessionState.normalizeNewSessionDraft(parsed.newSessionDraft)
      }
      if (!store.modelPreferencesTouchedLocally) {
        store.favouriteModels = ProviderHelpers.normalizeFavouriteModels(parsed.favouriteModels)
        store.defaultThinkingByModel = ProviderHelpers.normalizeDefaultThinkingByModel(parsed.defaultThinkingByModel)
      }
      store.settingsLoaded(parsed)
    }
  }

  property Timer settingsSaveDebounceTimer: Timer {
    interval: 80
    repeat: false
    onTriggered: store.performSaveSettings()
  }

  readonly property string cliRunnerScript: 'PLUGIN_DIR="$1"; shift; ' +
    'if command -v tomigarchy >/dev/null 2>&1; then tomigarchy companion "$@"; ' +
    'elif [[ -x "$HOME/.local/bin/tomigarchy" ]]; then "$HOME/.local/bin/tomigarchy" companion "$@"; ' +
    'elif [[ -x "$PLUGIN_DIR/../bin/tomigarchy" ]]; then "$PLUGIN_DIR/../bin/tomigarchy" companion "$@"; ' +
    'elif [[ -x "$PLUGIN_DIR/bin/tomigarchy" ]]; then "$PLUGIN_DIR/bin/tomigarchy" companion "$@"; ' +
    'elif command -v tomigarchy-companion >/dev/null 2>&1; then tomigarchy-companion "$@"; ' +
    'elif [[ -x "$HOME/.local/bin/tomigarchy-companion" ]]; then "$HOME/.local/bin/tomigarchy-companion" "$@"; ' +
    'elif [[ -x "$PLUGIN_DIR/../bin/tomigarchy-companion" ]]; then "$PLUGIN_DIR/../bin/tomigarchy-companion" "$@"; ' +
    'elif [[ -x "$PLUGIN_DIR/bin/tomigarchy-companion" ]]; then "$PLUGIN_DIR/bin/tomigarchy-companion" "$@"; fi'

  // ------------------------------------------------ Unified CLI Transport Seam
  function executeRunCliJson(tag, args, onDone) {
    var proc = Qt.createQmlObject('import Quickshell.Io; Process {}', store)
    var collector = Qt.createQmlObject('import Quickshell.Io; StdioCollector { waitForEnd: true }', proc)
    proc.stdout = collector
    proc.command = ["bash", "-c", store.cliRunnerScript, tag, store.pluginSourceDir].concat(args)
    var done = false
    proc.onExited.connect(function(code) {
      if (done) return
      done = true
      var parsed = collector.text ? SessionState.safeJsonParse(collector.text, null) : null
      proc.destroy()
      if (typeof onDone === "function") onDone(code, parsed)
    })
    proc.running = true
    return proc
  }

  function runCliJson(tag, args, onDone) {
    if (typeof store.cliJsonOverride === "function") {
      return store.cliJsonOverride(tag, args, onDone)
    }
    return store.executeRunCliJson(tag, args, onDone)
  }

  function executeDispatchCli(actionArgs) {
    var proc = Qt.createQmlObject('import Quickshell.Io; Process {}', store)
    proc.command = ["bash", "-c", store.cliRunnerScript, "dispatch", store.pluginSourceDir].concat(actionArgs)
    proc.onExited.connect(function(code) {
      proc.destroy()
      store.snapshotReloadRequested()
    })
    proc.running = true
  }

  function dispatchCli(actionArgs) {
    if (typeof store.dispatchCliOverride === "function") {
      store.dispatchCliOverride(actionArgs)
      return
    }
    store.executeDispatchCli(actionArgs)
  }

  function formatUiError(rawError, fallback) {
    var text = rawError !== undefined && rawError !== null ? String(rawError).trim() : ""
    if (text === "") return fallback
    return text
      .replace(/\bThreads\b/g, "Sessions")
      .replace(/\bthreads\b/g, "sessions")
      .replace(/\bThread\b/g, "Session")
      .replace(/\bthread\b/g, "session")
  }

  // ----------------------------------------- Overlay Toast & Inline Error API
  function showToast(message, kind, surface) {
    var text = message !== undefined && message !== null ? String(message).trim() : ""
    if (text === "") return
    var resolvedKind = (kind === "error" || kind === "success" || kind === "info") ? kind : "info"
    var resolvedSurface = (surface === "tray" || surface === "pet") ? surface : "auto"
    if (resolvedSurface === "auto") {
      var overlayOpen = typeof store.isOverlayOpenFn === "function" ? Boolean(store.isOverlayOpenFn()) : true
      resolvedSurface = (store.detached && !overlayOpen) ? "pet" : "tray"
    }
    store._toastSeq += 1
    store.activeToast = {
      id: store._toastSeq,
      message: text,
      kind: resolvedKind,
      surface: resolvedSurface,
      createdAt: Date.now()
    }
    var duration = resolvedKind === "error" ? store.toastErrorDurationMs : store.toastInfoDurationMs
    toastDismissTimer.interval = Math.max(50, duration)
    toastDismissTimer.restart()
  }

  function dismissToast() {
    toastDismissTimer.stop()
    store.activeToast = null
  }

  function makeActionMapKey(subjectId, actionKey) {
    return SessionState.actionMapKey(subjectId, actionKey)
  }

  function getPendingAction(subjectId, actionKey) {
    return SessionState.findPendingAction(store.pendingActions, subjectId, actionKey)
  }

  function isActionPending(subjectId, actionKey) {
    return store.getPendingAction(subjectId, actionKey) !== null
  }

  function getInlineError(subjectId, scopeKey) {
    return SessionState.findInlineError(store.inlineErrors, subjectId, scopeKey)
  }

  function setInlineError(subjectId, scopeKey, message) {
    var key = store.makeActionMapKey(subjectId, scopeKey)
    var next = SessionState.cloneObj(store.inlineErrors)
    var text = message !== undefined && message !== null ? String(message).trim() : ""
    if (text === "") {
      delete next[key]
    } else {
      next[key] = { message: text, updatedAt: Date.now() }
    }
    store.inlineErrors = next
  }

  function clearInlineError(subjectId, scopeKey) {
    var key = store.makeActionMapKey(subjectId, scopeKey)
    if (!store.inlineErrors || !store.inlineErrors[key]) return
    var next = SessionState.cloneObj(store.inlineErrors)
    delete next[key]
    store.inlineErrors = next
  }

  function _clearActionTimer(mapKey) {
    if (store._actionTimers && store._actionTimers[mapKey]) {
      var t = store._actionTimers[mapKey]
      delete store._actionTimers[mapKey]
      try {
        t.stop()
        t.destroy()
      } catch (e) {}
    }
  }

  function _removePendingAction(mapKey) {
    store._clearActionTimer(mapKey)
    if (!store.pendingActions || !store.pendingActions[mapKey]) return
    var next = SessionState.cloneObj(store.pendingActions)
    delete next[mapKey]
    store.pendingActions = next
  }

  function _isConfirmedActionReflectedInSnapshot(entry) {
    if (!entry || !store.snapshot || !ListHelpers.isList(store.snapshot.subjects)) return false
    var subj = SessionState.findSubjectById(store.snapshot.subjects, entry.subjectId)
    if (!subj) return true
    var ak = String(entry.actionKey || "")
    if (ak === "stop") {
      return subj.execution !== "running"
    }
    if (ak === "settle") {
      return subj.settled === true
    }
    if (ak === "unsettle") {
      return subj.settled !== true
    }
    if (ak === "acknowledge") {
      return !(subj.unreadOutcome && subj.unreadOutcome.unread === true)
    }
    if (ak === "resume") {
      return ListHelpers.toList(subj.capabilities).indexOf("resume") === -1
    }
    if (ak === "snooze") {
      return Boolean(subj.snooze && (subj.snooze.status === "active" || subj.snooze.status === "sending"))
    }
    if (ak === "cancel-snooze") {
      return !subj.snooze || (subj.snooze.status !== "active" && subj.snooze.status !== "sending")
    }
    if (ak.indexOf("approve:") === 0 || ak.indexOf("answer:") === 0 || ak.indexOf("dismiss-remediation:") === 0) {
      var reqId = ak.slice(ak.indexOf(":") + 1)
      var liveList = SessionState.filterLiveAttention(subj.attention || [])
      for (var i = 0; i < liveList.length; i++) {
        if (liveList[i] && String(liveList[i].requestId || "") === reqId) {
          return false
        }
      }
      return true
    }
    return false
  }

  function reconcileConfirmedActionsFromSnapshot() {
    if (!store.pendingActions) return
    var keys = Object.keys(store.pendingActions)
    var toClear = []
    for (var i = 0; i < keys.length; i++) {
      var entry = store.pendingActions[keys[i]]
      if (entry && entry.phase === "confirmed" && store._isConfirmedActionReflectedInSnapshot(entry)) {
        toClear.push(keys[i])
      }
    }
    for (var j = 0; j < toClear.length; j++) {
      store._removePendingAction(toClear[j])
    }
  }

  function reconcileSentAutoSendFromSnapshot() {
    if (!store.snapshot || !ListHelpers.isList(store.snapshot.subjects)) return
    var nextCleared = null
    for (var i = 0; i < store.snapshot.subjects.length; i++) {
      var subj = store.snapshot.subjects[i]
      if (!subj || !subj.id || !subj.snooze) continue
      if (subj.snooze.mode === "auto_send" && subj.snooze.status === "sent" && subj.snooze.id) {
        var sid = String(subj.id)
        var snoozeId = String(subj.snooze.id)
        if (!store._clearedSentSnoozeBySubjectId || store._clearedSentSnoozeBySubjectId[sid] !== snoozeId) {
          if (!nextCleared) {
            nextCleared = SessionState.cloneObj(store._clearedSentSnoozeBySubjectId)
          }
          nextCleared[sid] = snoozeId
          store.clearDraft(sid)
          if (store.selectedChatId === sid) {
            store.fetchChatHistory(sid, "", false)
          }
        }
      }
    }
    if (nextCleared) {
      store._clearedSentSnoozeBySubjectId = nextCleared
    }
  }

  function _reportActionFailure(subjectId, inlineScope, errMsg, opts) {
    if (inlineScope !== "") {
      store.setInlineError(subjectId, inlineScope, errMsg)
      var overlayOpen = typeof store.isOverlayOpenFn === "function" ? Boolean(store.isOverlayOpenFn()) : true
      if (store.detached && !overlayOpen && opts.suppressErrorToast !== true) {
        store.showToast(errMsg, "error", "pet")
      }
    } else if (opts.suppressErrorToast !== true) {
      store.showToast(errMsg, "error", opts.toastSurface || "auto")
    }
  }

  function dispatchAction(options) {
    var opts = options && typeof options === "object" ? options : {}
    var subjectId = opts.subjectId !== undefined && opts.subjectId !== null ? String(opts.subjectId) : ""
    var actionKey = opts.actionKey ? String(opts.actionKey) : String(opts.tag || "action")
    var mapKey = store.makeActionMapKey(subjectId, actionKey)

    // Duplicate-click / concurrent submission suppression
    if (store.pendingActions && store.pendingActions[mapKey]) {
      return false
    }

    var inlineScope = opts.inlineErrorScope ? String(opts.inlineErrorScope) : ""
    if (inlineScope !== "") {
      store.clearInlineError(subjectId, inlineScope)
    }

    store._actionSeq += 1
    var seq = store._actionSeq
    var nextPending = SessionState.cloneObj(store.pendingActions)
    nextPending[mapKey] = {
      seq: seq,
      subjectId: subjectId,
      actionKey: actionKey,
      phase: "pending",
      label: opts.label ? String(opts.label) : "",
      meta: opts.meta && typeof opts.meta === "object" ? opts.meta : ({}),
      startedAt: Date.now()
    }
    store.pendingActions = nextPending

    var settled = false
    var procRef = null
    var timeoutMs = (typeof opts.timeoutMs === "number" && opts.timeoutMs > 0)
      ? opts.timeoutMs
      : Math.max(50, store.actionTimeoutMs)

    var timeoutTimer = Qt.createQmlObject('import QtQuick; Timer { repeat: false }', store)
    timeoutTimer.interval = timeoutMs
    store._clearActionTimer(mapKey)
    store._actionTimers[mapKey] = timeoutTimer

    timeoutTimer.triggered.connect(function() {
      if (settled) return
      settled = true
      if (procRef) {
        try {
          procRef.running = false
          procRef.destroy()
        } catch (e) {}
        procRef = null
      }
      store._removePendingAction(mapKey)
      var timeoutErr = store.formatUiError(opts.timeoutError || "", "Request timed out. Please try again.")
      store._reportActionFailure(subjectId, inlineScope, timeoutErr, opts)
      if (typeof opts.onDone === "function") {
        opts.onDone(false, timeoutErr, null)
      }
    })
    timeoutTimer.start()

    var tag = opts.tag ? String(opts.tag) : actionKey
    var args = ListHelpers.toList(opts.args)
    var fallbackError = opts.fallbackError ? String(opts.fallbackError) : "Action failed"

    procRef = store.runCliJson(tag, args, function(code, parsed) {
      if (settled) return
      settled = true
      procRef = null
      store._clearActionTimer(mapKey)

      var ok = Boolean(code === 0 && parsed && parsed.ok === true)
      if (ok) {
        if (opts.holdUntilSnapshot === true) {
          var holdMap = SessionState.cloneObj(store.pendingActions)
          if (holdMap[mapKey] && holdMap[mapKey].seq === seq) {
            holdMap[mapKey] = {
              seq: seq,
              subjectId: subjectId,
              actionKey: actionKey,
              phase: "confirmed",
              label: opts.confirmedLabel ? String(opts.confirmedLabel) : (opts.label ? String(opts.label) : ""),
              meta: opts.meta && typeof opts.meta === "object" ? opts.meta : ({}),
              startedAt: holdMap[mapKey].startedAt
            }
            store.pendingActions = holdMap
            var holdTimer = Qt.createQmlObject('import QtQuick; Timer { repeat: false }', store)
            holdTimer.interval = Math.max(50, store.confirmedHoldMs)
            store._actionTimers[mapKey] = holdTimer
            holdTimer.triggered.connect(function() {
              if (store.pendingActions && store.pendingActions[mapKey] && store.pendingActions[mapKey].seq === seq) {
                store._removePendingAction(mapKey)
              }
            })
            holdTimer.start()
          }
        } else {
          store._removePendingAction(mapKey)
        }

        if (opts.reloadSnapshot !== false) {
          store.snapshotReloadRequested()
        }
        if (opts.successToast && String(opts.successToast).trim() !== "") {
          store.showToast(String(opts.successToast), "success", opts.toastSurface || "auto")
        }
        if (typeof opts.onDone === "function") {
          opts.onDone(true, "", parsed)
        }
      } else {
        store._removePendingAction(mapKey)
        var errMsg = store.formatUiError(parsed && parsed.error ? parsed.error : "", fallbackError)
        store._reportActionFailure(subjectId, inlineScope, errMsg, opts)
        if (typeof opts.onDone === "function") {
          opts.onDone(false, errMsg, parsed)
        }
      }
    })
    return true
  }

  function dispatchCliWithResult(tag, args, fallbackError, onResult) {
    if (typeof onResult !== "function") {
      store.dispatchCli(args)
      return
    }
    store.runCliJson(tag, args, function(code, parsed) {
      var ok = Boolean(code === 0 && parsed && parsed.ok === true)
      var errMsg = ok
        ? ""
        : store.formatUiError(parsed && parsed.error ? parsed.error : "", fallbackError)
      store.snapshotReloadRequested()
      onResult(ok, errMsg)
    })
  }

  function setSessionGroupMode(mode) {
    var next = ChatHelpers.normalizeGroupMode(mode)
    if (store.sessionGroupMode === next) return
    store.sessionGroupMode = next
    store.saveSettings()
  }

  function setSessionSortMode(mode) {
    var next = ChatHelpers.normalizeSortMode(mode)
    if (store.sessionSortMode === next) return
    store.sessionSortMode = next
    store.saveSettings()
  }

  // ------------------------------------------- Atomic Settings Persistence
  function reloadSettings() {
    settingsView.reload()
  }

  function saveSettings() {
    store._settingsSaveSeq += 1
    settingsSaveDebounceTimer.restart()
  }

  function performSaveSettings() {
    settingsSaveDebounceTimer.stop()
    if (!store.settingsPath) {
      store._settingsSavedSeq = store._settingsSaveSeq
      return
    }
    if (typeof store.buildSettingsUpdatesFn !== "function" && !store.newSessionDraftTouchedLocally && !store.modelPreferencesTouchedLocally) {
      store._settingsSavedSeq = store._settingsSaveSeq
      return
    }
    if (store._settingsSaveActive) {
      store._settingsSaveQueued = true
      return
    }
    store._settingsSaveActive = true
    store._settingsSaveQueued = false
    store._settingsSaveSeq += 1
    var saveSeq = store._settingsSaveSeq
    var updates = typeof store.buildSettingsUpdatesFn === "function"
      ? store.buildSettingsUpdatesFn()
      : ({})
    if (store.newSessionDraftTouchedLocally || store.modelPreferencesTouchedLocally) {
      updates = SessionState.cloneObj(updates)
      if (store.newSessionDraftTouchedLocally) {
        updates.newSessionDraft = store.newSessionDraft
      }
      if (store.modelPreferencesTouchedLocally) {
        updates.favouriteModels = store.favouriteModels
        updates.defaultThinkingByModel = store.defaultThinkingByModel
      }
    }
    var merged = SessionState.mergeSettingsPayload(store.userSettings, updates, store.retiredSettingsKeys)
    store.userSettings = merged
    var updatesPayload = JSON.stringify(updates)
    var retiredPayload = JSON.stringify(store.retiredSettingsKeys)
    var fallbackPayload = JSON.stringify(merged)
    var proc = Qt.createQmlObject('import Quickshell.Io; Process {}', store)
    var script = 'mkdir -m 700 -p "$(dirname "$0")" 2>/dev/null && chmod 700 "$(dirname "$0")" 2>/dev/null && ' +
      'if command -v node >/dev/null 2>&1; then ' +
      'node -e \'const fs=require("node:fs");const p=process.argv[1],u=JSON.parse(process.argv[2]),r=JSON.parse(process.argv[3]);let c={};try{const d=JSON.parse(fs.readFileSync(p,"utf8"));if(Object.prototype.toString.call(d)==="[object Object]")c=d;}catch{}const m=Object.assign({},c,u);for(const k of r)delete m[k];const t=p+"."+process.pid+".tmp";fs.writeFileSync(t,JSON.stringify(m)+"\\n",{mode:0o600});fs.renameSync(t,p);\' "$0" "$1" "$2"; ' +
      'else (umask 077 && printf \'%s\\n\' "$3" > "$0"); fi'
    proc.command = ["bash", "-c", script, store.settingsPath, updatesPayload, retiredPayload, fallbackPayload]
    proc.onExited.connect(function(code) {
      proc.destroy()
      store._settingsSaveActive = false
      if (saveSeq > store._settingsSavedSeq) {
        store._settingsSavedSeq = saveSeq
      }
      if (store._settingsSaveQueued) {
        store._settingsSaveQueued = false
        store.performSaveSettings()
        return
      }
      if (!settingsSaveDebounceTimer.running && store._settingsSaveSeq <= store._settingsSavedSeq) {
        store._settingsSaveFailed = code !== 0
        var subjects = store._pendingDiffSubjects
        store._pendingDiffSubjects = []
        if (code === 0) {
          store.reloadSettings()
          for (var i = 0; i < subjects.length; i++) store.openDiff(subjects[i])
        } else if (subjects.length) {
          store.showToast("Could not save settings. Diff was not opened.", "error", "auto")
        }
      }
    })
    proc.running = true
  }

  // ------------------------------------------ Navigation, Drafts & Caches
  function selectTab(tabName) {
    store.activeTab = SessionState.resolveEffectiveTab(store.detached, tabName)
    store.autoAcknowledgeIfViewingSelectedChat()
  }

  function openNewSession() {
    store.selectedChatId = ""
    store.activeTab = "chats"
    store.newSessionOpen = true
    store.loadNewChatContext("")
  }

  function closeNewSession() {
    store.newSessionOpen = false
    if (store.newSessionDraftTouchedLocally && settingsSaveDebounceTimer.running) {
      store.performSaveSettings()
    }
  }

  function saveNewSessionDraft(draftObj, immediate) {
    store.newSessionDraft = SessionState.normalizeNewSessionDraft(draftObj)
    store.newSessionDraftTouchedLocally = true
    if (immediate === true) {
      store.performSaveSettings()
    } else {
      store.saveSettings()
    }
  }

  function discardNewSessionDraft() {
    store.newSessionDraft = null
    store.newSessionDraftTouchedLocally = true
    store.performSaveSettings()
  }

  function isFavouriteModel(instanceId, modelSlug) {
    return ProviderHelpers.isFavouriteModel(store.favouriteModels, instanceId, modelSlug)
  }

  function toggleFavouriteModel(instanceId, modelSlug) {
    store.favouriteModels = ProviderHelpers.withToggledFavouriteModel(store.favouriteModels, instanceId, modelSlug)
    store.modelPreferencesTouchedLocally = true
    store.performSaveSettings()
  }

  function getDefaultThinkingForModel(instanceId, modelSlug) {
    return ProviderHelpers.savedDefaultThinking(store.defaultThinkingByModel, instanceId, modelSlug)
  }

  function setDefaultThinkingForModel(instanceId, modelSlug, thinkingId) {
    store.defaultThinkingByModel = ProviderHelpers.withUpdatedDefaultThinking(store.defaultThinkingByModel, instanceId, modelSlug, thinkingId)
    store.modelPreferencesTouchedLocally = true
    store.performSaveSettings()
  }

  function requestWorkspaceEdit(workspaceId) {
    store.pendingWorkspaceEditId = typeof workspaceId === "string" ? workspaceId.trim() : ""
  }

  function clearPendingWorkspaceEdit() {
    store.pendingWorkspaceEditId = ""
  }

  function notifyWorkspacesChanged() {
    store.workspacesRevision += 1
  }

  function getDraft(subjectId) {
    if (!subjectId || !store.draftsBySubjectId) return ""
    var val = store.draftsBySubjectId[subjectId]
    return typeof val === "string" ? val : ""
  }

  function setDraft(subjectId, text) {
    if (!subjectId) return
    store.draftsBySubjectId = SessionState.withUpdatedDraft(store.draftsBySubjectId, subjectId, text)
  }

  function clearDraft(subjectId) {
    store.setDraft(subjectId, "")
  }

  function getHistoryState(subjectId) {
    if (!subjectId || !store.historyBySubjectId || !store.historyBySubjectId[subjectId]) {
      return { entries: [], nextCursor: null, hasMore: false, olderLoaded: false, loading: false, loadingOlder: false, error: "" }
    }
    return store.historyBySubjectId[subjectId]
  }

  function isViewingSelectedChat() {
    if (store.selectedChatId === "") return false
    if (SessionState.resolveEffectiveTab(store.detached, store.activeTab) !== "chats") return false
    if (typeof store.isOverlayOpenFn === "function" && !store.isOverlayOpenFn()) return false
    return true
  }

  function autoAcknowledgeIfUnread(subjectId) {
    var id = subjectId ? String(subjectId) : ""
    if (id === "") return false
    if (!store.snapshot || !ListHelpers.isList(store.snapshot.subjects)) return false
    var subj = SessionState.findSubjectById(store.snapshot.subjects, id)
    if (!subj || !subj.unreadOutcome || subj.unreadOutcome.unread !== true) return false
    store.acknowledgeSubject(id)
    return true
  }

  function autoAcknowledgeIfViewingSelectedChat() {
    if (!store.isViewingSelectedChat()) return false
    return store.autoAcknowledgeIfUnread(store.selectedChatId)
  }

  function openChat(subjectId) {
    var id = subjectId ? String(subjectId) : ""
    if (id !== "") {
      store.newSessionOpen = false
    }
    store.selectedChatId = id
    store.reloadSettings()
    if (id !== "") {
      store.fetchChatHistory(id, "", false)
      store.autoAcknowledgeIfUnread(id)
    }
  }

  function selectSubject(subjectId) {
    var id = subjectId ? String(subjectId) : ""
    store.openChat(id)
    if (id !== "") {
      store.activeTab = "chats"
    }
  }

  function goBackToMenu() {
    store.selectedChatId = ""
    if (store.newSessionOpen) {
      store.closeNewSession()
    }
  }

  function clearSelectedSubject() {
    store.goBackToMenu()
  }

  function cycleActiveChat(delta) {
    var nextId = SessionState.nextWrappedChatId(store.activeChats || [], store.selectedChatId, delta)
    if (!nextId) return ""
    store.openChat(nextId)
    return nextId
  }

  function fetchChatHistory(subjectId, cursor, appendOlder) {
    if (!subjectId) return
    var curMap = SessionState.cloneObj(store.historyBySubjectId)
    var existing = curMap[subjectId] || { entries: [], nextCursor: null, hasMore: false, olderLoaded: false, loading: false, loadingOlder: false, error: "" }
    if (existing.loading || existing.loadingOlder) {
      if (!appendOlder) {
        var queued = SessionState.cloneObj(store.pendingHistoryRefreshBySubject)
        queued[subjectId] = true
        store.pendingHistoryRefreshBySubject = queued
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
    store.historyBySubjectId = curMap

    var args = ["history", subjectId]
    if (cursor && String(cursor).trim() !== "") {
      args.push("--cursor=" + String(cursor).trim())
    }

    store.runCliJson("history", args, function(code, parsed) {
      var nextMap = SessionState.cloneObj(store.historyBySubjectId)
      var prevState = nextMap[subjectId] || { entries: [], nextCursor: null, hasMore: false, olderLoaded: false, loading: false, loadingOlder: false, error: "" }
      if (parsed && parsed.ok === true && parsed.history && ListHelpers.isList(parsed.history.entries)) {
        var prevEntries = prevState.entries || []
        var olderWasLoaded = Boolean(appendOlder || prevState.olderLoaded)
        var merged = SessionState.mergeHistoryEntries(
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
        var errMsg = parsed && parsed.error ? String(parsed.error) : (code !== 0 ? "Failed to load session history" : "Unavailable")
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
      store.historyBySubjectId = nextMap

      if (store.pendingHistoryRefreshBySubject && store.pendingHistoryRefreshBySubject[subjectId]) {
        var nextPending = SessionState.cloneObj(store.pendingHistoryRefreshBySubject)
        delete nextPending[subjectId]
        store.pendingHistoryRefreshBySubject = nextPending
        if (store.selectedChatId === subjectId) {
          store.fetchChatHistory(subjectId, "", false)
        }
      }
    })
  }

  function loadOlderTurns(subjectId) {
    if (!subjectId) return
    var state = store.getHistoryState(subjectId)
    if (!state.hasMore || !state.nextCursor || state.loadingOlder) return
    store.fetchChatHistory(subjectId, state.nextCursor, true)
  }

  function refreshOpenChatHistory() {
    if (!store.selectedChatId) return
    store.fetchChatHistory(store.selectedChatId, "", false)
  }

  function toggleDetail(target) {
    if (!target || !target.subjectId) return
    var key = SessionState.detailCacheKey(target)
    var nextExpanded = SessionState.withToggledKey(store.expandedDetailKeys, key)
    store.expandedDetailKeys = nextExpanded
    if (nextExpanded[key] === true) {
      store.fetchDetail(target)
    }
  }

  function fetchDetail(target) {
    if (!target || !target.subjectId) return
    var key = SessionState.detailCacheKey(target)
    var curMap = SessionState.cloneObj(store.detailsByKey)
    var existing = curMap[key] || { loading: false, error: "", detail: null }
    if (existing.loading) return

    curMap[key] = {
      loading: true,
      error: "",
      detail: existing.detail || null
    }
    store.detailsByKey = curMap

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

    store.runCliJson("detail", args, function(code, parsed) {
      var nextMap = SessionState.cloneObj(store.detailsByKey)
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
      store.detailsByKey = nextMap
    })
  }

  // ------------------------------------------------ Daemon Command Dispatchers
  function openArtifact(subjectId, relativePath) {
    if (!subjectId) return
    if (!SessionState.isSafeRelativePath(relativePath)) {
      store.showToast("Invalid file path", "error", "auto")
      return
    }
    var rel = String(relativePath)
    var slashIdx = rel.lastIndexOf("/")
    var baseName = slashIdx >= 0 ? rel.slice(slashIdx + 1) : rel
    store.dispatchAction({
      subjectId: subjectId,
      actionKey: "open-artifact:" + rel,
      tag: "open-artifact",
      args: ["open-artifact", subjectId, rel],
      label: "Opening...",
      fallbackError: "Could not open " + baseName,
      successToast: "Opened " + baseName,
      reloadSnapshot: false
    })
  }

  function openDiff(subjectId) {
    if (!subjectId) return
    if (!store.hasDiffCommand) {
      store.showToast("No diff tool configured in Settings", "error", "auto")
      return
    }
    // The daemon reads both commands from disk. Wait for the last queued write.
    if (store.settingsPath && (store.settingsSaveInFlight || store._settingsSaveFailed)) {
      if (store._pendingDiffSubjects.indexOf(subjectId) === -1) {
        store._pendingDiffSubjects = store._pendingDiffSubjects.concat([subjectId])
      }
      if (!store._settingsSaveActive) store.performSaveSettings()
      return
    }
    store.dispatchAction({
      subjectId: subjectId,
      actionKey: "open-diff",
      tag: "open-diff",
      args: ["open-diff", subjectId],
      label: "Opening...",
      fallbackError: "Could not open diff",
      successToast: "Opened diff",
      reloadSnapshot: false
    })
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
    store.dispatchAction({
      subjectId: subjectId,
      actionKey: "fork",
      tag: "fork",
      args: args,
      label: "Forking...",
      fallbackError: "Could not fork session",
      successToast: "Forked session"
    })
  }

  function handoffSubject(subjectId, promptText, target, onResult) {
    var cleanPrompt = promptText !== undefined && promptText !== null ? String(promptText).trim() : ""
    var targetObj = target && typeof target === "object" ? target : ({})
    var cleanInstance = targetObj.instanceId !== undefined && targetObj.instanceId !== null
      ? String(targetObj.instanceId).trim()
      : ""
    var cleanProvider = targetObj.providerId !== undefined && targetObj.providerId !== null
      ? String(targetObj.providerId).trim()
      : ""
    var cleanModel = targetObj.model !== undefined && targetObj.model !== null
      ? String(targetObj.model).trim()
      : ""
    var cleanThinking = targetObj.thinking !== undefined && targetObj.thinking !== null
      ? String(targetObj.thinking).trim()
      : ""
    if (!subjectId || !cleanPrompt || !cleanInstance) {
      if (typeof onResult === "function") onResult(false, "Cannot continue without a message and ready account.", null)
      return
    }
    var args = ["handoff", String(subjectId), cleanPrompt, "--instance=" + cleanInstance]
    if (cleanProvider !== "") {
      args.push("--provider=" + cleanProvider)
    }
    if (cleanModel !== "") {
      args.push("--model=" + cleanModel)
    }
    if (cleanThinking !== "") {
      args.push("--thinking=" + cleanThinking)
    }
    store.dispatchAction({
      subjectId: subjectId,
      actionKey: "handoff",
      tag: "handoff",
      args: args,
      label: "Continuing...",
      meta: { deliveryMode: "send" },
      inlineErrorScope: "handoff",
      fallbackError: "Could not continue session on selected account",
      successToast: "Continued session",
      onDone: function(ok, errMsg, parsed) {
        if (ok) {
          var nextSubjectId = parsed && parsed.result && parsed.result.subjectId
            ? String(parsed.result.subjectId)
            : ""
          store.clearDraft(subjectId)
          if (nextSubjectId !== "") {
            store.openChat(nextSubjectId)
          }
        } else {
          // Preserve original chat and draft on failure; refresh snapshot to reflect any stale target status.
          store.snapshotReloadRequested()
        }
        if (typeof onResult === "function") {
          onResult(ok, errMsg, parsed)
        }
      }
    })
  }

  function promoteSubject(subjectId, name, destinationDir, onResult) {
    if (!subjectId) {
      if (typeof onResult === "function") onResult(false, "Session unavailable.")
      return
    }
    var args = ["promote", String(subjectId)]
    var cleanName = name && String(name).trim() !== "" ? String(name).trim() : ""
    if (cleanName !== "") {
      args.push("--name=" + cleanName)
    }
    var rawDest = destinationDir !== undefined && destinationDir !== null ? String(destinationDir) : ""
    if (rawDest !== "") {
      args.push("--destination=" + rawDest)
    }
    store.dispatchAction({
      subjectId: subjectId,
      actionKey: "promote",
      tag: "promote",
      args: args,
      label: "Turning into project…",
      fallbackError: "Could not turn Scratch session into a project.",
      successToast: cleanName !== "" ? ("Turned into project \"" + cleanName + "\"") : "Turned into project",
      suppressErrorToast: true,
      onDone: function(ok, errMsg, parsed) {
        if (typeof onResult === "function") {
          onResult(ok, errMsg, parsed)
        }
      }
    })
  }

  function dismissRemediation(subjectId, requestId) {
    if (!subjectId) return
    var reqId = requestId && String(requestId).trim() !== "" ? String(requestId).trim() : ""
    var args = ["dismiss-remediation", String(subjectId)]
    if (reqId !== "") {
      args.push("--request-id=" + reqId)
    }
    store.dispatchAction({
      subjectId: subjectId,
      actionKey: "dismiss-remediation:" + reqId,
      tag: "dismiss-remediation",
      args: args,
      label: "Dismissing...",
      fallbackError: "Could not dismiss notice",
      holdUntilSnapshot: true
    })
  }

  function snoozeSubject(subjectId, mode, draft, onResult) {
    if (!subjectId) {
      if (typeof onResult === "function") onResult(false, "Session unavailable.")
      return
    }
    var cleanMode = mode && String(mode).trim() !== "" ? String(mode).trim() : "remind"
    var draftText = draft !== undefined && draft !== null ? String(draft) : store.getDraft(subjectId)
    var args = ["snooze", String(subjectId), "--mode=" + cleanMode, "--draft=" + draftText]
    store.dispatchAction({
      subjectId: subjectId,
      actionKey: "snooze",
      tag: "snooze",
      inlineErrorScope: "snooze",
      args: args,
      label: "Snoozing...",
      fallbackError: "Could not snooze usage limit",
      successToast: "",
      suppressErrorToast: true,
      holdUntilSnapshot: true,
      onDone: function(ok, errMsg, parsed) {
        if (typeof onResult === "function") {
          onResult(ok, errMsg, parsed)
        }
      }
    })
  }

  function updateSnoozeDraft(subjectId, draft, onResult) {
    if (!subjectId) {
      if (typeof onResult === "function") onResult(false)
      return
    }
    var draftText = draft !== undefined && draft !== null ? String(draft) : ""
    store.runCliJson("snooze-draft", ["snooze-draft", String(subjectId), "--text=" + draftText], function(code, parsed) {
      var ok = code === 0 && parsed && parsed.ok === true
      if (typeof onResult === "function") {
        onResult(ok, parsed)
      }
    })
  }

  function cancelSnooze(subjectId, onResult) {
    if (!subjectId) {
      if (typeof onResult === "function") onResult(false, "Session unavailable.")
      return
    }
    var subj = (store.snapshot && ListHelpers.isList(store.snapshot.subjects))
      ? SessionState.findSubjectById(store.snapshot.subjects, subjectId)
      : null
    var isAutoSend = Boolean(subj && subj.snooze && subj.snooze.mode === "auto_send")
    store.dispatchAction({
      subjectId: subjectId,
      actionKey: "cancel-snooze",
      tag: "cancel-snooze",
      inlineErrorScope: "cancel-snooze",
      args: ["cancel-snooze", String(subjectId)],
      label: isAutoSend ? "Cancelling..." : "Undoing...",
      fallbackError: isAutoSend ? "Could not cancel Auto-send" : "Could not undo reminder",
      successToast: "",
      suppressErrorToast: true,
      holdUntilSnapshot: true,
      onDone: function(ok, errMsg, parsed) {
        if (typeof onResult === "function") {
          onResult(ok, errMsg, parsed)
        }
      }
    })
  }

  function loadSnoozeDraft(subjectId, snoozeId, onResult) {
    if (!subjectId) {
      if (typeof onResult === "function") onResult(false, "")
      return
    }
    var key = String(subjectId)
    var token = snoozeId ? String(snoozeId) : "default"
    if (store._loadedSnoozeDraftBySubjectId && store._loadedSnoozeDraftBySubjectId[key] === token) {
      if (typeof onResult === "function") onResult(true, store.getDraft(key))
      return
    }
    var nextLoaded = SessionState.cloneObj(store._loadedSnoozeDraftBySubjectId)
    nextLoaded[key] = token
    store._loadedSnoozeDraftBySubjectId = nextLoaded
    store.runCliJson("snooze-draft", ["snooze-draft", key], function(code, parsed) {
      var ok = code === 0 && parsed && parsed.ok === true
      if (ok && typeof parsed.draft === "string" && parsed.draft !== "") {
        if (store.getDraft(key) === "") {
          store.setDraft(key, parsed.draft)
        }
      } else if (!ok) {
        var rollback = SessionState.cloneObj(store._loadedSnoozeDraftBySubjectId)
        delete rollback[key]
        store._loadedSnoozeDraftBySubjectId = rollback
      }
      if (typeof onResult === "function") {
        onResult(ok, ok && typeof parsed.draft === "string" ? parsed.draft : "")
      }
    })
  }

  function markSnoozeDelivered(subjectId, snoozeId, onResult) {
    if (!subjectId) {
      if (typeof onResult === "function") onResult(false)
      return
    }
    var args = ["snooze-delivered", String(subjectId)]
    if (snoozeId && String(snoozeId).trim() !== "") {
      args.push("--id=" + String(snoozeId).trim())
    }
    store.runCliJson("snooze-delivered", args, function(code, parsed) {
      var ok = code === 0 && parsed && parsed.ok === true
      if (typeof onResult === "function") {
        onResult(ok, parsed)
      }
    })
  }

  function acknowledgeSubject(subjectId) {
    if (!subjectId) return
    store.dispatchAction({
      subjectId: subjectId,
      actionKey: "acknowledge",
      tag: "acknowledge",
      args: ["acknowledge", subjectId],
      label: "Acknowledging...",
      confirmedLabel: "Acknowledged",
      fallbackError: "Could not acknowledge session",
      successToast: "",
      suppressErrorToast: true,
      holdUntilSnapshot: true
    })
  }

  function notifyIfScratchFolderRecreated(ok, parsed) {
    if (ok && parsed && parsed.result && parsed.result.recreatedScratchFolder === true) {
      store.showToast("Restored with empty Scratch folder — previously deleted files are unavailable.", "info")
    }
  }

  function promptSubject(subjectId, text, deliveryMode, onResult) {
    if (!subjectId || !text) return
    var mode = (deliveryMode === "queue" || deliveryMode === "steer") ? deliveryMode : "send"
    var args = ["prompt", subjectId, text]
    if (mode === "queue") {
      args.push("--queue")
    } else if (mode === "steer") {
      args.push("--steer")
    }
    var busyLabel = mode === "queue" ? "Queueing..." : (mode === "steer" ? "Steering..." : "Sending...")
    var toastLabel = mode === "queue" ? "Queued follow-up" : (mode === "steer" ? "Steered session" : "Sent")
    store.dispatchAction({
      subjectId: subjectId,
      actionKey: "prompt",
      tag: "prompt",
      args: args,
      label: busyLabel,
      meta: { deliveryMode: mode },
      inlineErrorScope: "prompt",
      fallbackError: "Could not send message",
      successToast: toastLabel,
      onDone: function(ok, errMsg, parsed) {
        if (ok) {
          store.clearDraft(subjectId)
        }
        store.notifyIfScratchFolderRecreated(ok, parsed)
        if (typeof onResult === "function") {
          onResult(ok, errMsg)
        }
      }
    })
  }

  function stopSubject(subjectId) {
    if (!subjectId) return
    store.dispatchAction({
      subjectId: subjectId,
      actionKey: "stop",
      tag: "stop",
      args: ["stop", subjectId],
      label: "Stopping...",
      confirmedLabel: "Stopping...",
      fallbackError: "Could not stop session",
      successToast: "Stopping session",
      holdUntilSnapshot: true
    })
  }

  function settleSubject(subjectId, onResult) {
    if (!subjectId) return
    var hasCallback = typeof onResult === "function"
    store.dispatchAction({
      subjectId: subjectId,
      actionKey: "settle",
      tag: "settle",
      args: ["settle", subjectId],
      label: "Archiving...",
      confirmedLabel: "Archived",
      fallbackError: "Could not archive session",
      successToast: "Archived session",
      holdUntilSnapshot: true,
      onDone: function(ok, errMsg) {
        if (hasCallback) {
          onResult(ok, errMsg)
        }
      }
    })
  }

  function unsettleSubject(subjectId, onResult) {
    if (!subjectId) return
    var hasCallback = typeof onResult === "function"
    store.dispatchAction({
      subjectId: subjectId,
      actionKey: "unsettle",
      tag: "unsettle",
      args: ["unsettle", subjectId],
      label: "Restoring...",
      confirmedLabel: "Restored",
      fallbackError: "Could not restore session",
      successToast: "Restored session",
      holdUntilSnapshot: true,
      onDone: function(ok, errMsg, parsed) {
        store.notifyIfScratchFolderRecreated(ok, parsed)
        if (hasCallback) {
          onResult(ok, errMsg)
        }
      }
    })
  }

  function restoreSubject(subject, prompt, onResult) {
    if (!subject || !subject.id) return
    var action = SessionState.restoreActionForSubject(subject)
    if (action === "unsettle") {
      store.unsettleSubject(subject.id, onResult)
    } else if (action === "resume") {
      store.resumeSubject(subject.id, prompt || "", onResult)
    }
  }

  function resumeSubject(subjectId, prompt, onResult) {
    if (!subjectId) return
    var args = ["resume", subjectId]
    if (prompt) args.push(prompt)
    var hasCallback = typeof onResult === "function"
    store.dispatchAction({
      subjectId: subjectId,
      actionKey: "resume",
      tag: "resume",
      args: args,
      label: "Restoring...",
      confirmedLabel: "Restored",
      inlineErrorScope: hasCallback ? "" : "resume",
      suppressErrorToast: hasCallback,
      fallbackError: "Could not restore session",
      successToast: "Restored session",
      holdUntilSnapshot: true,
      onDone: function(ok, errMsg, parsed) {
        if (ok && prompt) {
          store.clearDraft(subjectId)
        }
        store.notifyIfScratchFolderRecreated(ok, parsed)
        if (hasCallback) {
          onResult(ok, errMsg)
        }
      }
    })
  }

  function approveSubject(subjectId, requestId, turnId, decision, onResult) {
    if (!subjectId || !requestId) {
      console.warn("[CompanionClientStore] approveSubject missing required argument:", subjectId, requestId)
      return
    }
    var resolvedDecision = decision || "accept"
    var isDecline = resolvedDecision === "decline" || resolvedDecision === "deny"
    store.dispatchAction({
      subjectId: subjectId,
      actionKey: "approve:" + requestId,
      tag: "approve",
      args: ["approve", subjectId, requestId, turnId || "", resolvedDecision],
      label: isDecline ? "Declining..." : "Approving...",
      confirmedLabel: isDecline ? "Declined" : "Approved",
      meta: { decision: resolvedDecision, requestId: requestId },
      inlineErrorScope: "attention:" + requestId,
      fallbackError: isDecline ? "Could not decline request" : "Could not approve request",
      successToast: isDecline ? "Declined" : "Approved",
      holdUntilSnapshot: true,
      onDone: function(ok, errMsg) {
        if (typeof onResult === "function") {
          onResult(ok, errMsg)
        }
      }
    })
  }

  function answerSubject(subjectId, requestId, turnId, answer, questionId, onResult) {
    if (!subjectId || !requestId || !answer) {
      console.warn("[CompanionClientStore] answerSubject missing required argument:", subjectId, requestId, answer)
      return
    }
    var args = ["answer", subjectId, requestId, turnId || "", answer]
    if (questionId) {
      args.push("--question-id=" + questionId)
    }
    store.dispatchAction({
      subjectId: subjectId,
      actionKey: "answer:" + requestId,
      tag: "answer",
      args: args,
      label: "Sending answer...",
      confirmedLabel: "Answer sent",
      meta: { answer: answer, requestId: requestId },
      inlineErrorScope: "attention:" + requestId,
      fallbackError: "Could not send answer",
      successToast: "Answer sent",
      holdUntilSnapshot: true,
      onDone: function(ok, errMsg) {
        if (typeof onResult === "function") {
          onResult(ok, errMsg)
        }
      }
    })
  }

  function startThread(workspace, prompt) {
    var args = ["start"]
    if (workspace && workspace.trim() !== "") {
      args.push("--workspace=" + workspace.trim())
    }
    if (prompt && prompt.trim() !== "") {
      args.push("--prompt=" + prompt.trim())
    }
    store.dispatchAction({
      subjectId: "global",
      actionKey: "start",
      tag: "start",
      args: args,
      label: "Launching...",
      fallbackError: "Could not start session",
      successToast: "Started new session"
    })
  }

  function startNewChat(options, onResult) {
    var opts = options && typeof options === "object" ? options : {}
    var mode = opts.mode ? String(opts.mode).trim() : ""
    var prompt = opts.prompt ? String(opts.prompt).trim() : ""
    var args = ["start"]

    if (mode === "blank") {
      args.push("--blank")
    } else {
      if (mode === "same-as-last") args.push("--same-as-last")
      var workspace = opts.workspace ? String(opts.workspace).trim() : ""
      if (workspace !== "") args.push("--workspace=" + workspace)
      if (opts.workspaceId) args.push("--workspace-id=" + opts.workspaceId)
    }
    if (prompt !== "") args.push("--prompt=" + prompt)
    if (opts.providerId) args.push("--provider=" + String(opts.providerId).trim())
    if (opts.providerInstanceId) args.push("--instance=" + String(opts.providerInstanceId).trim())
    if (typeof opts.model === "string" && opts.model.trim() !== "") args.push("--model=" + opts.model.trim())
    if (typeof opts.thinking === "string" && opts.thinking.trim() !== "") args.push("--thinking=" + opts.thinking.trim())

    var hasCallback = typeof onResult === "function"
    var dispatched = store.dispatchAction({
      subjectId: "global",
      actionKey: "start",
      tag: "start",
      args: args,
      label: "Launching...",
      suppressErrorToast: hasCallback,
      fallbackError: "Could not start session",
      successToast: "Started new session",
      onDone: function(ok, errMsg, parsed) {
        var startedSubjectId = ""
        if (ok) {
          store.discardNewSessionDraft()
          startedSubjectId = SessionState.subjectIdFromStartResult(parsed)
          if (startedSubjectId !== "") {
            store.selectSubject(startedSubjectId)
          } else {
            store.newSessionOpen = false
          }
        }
        if (hasCallback) {
          onResult(ok, errMsg, startedSubjectId)
        }
      }
    })
    return dispatched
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
    if (opts.displayName && String(opts.displayName).trim() !== "") args.push("--name=" + String(opts.displayName).trim())
    if (opts.preset && String(opts.preset).trim() !== "") args.push("--preset=" + String(opts.preset).trim())
    if (opts.artStyle && String(opts.artStyle).trim() !== "") args.push("--art-style=" + String(opts.artStyle).trim())
    if (opts.frameWidth !== undefined && opts.frameWidth !== null && Number(opts.frameWidth) > 0) args.push("--frame-width=" + String(opts.frameWidth))
    if (opts.frameHeight !== undefined && opts.frameHeight !== null && Number(opts.frameHeight) > 0) args.push("--frame-height=" + String(opts.frameHeight))
    if (opts.fps !== undefined && opts.fps !== null && Number(opts.fps) > 0) args.push("--fps=" + String(opts.fps))
    if (opts.rowSet && String(opts.rowSet).trim() !== "") args.push("--row-set=" + String(opts.rowSet).trim())
    if (opts.seedFromOmarchyTheme === true) {
      args.push("--seed-theme")
      if (opts.themePalette && typeof opts.themePalette === "object") {
        args.push("--theme-palette=" + JSON.stringify(opts.themePalette))
      }
    }

    store.runCliJson("avatar-generate", args, function(code, parsed) {
      var ok = Boolean(code === 0 && parsed && parsed.ok === true && parsed.result)
      if (!ok) {
        var errMsg = store.formatUiError(
          parsed && parsed.error ? parsed.error : "",
          "Could not start Tomigarchy Builder session"
        )
        if (typeof onResult === "function") onResult(false, errMsg)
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
      store.snapshotReloadRequested()
      if (subjectId !== "") {
        store.subjectSelected(subjectId)
      }
      store.userPacksHotReloadRequested()
      if (typeof onResult === "function") onResult(true, "")
    })
  }

  function runHistoricalQuery(subcmd, query, onSuccess, fallbackError) {
    var q = typeof query === "string" ? query.trim() : ""
    store.historicalSearchQuery = q
    store.historicalSearchLoading = true
    store.historicalSearchError = ""
    store._historicalRequestSeq += 1
    var seq = store._historicalRequestSeq

    var args = [subcmd]
    if (q !== "") args.push("--query=" + q)

    store.runCliJson(subcmd, args, function(code, parsed) {
      if (seq === store._historicalRequestSeq) {
        if (parsed && parsed.ok === true && onSuccess(parsed)) {
          store.historicalSearchError = ""
        } else {
          store.historicalSearchError = store.formatUiError(
            parsed && parsed.error ? parsed.error : "",
            code !== 0 ? fallbackError : "Unavailable"
          )
        }
        store.historicalSearchLoading = false
      }
    })
  }

  function loadNewChatContext(query) {
    store.runHistoricalQuery(
      "new-thread-context",
      query,
      function(parsed) {
        if (!parsed.context) return false
        store.lastLaunchConfig = SessionState.normalizeLastLaunchConfig(parsed.context.lastLaunch)
        store.defaultProviderInstanceId = typeof parsed.context.defaultProviderInstanceId === "string"
          ? parsed.context.defaultProviderInstanceId.trim()
          : ""
        store.scratchWorkspaceDir = typeof parsed.context.scratchWorkspaceDir === "string"
          ? parsed.context.scratchWorkspaceDir
          : ""
        store.historicalSearchResults = ListHelpers.toList(parsed.context.historicalThreads)
        return true
      },
      "Could not load launch options"
    )
  }

  function searchHistoricalChats(query) {
    store.runHistoricalQuery(
      "historical",
      query,
      function(parsed) {
        if (!parsed.historical || !ListHelpers.isList(parsed.historical.threads)) return false
        store.historicalSearchResults = ListHelpers.toList(parsed.historical.threads)
        return true
      },
      "Search failed"
    )
  }

  function dispatchProviderAuth(subArgs, instanceId, providerId) {
    var args = ["auth"].concat(subArgs)
    if (instanceId && String(instanceId).trim() !== "") args.push("--instance-id=" + String(instanceId).trim())
    if (providerId && String(providerId).trim() !== "") args.push("--provider-id=" + String(providerId).trim())
    store.dispatchCli(args)
  }

  function setScratchCleanup(retention, deleteNonEmpty, onResult) {
    var args = ["scratch-cleanup", "set"]
    if (retention !== undefined && retention !== null && String(retention).trim() !== "") {
      args.push("--retention=" + String(retention).trim())
    }
    if (typeof deleteNonEmpty === "boolean") {
      args.push("--delete-non-empty=" + (deleteNonEmpty ? "true" : "false"))
    }
    if (args.length <= 2) {
      if (typeof onResult === "function") onResult(false, "No Scratch cleanup changes specified.")
      return
    }
    store.dispatchAction({
      subjectId: "global",
      actionKey: "scratch-cleanup",
      tag: "scratch-cleanup",
      args: args,
      label: "Saving…",
      fallbackError: "Could not save Scratch cleanup settings",
      suppressSuccessToast: true,
      onDone: function(ok, errMsg, parsed) {
        if (typeof onResult === "function") {
          onResult(ok, errMsg, parsed)
        }
      }
    })
  }

  function configureProvider(setupMode, instanceId, providerId) {
    store.dispatchProviderAuth(["setup", setupMode === "managed" ? "managed" : "existing"], instanceId, providerId)
  }

  function authLogin(instanceId, providerId) {
    store.dispatchProviderAuth(["login"], instanceId, providerId)
  }

  function authCancel(instanceId, providerId) {
    store.dispatchProviderAuth(["cancel"], instanceId, providerId)
  }

  function authRespond(params, onResult) {
    var opts = params && typeof params === "object" ? params : {}
    var inst = typeof opts.instanceId === "string" ? opts.instanceId.trim() : ""
    var prov = typeof opts.providerId === "string" ? opts.providerId.trim() : ""
    var field = typeof opts.fieldName === "string" && opts.fieldName.trim() !== "" ? opts.fieldName.trim() : "code"
    var val = typeof opts.value === "string" ? opts.value.trim() : ""
    if (!val) {
      if (typeof onResult === "function") onResult(false, "Paste the authentication code first.")
      return false
    }
    var args = ["auth", "respond", "--field=" + field, "--value=" + val]
    if (inst) args.push("--instance-id=" + inst)
    if (prov) args.push("--provider-id=" + prov)
    if (typeof opts.flowId === "string" && opts.flowId.trim() !== "") args.push("--flow-id=" + opts.flowId.trim())
    if (typeof opts.interactionId === "string" && opts.interactionId.trim() !== "") args.push("--interaction-id=" + opts.interactionId.trim())
    return store.dispatchAction({
      subjectId: "global",
      actionKey: "provider-auth-respond:" + (inst || prov || "default"),
      tag: "provider-auth-respond",
      args: args,
      label: "Submitting code…",
      fallbackError: "Could not submit authentication code",
      suppressSuccessToast: true,
      onDone: function(ok, errMsg, parsed) {
        if (typeof onResult === "function") {
          onResult(ok, errMsg, parsed)
        }
      }
    })
  }

  function authLogout(instanceId, providerId) {
    store.dispatchProviderAuth(["logout"], instanceId, providerId)
  }

  function setProviderEnabled(instanceId, providerId, enabled, onResult) {
    var inst = typeof instanceId === "string" ? instanceId.trim() : ""
    var prov = typeof providerId === "string" ? providerId.trim() : ""
    if (!inst || !prov) {
      if (typeof onResult === "function") onResult(false, "Missing account identity.")
      return false
    }
    var wantEnabled = enabled === true
    var flag = wantEnabled ? "--enabled" : "--disabled"
    return store.dispatchAction({
      subjectId: "global",
      actionKey: "provider-toggle:" + inst,
      tag: wantEnabled ? "provider-enable" : "provider-disable",
      args: ["provider", "upsert", inst, "--provider=" + prov, flag],
      label: wantEnabled ? "Enabling..." : "Disabling...",
      fallbackError: wantEnabled ? "Could not enable account" : "Could not disable account",
      onDone: function(ok, errMsg, parsed) {
        if (typeof onResult === "function") {
          onResult(ok, errMsg, parsed)
        }
      }
    })
  }
}
