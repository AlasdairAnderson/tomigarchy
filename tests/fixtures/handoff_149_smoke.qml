import Quickshell
import QtQuick
import QtQuick.Window
import qs.Commons as Commons
import "ProviderHelpers.js" as ProviderHelpers

ShellRoot {
  id: harness
  property bool passed: true
  property var handoffCalls: []
  property int openSettingsCalls: 0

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
      property bool nextHandoffShouldFail: false
      property string nextHandoffError: "Selected handoff account is no longer ready."

      function getDraft(id) {
        return draftsBySubjectId[id] || ""
      }
      function setDraft(id, text) {
        var next = Object.assign({}, draftsBySubjectId)
        next[id] = text
        draftsBySubjectId = next
      }
      function clearDraft(id) { setDraft(id, "") }
      function clearInlineError(id, scope) {
        var key = id + "::" + scope
        if (!inlineErrors[key]) return
        var next = Object.assign({}, inlineErrors)
        delete next[key]
        inlineErrors = next
      }
      function setInlineError(id, scope, msg) {
        var next = Object.assign({}, inlineErrors)
        next[id + "::" + scope] = { message: msg, updatedAt: Date.now() }
        inlineErrors = next
      }
      function openChat(id) { selectedChatId = id }
      function fetchChatHistory() {}
      function handoffSubject(subjectId, promptText, target) {
        var targetObj = target && typeof target === "object" ? target : ({})
        harness.handoffCalls = harness.handoffCalls.concat([{
          subjectId: subjectId,
          promptText: promptText,
          targetInstanceId: targetObj.instanceId || "",
          targetProviderId: targetObj.providerId || "",
          targetModel: targetObj.model || ""
        }])
        if (nextHandoffShouldFail) {
          nextHandoffShouldFail = false
          setInlineError(subjectId, "handoff", nextHandoffError)
          return
        }
        clearDraft(subjectId)
        openChat("env-local|agent-thread|" + (targetObj.providerId || "") + "|" + (targetObj.instanceId || "") + "|thread-copy-1")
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

  function makeSubject(id, providerId, instanceId, model, attentionList) {
    return {
      schemaVersion: 1,
      id: id,
      key: {
        environmentId: "env-local",
        kind: "agent-thread",
        providerId: providerId,
        providerInstanceId: instanceId,
        nativeId: "thread-1"
      },
      kind: "agent-thread",
      coverage: "managed",
      freshness: "current",
      execution: "idle",
      attention: attentionList || [],
      capabilities: ["prompt", "settle"],
      title: "Unavailable chat",
      model: model
    }
  }

  function runChecks() {
    var ctrl = testControllerComp.createObject(harness)
    var chatId = "env-local|agent-thread|claudeAgent|claude:work|thread-1"

    // 1. AC1 + AC2: Disabled account suggests ready default over another ready account
    var providers = [
      {
        instanceId: "claude:work",
        providerId: "claudeAgent",
        label: "Claude Work",
        enabled: false,
        status: "disabled",
        defaultModel: "claude-sonnet-4-5-20250929-super-long-enterprise-preview"
      },
      {
        instanceId: "claude:personal",
        providerId: "claudeAgent",
        label: "Claude Personal",
        enabled: true,
        status: "ready",
        defaultModel: "claude-sonnet-4-6"
      },
      {
        instanceId: "codex:default",
        providerId: "codex",
        label: "Codex Default",
        enabled: true,
        status: "ready",
        defaultModel: "gpt-5.4-super-long-enterprise-preview-model-20260101"
      }
    ]
    var subj = makeSubject(
      chatId,
      "claudeAgent",
      "claude:work",
      "claude-sonnet-4-5-20250929-super-long-enterprise-preview",
      []
    )
    ctrl.snapshot = {
      schemaVersion: 1,
      revision: 1,
      engine: { connected: true, providers: providers },
      settings: { defaultProviderInstanceId: "codex:default" },
      subjects: [subj]
    }
    ctrl.selectedChatId = chatId

    var comp = Qt.createComponent("CompanionChatDetailView.qml")
    if (comp.status !== Component.Ready) {
      fail("Failed to load CompanionChatDetailView.qml: " + comp.errorString())
      Qt.quit()
      return
    }
    var view = comp.createObject(scene, {
      width: 440,
      height: 700,
      shell: ctrl,
      store: ctrl,
      subject: subj,
      subjectId: chatId,
      providersList: providers,
      detached: false
    })
    view.openSettingsRequested.connect(function() { harness.openSettingsCalls += 1 })

    // Opening a chat makes zero handoff calls
    if (harness.handoffCalls.length !== 0) {
      fail("Opening chat must not trigger handoff")
    }

    var bar = findByObjectName(view, "contextHandoffBar")
    var reasonTxt = findByObjectName(view, "handoffReasonText")
    var leftDiv = findByObjectName(view, "handoffLeftDivider")
    var rightDiv = findByObjectName(view, "handoffRightDivider")
    var routeRow = findByObjectName(view, "handoffRouteRow")
    var chevron = findByObjectName(view, "handoffDestChevron")
    var destModelTxt = findByObjectName(view, "handoffDestModelText")
    var promptInput = findByObjectName(view, "chatDetailPromptInput")
    var sendBtn = findByObjectName(view, "composerActionBtn_send")

    if (!bar || !bar.visible) fail("Expected contextHandoffBar visible for disabled account")
    if (!reasonTxt || reasonTxt.text !== "Account disabled") {
      fail("Expected 'Account disabled' reason, got: " + (reasonTxt ? reasonTxt.text : "null"))
    }
    if (!leftDiv || !rightDiv || leftDiv.width <= 0 || rightDiv.width <= 0) {
      fail("Expected horizontal dividers beside centred reason")
    }
    if (!routeRow || !routeRow.visible) fail("Expected handoffRouteRow visible when ready default exists")
    if (!destModelTxt || destModelTxt.text.toLowerCase().indexOf("gpt-5.4") !== 0) {
      fail("Expected ready default codex:default suggested, got destModel: " + (destModelTxt ? destModelTxt.text : "null"))
    }

    // Check narrow widths (320px and very narrow 240px) keep chevron visible inside row width
    view.width = 320
    if (!chevron || !chevron.visible || (chevron.mapToItem(routeRow, chevron.width, 0).x > routeRow.width + 1)) {
      fail("Expected chevron visible inside narrow 320px handoff row")
    }
    view.width = 240
    if (!chevron || !chevron.visible || (chevron.mapToItem(routeRow, chevron.width, 0).x > routeRow.width + 1)) {
      fail("Expected chevron visible inside very narrow 240px handoff row")
    }
    view.width = 440

    // Check detached surface renders Context handoff bar and wires Open Settings
    view.detached = true
    if (!bar.visible || !routeRow.visible) {
      fail("Expected Context handoff bar visible on detached surface")
    }
    view.detached = false

    // 2. AC1: Rate-limited account with known reset shows countdown and suppresses duplicate remediation card
    var futureIso = new Date(Date.now() + 900000).toISOString()
    var limitedProviders = [
      {
        instanceId: "claude:work",
        providerId: "claudeAgent",
        label: "Claude Work",
        enabled: true,
        status: "rate_limited",
        rateLimitResetAt: futureIso,
        defaultModel: "claude-sonnet-4-6"
      },
      {
        instanceId: "claude:personal",
        providerId: "claudeAgent",
        label: "Claude Personal",
        enabled: true,
        status: "ready",
        defaultModel: "claude-sonnet-4-6"
      }
    ]
    var limitedSubj = makeSubject(chatId, "claudeAgent", "claude:work", "claude-sonnet-4-6", [
      { requestId: "rate-limit:claude:work", kind: "remediation", live: true, summary: "Rate limit reached" },
      { requestId: "approval-1", kind: "approval", live: true, summary: "Run command" }
    ])
    ctrl.snapshot = {
      schemaVersion: 1,
      revision: 2,
      engine: { connected: true, providers: limitedProviders },
      settings: {},
      subjects: [limitedSubj]
    }
    view.providersList = limitedProviders
    view.subject = limitedSubj

    if (reasonTxt.text.indexOf("Usage limit reached") !== 0 || reasonTxt.text.indexOf("Resets in") === -1) {
      fail("Expected usage limit reason with countdown, got: " + reasonTxt.text)
    }
    if (findByObjectName(view, "inlineAttentionCard_rate-limit:claude:work") !== null) {
      fail("Duplicate rate-limit remediation card must be suppressed when Context handoff is active")
    }
    if (findByObjectName(view, "inlineAttentionCard_approval-1") === null) {
      fail("Unrelated live approval card must remain visible")
    }

    // 3. AC2: Zero enabled accounts blocks handoff, retains draft, and offers Open Settings
    var zeroEnabledProviders = [
      {
        instanceId: "claude:work",
        providerId: "claudeAgent",
        label: "Claude Work",
        enabled: false,
        status: "disabled"
      }
    ]
    ctrl.snapshot = {
      schemaVersion: 1,
      revision: 3,
      engine: { connected: true, providers: zeroEnabledProviders },
      settings: {},
      subjects: [subj]
    }
    view.providersList = zeroEnabledProviders
    view.subject = subj

    var blockedRow = findByObjectName(view, "handoffBlockedRow")
    var openSettingsBtn = findByObjectName(view, "handoffOpenSettingsBtn")
    sendBtn = findByObjectName(view, "composerActionBtn_send")
    if (!blockedRow || !blockedRow.visible) fail("Expected blockedRow visible at zero enabled")
    if (!openSettingsBtn || !openSettingsBtn.visible) fail("Expected Open Settings button visible at zero enabled")
    if (!sendBtn || !sendBtn.disabled) fail("Expected Send button disabled when handoff is blocked")

    promptInput.text = "Keep this draft when blocked"
    promptInput.submitMode(undefined)
    if (harness.handoffCalls.length !== 0) {
      fail("Blocked handoff must not dispatch on Send")
    }
    if (ctrl.getDraft(chatId) !== "Keep this draft when blocked") {
      fail("Blocked handoff must retain draft")
    }
    openSettingsBtn.clicked()
    if (harness.openSettingsCalls !== 1) {
      fail("Clicking Open Settings must emit openSettingsRequested")
    }

    // 4. AC3: Failure preserves draft and original chat; success clears draft and opens copy
    ctrl.snapshot = {
      schemaVersion: 1,
      revision: 4,
      engine: { connected: true, providers: providers },
      settings: { defaultProviderInstanceId: "codex:default" },
      subjects: [subj]
    }
    view.providersList = providers
    view.subject = subj

    ctrl.nextHandoffShouldFail = true
    promptInput.submitMode(undefined)
    if (harness.handoffCalls.length !== 1) {
      fail("Expected handoff call on Send")
    }
    if (ctrl.selectedChatId !== chatId) {
      fail("Failed handoff must keep original chat selected")
    }
    if (ctrl.getDraft(chatId) !== "Keep this draft when blocked") {
      fail("Failed handoff must preserve draft")
    }
    var errBanner = findByObjectName(view, "composerInlineError")
    if (!errBanner || !errBanner.visible) {
      fail("Failed handoff must display inline error banner")
    }

    // Now succeed
    ctrl.nextHandoffShouldFail = false
    promptInput.submitMode(undefined)
    if (harness.handoffCalls.length !== 2) {
      fail("Expected second handoff call on retry Send")
    }
    if (harness.handoffCalls[1].targetInstanceId !== "codex:default") {
      fail("Expected handoff to displayed ready default codex:default")
    }
    if (ctrl.getDraft(chatId) !== "") {
      fail("Successful handoff must clear original draft")
    }
    if (ctrl.selectedChatId !== "env-local|agent-thread|codex|codex:default|thread-copy-1") {
      fail("Successful handoff must open the copied chat, got: " + ctrl.selectedChatId)
    }

    if (harness.passed) {
      console.log("COMPANION PLUGIN DUAL-SURFACE SMOKE PASS (ISSUE #149 CONTEXT HANDOFF VERIFIED)")
    } else {
      console.error("COMPANION PLUGIN DUAL-SURFACE SMOKE FAILED")
    }
    Qt.exit(harness.passed ? 0 : 1)
  }

  Timer {
    interval: 60
    running: true
    repeat: false
    onTriggered: harness.runChecks()
  }
}
