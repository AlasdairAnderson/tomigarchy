import QtQuick
import Quickshell
import Quickshell.Io
import "AvatarLoader.js" as Helpers
import "PetPhysics.js" as Physics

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
  property bool newThreadDrawerOpen: false

  // Strictly in-memory chat drafts, paginated history, inspection details, and New chat / historical state
  property var draftsBySubjectId: ({})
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
  property var userSettings: ({})
  property var buildSettingsUpdatesFn: null
  property int _settingsSaveSeq: 0
  property int _settingsSavedSeq: 0
  readonly property bool settingsSaveInFlight: settingsSaveDebounceTimer.running || _settingsSaveSeq > _settingsSavedSeq

  // Optional test/host seam overrides for CLI execution
  property var cliJsonOverride: null
  property var dispatchCliOverride: null

  // Outbound signals
  signal snapshotReloadRequested()
  signal settingsLoaded(var conf)
  signal subjectSelected(string subjectId)
  signal userPacksHotReloadRequested()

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
      var conf = Helpers.safeJsonParse(text(), {})
      var parsed = (conf && typeof conf === "object" && !Array.isArray(conf)) ? conf : ({})
      store.userSettings = parsed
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
    proc.onExited.connect(function(code) {
      var parsed = code === 0 && collector.text ? Helpers.safeJsonParse(collector.text, null) : null
      proc.destroy()
      onDone(code, parsed)
    })
    proc.running = true
  }

  function runCliJson(tag, args, onDone) {
    if (typeof store.cliJsonOverride === "function") {
      store.cliJsonOverride(tag, args, onDone)
      return
    }
    store.executeRunCliJson(tag, args, onDone)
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
      .replace(/\bThreads\b/g, "Chats")
      .replace(/\bthreads\b/g, "chats")
      .replace(/\bThread\b/g, "Chat")
      .replace(/\bthread\b/g, "chat")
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
    if (!store.settingsPath || typeof store.buildSettingsUpdatesFn !== "function") {
      store._settingsSavedSeq = store._settingsSaveSeq
      return
    }
    store._settingsSaveSeq += 1
    var saveSeq = store._settingsSaveSeq
    var updates = store.buildSettingsUpdatesFn()
    var merged = Helpers.mergeSettingsPayload(store.userSettings, updates)
    store.userSettings = merged
    var updatesPayload = JSON.stringify(updates)
    var fallbackPayload = JSON.stringify(merged)
    var proc = Qt.createQmlObject('import Quickshell.Io; Process {}', store)
    var script = 'mkdir -m 700 -p "$(dirname "$0")" 2>/dev/null && chmod 700 "$(dirname "$0")" 2>/dev/null && ' +
      'if command -v node >/dev/null 2>&1; then ' +
      'node -e \'const fs=require("node:fs");const p=process.argv[1],u=JSON.parse(process.argv[2]);let c={};try{const d=JSON.parse(fs.readFileSync(p,"utf8"));if(d&&typeof d==="object"&&!Array.isArray(d))c=d;}catch{}const m=Object.assign({},c,u);const t=p+"."+process.pid+".tmp";fs.writeFileSync(t,JSON.stringify(m)+"\\n",{mode:0o600});fs.renameSync(t,p);\' "$0" "$1"; ' +
      'else (umask 077 && printf \'%s\\n\' "$2" > "$0"); fi'
    proc.command = ["bash", "-c", script, store.settingsPath, updatesPayload, fallbackPayload]
    proc.onExited.connect(function(code) {
      proc.destroy()
      if (saveSeq > store._settingsSavedSeq) {
        store._settingsSavedSeq = saveSeq
      }
      if (!settingsSaveDebounceTimer.running && store._settingsSaveSeq <= store._settingsSavedSeq) {
        store.reloadSettings()
      }
    })
    proc.running = true
  }

  // ------------------------------------------ Navigation, Drafts & Caches
  function selectTab(tabName) {
    store.activeTab = Helpers.resolveEffectiveTab(store.detached, tabName)
  }

  function setNewThreadDrawerOpen(open) {
    store.newThreadDrawerOpen = !!open
  }

  function getDraft(subjectId) {
    if (!subjectId || !store.draftsBySubjectId) return ""
    var val = store.draftsBySubjectId[subjectId]
    return typeof val === "string" ? val : ""
  }

  function setDraft(subjectId, text) {
    if (!subjectId) return
    store.draftsBySubjectId = Helpers.withUpdatedDraft(store.draftsBySubjectId, subjectId, text)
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

  function openChat(subjectId) {
    var id = subjectId ? String(subjectId) : ""
    store.selectedChatId = id
    store.reloadSettings()
    if (id !== "") {
      store.fetchChatHistory(id, "", false)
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
  }

  function clearSelectedSubject() {
    store.goBackToMenu()
  }

  function cycleActiveChat(delta) {
    var nextId = Helpers.nextWrappedChatId(store.activeChats || [], store.selectedChatId, delta)
    if (!nextId) return ""
    store.openChat(nextId)
    return nextId
  }

  function fetchChatHistory(subjectId, cursor, appendOlder) {
    if (!subjectId) return
    var curMap = Helpers.cloneObj(store.historyBySubjectId)
    var existing = curMap[subjectId] || { entries: [], nextCursor: null, hasMore: false, olderLoaded: false, loading: false, loadingOlder: false, error: "" }
    if (existing.loading || existing.loadingOlder) {
      if (!appendOlder) {
        var queued = Helpers.cloneObj(store.pendingHistoryRefreshBySubject)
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
      var nextMap = Helpers.cloneObj(store.historyBySubjectId)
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
      store.historyBySubjectId = nextMap

      if (store.pendingHistoryRefreshBySubject && store.pendingHistoryRefreshBySubject[subjectId]) {
        var nextPending = Helpers.cloneObj(store.pendingHistoryRefreshBySubject)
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
    var key = Helpers.detailCacheKey(target)
    var nextExpanded = Helpers.withToggledKey(store.expandedDetailKeys, key)
    store.expandedDetailKeys = nextExpanded
    if (nextExpanded[key] === true) {
      store.fetchDetail(target)
    }
  }

  function fetchDetail(target) {
    if (!target || !target.subjectId) return
    var key = Helpers.detailCacheKey(target)
    var curMap = Helpers.cloneObj(store.detailsByKey)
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
      var nextMap = Helpers.cloneObj(store.detailsByKey)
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
    if (!subjectId || !Helpers.isSafeRelativePath(relativePath)) return
    store.dispatchCli(["open-artifact", subjectId, relativePath])
  }

  function openDiff(subjectId) {
    if (!subjectId || !store.hasDiffCommand) return
    store.dispatchCli(["open-diff", subjectId])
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
    store.dispatchCli(args)
  }

  function dismissRemediation(subjectId, requestId) {
    if (!subjectId) return
    var args = ["dismiss-remediation", String(subjectId)]
    if (requestId && String(requestId).trim() !== "") {
      args.push("--request-id=" + String(requestId).trim())
    }
    store.dispatchCli(args)
  }

  function acknowledgeSubject(subjectId) {
    if (!subjectId) return
    store.dispatchCli(["acknowledge", subjectId])
  }

  function promptSubject(subjectId, text, deliveryMode) {
    if (!subjectId || !text) return
    store.clearDraft(subjectId)
    var args = ["prompt", subjectId, text]
    if (deliveryMode === "queue") {
      args.push("--queue")
    } else if (deliveryMode === "steer") {
      args.push("--steer")
    }
    store.dispatchCli(args)
  }

  function stopSubject(subjectId) {
    if (!subjectId) return
    store.dispatchCli(["stop", subjectId])
  }

  function resumeSubject(subjectId, prompt, onResult) {
    if (!subjectId) return
    if (prompt) store.clearDraft(subjectId)
    var args = ["resume", subjectId]
    if (prompt) args.push(prompt)
    store.dispatchCliWithResult("resume", args, "Could not resume chat", onResult)
  }

  function approveSubject(subjectId, requestId, turnId, decision) {
    if (!subjectId || !requestId) {
      console.warn("[CompanionClientStore] approveSubject missing required argument:", subjectId, requestId)
      return
    }
    store.dispatchCli(["approve", subjectId, requestId, turnId || "", decision || "accept"])
  }

  function answerSubject(subjectId, requestId, turnId, answer, questionId) {
    if (!subjectId || !requestId || !answer) {
      console.warn("[CompanionClientStore] answerSubject missing required argument:", subjectId, requestId, answer)
      return
    }
    var args = ["answer", subjectId, requestId, turnId || "", answer]
    if (questionId) {
      args.push("--question-id=" + questionId)
    }
    store.dispatchCli(args)
  }

  function startThread(workspace, prompt) {
    var args = ["start"]
    if (workspace && workspace.trim() !== "") {
      args.push("--workspace=" + workspace.trim())
    }
    if (prompt && prompt.trim() !== "") {
      args.push("--prompt=" + prompt.trim())
    }
    store.dispatchCli(args)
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

      if (workspace !== "") args.push("--workspace=" + workspace)
      if (providerId !== "") args.push("--provider=" + providerId)
      if (providerInstanceId !== "") args.push("--instance=" + providerInstanceId)
      if (model !== "") args.push("--model=" + model)
      if (prompt !== "") args.push("--prompt=" + prompt)
    }

    store.dispatchCliWithResult("start", args, "Could not start chat", onResult)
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
          "Could not start Tomigarchy Builder chat"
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
        store.lastLaunchConfig = Helpers.normalizeLastLaunchConfig(parsed.context.lastLaunch)
        store.scratchWorkspaceDir = typeof parsed.context.scratchWorkspaceDir === "string"
          ? parsed.context.scratchWorkspaceDir
          : ""
        store.historicalSearchResults = Array.isArray(parsed.context.historicalThreads)
          ? parsed.context.historicalThreads
          : []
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
        if (!parsed.historical || !Array.isArray(parsed.historical.threads)) return false
        store.historicalSearchResults = parsed.historical.threads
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

  function configureProvider(setupMode, instanceId, providerId) {
    store.dispatchProviderAuth(["setup", setupMode === "managed" ? "managed" : "existing"], instanceId, providerId)
  }

  function authLogin(instanceId, providerId) {
    store.dispatchProviderAuth(["login"], instanceId, providerId)
  }

  function authLogout(instanceId, providerId) {
    store.dispatchProviderAuth(["logout"], instanceId, providerId)
  }
}
