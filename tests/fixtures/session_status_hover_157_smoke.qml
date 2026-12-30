import Quickshell
import QtQuick
import QtQuick.Window
import qs.Commons as Commons
import "SessionPresentation.js" as SessionPresentation

ShellRoot {
  id: harness
  property bool passed: true
  property var restoredIds: []
  property var selectedIds: []

  Window {
    id: win
    visible: true
    width: 440
    height: 760
    color: Commons.Color.background

    Item {
      id: scene
      anchors.fill: parent
    }
  }

  Component {
    id: testControllerComp
    QtObject {
      property var snapshot: null
      property string selectedChatId: ""
      property bool detached: false
      property bool newSessionOpen: false
      property bool hasNewSessionDraft: false
      property var newSessionDraft: null
      property bool hasDiffCommand: false
      property string scratchWorkspaceDir: "/tmp/tomigarchy-scratch"
      property var detailsByKey: ({})
      property var expandedDetailKeys: ({})
      property var pendingActions: ({})
      property var inlineErrors: ({})
      property var historyBySubject: ({})
      property var activeChats: []
      function openNewSession() { newSessionOpen = true }
      function closeNewSession() { newSessionOpen = false }
      function discardNewSessionDraft() { hasNewSessionDraft = false; newSessionDraft = null }
      function selectSubject(id) {
        selectedChatId = id
        harness.selectedIds = harness.selectedIds.concat([id])
      }
      function goBackToMenu() { selectedChatId = "" }
      function restoreSubject(subj) {
        if (subj && subj.id) {
          harness.restoredIds = harness.restoredIds.concat([subj.id])
        }
      }
      function fetchHistory() {}
      function open() {}
      function close() {}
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

  function hasVisibleText(rootItem, substr) {
    if (!rootItem || !rootItem.visible) return false
    if (typeof rootItem.text === "string" && rootItem.text.indexOf(substr) !== -1) return true
    var kids = rootItem.children || []
    for (var i = 0; i < kids.length; i++) {
      if (hasVisibleText(kids[i], substr)) return true
    }
    return false
  }

  function makeSnapshot(disableWorkAccount) {
    return {
      schemaVersion: 1,
      revision: 1,
      generatedAt: new Date().toISOString(),
      engine: {
        mode: "managed-headless",
        connected: true,
        providers: [
          { instanceId: "codex:main", providerId: "codex", label: "Codex", status: "ready", enabled: true },
          { instanceId: "claude:work", providerId: "claudeAgent", label: "Claude (Work)", status: disableWorkAccount ? "disabled" : "ready", enabled: !disableWorkAccount }
        ]
      },
      aggregate: {
        priority: "attention",
        freshness: "current",
        hasStaleSubjects: false,
        hasUnknownSubjects: false,
        counts: { total: 7, attention: 2, failed: 1, unreadOutcome: 2, running: 3, idle: 3, stale: 0, unknown: 0 }
      },
      subjects: [
        {
          schemaVersion: 1,
          id: "sub-approval",
          key: { environmentId: "env", kind: "agent-thread", providerId: "codex", providerInstanceId: "codex:main", nativeId: "a1" },
          kind: "agent-thread", coverage: "managed", freshness: "current", execution: "running",
          attention: [{ kind: "approval", requestId: "r1", turnId: "t1", live: true, prompt: "Run command?", choices: [{ id: "accept", label: "Accept", style: "accent" }] }],
          capabilities: ["prompt", "approve", "stop"],
          title: "Review the session picker with an extraordinarily long title that must elide cleanly on narrow widths",
          model: "gpt-5.3-codex",
          workspaceLabel: "raw-tomigarchy",
          workspaceDir: "/tmp/ws-tomigarchy"
        },
        {
          schemaVersion: 1,
          id: "sub-question",
          key: { environmentId: "env", kind: "agent-thread", providerId: "claudeAgent", providerInstanceId: "claude:work", nativeId: "q1" },
          kind: "agent-thread", coverage: "managed", freshness: "current", execution: "running",
          attention: [{ kind: "answer", requestId: "r2", turnId: "t2", live: true, prompt: "Which port?", choices: [{ id: "3000", label: "3000" }] }],
          capabilities: ["prompt", "answer", "stop"],
          title: "Check keyboard shortcuts",
          model: "claude-sonnet-4-5",
          workspaceLabel: "raw-tomigarchy",
          workspaceDir: "/tmp/ws-tomigarchy"
        },
        {
          schemaVersion: 1,
          id: "sub-running-scratch",
          key: { environmentId: "env", kind: "agent-thread", providerId: "claudeAgent", providerInstanceId: "claude:work", nativeId: "s1" },
          kind: "agent-thread", coverage: "managed", freshness: "current", execution: "running",
          attention: [],
          capabilities: ["prompt", "stop"],
          title: "Explore RSS reader ideas",
          model: "claude-sonnet-4-5",
          isScratch: true,
          workspaceLabel: "No project",
          workspaceDir: "/tmp/tomigarchy-scratch/scratch-2026-12-15-9a8b7c"
        },
        {
          schemaVersion: 1,
          id: "sub-failed",
          key: { environmentId: "env", kind: "agent-thread", providerId: "codex", providerInstanceId: "codex:main", nativeId: "f1" },
          kind: "agent-thread", coverage: "managed", freshness: "current", execution: "idle",
          attention: [],
          unreadOutcome: { turnId: "t3", result: "failed", unread: true },
          capabilities: ["prompt", "acknowledge"],
          title: "Fix button focus states",
          model: "gpt-5.3-mini",
          workspaceLabel: "design-system",
          workspaceDir: "/tmp/ws-design"
        },
        {
          schemaVersion: 1,
          id: "sub-unread",
          key: { environmentId: "env", kind: "agent-thread", providerId: "claudeAgent", providerInstanceId: "claude:work", nativeId: "u1" },
          kind: "agent-thread", coverage: "managed", freshness: "current", execution: "idle",
          attention: [],
          unreadOutcome: { turnId: "t4", result: "completed", unread: true },
          capabilities: ["prompt", "acknowledge"],
          title: "Polish the tray menu",
          model: "claude-opus-4-5",
          workspaceLabel: "raw-tomigarchy",
          workspaceDir: "/tmp/ws-tomigarchy"
        },
        {
          schemaVersion: 1,
          id: "sub-idle",
          key: { environmentId: "env", kind: "agent-thread", providerId: "codex", providerInstanceId: "codex:main", nativeId: "i1" },
          kind: "agent-thread", coverage: "managed", freshness: "current", execution: "idle",
          attention: [],
          capabilities: ["prompt", "settle"],
          title: "Document the design tokens",
          model: "gpt-5.3-codex",
          workspaceLabel: "design-system",
          workspaceDir: "/tmp/ws-design"
        },
        {
          schemaVersion: 1,
          id: "sub-historic-scratch",
          key: { environmentId: "env", kind: "agent-thread", providerId: "codex", providerInstanceId: "codex:main", nativeId: "h1" },
          kind: "agent-thread", coverage: "managed", freshness: "current", execution: "idle",
          settled: true,
          attention: [],
          capabilities: ["prompt", "unsettle"],
          title: "Compare local databases",
          model: "gpt-5.3-codex",
          isScratch: true,
          workspaceLabel: "No project",
          workspaceDir: "/tmp/tomigarchy-scratch/scratch-2026-12-10-112233"
        }
      ]
    }
  }

  property var testCtrl: null
  property var testView: null

  function setupView() {
    harness.testCtrl = testControllerComp.createObject(harness)
    harness.testCtrl.snapshot = makeSnapshot(false)
    var viewComp = Qt.createComponent(Qt.resolvedUrl("CompanionChatsView.qml"))
    if (viewComp.status !== Component.Ready) {
      fail("CompanionChatsView compile error: " + viewComp.errorString())
      return
    }
    harness.testView = viewComp.createObject(scene, {
      shell: harness.testCtrl,
      store: harness.testCtrl,
      sessionFilter: "all",
      width: 440
    })
    if (!harness.testView) {
      fail("Failed to create CompanionChatsView")
      return
    }
    harness.testView.workspaceEntriesOverride = [
      { id: "w1", path: "/tmp/ws-tomigarchy", name: "Tomigarchy Custom", icon: "\uf121", colour: "accent", available: true },
      { id: "w2", path: "/tmp/ws-design", name: "design-system", icon: "\uf1b2", colour: "foreground", available: true }
    ]
    harness.testView.snapshot = harness.testCtrl.snapshot
  }

  function runChecks() {
    var ctrl = harness.testCtrl
    var view = harness.testView
    if (!ctrl || !view) return

    // 1. AC1: Registered workspace display name + model in subtitle; Scratch omits workspace name and generated folder name
    var approvalSub = findByObjectName(view, "chatCardSubtitle_sub-approval")
    if (!approvalSub || approvalSub.text !== "Tomigarchy Custom · Codex (Main) · gpt-5.3-codex") {
      fail("Expected custom workspace + provider + model subtitle, got: " + (approvalSub ? approvalSub.text : "null"))
    }
    var scratchSub = findByObjectName(view, "chatCardSubtitle_sub-running-scratch")
    if (!scratchSub || scratchSub.text !== "Claude (Work) · claude-sonnet-4-5") {
      fail("Expected Scratch list subtitle without workspace/folder name, got: " + (scratchSub ? scratchSub.text : "null"))
    }
    if (scratchSub && scratchSub.text.indexOf("9a8b7c") !== -1) {
      fail("Scratch subtitle must never expose generated folder name")
    }
    var scratchCard = findByObjectName(view, "chatCard_sub-running-scratch")
    if (!scratchCard || scratchCard.workspaceInfo.iconEntry.icon !== SessionPresentation.SCRATCH_ICON) {
      fail("Scratch session must use doodle page icon")
    }

    // 2. AC2: All 7 statuses have distinct glyphs, expected labels, tones, and accessible names
    var expected = [
      { id: "sub-approval", kind: "approval", label: "Approval", glyph: "\uf132", tone: "urgent" },
      { id: "sub-question", kind: "question", label: "Question", glyph: "\uf059", tone: "urgent" },
      { id: "sub-failed", kind: "failed", label: "Failed", glyph: "\uf057", tone: "urgent" },
      { id: "sub-unread", kind: "unread", label: "Unread", glyph: "\uf0e0", tone: "accent" },
      { id: "sub-running-scratch", kind: "running", label: "Running", glyph: "\uf04b", tone: "accent" },
      { id: "sub-idle", kind: "idle", label: "Idle", glyph: "\uf10c", tone: "muted" },
      { id: "sub-historic-scratch", kind: "historic", label: "Historic", glyph: "\uf187", tone: "muted" }
    ]
    var glyphsSeen = {}
    var restBg = null
    var restBorder = null
    for (var i = 0; i < expected.length; i++) {
      var exp = expected[i]
      var card = findByObjectName(view, "chatCard_" + exp.id)
      if (!card) {
        fail("Missing card " + exp.id)
        continue
      }
      if (card.statusKind !== exp.kind || card.statusLabel !== exp.label || card.statusInfo.glyph !== exp.glyph || card.statusInfo.tone !== exp.tone) {
        fail("Status mismatch for " + exp.id + ": got " + JSON.stringify(card.statusInfo))
      }
      if (glyphsSeen[exp.glyph]) {
        fail("Duplicate status glyph for " + exp.id)
      }
      glyphsSeen[exp.glyph] = true

      var statusIcon = findByObjectName(card, "chatCardStatusIcon_" + exp.id)
      var statusLbl = findByObjectName(card, "chatCardStatusLabel_" + exp.id)
      var menuBtn = findByObjectName(card, "chatMenuButton_" + exp.id)
      if (!statusIcon || statusIcon.Accessible.name !== exp.label) {
        fail("Missing or wrong Accessible.name on status icon for " + exp.id)
      }
      if (!statusLbl || statusLbl.visible) {
        fail("Status label must be hidden at rest for " + exp.id)
      }
      if (!menuBtn || menuBtn.visible) {
        fail("Overflow ⋯ button must be hidden at rest for " + exp.id)
      }

      // AC3: Neutral card backgrounds and borders match across all 7 states
      if (restBg === null) {
        restBg = String(card.color)
        restBorder = String(card.border.color)
      } else {
        if (String(card.color) !== restBg || String(card.border.color) !== restBorder) {
          fail("Card " + exp.id + " must share neutral background and border at rest")
        }
      }

      // AC3: Equal outer icon insets (~12px) at rest, accounting for glyph padding
      var wsIcon = findByObjectName(card, "chatCardWorkspaceIcon_" + exp.id)
      var statusGlyph = findByObjectName(card, "chatCardStatusGlyph_" + exp.id)
      if (wsIcon && statusIcon && statusGlyph) {
        var leftPt = wsIcon.mapToItem(card, 0, 0)
        var rightPt = statusIcon.mapToItem(card, statusIcon.width, 0)
        var glyphRightPt = statusGlyph.mapToItem(card, statusGlyph.width, 0)
        var leftInset = Math.round(leftPt.x)
        var rightInset = Math.round(card.width - rightPt.x)
        var glyphRightInset = Math.round(card.width - glyphRightPt.x)
        if (Math.abs(leftInset - rightInset) > 1 || Math.abs(glyphRightInset - leftInset) > 2) {
          fail("Outer icon insets mismatch on " + exp.id + ": left=" + leftInset + " right=" + rightInset + " glyphRight=" + glyphRightInset)
        }
      }
    }

    // 3. AC3: Hover reveal, menu retention, Historic Restore reveal, and focus reveal
    var qCard = findByObjectName(view, "chatCard_sub-question")
    var qLbl = findByObjectName(qCard, "chatCardStatusLabel_sub-question")
    var qMenuBtn = findByObjectName(qCard, "chatMenuButton_sub-question")
    qCard.forceHovered = true
    if (!qLbl.visible || !qMenuBtn.visible) {
      fail("Hovering a card must reveal status word and ⋯ button")
    }
    var listMenu = findByObjectName(view, "chatsListActionMenu")
    var qMenuMouse = findByObjectName(qCard, "chatMenuMouseArea_sub-question")
    qMenuMouse.clicked(null)
    if (!listMenu || !listMenu.open) {
      fail("Clicking ⋯ must open session action menu")
    }
    qCard.forceHovered = false
    if (!qCard.actionsRevealed || !qMenuBtn.visible) {
      fail("Card must retain revealed controls while its action menu is open")
    }
    listMenu.closeMenu()
    if (qCard.actionsRevealed || qMenuBtn.visible) {
      fail("Card must collapse controls after menu closes and hover ends")
    }

    // Keyboard focus reveal
    qCard.forceActiveFocus()
    if (!qCard.activeFocus || !qCard.actionsRevealed || !qLbl.visible || !qMenuBtn.visible) {
      fail("Keyboard focus on a card must reveal status word and ⋯ button")
    }

    // Historic Restore hidden at rest, revealed on hover, and triggers restore
    var hCard = findByObjectName(view, "chatCard_sub-historic-scratch")
    var hRestoreBtn = findByObjectName(hCard, "restoreSessionBtn_sub-historic-scratch")
    if (!hRestoreBtn || hRestoreBtn.visible) {
      fail("Historic Restore button must be collapsed at rest")
    }
    hCard.forceHovered = true
    if (!hRestoreBtn.visible) {
      fail("Historic Restore button must reveal on hover")
    }
    var hRestoreMouse = findByObjectName(hCard, "restoreSessionMouseArea_sub-historic-scratch")
    hRestoreMouse.clicked(null)
    if (harness.restoredIds.indexOf("sub-historic-scratch") === -1) {
      fail("Clicking Historic Restore must invoke restoreSubject")
    }
    hCard.forceHovered = false

    // 4. AC2: Disabled account rules from #153 mute Question and Unread on claude:work
    ctrl.snapshot = makeSnapshot(true)
    view.snapshot = ctrl.snapshot
    var mutedQ = findByObjectName(view, "chatCard_sub-question")
    var mutedU = findByObjectName(view, "chatCard_sub-unread")
    if (!mutedQ || mutedQ.statusKind !== "running" || mutedQ.statusLabel !== "Running") {
      fail("Disabled account must mute Question to Running, got: " + (mutedQ ? mutedQ.statusKind : "null"))
    }
    if (!mutedU || mutedU.statusKind !== "idle" || mutedU.statusLabel !== "Idle") {
      fail("Disabled account must mute Unread to Idle, got: " + (mutedU ? mutedU.statusKind : "null"))
    }
    ctrl.snapshot = makeSnapshot(false)
    view.snapshot = ctrl.snapshot

    // 5. AC1 + AC3: Check both 360px and 440px in Docked and Detached modes + Open Session Detail Header
    var widths = [360, 440]
    var modes = [false, true]
    for (var m = 0; m < modes.length; m++) {
      view.detached = modes[m]
      for (var w = 0; w < widths.length; w++) {
        view.width = widths[w]
        var longCard = findByObjectName(view, "chatCard_sub-approval")
        longCard.forceHovered = true
        var longTitle = findByObjectName(longCard, "chatCardTitle_sub-approval")
        if (!longTitle || longTitle.width <= 0 || longTitle.x + longTitle.width > longCard.width) {
          fail("Long title overflowed at width=" + widths[w] + " detached=" + modes[m])
        }
        longCard.forceHovered = false
      }
    }

    // Detail view for Scratch shows "No project" and doodle page icon (never generated folder name)
    view.selectedSubjectId = "sub-running-scratch"
    var detailSub = findByObjectName(view, "detailSessionSubtitle")
    var detailWsIcon = findByObjectName(view, "detailWorkspaceIcon")
    if (!detailSub || detailSub.text !== "No project · Claude (Work) · claude-sonnet-4-5") {
      fail("Expected Scratch detail subtitle with 'No project', got: " + (detailSub ? detailSub.text : "null"))
    }
    if (detailSub && detailSub.text.indexOf("9a8b7c") !== -1) {
      fail("Scratch detail header must never expose generated folder name")
    }
    if (!detailWsIcon || detailWsIcon.entry.icon !== SessionPresentation.SCRATCH_ICON) {
      fail("Scratch detail header must use doodle page icon")
    }

    // Detail view for registered workspace keeps custom workspace identity visible
    view.selectedSubjectId = "sub-approval"
    if (!detailSub || detailSub.text !== "Tomigarchy Custom · Codex (Main) · gpt-5.3-codex") {
      fail("Expected workspace detail subtitle, got: " + (detailSub ? detailSub.text : "null"))
    }

    view.destroy()
    ctrl.destroy()
  }

  Timer {
    id: setupTimer
    interval: 40
    running: true
    repeat: false
    onTriggered: {
      harness.setupView()
      checkTimer.start()
    }
  }

  Timer {
    id: checkTimer
    interval: 120
    running: false
    repeat: false
    onTriggered: {
      harness.runChecks()
      if (harness.passed) {
        console.log("COMPANION PLUGIN DUAL-SURFACE SMOKE PASS (ISSUE 157 VERIFIED)")
      } else {
        console.error("COMPANION PLUGIN DUAL-SURFACE SMOKE FAILED")
      }
      Quickshell.execDetached(["kill", "-TERM", String(Quickshell.processId)])
    }
  }
}
