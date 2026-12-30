import Quickshell
import QtQuick
import QtQuick.Window
import qs.Commons as Commons
import "SessionPresentation.js" as SessionPresentation
import "ChatListHelpers.js" as ChatHelpers

ShellRoot {
  id: harness
  property bool passed: true
  property var promoteCalls: []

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
      property bool nextPromoteShouldFail: false
      property string nextPromoteError: "Destination already exists: /tmp/projects/Occupied"
      property int notifyWorkspacesChangedCount: 0

      function notifyWorkspacesChanged() { notifyWorkspacesChangedCount += 1 }

      function openNewSession() { newSessionOpen = true }
      function closeNewSession() { newSessionOpen = false }
      function discardNewSessionDraft() { hasNewSessionDraft = false; newSessionDraft = null }
      function selectSubject(id) { selectedChatId = id }
      function goBackToMenu() { selectedChatId = "" }
      function fetchHistory() {}
      function open() {}
      function close() {}
      function promoteSubject(subjectId, name, destinationDir, onResult) {
        harness.promoteCalls = harness.promoteCalls.concat([{
          subjectId: subjectId,
          name: name,
          destinationDir: destinationDir
        }])
        if (nextPromoteShouldFail) {
          nextPromoteShouldFail = false
          if (typeof onResult === "function") onResult(false, nextPromoteError, null)
          return
        }
        var finalDir = destinationDir && destinationDir !== "" ? destinationDir : "/tmp/tomigarchy-scratch/scratch-1"
        if (typeof onResult === "function") {
          onResult(true, "", {
            ok: true,
            result: {
              type: "promoted",
              subjectId: subjectId,
              projectId: "proj-promoted-1",
              workspaceDir: finalDir,
              name: name,
              moved: destinationDir !== ""
            }
          })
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

  function makeSnapshot(scratchPromoted) {
    return {
      schemaVersion: 1,
      revision: scratchPromoted ? 2 : 1,
      generatedAt: new Date().toISOString(),
      engine: {
        mode: "managed-headless",
        connected: true,
        providers: [
          {
            instanceId: "codex:default",
            providerId: "codex",
            label: "Codex",
            enabled: true,
            status: "ready"
          }
        ]
      },
      aggregate: {
        priority: "idle",
        freshness: "current",
        hasStaleSubjects: false,
        hasUnknownSubjects: false,
        counts: { total: 2, attention: 0, failed: 0, unreadOutcome: 0, running: 0, idle: 2, stale: 0, unknown: 0 }
      },
      subjects: [
        {
          schemaVersion: 1,
          id: "env:agent-thread:codex:codex:default:scratch-1",
          key: {
            environmentId: "env",
            kind: "agent-thread",
            providerId: "codex",
            providerInstanceId: "codex:default",
            nativeId: "scratch-1"
          },
          kind: "agent-thread",
          coverage: "managed",
          freshness: "current",
          execution: "idle",
          attention: [],
          capabilities: ["prompt", "settle"],
          title: "Quick Scratch Experiment",
          model: "gpt-5.4",
          isScratch: !scratchPromoted,
          workspaceLabel: scratchPromoted ? "Scratch Promoted" : "No project",
          workspaceDir: "/tmp/tomigarchy-scratch/scratch-1",
          observedAt: "2026-12-16T12:00:00.000Z"
        },
        {
          schemaVersion: 1,
          id: "env:agent-thread:codex:codex:default:proj-1",
          key: {
            environmentId: "env",
            kind: "agent-thread",
            providerId: "codex",
            providerInstanceId: "codex:default",
            nativeId: "proj-1"
          },
          kind: "agent-thread",
          coverage: "managed",
          freshness: "current",
          execution: "idle",
          attention: [],
          capabilities: ["prompt", "settle"],
          title: "Regular Project Session",
          model: "gpt-5.4",
          isScratch: false,
          workspaceLabel: "Tomigarchy",
          workspaceDir: "/tmp/work/tomigarchy",
          observedAt: "2026-12-16T11:00:00.000Z"
        }
      ]
    }
  }

  function runChecks() {
    var ctrl = testControllerComp.createObject(harness)
    ctrl.snapshot = makeSnapshot(false)

    var chatsComp = Qt.createComponent("CompanionChatsView.qml")
    if (chatsComp.status !== Component.Ready) {
      fail("Failed to load CompanionChatsView.qml: " + chatsComp.errorString())
      Qt.quit()
      return
    }

    var view = chatsComp.createObject(scene, {
      width: 440,
      height: 760,
      shell: ctrl,
      store: ctrl,
      snapshot: ctrl.snapshot,
      workspaceEntriesOverride: [
        { id: "ws-1", name: "Tomigarchy", path: "/tmp/work/tomigarchy", icon: "", colour: "accent" }
      ]
    })
    if (!view) {
      fail("Failed to instantiate CompanionChatsView")
      Qt.quit()
      return
    }

    var scratchSubj = ctrl.snapshot.subjects[0]
    var projectSubj = ctrl.snapshot.subjects[1]

    // 1. Menu shows "Turn into project…" ONLY for Scratch sessions
    var scratchMenu = ChatHelpers.buildChatMenuActions(scratchSubj, {
      engineConnected: true,
      scratchWorkspaceDir: ctrl.scratchWorkspaceDir
    })
    var promoteScratchItem = scratchMenu.lifecycle.filter(function(x) { return x.id === "promote" })[0]
    if (!promoteScratchItem || !promoteScratchItem.visible) {
      fail("Expected Turn into project action to be visible for Scratch session")
    }

    var projMenu = ChatHelpers.buildChatMenuActions(projectSubj, {
      engineConnected: true,
      scratchWorkspaceDir: ctrl.scratchWorkspaceDir
    })
    var promoteProjItem = projMenu.lifecycle.filter(function(x) { return x.id === "promote" })[0]
    if (!promoteProjItem || promoteProjItem.visible) {
      fail("Expected Turn into project action to be hidden for non-Scratch session")
    }

    // 2. Open menu on Scratch session and trigger promote -> opens dialog
    var actionMenu = findByObjectName(view, "chatsListActionMenu")
    var dialog = findByObjectName(view, "promoteProjectDialog")
    if (!actionMenu || !dialog) {
      fail("Missing chatsListActionMenu or promoteProjectDialog")
      Qt.quit()
      return
    }

    actionMenu.openForSubject(scratchSubj, 40)
    actionMenu.triggerLifecycle("promote")
    if (actionMenu.open) fail("Expected action menu to close when Turn into project is triggered")
    if (!dialog.open) fail("Expected promote dialog to open")
    if (!dialog.isInPlace) fail("Expected promote dialog to default to existing folder (in-place)")
    if (dialog.destinationPathText !== "/tmp/tomigarchy-scratch/scratch-1") {
      fail("Expected default destination path to be scratch folder, got: " + dialog.destinationPathText)
    }
    if (dialog.destinationExplanation.indexOf("Scratch cleanup") === -1) {
      fail("Expected in-place destination explanation to mention Scratch cleanup")
    }

    // 3. Cancel closes dialog without calling promoteSubject
    dialog.cancelDialog()
    if (dialog.open) fail("Expected cancelDialog to close dialog")
    if (harness.promoteCalls.length !== 0) fail("Cancel must not call promoteSubject")

    // 4. Re-open, choose alternate parent folder, verify live path & explanation, then reset
    dialog.openForSubject(scratchSubj)
    var nameInput = findByObjectName(dialog, "promoteProjectNameInput")
    nameInput.text = "Alpha App"
    dialog.setDestinationParent("/tmp/projects")
    if (dialog.isInPlace) fail("Expected isInPlace=false when alternate parent chosen")
    if (dialog.resolvedDestination !== "/tmp/projects/Alpha App") {
      fail("Expected resolvedDestination=/tmp/projects/Alpha App, got: " + dialog.resolvedDestination)
    }
    if (dialog.destinationExplanation.indexOf("Moves files") === -1) {
      fail("Expected move explanation when alternate destination is selected")
    }

    // 5. Recoverable error keeps dialog open with error text
    ctrl.nextPromoteShouldFail = true
    dialog.submitPromotion()
    if (!dialog.open) fail("Dialog must stay open on recoverable promotion error")
    if (dialog.errorText.indexOf("already exists") === -1) {
      fail("Expected occupied destination error text, got: " + dialog.errorText)
    }

    // 6. Reset to existing folder and promote in-place
    dialog.resetToExistingFolder()
    if (!dialog.isInPlace) fail("Expected resetToExistingFolder to restore in-place mode")
    if (dialog.errorText !== "") fail("Expected resetToExistingFolder to clear errorText")
    nameInput.text = "Scratch Promoted"
    dialog.submitPromotion()
    if (dialog.open) fail("Expected dialog to close on successful promotion")
    var lastCall = harness.promoteCalls[harness.promoteCalls.length - 1]
    if (!lastCall || lastCall.name !== "Scratch Promoted" || lastCall.destinationDir !== "") {
      fail("Unexpected in-place promote call payload: " + JSON.stringify(lastCall))
    }
    if (ctrl.notifyWorkspacesChangedCount < 1) {
      fail("Expected CompanionChatsView to call controller.notifyWorkspacesChanged() after promotion")
    }

    // 7. After promotion, even with workspaceDir still under scratch root, isScratchSession MUST be false
    var updatedSnap = makeSnapshot(true)
    ctrl.snapshot = updatedSnap
    view.snapshot = updatedSnap
    view.workspaceEntriesOverride = [
      { id: "ws-1", name: "Tomigarchy", path: "/tmp/work/tomigarchy", icon: "", colour: "accent" },
      { id: "ws-2", name: "Scratch Promoted", path: "/tmp/tomigarchy-scratch/scratch-1", icon: "", colour: "accent" }
    ]
    var promotedSubj = updatedSnap.subjects[0]
    if (SessionPresentation.isScratchSession(promotedSubj, ctrl.scratchWorkspaceDir)) {
      fail("In-place promoted session under scratch root must not be classified as Scratch")
    }
    var resolvedWs = SessionPresentation.resolveSessionWorkspace(promotedSubj, view.workspaceContext)
    if (resolvedWs.isScratch || resolvedWs.listName !== "Scratch Promoted" || resolvedWs.detailName !== "Scratch Promoted") {
      fail("Expected promoted session list/detail identity to be 'Scratch Promoted', got: " + JSON.stringify(resolvedWs))
    }
    var promotedMenu = ChatHelpers.buildChatMenuActions(promotedSubj, {
      engineConnected: true,
      scratchWorkspaceDir: ctrl.scratchWorkspaceDir
    })
    var promoteAfterItem = promotedMenu.lifecycle.filter(function(x) { return x.id === "promote" })[0]
    if (promoteAfterItem && promoteAfterItem.visible) {
      fail("Promoted session must no longer expose Turn into project in its menu")
    }

    // 8. Verify real CompanionClientStore.promoteSubject invokes onResult and emits snapshotReloadRequested
    var storeComp = Qt.createComponent("CompanionClientStore.qml")
    if (storeComp.status !== Component.Ready) {
      fail("CompanionClientStore failed to load: " + storeComp.errorString())
      Qt.exit(1)
      return
    }
    var realStore = storeComp.createObject(harness)
    var storeReloadCount = 0
    realStore.snapshotReloadRequested.connect(function() { storeReloadCount += 1 })
    var storeCallbackFired = false
    realStore.promoteSubject("env:agent-thread:codex:codex:default:scratch-1", "Store Promoted", "", function(ok, errMsg) {
      storeCallbackFired = true
      if (!ok) {
        fail("Expected real CompanionClientStore.promoteSubject to succeed, got error: " + errMsg)
      }
      if (storeReloadCount < 1) {
        fail("Expected real CompanionClientStore.promoteSubject to emit snapshotReloadRequested")
      }
      realStore.destroy()
      if (harness.passed) {
        console.log("COMPANION PLUGIN DUAL-SURFACE SMOKE PASS (ISSUE 160 VERIFIED)")
        Qt.quit()
      } else {
        Qt.exit(1)
      }
    })
    var storeTimeout = Qt.createQmlObject('import QtQuick; Timer { interval: 4000; repeat: false }', harness)
    storeTimeout.triggered.connect(function() {
      if (!storeCallbackFired) {
        fail("Timed out waiting for real CompanionClientStore.promoteSubject callback")
        Qt.exit(1)
      }
    })
    storeTimeout.start()
  }

  Component.onCompleted: Qt.callLater(runChecks)
}
