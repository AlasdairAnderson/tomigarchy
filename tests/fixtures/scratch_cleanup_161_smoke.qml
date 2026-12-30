import Quickshell
import QtQuick
import QtQuick.Window
import qs.Commons as Commons

ShellRoot {
  id: harness
  property bool passed: true
  property var cleanupCalls: []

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
      property bool soundEnabled: false
      property string terminalCommand: ""
      property string editorCommand: ""
      property string fileManagerCommand: ""
      property string diffCommand: ""
      property var userSettings: ({})
      property var detectedDeveloperTools: ({})
      property string selectedChatId: ""
      property bool detached: false
      property bool hasDiffCommand: false
      property string scratchWorkspaceDir: "/tmp/tomigarchy-scratch"
      property var detailsByKey: ({})
      property var expandedDetailKeys: ({})
      property var pendingActions: ({})
      property var inlineErrors: ({})
      property var historyBySubject: ({})
      property var activeChats: []

      function refreshDetectedDeveloperTools() {}
      function setSoundEnabled(v) { soundEnabled = !!v }
      function setToolOverride() {}
      function selectSubject(id) { selectedChatId = id }
      function goBackToMenu() { selectedChatId = "" }
      function fetchHistory() {}
      function restoreSubject() {}
      function unsettleSubject() {}
      function resumeSubject() {}
      function setScratchCleanup(retention, deleteNonEmpty) {
        harness.cleanupCalls = harness.cleanupCalls.concat([{
          retention: retention,
          deleteNonEmpty: deleteNonEmpty
        }])
        var cur = snapshot && snapshot.settings && snapshot.settings.scratchCleanup
          ? snapshot.settings.scratchCleanup
          : { retention: "never", deleteNonEmpty: false }
        var nextRetention = retention !== undefined ? (retention === "never" ? "never" : Number(retention)) : cur.retention
        var nextDeleteNonEmpty = typeof deleteNonEmpty === "boolean" ? deleteNonEmpty : cur.deleteNonEmpty
        snapshot = harness.makeSnapshot({
          retention: nextRetention,
          deleteNonEmpty: nextDeleteNonEmpty
        }, "cleaned")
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

  function makeSnapshot(cleanupSettings, folderState, settled) {
    var isSettled = settled !== undefined ? settled : true
    var subject = {
      schemaVersion: 1,
      id: "env:agent-thread:codex:codex:default:scratch-161",
      key: {
        environmentId: "env",
        kind: "agent-thread",
        providerId: "codex",
        providerInstanceId: "codex:default",
        nativeId: "scratch-161"
      },
      kind: "agent-thread",
      coverage: "managed",
      freshness: "current",
      execution: "idle",
      settled: isSettled,
      settledAt: isSettled ? "2026-05-01T00:00:00.000Z" : undefined,
      attention: [],
      capabilities: isSettled ? ["prompt", "unsettle"] : ["prompt", "settle"],
      title: "Archived scratch notes",
      isScratch: true,
      workspaceLabel: "No project",
      workspaceDir: "/tmp/tomigarchy-scratch/scratch-161",
      scratchFolderState: folderState,
      observedAt: "2026-05-01T00:00:00.000Z"
    }
    return {
      schemaVersion: 1,
      revision: 1,
      generatedAt: "2026-06-01T00:00:00.000Z",
      engine: {
        mode: "managed-headless",
        connected: true,
        providers: []
      },
      aggregate: {
        priority: "idle",
        freshness: "current",
        hasStaleSubjects: false,
        hasUnknownSubjects: false,
        counts: { total: 1, attention: 0, failed: 0, unreadOutcome: 0, running: 0, idle: 1, stale: 0, unknown: 0 }
      },
      subjects: [subject],
      settings: cleanupSettings ? { scratchCleanup: cleanupSettings } : undefined
    }
  }

  Timer {
    interval: 150
    running: true
    repeat: false
    onTriggered: {
      var ctrl = testControllerComp.createObject(harness)
      ctrl.snapshot = harness.makeSnapshot(null, "cleaned", true)

      var settingsComp = Qt.createComponent("CompanionSettingsView.qml")
      if (settingsComp.status !== Component.Ready) {
        harness.fail("CompanionSettingsView failed to load: " + settingsComp.errorString())
        Qt.quit()
        return
      }
      var settingsView = settingsComp.createObject(scene, {
        width: 380,
        shell: ctrl,
        store: ctrl,
        snapshot: Qt.binding(function() { return ctrl.snapshot })
      })
      if (!settingsView) {
        harness.fail("Could not instantiate CompanionSettingsView")
        Qt.quit()
        return
      }

      // 1. Verify defaults: Never + Off
      if (settingsView.scratchCleanupRetention !== "never") {
        harness.fail("Expected default retention 'never', got " + settingsView.scratchCleanupRetention)
      }
      if (settingsView.scratchCleanupDeleteNonEmpty !== false) {
        harness.fail("Expected default deleteNonEmpty false, got " + settingsView.scratchCleanupDeleteNonEmpty)
      }
      var stateText = harness.findByObjectName(settingsView, "scratchDeleteNonEmptyStateText")
      if (!stateText || stateText.text !== "Off") {
        harness.fail("Expected deleteNonEmpty pill to show Off by default")
      }

      // 2. Verify all retention buttons exist and dispatch setScratchCleanup
      var retentionValues = ["7", "30", "60", "90", "never"]
      for (var i = 0; i < retentionValues.length; i++) {
        var val = retentionValues[i]
        var mouseArea = harness.findByObjectName(settingsView, "scratchRetentionMouse_" + val)
        if (!mouseArea) {
          harness.fail("Missing retention button mouseArea for " + val)
          continue
        }
        mouseArea.clicked(null)
        if (settingsView.scratchCleanupRetention !== val) {
          harness.fail("Expected retention to update to " + val + ", got " + settingsView.scratchCleanupRetention)
        }
      }

      // 3. Verify separate opt-in toggle for non-empty folders
      var nonEmptyMouse = harness.findByObjectName(settingsView, "scratchDeleteNonEmptyMouseArea")
      if (!nonEmptyMouse) {
        harness.fail("Missing scratchDeleteNonEmptyMouseArea")
      } else {
        nonEmptyMouse.clicked(null)
        if (settingsView.scratchCleanupDeleteNonEmpty !== true) {
          harness.fail("Expected deleteNonEmpty to toggle true")
        }
        if (!stateText || stateText.text !== "On") {
          harness.fail("Expected deleteNonEmpty pill to show On after toggle")
        }
      }
      settingsView.destroy()

      // 4. Verify Historic cleaned banner and restored recreated banner in CompanionChatDetailView
      var detailComp = Qt.createComponent("CompanionChatDetailView.qml")
      if (detailComp.status !== Component.Ready) {
        harness.fail("CompanionChatDetailView failed to load: " + detailComp.errorString())
        Qt.quit()
        return
      }
      ctrl.snapshot = harness.makeSnapshot({ retention: 30, deleteNonEmpty: false }, "cleaned", true)
      var detailView = detailComp.createObject(scene, {
        width: 380,
        height: 600,
        shell: ctrl,
        store: ctrl,
        subject: Qt.binding(function() { return ctrl.snapshot.subjects[0] }),
        subjectId: "env:agent-thread:codex:codex:default:scratch-161"
      })
      if (!detailView) {
        harness.fail("Could not instantiate CompanionChatDetailView")
        Qt.quit()
        return
      }

      var historicBannerText = harness.findByObjectName(detailView, "historicSessionBannerText")
      if (!historicBannerText || historicBannerText.text.indexOf("deleted files are unavailable") === -1) {
        harness.fail("Expected Historic banner to explain deleted files are unavailable, got: " + (historicBannerText ? historicBannerText.text : "null"))
      }
      var recreatedBanner = harness.findByObjectName(detailView, "scratchRecreatedBanner")
      if (!recreatedBanner || recreatedBanner.visible !== false) {
        harness.fail("Expected scratchRecreatedBanner to be hidden while still Historic")
      }

      // Switch to restored active state with scratchFolderState === "recreated"
      ctrl.snapshot = harness.makeSnapshot({ retention: 30, deleteNonEmpty: false }, "recreated", false)
      var recreatedBannerText = harness.findByObjectName(detailView, "scratchRecreatedBannerText")
      if (!recreatedBanner || recreatedBanner.visible !== true) {
        harness.fail("Expected scratchRecreatedBanner to be visible after restore")
      }
      if (!recreatedBannerText || recreatedBannerText.text.indexOf("deleted files are unavailable") === -1) {
        harness.fail("Expected scratchRecreatedBanner to explain deleted files are unavailable")
      }

      detailView.destroy()

      // 5. Verify real CompanionClientStore.setScratchCleanup invokes onResult without throwing and emits snapshotReloadRequested
      var storeComp = Qt.createComponent("CompanionClientStore.qml")
      if (storeComp.status !== Component.Ready) {
        harness.fail("CompanionClientStore failed to load: " + storeComp.errorString())
        Qt.exit(1)
        return
      }
      var realStore = storeComp.createObject(harness)
      var storeReloadCount = 0
      realStore.snapshotReloadRequested.connect(function() { storeReloadCount += 1 })
      var storeCallbackFired = false
      realStore.setScratchCleanup(30, true, function(ok, errMsg) {
        storeCallbackFired = true
        if (!ok) {
          harness.fail("Expected real CompanionClientStore.setScratchCleanup to succeed, got error: " + errMsg)
        }
        if (storeReloadCount < 1) {
          harness.fail("Expected real CompanionClientStore.setScratchCleanup to emit snapshotReloadRequested")
        }
        realStore.destroy()
        if (harness.passed) {
          console.log("COMPANION PLUGIN DUAL-SURFACE SMOKE PASS (ISSUE 161 VERIFIED)")
          Qt.quit()
        } else {
          Qt.exit(1)
        }
      })
      var storeTimeout = Qt.createQmlObject('import QtQuick; Timer { interval: 4000; repeat: false }', harness)
      storeTimeout.triggered.connect(function() {
        if (!storeCallbackFired) {
          harness.fail("Timed out waiting for real CompanionClientStore.setScratchCleanup callback")
          Qt.exit(1)
        }
      })
      storeTimeout.start()
    }
  }
}
