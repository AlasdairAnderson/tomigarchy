import Quickshell
import QtQuick
import QtQuick.Window
import qs.Commons as Commons

ShellRoot {
  id: harness
  property bool passed: true
  property var snoozeCalls: []
  property var draftUpdateCalls: []
  property var cancelCalls: []
  property var loadDraftCalls: []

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
      property bool hasDiffCommand: false
      property var detailsByKey: ({})
      property var expandedDetailKeys: ({})
      property var pendingActions: ({})
      property var inlineErrors: ({})
      property var historyBySubjectId: ({})
      property var draftsBySubjectId: ({})
      property var persistedDraftBySubjectId: ({})

      function getDraft(id) {
        return draftsBySubjectId[id] || ""
      }
      function setDraft(id, text) {
        var next = Object.assign({}, draftsBySubjectId)
        next[id] = text
        draftsBySubjectId = next
      }
      function clearDraft(id) { setDraft(id, "") }
      function clearInlineError() {}
      function openChat(id) { selectedChatId = id }
      function fetchChatHistory() {}
      function snoozeSubject(subjectId, mode, draft, onResult) {
        harness.snoozeCalls = harness.snoozeCalls.concat([{
          subjectId: subjectId,
          mode: mode,
          draft: draft
        }])
        var nextPersisted = Object.assign({}, persistedDraftBySubjectId)
        nextPersisted[subjectId] = draft
        persistedDraftBySubjectId = nextPersisted
        if (typeof onResult === "function") onResult(true, "", null)
      }
      function updateSnoozeDraft(subjectId, draft, onResult) {
        harness.draftUpdateCalls = harness.draftUpdateCalls.concat([{
          subjectId: subjectId,
          draft: draft
        }])
        var nextPersisted = Object.assign({}, persistedDraftBySubjectId)
        nextPersisted[subjectId] = draft
        persistedDraftBySubjectId = nextPersisted
        if (typeof onResult === "function") onResult(true, null)
      }
      function cancelSnooze(subjectId, onResult) {
        harness.cancelCalls = harness.cancelCalls.concat([subjectId])
        if (typeof onResult === "function") onResult(true, "", null)
      }
      function loadSnoozeDraft(subjectId, snoozeId, onResult) {
        harness.loadDraftCalls = harness.loadDraftCalls.concat([{
          subjectId: subjectId,
          snoozeId: snoozeId
        }])
        var saved = persistedDraftBySubjectId[subjectId] || ""
        if (saved !== "" && getDraft(subjectId) === "") {
          setDraft(subjectId, saved)
        }
        if (typeof onResult === "function") onResult(true, saved)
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
    if (rootItem.contentItem && rootItem.contentItem !== rootItem) {
      var foundContent = findByObjectName(rootItem.contentItem, name)
      if (foundContent) return foundContent
    }
    return null
  }

  function makeSnapshot(opts) {
    var o = opts || ({})
    var providers = [
      {
        instanceId: "claude:work",
        providerId: "claudeAgent",
        label: "Claude Work",
        enabled: o.workDisabled ? false : true,
        status: o.workDisabled ? "disabled" : (o.workReady ? "ready" : "rate_limited"),
        rateLimitResetAt: (!o.workDisabled && !o.workReady && !o.unknownReset) ? "2099-06-01T12:00:00.000Z" : undefined,
        defaultModel: "claude-sonnet-4-6"
      }
    ]
    if (o.withAlternative) {
      providers.push({
        instanceId: "codex:default",
        providerId: "codex",
        label: "Codex Default",
        enabled: true,
        status: "ready",
        defaultModel: "gpt-5.4"
      })
    }
    return {
      schemaVersion: 1,
      revision: o.revision || 1,
      generatedAt: "2026-12-23T16:00:00.000Z",
      engine: {
        mode: "managed-headless",
        connected: true,
        providers: providers
      },
      settings: { defaultProviderInstanceId: o.withAlternative ? "codex:default" : undefined },
      aggregate: { priority: "attention", freshness: "current", counts: { total: 1, attention: 1 } },
      subjects: [
        {
          schemaVersion: 1,
          id: "env-local|agent-thread|claudeAgent|claude:work|thread-151",
          key: {
            environmentId: "env-local",
            kind: "agent-thread",
            providerId: "claudeAgent",
            providerInstanceId: "claude:work",
            nativeId: "thread-151"
          },
          kind: "agent-thread",
          coverage: "managed",
          freshness: "current",
          execution: "idle",
          title: "Snooze flow session",
          model: "claude-sonnet-4-6",
          capabilities: ["prompt", "approve"],
          attention: [
            {
              requestId: "approval-unrelated",
              kind: "approval",
              turnId: "turn-1",
              live: true,
              summary: "Approve unrelated command"
            }
          ],
          snooze: o.snooze || undefined
        }
      ]
    }
  }

  Component.onCompleted: {
    var subjId = "env-local|agent-thread|claudeAgent|claude:work|thread-151"
    var ctrl = testControllerComp.createObject(harness)
    ctrl.selectedChatId = subjId
    ctrl.setDraft(subjId, "Initial editable draft")

    var detailComp = Qt.createComponent("CompanionChatDetailView.qml")
    if (detailComp.status !== Component.Ready) {
      fail("CompanionChatDetailView failed to load: " + detailComp.errorString())
      Qt.quit()
      return
    }
    var detail = detailComp.createObject(scene, {
      width: 440,
      height: 760,
      shell: ctrl, store: ctrl,
      snapshot: Qt.binding(function() { return ctrl.snapshot }),
      subjectId: subjId,
      subject: Qt.binding(function() { return ctrl.snapshot && ctrl.snapshot.subjects ? ctrl.snapshot.subjects[0] : null }),
      providersList: Qt.binding(function() { return ctrl.snapshot && ctrl.snapshot.engine ? ctrl.snapshot.engine.providers : [] }),
      draftMode: false
    })

    // 1. Disabled account MUST NEVER offer Snooze
    ctrl.snapshot = makeSnapshot({ revision: 1, workDisabled: true, withAlternative: true })
    var snoozeBtn = findByObjectName(detail, "handoffSnoozeBtn")
    if (snoozeBtn && snoozeBtn.visible) {
      fail("Snooze button must never be visible for a disabled account")
    }

    // 2. Rate-limited account WITH ready alternative offers Snooze
    ctrl.snapshot = makeSnapshot({ revision: 2, withAlternative: true })
    snoozeBtn = findByObjectName(detail, "handoffSnoozeBtn")
    if (!snoozeBtn || !snoozeBtn.visible) {
      fail("Snooze button must be visible for a rate-limited account with alternative")
    }

    // 3. Rate-limited account WITHOUT ready alternative STILL offers Snooze
    ctrl.snapshot = makeSnapshot({ revision: 3, withAlternative: false, unknownReset: true })
    var blockedRow = findByObjectName(detail, "handoffBlockedRow")
    if (!blockedRow || !blockedRow.visible) {
      fail("Expected blockedRow visible when no alternative exists")
    }
    if (!snoozeBtn || !snoozeBtn.visible) {
      fail("Snooze button must still be visible when no ready alternative exists")
    }

    // 4. Open Snooze menu and click Remind me
    var snoozeMouse = findByObjectName(detail, "handoffSnoozeMouse")
    snoozeMouse.clicked(null)
    var snoozeMenu = findByObjectName(detail, "handoffSnoozeMenu")
    if (!snoozeMenu || !snoozeMenu.visible) {
      fail("Snooze menu did not open")
    }
    var remindMouse = findByObjectName(detail, "snoozeRemindMeMouse")
    remindMouse.clicked(null)
    if (harness.snoozeCalls.length !== 1 || harness.snoozeCalls[0].mode !== "remind" || harness.snoozeCalls[0].draft !== "Initial editable draft") {
      fail("Expected snoozeSubject(remind) call with current draft, got " + JSON.stringify(harness.snoozeCalls))
    }

    // 5. Active snooze hides handoff/blocked rows, shows Undo, keeps draft editable, and preserves unrelated approval
    ctrl.snapshot = makeSnapshot({
      revision: 4,
      withAlternative: true,
      snooze: {
        id: "snz-1",
        mode: "remind",
        status: "active",
        providerInstanceId: "claude:work",
        createdAt: "2026-12-23T16:00:00.000Z",
        updatedAt: "2026-12-23T16:00:00.000Z",
        hasDraft: true
      }
    })
    var routeRow = findByObjectName(detail, "handoffRouteRow")
    var snoozedRow = findByObjectName(detail, "handoffSnoozedRow")
    var undoBtn = findByObjectName(detail, "snoozeUndoBtn")
    var promptInput = findByObjectName(detail, "chatDetailPromptInput")
    var sendBtn = findByObjectName(detail, "composerActionBtn_send")
    if (routeRow && routeRow.visible) fail("Handoff route row must be hidden while snoozed")
    if (blockedRow && blockedRow.visible) fail("Blocked row must be hidden while snoozed")
    if (!snoozedRow || !snoozedRow.visible) fail("Snoozed reminder row must be visible")
    if (!undoBtn || !undoBtn.visible) fail("Undo button must be visible while snoozed")
    if (!promptInput || !promptInput.enabled) fail("Draft input must remain editable while snoozed")
    if (!sendBtn || !sendBtn.disabled) fail("Send button must be disabled while snoozed with Remind me")
    if (!detail.unrenderedLiveAttention || detail.unrenderedLiveAttention.length !== 1 || detail.unrenderedLiveAttention[0].requestId !== "approval-unrelated") {
      fail("Unrelated approval attention request must remain visible while snoozed")
    }

    // 5b. Clock-only ready transition MUST keep snoozed bar, Undo, editable draft, and send-disable guard active until snooze transitions to notified
    ctrl.snapshot = makeSnapshot({
      revision: 5,
      workReady: true,
      withAlternative: true,
      snooze: {
        id: "snz-1",
        mode: "remind",
        status: "active",
        providerInstanceId: "claude:work",
        createdAt: "2026-12-23T16:00:00.000Z",
        updatedAt: "2026-12-23T16:00:00.000Z",
        hasDraft: true
      }
    })
    if (!snoozedRow || !snoozedRow.visible) fail("Snoozed row must stay visible on clock-only ready before confirmation")
    if (!undoBtn || !undoBtn.visible) fail("Undo button must stay visible on clock-only ready before confirmation")
    if (!sendBtn || !sendBtn.disabled) fail("Send button must stay disabled while snooze is still active")

    // Edit draft while snoozed and click Undo -> flushes draft sync and dispatches cancelSnooze
    promptInput.text = "Updated draft while snoozed"
    var undoMouse = findByObjectName(detail, "snoozeUndoMouse")
    undoMouse.clicked(null)
    if (harness.draftUpdateCalls.length < 1 || harness.draftUpdateCalls[harness.draftUpdateCalls.length - 1].draft !== "Updated draft while snoozed") {
      fail("Expected edited draft to flush via updateSnoozeDraft before Undo")
    }
    if (harness.cancelCalls.length !== 1 || harness.cancelCalls[0] !== subjId) {
      fail("Expected cancelSnooze call on Undo")
    }

    // 6. Real CompanionNotificationRouter: notifies once on active -> notified, never repeats on duplicate or app restart
    var routerComp = Qt.createComponent("CompanionNotificationRouter.qml")
    if (routerComp.status !== Component.Ready) {
      fail("CompanionNotificationRouter failed to load: " + routerComp.errorString())
    } else {
      var router = routerComp.createObject(harness, {
        isPrimaryNotificationOwner: true,
        detached: false,
        isDetachedOnFocusedMonitor: false,
        dndOverride: false
      })
      router.snapshot = makeSnapshot({
        revision: 10,
        snooze: { id: "snz-rec-1", mode: "remind", status: "active", providerInstanceId: "claude:work", hasDraft: true }
      })
      if (router.desktopNotificationCount !== 0) {
        fail("Active snooze must not trigger notification")
      }
      router.snapshot = makeSnapshot({
        revision: 11,
        workReady: true,
        snooze: { id: "snz-rec-1", mode: "remind", status: "notified", providerInstanceId: "claude:work", hasDraft: true }
      })
      if (router.desktopNotificationCount !== 1) {
        fail("Expected exactly 1 notification on confirmed recovery, got " + router.desktopNotificationCount)
      }
      // Duplicate snapshot does not re-notify
      router.snapshot = makeSnapshot({
        revision: 12,
        workReady: true,
        snooze: { id: "snz-rec-1", mode: "remind", status: "notified", providerInstanceId: "claude:work", hasDraft: true }
      })
      if (router.desktopNotificationCount !== 1) {
        fail("Duplicate notified snapshot must not repeat notification")
      }
      // Fresh router (app restart AFTER delivery) seeing reminderDelivered:true fires 0 notifications
      var restartedRouter = routerComp.createObject(harness, {
        isPrimaryNotificationOwner: true,
        detached: false,
        isDetachedOnFocusedMonitor: false,
        dndOverride: false
      })
      restartedRouter.snapshot = makeSnapshot({
        revision: 13,
        workReady: true,
        snooze: { id: "snz-rec-1", mode: "remind", status: "notified", reminderDelivered: true, providerInstanceId: "claude:work", hasDraft: true }
      })
      if (restartedRouter.desktopNotificationCount !== 0) {
        fail("Restarted router must not re-notify an already delivered reminder")
      }
      // Fresh router (reboot recovery BEFORE app connected) seeing undelivered notified snooze fires ONCE
      var rebootDeliveredCalls = []
      var rebootRouter = routerComp.createObject(harness, {
        isPrimaryNotificationOwner: true,
        detached: false,
        isDetachedOnFocusedMonitor: false,
        dndOverride: false
      })
      rebootRouter.snoozeReminderDelivered.connect(function(sid, snzId) {
        rebootDeliveredCalls.push({ sid: sid, snzId: snzId })
      })
      rebootRouter.snapshot = makeSnapshot({
        revision: 14,
        workReady: true,
        snooze: { id: "snz-reboot-1", mode: "remind", status: "notified", providerInstanceId: "claude:work", hasDraft: true }
      })
      if (rebootRouter.desktopNotificationCount !== 1 || rebootDeliveredCalls.length !== 1) {
        fail("Expected offline/reboot recovery reminder to notify once and emit snoozeReminderDelivered")
      }
    }

    // 7. Real CompanionClientStore & CompanionWidget wiring verification (CODING_STANDARDS.md)
    var storeComp = Qt.createComponent("CompanionClientStore.qml")
    if (storeComp.status !== Component.Ready) {
      fail("CompanionClientStore failed to load: " + storeComp.errorString())
    } else {
      var realCliCalls = []
      var realStore = storeComp.createObject(harness, {
        cliJsonOverride: function(tag, args, onDone) {
          realCliCalls.push({ tag: tag, args: args })
          if (tag === "snooze-draft" && args.length === 2) {
            onDone(0, { ok: true, draft: "Hydrated after restart" })
          } else {
            onDone(0, { ok: true })
          }
        }
      })
      realStore.snoozeSubject(subjId, "remind", "Real store draft")
      realStore.updateSnoozeDraft(subjId, "Real store edited draft")
      realStore.cancelSnooze(subjId)
      realStore.loadSnoozeDraft(subjId, "snz-1")
      realStore.markSnoozeDelivered(subjId, "snz-1")
      if (realStore.getDraft(subjId) !== "Hydrated after restart") {
        fail("Real CompanionClientStore.loadSnoozeDraft failed to hydrate draft")
      }
      if (realCliCalls.length !== 5) {
        fail("Expected 5 CLI calls from real CompanionClientStore, got " + realCliCalls.length)
      }
    }

    var widgetComp = Qt.createComponent("CompanionWidget.qml")
    if (widgetComp.status !== Component.Ready) {
      fail("CompanionWidget failed to load: " + widgetComp.errorString())
    } else {
      var widget = widgetComp.createObject(scene, { width: 44, height: 32 })
      var widgetMethods = ["snoozeSubject", "updateSnoozeDraft", "cancelSnooze", "loadSnoozeDraft", "markSnoozeDelivered"]
      for (var wm = 0; wm < widgetMethods.length; wm++) {
        if (typeof widget.store[widgetMethods[wm]] !== "function") {
          fail("CompanionWidget missing forwarding method: " + widgetMethods[wm])
        }
      }
      widget.destroy()
    }

    if (harness.passed) {
      console.log("COMPANION PLUGIN DUAL-SURFACE SMOKE PASS (ISSUE #151 SNOOZE REMINDER VERIFIED)")
    }
    Qt.quit()
  }
}
