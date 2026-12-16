import Quickshell
import QtQuick
import QtQuick.Window
import qs.Commons as Commons
import "ChatListHelpers.js" as ChatHelpers

ShellRoot {
  id: harness
  property bool passed: true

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

  function countByObjectName(rootItem, name) {
    if (!rootItem) return 0
    var count = rootItem.objectName === name ? 1 : 0
    var kids = rootItem.children || []
    for (var i = 0; i < kids.length; i++) {
      count += countByObjectName(kids[i], name)
    }
    return count
  }

  function makeSnapshot(options) {
    var opts = options || {}
    var approvalResolved = opts.approvalResolved === true
    return {
      schemaVersion: 1,
      revision: approvalResolved ? 2 : 1,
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
        priority: approvalResolved ? "attention" : "attention",
        freshness: "current",
        hasStaleSubjects: false,
        hasUnknownSubjects: false,
        counts: { total: 8, attention: approvalResolved ? 1 : 2, failed: 1, unreadOutcome: 2, running: 2, idle: 2, stale: 0, unknown: 0 }
      },
      subjects: [
        {
          schemaVersion: 1,
          id: "sub-approval",
          key: { environmentId: "env", kind: "agent-thread", providerId: "codex", providerInstanceId: "codex:main", nativeId: "a1" },
          kind: "agent-thread", coverage: "managed", freshness: "current", execution: approvalResolved ? "running" : "running",
          attention: approvalResolved ? [] : [{ kind: "approval", requestId: "req-a1", turnId: "t1", live: true, prompt: "Run deploy?", choices: [{ id: "accept", label: "Accept", style: "accent" }] }],
          capabilities: approvalResolved ? ["prompt", "stop"] : ["prompt", "approve", "stop"],
          title: "Delta approval deploy",
          model: "gpt-5.3-codex",
          workspaceLabel: "alpha-app",
          workspaceDir: "/tmp/ws-alpha",
          observedAt: "2026-12-16T10:00:00.000Z"
        },
        {
          schemaVersion: 1,
          id: "sub-question",
          key: { environmentId: "env", kind: "agent-thread", providerId: "claudeAgent", providerInstanceId: "claude:work", nativeId: "q1" },
          kind: "agent-thread", coverage: "managed", freshness: "current", execution: "idle",
          attention: [{ kind: "answer", requestId: "req-q1", turnId: "t2", live: true, prompt: "Which branch?", choices: [] }],
          capabilities: ["prompt", "answer", "settle"],
          title: "Beta question branch",
          model: "claude-sonnet-4-5",
          workspaceLabel: "beta-lib",
          workspaceDir: "/tmp/ws-beta",
          observedAt: "2026-12-16T11:30:00.000Z"
        },
        {
          schemaVersion: 1,
          id: "sub-failed",
          key: { environmentId: "env", kind: "agent-thread", providerId: "codex", providerInstanceId: "codex:main", nativeId: "f1" },
          kind: "agent-thread", coverage: "managed", freshness: "current", execution: "idle",
          attention: [],
          unreadOutcome: { turnId: "t3", result: "failed", unread: true, summary: "Tests failed" },
          capabilities: ["prompt", "acknowledge", "settle"],
          title: "Zeta failed build",
          model: "gpt-5.3-codex",
          workspaceLabel: "alpha-app",
          workspaceDir: "/tmp/ws-alpha",
          observedAt: "2026-12-16T08:00:00.000Z"
        },
        {
          schemaVersion: 1,
          id: "sub-unread",
          key: { environmentId: "env", kind: "agent-thread", providerId: "claudeAgent", providerInstanceId: "claude:work", nativeId: "u1" },
          kind: "agent-thread", coverage: "managed", freshness: "current", execution: "idle",
          attention: [],
          unreadOutcome: { turnId: "t4", result: "completed", unread: true, summary: "Done" },
          capabilities: ["prompt", "acknowledge", "settle"],
          title: "Alpha unread report",
          model: "claude-opus-4-1",
          workspaceLabel: "beta-lib",
          workspaceDir: "/tmp/ws-beta",
          observedAt: "2026-12-16T09:00:00.000Z"
        },
        {
          schemaVersion: 1,
          id: "sub-running",
          key: { environmentId: "env", kind: "agent-thread", providerId: "codex", providerInstanceId: "codex:main", nativeId: "r1" },
          kind: "agent-thread", coverage: "managed", freshness: "current", execution: "running",
          attention: [],
          capabilities: ["prompt", "stop"],
          title: "Gamma running scratch",
          model: "gpt-5.3-codex",
          workspaceLabel: "No project",
          workspaceDir: "/tmp/tomigarchy-scratch/s1",
          isScratch: true,
          observedAt: "2026-12-16T11:45:00.000Z"
        },
        {
          schemaVersion: 1,
          id: "sub-idle",
          key: { environmentId: "env", kind: "agent-thread", providerId: "claudeAgent", providerInstanceId: "claude:work", nativeId: "i1" },
          kind: "agent-thread", coverage: "managed", freshness: "current", execution: "idle",
          attention: [],
          capabilities: ["prompt", "settle"],
          title: "Epsilon idle docs",
          model: "claude-sonnet-4-5",
          workspaceLabel: "alpha-app",
          workspaceDir: "/tmp/ws-alpha",
          observedAt: "2026-12-16T07:00:00.000Z"
        },
        {
          schemaVersion: 1,
          id: "sub-disabled-attn",
          key: { environmentId: "env", kind: "agent-thread", providerId: "claudeAgent", providerInstanceId: "claude:disabled", nativeId: "d1" },
          kind: "agent-thread", coverage: "managed", freshness: "current", execution: "idle",
          attention: [{ kind: "approval", requestId: "req-d1", turnId: "td1", live: true, prompt: "Disabled approval", choices: [] }],
          capabilities: ["prompt", "settle"],
          title: "Disabled account muted approval",
          model: "claude-sonnet-4-5",
          workspaceLabel: "beta-lib",
          workspaceDir: "/tmp/ws-beta",
          observedAt: "2026-12-16T11:55:00.000Z"
        },
        {
          schemaVersion: 1,
          id: "sub-historic",
          key: { environmentId: "env", kind: "agent-thread", providerId: "codex", providerInstanceId: "codex:main", nativeId: "h1" },
          kind: "agent-thread", coverage: "managed", freshness: "current", execution: "idle",
          settled: true,
          settledAt: "2026-12-16T06:00:00.000Z",
          attention: [],
          capabilities: ["unsettle"],
          title: "Historic archive item",
          model: "gpt-5.3-codex",
          workspaceLabel: "alpha-app",
          workspaceDir: "/tmp/ws-alpha",
          observedAt: "2026-12-16T06:00:00.000Z"
        }
      ]
    }
  }

  property var widget1: null
  property var tray1: null
  property var widget2: null
  property var tray2: null

  function findChatsView(rootItem) {
    if (!rootItem) return null
    if (typeof rootItem.statusFilter === "string" && typeof rootItem.sortMode === "string") return rootItem
    var kids = rootItem.children || []
    for (var i = 0; i < kids.length; i++) {
      var found = findChatsView(kids[i])
      if (found) return found
    }
    return null
  }

  Timer {
    id: phase1Timer
    interval: 150
    running: true
    repeat: false
    onTriggered: {
      var widgetComp = Qt.createComponent("CompanionWidget.qml")
      var trayComp = Qt.createComponent("CompanionTrayContent.qml")
      if (widgetComp.status !== Component.Ready || trayComp.status !== Component.Ready) {
        fail("Failed to load components: " + widgetComp.errorString() + " " + trayComp.errorString())
        Qt.quit()
        return
      }

      harness.widget1 = widgetComp.createObject(scene, { width: 340, height: 40 })
      harness.tray1 = trayComp.createObject(scene, {
        width: 340,
        height: 760,
        controller: harness.widget1
      })
      harness.widget1.snapshot = harness.makeSnapshot({ approvalResolved: false })

      var chats = harness.findChatsView(harness.tray1)
      if (!chats) {
        fail("Missing CompanionChatsView inside tray")
        Qt.quit()
        return
      }

      // 1. Default state: Show=active, Status=any, Group=none, Sort=recent
      if (chats.sessionFilter !== "active" || chats.statusFilter !== "any" || chats.groupMode !== "none" || chats.sortMode !== "recent") {
        fail("Unexpected default filter/group/sort state: " + chats.sessionFilter + "/" + chats.statusFilter + "/" + chats.groupMode + "/" + chats.sortMode)
      }

      // 2. AC2: Needs you section appears first, always expanded, contains ONLY non-disabled live approval & question, each exactly once
      var needsYouHeader = harness.findByObjectName(chats, "needsYouSectionHeader")
      var otherHeader = harness.findByObjectName(chats, "otherSessionsSectionHeader")
      if (!needsYouHeader || !needsYouHeader.visible) {
        fail("Needs you header must be visible when matching approvals/questions exist")
      }
      if (!otherHeader || !otherHeader.visible) {
        fail("Other sessions header must be visible when ungrouped below Needs you")
      }
      if (harness.countByObjectName(chats, "chatCard_sub-approval") !== 1 || harness.countByObjectName(chats, "chatCard_sub-question") !== 1) {
        fail("Needs you sessions must appear exactly once")
      }
      // Disabled account with live approval must NOT be in Needs you
      var sections = chats.groupedSubjects
      if (sections.length !== 2 || sections[0].key !== "__needs_you__" || sections[0].subjects.length !== 2) {
        fail("Expected 2 sections with 2 Needs you items (excluding disabled account), got " + JSON.stringify(sections.map(function(s) { return s.key + ":" + s.subjects.length })))
      }
      // Default sort is Recent activity: sub-question (11:30) before sub-approval (10:00) in Needs you
      if (sections[0].subjects[0].id !== "sub-question" || sections[0].subjects[1].id !== "sub-approval") {
        fail("Needs you must sort by Recent activity by default; got " + sections[0].subjects.map(function(s) { return s.id }).join(","))
      }
      // Remaining sessions sorted by Recent activity: disabled-attn (11:55), running (11:45), unread (09:00), failed (08:00), idle (07:00)
      var remIds = sections[1].subjects.map(function(s) { return s.id }).join(",")
      if (remIds !== "sub-disabled-attn,sub-running,sub-unread,sub-failed,sub-idle") {
        fail("Default Recent activity order mismatch: got " + remIds)
      }

      // 3. Open filter popover at narrow width (340px) and verify layout & options
      var popBtn = harness.findByObjectName(chats, "sessionFilterPopoverMouseArea")
      var pop = harness.findByObjectName(chats, "sessionFilterPopover")
      popBtn.clicked(null)
      if (!pop || !pop.visible) {
        fail("Filter popover must open on click")
      }
      if (pop.width > 340) {
        fail("Filter popover width (" + pop.width + ") must fit within narrow 340px container")
      }
      if (harness.findByObjectName(chats, "groupModePriorityBtn") !== null) {
        fail("Priority must be moved out of GROUP")
      }
      if (!harness.findByObjectName(chats, "groupModeNoneBtn") || !harness.findByObjectName(chats, "sortModePriorityBtn")) {
        fail("Expected groupModeNoneBtn under GROUP and sortModePriorityBtn under SORT")
      }
      if (harness.findByObjectName(chats, "statusFilterHistoricBtn") !== null) {
        fail("Historic must remain under SHOW, not STATUS")
      }

      // 4. AC1: Status filters + search applied BEFORE pinning
      harness.findByObjectName(chats, "statusFilterRunningMouseArea").clicked(null)
      if (chats.groupedSubjects.length !== 1 || chats.groupedSubjects[0].key !== "__flat__") {
        fail("Status=Running must hide Needs you section when no running items are pinned")
      }
      if (chats.groupedSubjects[0].subjects.length !== 1 || chats.groupedSubjects[0].subjects[0].id !== "sub-running") {
        fail("Status=Running must match only running sessions")
      }

      harness.findByObjectName(chats, "statusFilterApprovalMouseArea").clicked(null)
      if (chats.groupedSubjects.length !== 1 || chats.groupedSubjects[0].key !== "__needs_you__" || chats.groupedSubjects[0].subjects.length !== 1 || chats.groupedSubjects[0].subjects[0].id !== "sub-approval") {
        fail("Status=Approval must match only non-disabled approval in Needs you")
      }

      harness.findByObjectName(chats, "statusFilterQuestionMouseArea").clicked(null)
      if (chats.groupedSubjects.length !== 1 || chats.groupedSubjects[0].key !== "__needs_you__" || chats.groupedSubjects[0].subjects[0].id !== "sub-question") {
        fail("Status=Question must match only question in Needs you")
      }

      harness.findByObjectName(chats, "statusFilterFailedMouseArea").clicked(null)
      if (chats.groupedSubjects.length !== 1 || chats.groupedSubjects[0].subjects[0].id !== "sub-failed") {
        fail("Status=Failed must match only failed session")
      }

      harness.findByObjectName(chats, "statusFilterUnreadMouseArea").clicked(null)
      if (chats.groupedSubjects.length !== 1 || chats.groupedSubjects[0].subjects[0].id !== "sub-unread") {
        fail("Status=Unread must match only unread session")
      }

      harness.findByObjectName(chats, "statusFilterIdleMouseArea").clicked(null)
      var idleIds = chats.groupedSubjects[0].subjects.map(function(s) { return s.id }).join(",")
      if (idleIds !== "sub-disabled-attn,sub-idle") {
        fail("Status=Idle must include muted disabled-account idle session + idle session; got " + idleIds)
      }

      // Reset status to Any and test Show=Historic and Show=All
      harness.findByObjectName(chats, "statusFilterAnyMouseArea").clicked(null)
      harness.findByObjectName(chats, "sessionFilterHistoricMouseArea").clicked(null)
      if (chats.groupedSubjects.length !== 1 || chats.groupedSubjects[0].key !== "__flat__" || chats.groupedSubjects[0].subjects[0].id !== "sub-historic") {
        fail("Show=Historic must show only historic sessions with Needs you hidden")
      }
      harness.findByObjectName(chats, "sessionFilterAllMouseArea").clicked(null)
      var allCount = chats.groupedSubjects[0].subjects.length + chats.groupedSubjects[1].subjects.length
      if (allCount !== 8) {
        fail("Show=All must include active and historic sessions (expected 8, got " + allCount + ")")
      }
      harness.findByObjectName(chats, "sessionFilterActiveMouseArea").clicked(null)

      // Search before pinning: searching "Gamma" hides Needs you
      chats.searchQuery = "Gamma"
      if (chats.groupedSubjects.length !== 1 || chats.groupedSubjects[0].key !== "__flat__" || chats.groupedSubjects[0].subjects[0].id !== "sub-running") {
        fail("Search must apply before pinning so non-matching Needs you items are hidden")
      }
      chats.searchQuery = ""

      // 5. AC3: Sorting modes (Oldest, Title A-Z, Priority) + Workspace grouping
      harness.findByObjectName(chats, "sortModeOldestMouseArea").clicked(null)
      var oldestRem = chats.groupedSubjects[1].subjects.map(function(s) { return s.id }).join(",")
      if (oldestRem !== "sub-idle,sub-failed,sub-unread,sub-running,sub-disabled-attn") {
        fail("Oldest activity sort mismatch: got " + oldestRem)
      }

      harness.findByObjectName(chats, "sortModePriorityMouseArea").clicked(null)
      var priRem = chats.groupedSubjects[1].subjects.map(function(s) { return s.id }).join(",")
      if (priRem !== "sub-failed,sub-unread,sub-running,sub-disabled-attn,sub-idle") {
        fail("Priority sort mismatch: got " + priRem)
      }

      harness.findByObjectName(chats, "sortModeTitleMouseArea").clicked(null)
      var titleRem = chats.groupedSubjects[1].subjects.map(function(s) { return s.id }).join(",")
      if (titleRem !== "sub-unread,sub-disabled-attn,sub-idle,sub-running,sub-failed") {
        fail("Title A-Z sort mismatch: got " + titleRem)
      }

      // Group by workspace + Title A-Z
      harness.findByObjectName(chats, "groupModeWorkspaceMouseArea").clicked(null)
      var wsKeys = chats.groupedSubjects.map(function(s) { return s.key }).join(",")
      if (wsKeys !== "__needs_you__,alpha-app,beta-lib,no project") {
        fail("Workspace grouping with Title A-Z order mismatch: got " + wsKeys)
      }
      // Verify within alpha-app (sub-idle "Epsilon..." before sub-failed "Zeta...")
      if (chats.groupedSubjects[1].subjects[0].id !== "sub-idle" || chats.groupedSubjects[1].subjects[1].id !== "sub-failed") {
        fail("Sort within workspace group failed for alpha-app")
      }

      // 6. AC2: Resolving an approval moves it out of Needs you into its workspace group
      harness.widget1.snapshot = harness.makeSnapshot({ approvalResolved: true })
      if (chats.groupedSubjects[0].key !== "__needs_you__" || chats.groupedSubjects[0].subjects.length !== 1 || chats.groupedSubjects[0].subjects[0].id !== "sub-question") {
        fail("Resolved approval must move out of Needs you immediately")
      }
      var alphaIds = chats.groupedSubjects[1].subjects.map(function(s) { return s.id }).join(",")
      if (alphaIds !== "sub-approval,sub-idle,sub-failed") {
        fail("Resolved approval must appear in alpha-app workspace group sorted by Title A-Z; got " + alphaIds)
      }

      // 6b. SPEC-1 & SPEC-2 regression checks: remediation-only attention is NOT pinned in Needs you;
      // multi-attention session (approval + question) matches BOTH Status=Approval and Status=Question and appears once.
      var providers = harness.widget1.snapshot.engine.providers
      var remediationSubj = {
        id: "sub-remediation",
        key: { environmentId: "env", kind: "agent-thread", providerId: "codex", providerInstanceId: "codex:main", nativeId: "rem1" },
        coverage: "managed", execution: "idle",
        attention: [{ kind: "remediation", requestId: "req-rem1", turnId: "tr1", live: true, prompt: "Quota exceeded" }],
        title: "Remediation only",
        observedAt: "2026-12-16T11:59:00.000Z"
      }
      var multiAttnSubj = {
        id: "sub-multi",
        key: { environmentId: "env", kind: "agent-thread", providerId: "codex", providerInstanceId: "codex:main", nativeId: "m1" },
        coverage: "managed", execution: "running",
        attention: [
          { kind: "approval", requestId: "req-m1", turnId: "tm1", live: true, prompt: "Approve?" },
          { kind: "answer", requestId: "req-m2", turnId: "tm1", live: true, prompt: "Question?" }
        ],
        title: "Dual attention session",
        observedAt: "2026-12-16T11:58:00.000Z"
      }
      if (ChatHelpers.isNeedsYouSession(remediationSubj, providers)) {
        fail("Non-approval/non-question attention (e.g. remediation) must NOT be pinned in Needs you")
      }
      var multiApproval = ChatHelpers.filterSessionsByStatus([remediationSubj, multiAttnSubj], "approval", providers)
      var multiQuestion = ChatHelpers.filterSessionsByStatus([remediationSubj, multiAttnSubj], "question", providers)
      if (multiApproval.length !== 1 || multiApproval[0].id !== "sub-multi" || multiQuestion.length !== 1 || multiQuestion[0].id !== "sub-multi") {
        fail("Session with both live approval and question must match both Approval and Question status filters")
      }
      var multiSections = ChatHelpers.buildSessionSections([remediationSubj, multiAttnSubj], { groupMode: "none", sortMode: "recent", providers: providers })
      if (multiSections.length !== 2 || multiSections[0].key !== "__needs_you__" || multiSections[0].subjects.length !== 1 || multiSections[0].subjects[0].id !== "sub-multi" || multiSections[1].subjects[0].id !== "sub-remediation") {
        fail("Multi-attention session must appear once in Needs you while remediation-only stays in Other sessions")
      }

      // 7. AC4: Opening a session never changes its presentation based on grouping
      function collectHeaderTexts(node, out) {
        if (!node || !node.visible) return
        if (typeof node.text === "string" && node.text.trim() !== "") out.push(node.text.trim())
        var kids = node.children || []
        for (var i = 0; i < kids.length; i++) collectHeaderTexts(kids[i], out)
      }
      harness.widget1.selectSubject("sub-running")
      var detailHeader = harness.findByObjectName(chats, "detailChatHeader")
      var groupedTexts = []
      collectHeaderTexts(detailHeader, groupedTexts)
      var groupedJoined = groupedTexts.join(" | ")
      harness.widget1.clearSelectedSubject()
      chats.setGroupMode("none")
      harness.widget1.selectSubject("sub-running")
      var ungroupedTexts = []
      collectHeaderTexts(detailHeader, ungroupedTexts)
      var ungroupedJoined = ungroupedTexts.join(" | ")
      if (!detailHeader || groupedJoined === "" || groupedJoined !== ungroupedJoined || groupedJoined.indexOf("No project") === -1) {
        fail("Detail presentation must not change based on grouping; grouped=" + groupedJoined + " ungrouped=" + ungroupedJoined)
      }
      harness.widget1.clearSelectedSubject()

      // Set persisted state to workspace + title, plus ephemeral search & status, then flush settings to disk
      chats.setGroupMode("workspace")
      chats.setSortMode("title")
      chats.setStatusFilter("failed")
      chats.searchQuery = "temp-search"
      harness.widget1.performSaveSettings()

      phase2Timer.start()
    }
  }

  // Phase 2: Simulate restart by instantiating a fresh CompanionWidget + TrayContent reading persisted companion-settings.json
  Timer {
    id: phase2Timer
    interval: 450
    running: false
    repeat: false
    onTriggered: {
      var widgetComp = Qt.createComponent("CompanionWidget.qml")
      var trayComp = Qt.createComponent("CompanionTrayContent.qml")
      harness.widget2 = widgetComp.createObject(scene, { width: 340, height: 40 })
      harness.tray2 = trayComp.createObject(scene, {
        width: 340,
        height: 760,
        controller: harness.widget2
      })
      harness.widget2.snapshot = harness.makeSnapshot({ approvalResolved: false })
      phase3Timer.start()
    }
  }

  Timer {
    id: phase3Timer
    interval: 350
    running: false
    repeat: false
    onTriggered: {
      var chats2 = harness.findChatsView(harness.tray2)
      if (!chats2) {
        fail("Missing CompanionChatsView after simulated restart")
      } else {
        if (chats2.groupMode !== "workspace" || chats2.sortMode !== "title") {
          fail("Grouping and sorting must persist across restarts; got group=" + chats2.groupMode + " sort=" + chats2.sortMode)
        }
        if (chats2.searchQuery !== "" || chats2.statusFilter !== "any" || chats2.sessionFilter !== "active") {
          fail("Search and status filters must clear on restart; got query=" + chats2.searchQuery + " status=" + chats2.statusFilter + " show=" + chats2.sessionFilter)
        }
      }
      if (harness.passed) {
        console.log("COMPANION PLUGIN DUAL-SURFACE SMOKE PASS (ISSUE 158 VERIFIED)")
      }
      Qt.quit()
    }
  }
}
