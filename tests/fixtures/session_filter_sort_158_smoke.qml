import Quickshell
import QtQuick
import QtQuick.Window
import qs.Commons as Commons
import "AvatarLoader.js" as Helpers
import "ChatListHelpers.js" as ChatHelpers

ShellRoot {
  id: harness
  property bool passed: true
  property var widget1: null
  property var tray1: null
  property var widget2: null
  property var tray2: null

  Window {
    id: win
    visible: true
    width: 340
    height: 760
    color: Commons.Color.background

    Item {
      id: scene
      anchors.fill: parent
    }
  }

  Component {
    id: testWidgetComp
    CompanionWidget {
      function dispatchCli(args) {}
      function dispatchCliWithResult(tag, args, fallbackError, onResult) {
        if (typeof onResult === "function") onResult(true, "")
      }
      function runCliJson(tag, args, onDone) {
        if (typeof onDone === "function") {
          onDone(0, { ok: true, history: { entries: [], nextCursor: null, hasMore: false } })
        }
      }
    }
  }

  function fail(msg) {
    console.error("SMOKE FAIL: " + msg)
    harness.passed = false
  }

  function findByObjectName(rootItem, name) {
    if (!rootItem) return null
    if (rootItem.objectName === name) return rootItem
    var kids = rootItem.children || []
    for (var i = 0; i < kids.length; i++) {
      var found = findByObjectName(kids[i], name)
      if (found) return found
    }
    return null
  }

  function collectCardIds(rootItem, out) {
    if (!rootItem || !rootItem.visible) return
    if (typeof rootItem.objectName === "string" && rootItem.objectName.indexOf("chatCard_") === 0) {
      out.push(rootItem.objectName.slice("chatCard_".length))
    }
    var kids = rootItem.children || []
    for (var i = 0; i < kids.length; i++) {
      collectCardIds(kids[i], out)
    }
  }

  function countOccurrences(list, value) {
    var n = 0
    for (var i = 0; i < list.length; i++) {
      if (list[i] === value) n += 1
    }
    return n
  }

  function makeSnapshot(resolveApproval) {
    return {
      schemaVersion: 1,
      revision: resolveApproval ? 2 : 1,
      generatedAt: "2026-12-16T12:00:00.000Z",
      engine: {
        mode: "managed-headless",
        connected: true,
        providers: [
          { instanceId: "codex:main", providerId: "codex", label: "Codex", status: "ready", enabled: true },
          { instanceId: "claude:work", providerId: "claudeAgent", label: "Claude (Work)", status: "ready", enabled: true },
          { instanceId: "claude:disabled", providerId: "claudeAgent", label: "Claude (Disabled)", status: "disabled", enabled: false }
        ]
      },
      aggregate: {
        priority: "attention",
        freshness: "current",
        hasStaleSubjects: false,
        hasUnknownSubjects: false,
        counts: { total: 8, attention: resolveApproval ? 1 : 2, failed: 1, unreadOutcome: 1, running: 2, idle: 1, stale: 0, unknown: 0 }
      },
      subjects: [
        {
          schemaVersion: 1,
          id: "sub-approval",
          key: { environmentId: "env", kind: "agent-thread", providerId: "codex", providerInstanceId: "codex:main", nativeId: "a1" },
          kind: "agent-thread", coverage: "managed", freshness: "current", execution: "running",
          attention: resolveApproval ? [] : [{ kind: "approval", requestId: "r-app", turnId: "t1", live: true, prompt: "Run deploy?", choices: [{ id: "accept", label: "Accept" }] }],
          capabilities: resolveApproval ? ["prompt", "stop"] : ["prompt", "approve", "stop"],
          title: "Zebra deploy approval",
          model: "gpt-5.3-codex",
          workspaceLabel: "tomigarchy",
          workspaceDir: "/tmp/ws-tomigarchy",
          observedAt: "2026-12-16T11:50:00.000Z"
        },
        {
          schemaVersion: 1,
          id: "sub-question",
          key: { environmentId: "env", kind: "agent-thread", providerId: "claudeAgent", providerInstanceId: "claude:work", nativeId: "q1" },
          kind: "agent-thread", coverage: "managed", freshness: "current", execution: "running",
          attention: [{ kind: "answer", requestId: "r-q", turnId: "t2", live: true, prompt: "Which port?", choices: [{ id: "3000", label: "3000" }] }],
          capabilities: ["prompt", "answer", "stop"],
          title: "Alpha port question",
          model: "claude-sonnet-4-5",
          workspaceLabel: "design-system",
          workspaceDir: "/tmp/ws-design",
          observedAt: "2026-12-16T11:55:00.000Z"
        },
        {
          schemaVersion: 1,
          id: "sub-disabled-approval",
          key: { environmentId: "env", kind: "agent-thread", providerId: "claudeAgent", providerInstanceId: "claude:disabled", nativeId: "d1" },
          kind: "agent-thread", coverage: "managed", freshness: "current", execution: "running",
          attention: [{ kind: "approval", requestId: "r-dis", turnId: "t-d", live: true, prompt: "Muted approval?", choices: [{ id: "accept", label: "Accept" }] }],
          capabilities: ["prompt", "approve", "stop"],
          title: "Muted disabled account run",
          model: "claude-sonnet-4-5",
          workspaceLabel: "backend-api",
          workspaceDir: "/tmp/ws-backend",
          observedAt: "2026-12-16T11:40:00.000Z"
        },
        {
          schemaVersion: 1,
          id: "sub-failed",
          key: { environmentId: "env", kind: "agent-thread", providerId: "codex", providerInstanceId: "codex:main", nativeId: "f1" },
          kind: "agent-thread", coverage: "managed", freshness: "current", execution: "idle",
          attention: [],
          unreadOutcome: { turnId: "t3", result: "failed", unread: true },
          capabilities: ["prompt", "acknowledge"],
          title: "Charlie failed build",
          model: "gpt-5.3-mini",
          workspaceLabel: "design-system",
          workspaceDir: "/tmp/ws-design",
          observedAt: "2026-12-16T11:10:00.000Z"
        },
        {
          schemaVersion: 1,
          id: "sub-unread",
          key: { environmentId: "env", kind: "agent-thread", providerId: "claudeAgent", providerInstanceId: "claude:work", nativeId: "u1" },
          kind: "agent-thread", coverage: "managed", freshness: "current", execution: "idle",
          attention: [],
          unreadOutcome: { turnId: "t4", result: "completed", unread: true },
          capabilities: ["prompt", "acknowledge"],
          title: "Bravo unread summary",
          model: "claude-opus-4-6",
          workspaceLabel: "tomigarchy",
          workspaceDir: "/tmp/ws-tomigarchy",
          observedAt: "2026-12-16T11:30:00.000Z"
        },
        {
          schemaVersion: 1,
          id: "sub-running",
          key: { environmentId: "env", kind: "agent-thread", providerId: "codex", providerInstanceId: "codex:main", nativeId: "r1" },
          kind: "agent-thread", coverage: "managed", freshness: "current", execution: "running",
          attention: [],
          capabilities: ["prompt", "stop"],
          title: "Echo running scratch",
          model: "gpt-5.3-codex",
          isScratch: true,
          workspaceLabel: "No project",
          workspaceDir: "/tmp/tomigarchy-scratch/scratch-1",
          observedAt: "2026-12-16T11:59:00.000Z"
        },
        {
          schemaVersion: 1,
          id: "sub-idle",
          key: { environmentId: "env", kind: "agent-thread", providerId: "codex", providerInstanceId: "codex:main", nativeId: "i1" },
          kind: "agent-thread", coverage: "managed", freshness: "current", execution: "idle",
          attention: [],
          capabilities: ["prompt", "settle"],
          title: "Delta idle notes",
          model: "gpt-5.3-mini",
          workspaceLabel: "backend-api",
          workspaceDir: "/tmp/ws-backend",
          observedAt: "2026-12-16T10:00:00.000Z"
        },
        {
          schemaVersion: 1,
          id: "sub-historic",
          key: { environmentId: "env", kind: "agent-thread", providerId: "codex", providerInstanceId: "codex:main", nativeId: "h1" },
          kind: "agent-thread", coverage: "managed", freshness: "current", execution: "idle",
          settled: true,
          settledAt: "2026-12-16T09:00:00.000Z",
          attention: [],
          capabilities: ["unsettle"],
          title: "Archive historic session",
          model: "gpt-5.3-codex",
          workspaceLabel: "tomigarchy",
          workspaceDir: "/tmp/ws-tomigarchy",
          observedAt: "2026-12-16T08:50:00.000Z"
        }
      ]
    }
  }

  Timer {
    id: phase1Timer
    interval: 120
    running: true
    repeat: false
    onTriggered: runPhase1()
  }

  Timer {
    id: phase2Timer
    interval: 320
    running: false
    repeat: false
    onTriggered: runPhase2()
  }

  function runPhase1() {
    var trayComp = Qt.createComponent("CompanionTrayContent.qml")
    if (trayComp.status !== Component.Ready) {
      fail("CompanionTrayContent failed to load: " + trayComp.errorString())
      Qt.quit()
      return
    }

    harness.widget1 = testWidgetComp.createObject(scene, { visible: false })
    harness.widget1.snapshot = makeSnapshot(false)
    harness.tray1 = trayComp.createObject(scene, {
      shell: harness.widget1, store: harness.widget1.store, notifications: harness.widget1.notifications, avatars: harness.widget1.avatars,
      width: 340,
      height: 760
    })

    // 0. SPEC-1 regression: multi-request attention session matches both Approval and Question status filters
    var dualAttnSubject = {
      id: "sub-dual-attn",
      key: { environmentId: "env", kind: "agent-thread", providerId: "codex", providerInstanceId: "codex:main", nativeId: "dual" },
      coverage: "managed", freshness: "current", execution: "running",
      title: "Dual request session",
      attention: [
        { kind: "approval", requestId: "r-dual-1", turnId: "t1", live: true, prompt: "Approve?" },
        { kind: "answer", requestId: "r-dual-2", turnId: "t1", live: true, prompt: "Answer?" }
      ]
    }
    var dualProviders = [{ instanceId: "codex:main", providerId: "codex", status: "ready", enabled: true }]
    var dualApprovalMatch = ChatHelpers.filterSessions([dualAttnSubject], { statusFilter: "approval", providers: dualProviders })
    var dualQuestionMatch = ChatHelpers.filterSessions([dualAttnSubject], { statusFilter: "question", providers: dualProviders })
    if (dualApprovalMatch.length !== 1 || dualQuestionMatch.length !== 1) {
      fail("SPEC-1: Multi-request session with approval+answer must match both Approval and Question status filters")
    }

    // 1. Default state: Show=active, Status=any, Group=none, Sort=recent
    var needsHeader = findByObjectName(harness.tray1, "needsYouSectionHeader")
    var otherHeader = findByObjectName(harness.tray1, "otherSessionsSectionHeader")
    if (!needsHeader || !needsHeader.visible) {
      fail("AC2: Needs you section header must be visible when matching approvals/questions exist")
    }
    if (!otherHeader || !otherHeader.visible) {
      fail("AC2: Other sessions header must be visible when Needs you and remaining sessions both exist")
    }

    // Verify Needs you contains sub-question (11:55) then sub-approval (11:50) in Recent order,
    // and sub-disabled-approval is NOT in Needs you (disabled account muted).
    var initialCards = []
    collectCardIds(harness.tray1, initialCards)
    if (initialCards.length !== 7) {
      fail("AC1: Expected 7 active cards (excluding historic), got " + initialCards.length + ": " + JSON.stringify(initialCards))
    }
    if (initialCards[0] !== "sub-question" || initialCards[1] !== "sub-approval") {
      fail("AC2/AC3: Needs you must pin question (11:55) and approval (11:50) first in Recent activity order, got " + JSON.stringify(initialCards.slice(0, 2)))
    }
    if (countOccurrences(initialCards, "sub-approval") !== 1 || countOccurrences(initialCards, "sub-question") !== 1) {
      fail("AC2: Pinned sessions must appear exactly once")
    }
    // Remaining 5 active cards in Recent activity order: sub-running (11:59), sub-disabled-approval (11:40), sub-unread (11:30), sub-failed (11:10), sub-idle (10:00)
    if (initialCards[2] !== "sub-running" || initialCards[3] !== "sub-disabled-approval" || initialCards[4] !== "sub-unread" || initialCards[5] !== "sub-failed" || initialCards[6] !== "sub-idle") {
      fail("AC3: Default Recent activity sort failed for remaining cards: " + JSON.stringify(initialCards.slice(2)))
    }

    // 2. Open filter popover and verify narrow-width geometry + Priority moved out of Group to Sort
    var popBtn = findByObjectName(harness.tray1, "sessionFilterPopoverMouseArea")
    var popover = findByObjectName(harness.tray1, "sessionFilterPopover")
    popBtn.clicked(null)
    if (!popover || !popover.visible) {
      fail("Filter popover failed to open")
    }
    if (popover.x < 0 || (popover.x + popover.width) > 340) {
      fail("Filter popover overflowed narrow 340px width: x=" + popover.x + " w=" + popover.width)
    }
    if (findByObjectName(harness.tray1, "groupModePriorityBtn") !== null) {
      fail("AC3: Priority must be moved out of Group")
    }
    if (!findByObjectName(harness.tray1, "sortModePriorityBtn") || !findByObjectName(harness.tray1, "groupModeNoneBtn")) {
      fail("AC3: Expected sortModePriorityBtn and groupModeNoneBtn in filter menu")
    }

    // 3. AC1: Status filters (Approval, Question, Failed, Unread, Running, Idle) + Historic under Show
    findByObjectName(harness.tray1, "statusFilterApprovalMouseArea").clicked(null)
    var approvalCards = []
    collectCardIds(harness.tray1, approvalCards)
    if (approvalCards.length !== 1 || approvalCards[0] !== "sub-approval") {
      fail("AC1: Approval status filter must match only live non-disabled approval, got " + JSON.stringify(approvalCards))
    }

    findByObjectName(harness.tray1, "statusFilterRunningMouseArea").clicked(null)
    var runningCards = []
    collectCardIds(harness.tray1, runningCards)
    // sub-running + sub-disabled-approval (disabled account falls back to running!)
    if (runningCards.length !== 2 || runningCards.indexOf("sub-running") === -1 || runningCards.indexOf("sub-disabled-approval") === -1) {
      fail("AC1: Running status filter must include running + disabled-account running, got " + JSON.stringify(runningCards))
    }
    if (findByObjectName(harness.tray1, "needsYouSectionHeader") !== null) {
      fail("AC2: Needs you section must hide when empty after filtering")
    }

    // Show=All + Status=Idle must still exclude Historic (Historic remains under Show)
    findByObjectName(harness.tray1, "sessionFilterAllMouseArea").clicked(null)
    findByObjectName(harness.tray1, "statusFilterIdleMouseArea").clicked(null)
    var idleCards = []
    collectCardIds(harness.tray1, idleCards)
    if (idleCards.length !== 1 || idleCards[0] !== "sub-idle") {
      fail("AC1: Status=Idle under Show=All must exclude Historic, got " + JSON.stringify(idleCards))
    }

    // Show=Historic + Status=Any shows Historic session
    findByObjectName(harness.tray1, "statusFilterAnyMouseArea").clicked(null)
    findByObjectName(harness.tray1, "sessionFilterHistoricMouseArea").clicked(null)
    var histCards = []
    collectCardIds(harness.tray1, histCards)
    if (histCards.length !== 1 || histCards[0] !== "sub-historic") {
      fail("AC1: Show=Historic must display historic sessions, got " + JSON.stringify(histCards))
    }

    // Back to Show=All + Status=Any, test search before pinning
    findByObjectName(harness.tray1, "sessionFilterAllMouseArea").clicked(null)
    var searchInput = findByObjectName(harness.tray1, "chatSearchInput")
    searchInput.text = "Zebra"
    searchInput.submitted("Zebra")
    var zebraCards = []
    collectCardIds(harness.tray1, zebraCards)
    if (zebraCards.length !== 1 || zebraCards[0] !== "sub-approval" || !findByObjectName(harness.tray1, "needsYouSectionHeader")) {
      fail("AC1/AC2: Search before pinning must keep matching approval in Needs you only, got " + JSON.stringify(zebraCards))
    }
    searchInput.text = ""
    searchInput.submitted("")

    // 4. AC3: Sorting modes (Oldest, Title A–Z, Priority) + Workspace Grouping
    findByObjectName(harness.tray1, "sessionFilterActiveMouseArea").clicked(null)
    findByObjectName(harness.tray1, "sortModeOldestMouseArea").clicked(null)
    var oldestCards = []
    collectCardIds(harness.tray1, oldestCards)
    if (oldestCards[0] !== "sub-approval" || oldestCards[1] !== "sub-question" || oldestCards[2] !== "sub-idle" || oldestCards[6] !== "sub-running") {
      fail("AC3: Oldest activity sort order incorrect: " + JSON.stringify(oldestCards))
    }

    findByObjectName(harness.tray1, "sortModePriorityMouseArea").clicked(null)
    var prioCards = []
    collectCardIds(harness.tray1, prioCards)
    // Remaining order by Priority: failed (sub-failed) > unread (sub-unread) > running (sub-running, sub-disabled-approval) > idle (sub-idle)
    if (prioCards[2] !== "sub-failed" || prioCards[3] !== "sub-unread" || prioCards[6] !== "sub-idle") {
      fail("AC3: Priority sort order incorrect: " + JSON.stringify(prioCards))
    }

    // Group by workspace + Sort by Title A–Z (will also be persisted for AC4!)
    findByObjectName(harness.tray1, "groupModeWorkspaceMouseArea").clicked(null)
    findByObjectName(harness.tray1, "sortModeTitleMouseArea").clicked(null)
    var wsDesignHeader = findByObjectName(harness.tray1, "workspaceGroupHeader_design-system")
    var wsBackendHeader = findByObjectName(harness.tray1, "workspaceGroupHeader_backend-api")
    var wsNoProjHeader = findByObjectName(harness.tray1, "workspaceGroupHeader_no project")
    var wsTomHeader = findByObjectName(harness.tray1, "workspaceGroupHeader_tomigarchy")
    if (!wsDesignHeader || !wsBackendHeader || !wsNoProjHeader || !wsTomHeader) {
      fail("AC3: Workspace grouping must render headers for remaining workspaces")
    }
    var groupedCards = []
    collectCardIds(harness.tray1, groupedCards)
    if (groupedCards.length !== 7 || countOccurrences(groupedCards, "sub-approval") !== 1 || countOccurrences(groupedCards, "sub-question") !== 1) {
      fail("AC2/AC3: Grouped list must show each session exactly once, got " + JSON.stringify(groupedCards))
    }

    // 5. AC2: Resolving approval moves it out of Needs you into its workspace group
    harness.widget1.snapshot = makeSnapshot(true)
    var afterResolveCards = []
    collectCardIds(harness.tray1, afterResolveCards)
    if (afterResolveCards[0] !== "sub-question" || afterResolveCards[1] === "sub-approval") {
      fail("AC2: Resolved approval must move out of Needs you, got " + JSON.stringify(afterResolveCards))
    }
    if (countOccurrences(afterResolveCards, "sub-approval") !== 1) {
      fail("AC2: Resolved approval must appear once in remaining workspace group")
    }

    // 6. AC4: Opening a session keeps identical detail header regardless of grouping
    harness.widget1.store.selectSubject("sub-unread")
    var headerGrouped = findByObjectName(harness.tray1, "detailSessionSubtitle")
    var groupedSubtitle = headerGrouped ? headerGrouped.text : ""
    harness.widget1.store.clearSelectedSubject()
    findByObjectName(harness.tray1, "groupModeNoneMouseArea").clicked(null)
    harness.widget1.store.selectSubject("sub-unread")
    var headerUngrouped = findByObjectName(harness.tray1, "detailSessionSubtitle")
    var ungroupedSubtitle = headerUngrouped ? headerUngrouped.text : ""
    harness.widget1.store.clearSelectedSubject()
    if (!headerGrouped || !headerUngrouped || groupedSubtitle.indexOf("tomigarchy") === -1 || groupedSubtitle !== ungroupedSubtitle) {
      fail("AC4: Opening a session must preserve workspace identity in detailSessionSubtitle regardless of grouping: '" + groupedSubtitle + "' vs '" + ungroupedSubtitle + "'")
    }

    // Set final persisted preferences (workspace + title) plus non-persisted filters (search + status=failed)
    findByObjectName(harness.tray1, "groupModeWorkspaceMouseArea").clicked(null)
    findByObjectName(harness.tray1, "sortModeTitleMouseArea").clicked(null)
    findByObjectName(harness.tray1, "statusFilterFailedMouseArea").clicked(null)
    searchInput.text = "transient-search"
    searchInput.submitted("transient-search")
    harness.widget1.store.performSaveSettings()

    phase2Timer.start()
  }

  function runPhase2() {
    // Simulate restart: destroy widget1/tray1 and instantiate fresh widget2/tray2 reading companion-settings.json
    if (harness.tray1) harness.tray1.destroy()
    if (harness.widget1) harness.widget1.destroy()

    var trayComp = Qt.createComponent("CompanionTrayContent.qml")
    harness.widget2 = testWidgetComp.createObject(scene, { visible: false })
    harness.widget2.snapshot = makeSnapshot(false)
    harness.tray2 = trayComp.createObject(scene, {
      shell: harness.widget2, store: harness.widget2.store, notifications: harness.widget2.notifications, avatars: harness.widget2.avatars,
      width: 340,
      height: 760
    })

    // Give FileView a moment to load settings
    restartCheckTimer.start()
  }

  Timer {
    id: restartCheckTimer
    interval: 160
    running: false
    repeat: false
    onTriggered: {
      harness.widget2.snapshot = makeSnapshot(false)
      if (harness.widget2.store.sessionGroupMode !== "workspace") {
        fail("AC4: Expected persisted sessionGroupMode='workspace' after restart, got '" + harness.widget2.store.sessionGroupMode + "'")
      }
      if (harness.widget2.store.sessionSortMode !== "title") {
        fail("AC4: Expected persisted sessionSortMode='title' after restart, got '" + harness.widget2.store.sessionSortMode + "'")
      }
      var searchInput2 = findByObjectName(harness.tray2, "chatSearchInput")
      if (!searchInput2 || searchInput2.text !== "") {
        fail("AC4: Search query must clear on restart")
      }
      var popBtn2 = findByObjectName(harness.tray2, "sessionFilterPopoverButton")
      if (!popBtn2 || popBtn2.text !== "Active ▾") {
        fail("AC4: Show & Status filters must reset on restart (expected 'Active ▾', got '" + (popBtn2 ? popBtn2.text : "null") + "')")
      }
      if (!findByObjectName(harness.tray2, "workspaceGroupHeader_design-system")) {
        var cids = []
        collectCardIds(harness.tray2, cids)
        fail("AC4: Persisted workspace grouping must render immediately after restart (cards=" + JSON.stringify(cids) + ")")
      }

      if (harness.passed) {
        console.log("COMPANION PLUGIN DUAL-SURFACE SMOKE PASS (ISSUE 158 VERIFIED)")
      }
      Qt.quit()
    }
  }
}
