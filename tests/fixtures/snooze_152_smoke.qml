import Quickshell
import QtQuick
import QtQuick.Window
import qs.Commons as Commons
import "SessionState.js" as SessionState

ShellRoot {
  id: harness
  property bool passed: true
  property var snoozeCalls: []
  property var cancelCalls: []
  property var promptCalls: []
  property var handoffCalls: []
  property var storeCliCalls: []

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
      function promptSubject(subjectId, text, deliveryMode) {
        harness.promptCalls = harness.promptCalls.concat([{ subjectId: subjectId, text: text, deliveryMode: deliveryMode }])
      }
      function handoffSubject(subjectId, text, target, onResult) {
        harness.handoffCalls = harness.handoffCalls.concat([{ subjectId: subjectId, text: text, target: target }])
        if (typeof onResult === "function") onResult(true, "")
      }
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
      function cancelSnooze(subjectId, onResult) {
        harness.cancelCalls = harness.cancelCalls.concat([subjectId])
        if (typeof onResult === "function") onResult(true, "", null)
      }
      function loadSnoozeDraft(subjectId, snoozeId, onResult) {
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
        rateLimitResetAt: (!o.workDisabled && !o.workReady) ? "2099-06-01T12:00:00.000Z" : undefined,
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
    var subject = {
      id: "env:agent-thread:claudeAgent:claude:work:t1",
      key: {
        environmentId: "env",
        kind: "agent-thread",
        providerId: "claudeAgent",
        providerInstanceId: "claude:work",
        nativeId: "t1"
      },
      title: "Rate-limited Auto-send session",
      model: "claude-sonnet-4-6",
      coverage: "managed",
      freshness: "current",
      execution: "idle",
      capabilities: ["prompt", "settle"],
      attention: []
    }
    if (o.snooze) {
      subject.snooze = o.snooze
    }
    return {
      schemaVersion: 1,
      revision: o.revision || 1,
      engine: { connected: true, providers: providers },
      settings: { defaultProviderInstanceId: o.withAlternative ? "codex:default" : "" },
      subjects: [subject]
    }
  }

  Timer {
    interval: 120
    running: true
    repeat: false
    onTriggered: {
      var detailComp = Qt.createComponent("CompanionChatDetailView.qml")
      if (detailComp.status !== Component.Ready) {
        harness.fail("CompanionChatDetailView failed: " + detailComp.errorString())
        Qt.quit()
        return
      }
      var storeComp = Qt.createComponent("CompanionClientStore.qml")
      if (storeComp.status !== Component.Ready) {
        harness.fail("CompanionClientStore failed: " + storeComp.errorString())
        Qt.quit()
        return
      }

      var ctrl = testControllerComp.createObject(harness)
      var snap1 = harness.makeSnapshot({ withAlternative: false })
      ctrl.snapshot = snap1
      ctrl.selectedChatId = snap1.subjects[0].id

      var view = detailComp.createObject(scene, {
        width: scene.width,
        height: scene.height,
        shell: ctrl,
        store: ctrl,
        subject: snap1.subjects[0],
        subjectId: snap1.subjects[0].id,
        providersList: snap1.engine.providers
      })
      if (!view) {
        harness.fail("Failed to create CompanionChatDetailView")
        Qt.quit()
        return
      }

      // 1. Open stacked Snooze menu and verify bell + Remind me, thin divider, paper plane + Auto-send, no subtitles
      var snoozeMouse = harness.findByObjectName(view, "handoffSnoozeMouse")
      var snoozeMenu = harness.findByObjectName(view, "handoffSnoozeMenu")
      var bellIcon = harness.findByObjectName(view, "snoozeRemindBellIcon")
      var remindLabel = harness.findByObjectName(view, "snoozeRemindMeLabel")
      var divider = harness.findByObjectName(view, "snoozeMenuDivider")
      var planeIcon = harness.findByObjectName(view, "snoozeAutoSendPlaneIcon")
      var autoSendLabel = harness.findByObjectName(view, "snoozeAutoSendLabel")
      var autoSendMouse = harness.findByObjectName(view, "snoozeAutoSendMouse")
      var promptInput = harness.findByObjectName(view, "chatDetailPromptInput")
      var sendBtn = harness.findByObjectName(view, "composerActionBtn_send")

      if (!snoozeMouse || !snoozeMenu || !bellIcon || !remindLabel || !divider || !planeIcon || !autoSendLabel || !autoSendMouse || !promptInput || !sendBtn) {
        harness.fail("Missing expected Snooze menu or composer controls")
        Qt.quit()
        return
      }

      snoozeMouse.clicked(null)
      if (!snoozeMenu.visible) harness.fail("Snooze menu should open on trigger click")
      if (bellIcon.text !== "\uf0f3") harness.fail("Remind me should display bell icon")
      if (remindLabel.text !== "Remind me") harness.fail("Remind me label mismatch")
      if (!divider.visible || divider.height !== 1) harness.fail("Snooze menu should show a thin 1px divider")
      if (planeIcon.text !== "\uf1d8") harness.fail("Auto-send should display paper plane icon")
      if (autoSendLabel.text !== "Auto-send") harness.fail("Auto-send label mismatch")

      // 2. Empty draft: Auto-send must be disabled and cannot be triggered
      if (autoSendMouse.enabled) harness.fail("Auto-send must be disabled when draft is empty")
      promptInput.text = "   "
      if (autoSendMouse.enabled) harness.fail("Auto-send must stay disabled for whitespace-only draft")

      // 3. Typing a non-empty draft enables Auto-send; keyboard submit alone must NOT activate Auto-send
      promptInput.text = "Resume the migration once quota resets"
      promptInput.submitMode(undefined)
      if (harness.snoozeCalls.length !== 0) harness.fail("Keyboard submit must never implicitly choose Auto-send")
      if (harness.promptCalls.length !== 0) harness.fail("Blocked rate-limited chat must not send prematurely")
      if (!autoSendMouse.enabled) harness.fail("Auto-send must enable once draft is non-empty")

      // 4. Explicitly click Auto-send -> dispatches snooze with mode=auto_send and draft
      autoSendMouse.clicked(null)
      if (harness.snoozeCalls.length !== 1 || harness.snoozeCalls[0].mode !== "auto_send" || harness.snoozeCalls[0].draft !== "Resume the migration once quota resets") {
        harness.fail("Clicking Auto-send should dispatch snoozeSubject(id, 'auto_send', draft)")
      }
      if (snoozeMenu.visible) harness.fail("Snooze menu should close after selecting Auto-send")

      // 5. Active Auto-send state shows queued text and Cancel send, and locks editing & keyboard submission
      var snapQueued = harness.makeSnapshot({
        revision: 2,
        withAlternative: true,
        snooze: {
          id: "snz-auto-1",
          mode: "auto_send",
          status: "active",
          providerInstanceId: "claude:work",
          createdAt: "2026-12-26T14:00:00.000Z",
          updatedAt: "2026-12-26T14:00:00.000Z",
          hasDraft: true
        }
      })
      ctrl.snapshot = snapQueued
      view.subject = snapQueued.subjects[0]
      view.providersList = snapQueued.engine.providers

      var autoSendRow = harness.findByObjectName(view, "handoffAutoSendRow")
      var queuedDraftText = harness.findByObjectName(view, "handoffSnoozedDraftText")
      var cancelSendBtn = harness.findByObjectName(view, "snoozeCancelSendBtn")
      var cancelSendMouse = harness.findByObjectName(view, "snoozeCancelSendMouse")
      var handoffRouteRow = harness.findByObjectName(view, "handoffRouteRow")

      if (!autoSendRow || !autoSendRow.visible) harness.fail("Active Auto-send row should be visible")
      if (handoffRouteRow && handoffRouteRow.visible) harness.fail("Handoff route row should be hidden while Auto-send is active")
      if (!queuedDraftText || queuedDraftText.text !== "Resume the migration once quota resets") {
        harness.fail("Active Auto-send row should display the queued draft text")
      }
      if (!cancelSendBtn || !cancelSendBtn.visible || cancelSendBtn.text !== "Cancel send") {
        harness.fail("Active Auto-send row should show Cancel send button")
      }
      if (promptInput.enabled) harness.fail("Composer input must be locked while Auto-send is queued")
      if (!sendBtn.disabled) harness.fail("Send button must be disabled while Auto-send is queued")

      // Keyboard submission while queued must not send or handoff
      promptInput.submitMode(undefined)
      if (harness.promptCalls.length !== 0 || harness.handoffCalls.length !== 0) {
        harness.fail("Keyboard submission while Auto-send is queued must be blocked")
      }

      // 6. Click Cancel send -> dispatches cancelSnooze and restores editing with draft intact
      cancelSendMouse.clicked(null)
      if (harness.cancelCalls.length !== 1) harness.fail("Cancel send should call cancelSnooze")

      var snapCancelled = harness.makeSnapshot({
        revision: 3,
        withAlternative: false,
        snooze: {
          id: "snz-auto-1",
          mode: "auto_send",
          status: "cancelled",
          cancelReason: "user",
          providerInstanceId: "claude:work",
          createdAt: "2026-12-26T14:00:00.000Z",
          updatedAt: "2026-12-26T14:01:00.000Z",
          cancelledAt: "2026-12-26T14:01:00.000Z",
          hasDraft: true
        }
      })
      ctrl.snapshot = snapCancelled
      view.subject = snapCancelled.subjects[0]
      view.providersList = snapCancelled.engine.providers

      if (autoSendRow.visible) harness.fail("Auto-send row should hide after cancellation")
      if (!promptInput.enabled) harness.fail("Cancellation must restore composer editing")
      if (promptInput.text !== "Resume the migration once quota resets") {
        harness.fail("Cancellation must preserve draft text for editing")
      }

      // 7. Uncertain delivery shows non-retrying notice and keeps composer editable with draft
      var snapUncertain = harness.makeSnapshot({
        revision: 4,
        workReady: true,
        snooze: {
          id: "snz-auto-2",
          mode: "auto_send",
          status: "uncertain",
          providerInstanceId: "claude:work",
          createdAt: "2026-12-26T14:00:00.000Z",
          updatedAt: "2026-12-26T14:05:00.000Z",
          uncertainAt: "2026-12-26T14:05:00.000Z",
          hasDraft: true
        }
      })
      ctrl.snapshot = snapUncertain
      view.subject = snapUncertain.subjects[0]
      view.providersList = snapUncertain.engine.providers

      var uncertainRow = harness.findByObjectName(view, "handoffAutoSendUncertainRow")
      if (!uncertainRow || !uncertainRow.visible) {
        harness.fail("Uncertain auto-send state should display notice row")
      }
      if (!promptInput.enabled || promptInput.text !== "Resume the migration once quota resets") {
        harness.fail("Uncertain auto-send state must keep draft editable for review")
      }

      // 7b. Auto-cancelled (thread_changed / provider_disabled) shows review notice and keeps draft
      var snapThreadChanged = harness.makeSnapshot({
        revision: 5,
        workReady: true,
        snooze: {
          id: "snz-auto-3",
          mode: "auto_send",
          status: "cancelled",
          cancelReason: "thread_changed",
          providerInstanceId: "claude:work",
          createdAt: "2026-12-26T14:00:00.000Z",
          updatedAt: "2026-12-26T14:05:30.000Z",
          cancelledAt: "2026-12-26T14:05:30.000Z",
          hasDraft: true
        }
      })
      ctrl.snapshot = snapThreadChanged
      view.subject = snapThreadChanged.subjects[0]
      view.providersList = snapThreadChanged.engine.providers

      var autoCancelledRow = harness.findByObjectName(view, "handoffAutoSendCancelledRow")
      var autoCancelledText = harness.findByObjectName(view, "handoffAutoSendCancelledText")
      if (!autoCancelledRow || !autoCancelledRow.visible) {
        harness.fail("Auto-cancelled thread_changed state should display review notice row")
      }
      if (!autoCancelledText || autoCancelledText.text.indexOf("session changed") === -1) {
        harness.fail("Auto-cancelled thread_changed notice should explain that the session changed")
      }
      if (!promptInput.enabled || promptInput.text !== "Resume the migration once quota resets") {
        harness.fail("Auto-cancelled thread_changed state must preserve editable draft for review")
      }

      var snapDisabled = harness.makeSnapshot({
        revision: 6,
        workDisabled: true,
        snooze: {
          id: "snz-auto-4",
          mode: "auto_send",
          status: "cancelled",
          cancelReason: "provider_disabled",
          providerInstanceId: "claude:work",
          createdAt: "2026-12-26T14:00:00.000Z",
          updatedAt: "2026-12-26T14:05:45.000Z",
          cancelledAt: "2026-12-26T14:05:45.000Z",
          hasDraft: true
        }
      })
      ctrl.snapshot = snapDisabled
      view.subject = snapDisabled.subjects[0]
      view.providersList = snapDisabled.engine.providers
      if (!autoCancelledRow.visible || autoCancelledText.text.indexOf("account was disabled") === -1) {
        harness.fail("Auto-cancelled provider_disabled notice should explain that the account was disabled")
      }

      // 8. Real CompanionClientStore wiring: snoozeSubject(auto_send), cancelSnooze, and sent-draft cleanup
      var realStore = storeComp.createObject(harness, {
        snapshot: snapQueued,
        selectedChatId: snapQueued.subjects[0].id
      })
      realStore.cliJsonOverride = function(tag, args, onDone) {
        harness.storeCliCalls = harness.storeCliCalls.concat([{ tag: tag, args: args }])
        if (typeof onDone === "function") {
          onDone(0, { ok: true, result: { type: "snoozed" } })
        }
        return null
      }
      realStore.setDraft(snapQueued.subjects[0].id, "Real store queued draft")
      realStore.snoozeSubject(snapQueued.subjects[0].id, "auto_send", "Real store queued draft")
      realStore.cancelSnooze(snapQueued.subjects[0].id)

      var sawAutoSendCli = false
      var sawCancelCli = false
      for (var c = 0; c < harness.storeCliCalls.length; c++) {
        var call = harness.storeCliCalls[c]
        if (call.tag === "snooze" && call.args.indexOf("--mode=auto_send") !== -1) sawAutoSendCli = true
        if (call.tag === "cancel-snooze") sawCancelCli = true
      }
      if (!sawAutoSendCli) harness.fail("Real CompanionClientStore.snoozeSubject should pass --mode=auto_send")
      if (!sawCancelCli) harness.fail("Real CompanionClientStore.cancelSnooze should invoke cancel-snooze")

      // When snapshot transitions to status=sent, real store clears the delivered draft once
      var snapSent = harness.makeSnapshot({
        revision: 5,
        workReady: true,
        snooze: {
          id: "snz-auto-sent-1",
          mode: "auto_send",
          status: "sent",
          providerInstanceId: "claude:work",
          createdAt: "2026-12-26T14:00:00.000Z",
          updatedAt: "2026-12-26T14:06:00.000Z",
          sentAt: "2026-12-26T14:06:00.000Z",
          hasDraft: false
        }
      })
      realStore.snapshot = snapSent
      if (realStore.getDraft(snapSent.subjects[0].id) !== "") {
        harness.fail("Real CompanionClientStore must clear local draft when Auto-send reaches status=sent")
      }

      // Regression: snoozeSubject and cancelSnooze failures must surface in inlineErrors under "snooze" / "cancel-snooze"
      realStore.pendingActions = ({})
      realStore.cliJsonOverride = function(tag, args, onDone) {
        if (typeof onDone === "function") {
          onDone(0, { ok: false, error: tag + " failed on daemon" })
        }
        return null
      }
      realStore.snoozeSubject(snapQueued.subjects[0].id, "auto_send", "Draft")
      realStore.cancelSnooze(snapQueued.subjects[0].id)
      var snoozeErr = SessionState.findInlineError(realStore.inlineErrors, snapQueued.subjects[0].id, "snooze")
      var cancelErr = SessionState.findInlineError(realStore.inlineErrors, snapQueued.subjects[0].id, "cancel-snooze")
      if (snoozeErr !== "snooze failed on daemon") {
        harness.fail("Real CompanionClientStore.snoozeSubject must populate inline error under 'snooze'; got: " + snoozeErr)
      }
      if (cancelErr !== "cancel-snooze failed on daemon") {
        harness.fail("Real CompanionClientStore.cancelSnooze must populate inline error under 'cancel-snooze'; got: " + cancelErr)
      }

      if (harness.passed) {
        console.log("COMPANION PLUGIN DUAL-SURFACE SMOKE PASS (ISSUE #152 AUTO-SEND VERIFIED)")
      }
      Qt.quit()
    }
  }
}
