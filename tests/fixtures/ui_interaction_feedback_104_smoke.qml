import Quickshell
import QtQuick
import qs.Commons as Commons
import qs.Ui

ShellRoot {
  id: harness
  Item { id: scene; visible: true; width: 900; height: 700 }
  property bool passed: true

  function fail(msg) {
    console.error("SMOKE FAIL (Issue #104): " + msg)
    harness.passed = false
  }

  function assertEq(actual, expected, label) {
    if (actual !== expected) {
      fail(label + " (expected " + JSON.stringify(expected) + ", got " + JSON.stringify(actual) + ")")
    }
  }

  function assertTrue(cond, label) {
    if (!cond) fail(label)
  }

  function findByObjectName(rootItem, name) {
    if (!rootItem) return null
    if (rootItem.objectName === name) return rootItem
    var container = rootItem.contentItem ? rootItem.contentItem : rootItem
    var kids = container.children || []
    for (var i = 0; i < kids.length; i++) {
      var found = findByObjectName(kids[i], name)
      if (found) return found
    }
    return null
  }

  Component {
    id: buttonComponent
    CompanionButton {}
  }

  Component {
    id: avatarPillComponent
    CompanionAvatarPill {}
  }

  Component {
    id: subjectActionsComponent
    CompanionSubjectActions {}
  }

  Component {
    id: widgetComponent
    CompanionWidget {
      property var cliCalls: []
      property var cliQueue: []
      property bool holdCliResponses: false
      property var nextCliResult: ({ code: 0, parsed: { ok: true } })

      function flushNextCli(code, parsed) {
        if (cliQueue.length === 0) return false
        var item = cliQueue.shift()
        if (typeof item.onDone === "function") {
          item.onDone(code, parsed)
        }
        return true
      }

      function runCliJson(tag, args, onDone) {
        if (tag === "history") {
          if (typeof onDone === "function") {
            onDone(0, { ok: true, history: { entries: [], nextCursor: null, hasMore: false } })
          }
          return null
        }
        if (tag === "workspace") {
          if (typeof onDone === "function") {
            onDone(0, { ok: true, workspaceDir: "/tmp/ws-104" })
          }
          return null
        }
        cliCalls = cliCalls.concat([{ tag: tag, args: args }])
        if (holdCliResponses) {
          cliQueue.push({ tag: tag, args: args, onDone: onDone })
          return null
        }
        var res = nextCliResult || { code: 0, parsed: { ok: true } }
        if (typeof onDone === "function") {
          onDone(res.code, res.parsed)
        }
        return null
      }

      function parseSnapshot(rawText) {}
      function handleSnapshotMissing() {}
    }
  }

  Component {
    id: trayComponent
    CompanionTrayContent {}
  }

  function makeSnapshot(opts) {
    var o = opts || {}
    return {
      schemaVersion: 1,
      revision: o.revision || 1,
      generatedAt: "2026-12-03T12:00:00Z",
      engine: { mode: "managed-headless", connected: true, diagnostic: "", providers: [] },
      aggregate: {
        priority: o.hasAttention ? "attention" : (o.running ? "running" : "idle"),
        freshness: "current",
        hasStaleSubjects: false,
        hasUnknownSubjects: false,
        counts: {
          total: 1,
          attention: o.hasAttention ? 1 : 0,
          failed: 0,
          unreadOutcome: o.unread ? 1 : 0,
          running: o.running ? 1 : 0,
          idle: o.running ? 0 : 1,
          stale: 0,
          unknown: 0
        }
      },
      subjects: [
        {
          id: "subj-104",
          title: "UI Feedback Test Chat",
          workspaceLabel: "tomigarchy",
          execution: o.running ? "running" : "idle",
          freshness: "current",
          capabilities: o.running ? ["prompt", "stop"] : ["prompt"],
          unreadOutcome: o.unread ? { unread: true, outcome: "completed" } : null,
          attention: o.hasAttention
            ? [
                {
                  kind: o.attentionKind || "approval",
                  live: true,
                  requestId: "req-104",
                  turnId: "turn-104",
                  questionId: o.attentionKind === "answer" ? "q-104" : "",
                  prompt: o.attentionKind === "answer" ? "Which branch?" : "Run npm test?",
                  choices: o.attentionKind === "answer"
                    ? []
                    : [
                        { id: "accept", label: "Approve", style: "accent" },
                        { id: "decline", label: "Decline", style: "urgent" }
                      ]
                }
              ]
            : []
        }
      ]
    }
  }

  property var w: null
  property var tray: null
  property int stage: 0

  Timer {
    id: runner
    interval: 40
    running: true
    repeat: false
    onTriggered: harness.runStage()
  }

  function runStage() {
    if (stage === 0) {
      console.log("Issue #104 Stage 0: CompanionButton tactile states, disabled/busy suppression, and 2px focus ring...")
      var btn = buttonComponent.createObject(scene, {
        text: "Approve",
        busyText: "Approving...",
        variant: "accent",
        focused: true
      })
      assertTrue(btn !== null, "CompanionButton instantiates")
      assertEq(btn.border.width, 2, "Focused CompanionButton has 2px focus ring")
      assertEq(btn.opacity, 1.0, "Interactive CompanionButton has full opacity")

      var clicks = 0
      btn.clicked.connect(function() { clicks += 1 })
      btn.triggerWithFeedback()
      assertEq(clicks, 1, "triggerWithFeedback emits clicked when interactive")

      btn.busy = true
      assertEq(btn.interactive, false, "Busy CompanionButton is not interactive")
      assertEq(btn.displayText, "Approving...", "Busy CompanionButton displays busyText")
      assertEq(btn.targetOpacity, 0.5, "Busy CompanionButton dims targetOpacity to 0.5")
      btn.triggerWithFeedback()
      assertEq(clicks, 1, "Busy CompanionButton suppresses clicks")
      btn.destroy()

      // Verify CompanionAvatarPill tactile focus ring and busy/disabled suppression
      var pill = avatarPillComponent.createObject(scene, {
        text: "Select",
        busyText: "Working...",
        clickable: true,
        focused: true
      })
      assertTrue(pill !== null && pill.showFocusRing === true, "Focused clickable CompanionAvatarPill shows focus ring")
      pill.busy = true
      assertEq(pill.targetOpacity, 0.5, "Busy CompanionAvatarPill dims opacity to 0.5")
      assertEq(pill.displayText, "Working...", "Busy CompanionAvatarPill displays busyText")
      pill.destroy()

      // Instantiate widget + tray
      w = widgetComponent.createObject(scene, {})
      w.store.actionTimeoutMs = 120
      w.store.confirmedHoldMs = 1200
      w.store.toastInfoDurationMs = 150
      w.store.toastErrorDurationMs = 400
      w.store.userSettings = { diffCommand: "code --diff" }
      w.snapshot = makeSnapshot({ running: false, hasAttention: true, attentionKind: "approval" })
      w.store.openChat("subj-104")
      tray = trayComponent.createObject(scene, {
        width: 420,
        height: 520,
        shell: w, store: w.store, notifications: w.notifications, avatars: w.avatars
      })

      // Stage 1: Quiet on local navigation
      w.store.selectTab("settings")
      w.store.selectTab("chats")
      w.store.openNewSession()
      w.store.closeNewSession()
      assertEq(w.store.activeToast, null, "Local navigation must not emit toasts")

      // Stage 2: Composer pending-lock, duplicate suppression, draft preservation on error, clear on ok
      console.log("Issue #104 Stage 1: Composer pending-lock, draft preservation, and error/success routing...")
      w.holdCliResponses = true
      w.store.setDraft("subj-104", "keep this draft")
      w.store.promptSubject("subj-104", "keep this draft")
      assertTrue(w.store.isActionPending("subj-104", "prompt"), "Prompt action immediately enters pendingActions")
      assertEq(w.store.getDraft("subj-104"), "keep this draft", "Draft is preserved while prompt is in flight")

      var callsBeforeDup = w.cliCalls.length
      w.store.promptSubject("subj-104", "keep this draft")
      assertEq(w.cliCalls.length, callsBeforeDup, "Duplicate prompt submission is suppressed while pending")

      // Fail the prompt -> draft must remain and inline error must be formatted with chat vocabulary
      w.flushNextCli(1, { ok: false, error: "Thread is busy" })
      assertEq(w.store.isActionPending("subj-104", "prompt"), false, "Prompt unlocks on error")
      assertEq(w.store.getDraft("subj-104"), "keep this draft", "Draft is preserved on prompt error")
      assertEq(w.store.getInlineError("subj-104", "prompt"), "Session is busy", "Inline error normalizes Thread -> Session")

      // Retry and succeed -> draft clears, inline error clears, toast appears
      w.store.promptSubject("subj-104", "keep this draft")
      assertEq(w.store.getInlineError("subj-104", "prompt"), "", "Inline error clears on retry")
      w.flushNextCli(0, { ok: true })
      assertEq(w.store.getDraft("subj-104"), "", "Draft clears only after ok: true")
      assertTrue(w.store.activeToast !== null && w.store.activeToast.message === "Sent", "Confirmation toast emitted on prompt success")

      // Keyboard parity: running chat Shift+Enter queues follow-up
      w.snapshot = makeSnapshot({ running: true, hasAttention: false })
      w.store.setDraft("subj-104", "queued follow up")
      w.store.promptSubject("subj-104", "queued follow up", "queue")
      assertEq(w.store.getPendingAction("subj-104", "prompt").label, "Queueing...", "Queue mode sets Queueing... busy label")
      w.flushNextCli(0, { ok: true })
      assertEq(w.store.activeToast.message, "Queued follow-up", "Queue confirmation toast emitted")

      // Stage 3: Attention card pending-lock, confirmed hold, and snapshot reconciliation
      console.log("Issue #104 Stage 2: Attention pending-lock, confirmed hold, and snapshot clearing...")
      w.snapshot = makeSnapshot({ revision: 2, running: true, hasAttention: true, attentionKind: "approval" })
      w.store.approveSubject("subj-104", "req-104", "turn-104", "accept")
      assertTrue(w.store.isActionPending("subj-104", "approve:req-104"), "Approve locks immediately")
      assertEq(w.store.getPendingAction("subj-104", "approve:req-104").label, "Approving...", "Approve shows Approving...")
      w.flushNextCli(0, { ok: true })
      assertEq(w.store.getPendingAction("subj-104", "approve:req-104").phase, "confirmed", "Approve holds confirmed phase until snapshot reflects removal")
      // Now update snapshot without req-104 -> confirmed hold clears immediately
      w.snapshot = makeSnapshot({ revision: 3, running: true, hasAttention: false })
      assertEq(w.store.isActionPending("subj-104", "approve:req-104"), false, "Confirmed hold clears when snapshot removes request")

      // Stage 3b: Resume inline error surfaces inside CompanionSubjectActions
      var subjActions = subjectActionsComponent.createObject(scene, {
        shell: w, store: w.store, notifications: w.notifications, avatars: w.avatars,
        subject: { id: "subj-104", capabilities: ["resume"], unreadOutcome: null }
      })
      w.holdCliResponses = false
      w.nextCliResult = { code: 1, parsed: { ok: false, error: "Thread archive missing" } }
      w.store.resumeSubject("subj-104")
      assertEq(subjActions.resumeErrorText, "Session archive missing", "CompanionSubjectActions surfaces normalized inline resume error")
      subjActions.destroy()

      // Stage 4: External launches (open-artifact, open-diff, workspace shortcuts)
      console.log("Issue #104 Stage 3: External launch confirmation & error toasts...")
      w.holdCliResponses = false
      w.nextCliResult = { code: 0, parsed: { ok: true } }
      w.store.openArtifact("subj-104", "docs/README.md")
      assertEq(w.store.activeToast.message, "Opened README.md", "openArtifact emits basename confirmation toast")
      w.store.openArtifact("subj-104", "../escape.txt")
      assertEq(w.store.activeToast.kind, "error", "Invalid artifact path emits error toast")
      w.store.openDiff("subj-104")
      assertEq(w.store.activeToast.message, "Opened diff", "openDiff emits confirmation toast")

      w.localShortcutSpawnHook = function(actionId, opts) { return true }
      w.executeWorkspaceShortcut({ id: "subj-104" }, "open_terminal")
      assertEq(w.store.activeToast.message, "Opened terminal", "Workspace shortcut emits confirmation toast")
      w.localShortcutSpawnHook = function(actionId, opts) { return false }
      w.executeWorkspaceShortcut({ id: "subj-104" }, "open_editor")
      assertEq(w.store.activeToast.kind, "error", "Failed workspace shortcut emits error toast")

      // Stage 5: Toast latest-wins + click-to-dismiss + safety timeout guard
      console.log("Issue #104 Stage 4: Toast latest-wins, click-to-dismiss, and safety timeout guard...")
      w.store.showToast("First message", "info", "tray")
      w.store.showToast("Latest error", "error", "tray")
      assertEq(w.store.activeToast.message, "Latest error", "Latest-wins toast replaces previous toast")
      assertEq(w.store.activeToast.kind, "error", "Error toast preserves error kind")
      var trayToastMouse = findByObjectName(tray, "trayToastMouseArea")
      assertTrue(trayToastMouse !== null, "trayToastMouseArea exists")
      trayToastMouse.clicked(null)
      assertEq(w.store.activeToast, null, "Clicking error toast dismisses immediately")

      // Trigger a hung CLI action to test safety timeout (120ms)
      w.holdCliResponses = true
      w.store.stopSubject("subj-104")
      assertTrue(w.store.isActionPending("subj-104", "stop"), "Stop enters pendingActions before timeout")

      stage = 1
      runner.interval = 220
      runner.restart()
      return
    }

    if (stage === 1) {
      console.log("Issue #104 Stage 5: Verifying timeout recovery & detached closed-card pet toast routing...")
      assertEq(w.store.isActionPending("subj-104", "stop"), false, "Safety timeout clears hung pending action")
      assertTrue(w.store.activeToast !== null && w.store.activeToast.kind === "error", "Safety timeout surfaces error toast")
      // Late stale callback must be ignored
      w.flushNextCli(0, { ok: true })
      assertEq(w.store.isActionPending("subj-104", "stop"), false, "Late callback after timeout is ignored")

      // Detached mode: grabbing cursor & closed-card pet toast routing
      w.store.dismissToast()
      w.detached = true
      stage = 2
      runner.interval = 80
      runner.restart()
      return
    }

    if (stage === 2) {
      var petWin = w.petWindowItem
      assertTrue(petWin !== null, "Detached CompanionPetWindow loaded")
      if (petWin) {
        petWin.overlayOpen = false
        assertEq(petWin.petMouseRef.cursorShape, Qt.OpenHandCursor, "Unlocked idle detached pet uses Qt.OpenHandCursor")
        petWin.isDraggingPet = true
        assertEq(petWin.petMouseRef.cursorShape, Qt.ClosedHandCursor, "Dragging detached pet uses Qt.ClosedHandCursor")
        petWin.isDraggingPet = false

        // Trigger action while card is closed -> toast routes to pet surface
        w.holdCliResponses = false
        w.nextCliResult = { code: 0, parsed: { ok: true } }
        w.store.approveSubject("subj-104", "req-pet-1", "turn-pet-1", "accept")
        assertTrue(w.store.activeToast !== null, "Closed-card detached action emits toast")
        assertEq(w.store.activeToast.surface, "pet", "Closed-card detached toast routes to pet surface")
        var petToast = findByObjectName(petWin, "petAnchoredToast")
        assertTrue(petToast !== null && petToast.hasToast, "petAnchoredToast displays closed-card toast")

        // When card opens, petAnchoredToast hides
        petWin.overlayOpen = true
        assertEq(petToast.hasToast, false, "petAnchoredToast hides when overlay card opens")
      }

      if (harness.passed) {
        console.log("COMPANION PLUGIN DUAL-SURFACE SMOKE PASS (ISSUE #104 UI INTERACTION FEEDBACK VERIFIED)")
        Qt.quit()
      } else {
        console.error("COMPANION PLUGIN SMOKE FAILED (ISSUE #104)")
        Qt.exit(1)
      }
    }
  }

  Timer {
    interval: 15000
    running: true
    repeat: false
    onTriggered: {
      console.error("COMPANION PLUGIN TIMEOUT SHUTDOWN (ISSUE #104)")
      Qt.exit(1)
    }
  }
}
