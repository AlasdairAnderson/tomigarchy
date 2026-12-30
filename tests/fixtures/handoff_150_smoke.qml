import Quickshell
import QtQuick
import QtQuick.Window
import qs.Commons as Commons
import "ProviderHelpers.js" as ProviderHelpers

ShellRoot {
  id: harness
  property bool passed: true
  property var handoffCalls: []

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
      property string nextHandoffError: 'Selected handoff account "Claude Personal" is disabled.'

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
      function handoffSubject(subjectId, promptText, target, onResult) {
        var targetObj = target && typeof target === "object" ? target : ({})
        harness.handoffCalls = harness.handoffCalls.concat([{
          subjectId: subjectId,
          promptText: promptText,
          targetInstanceId: targetObj.instanceId || "",
          targetProviderId: targetObj.providerId || "",
          targetModel: targetObj.model || "",
          targetThinking: targetObj.thinking || ""
        }])
        if (nextHandoffShouldFail) {
          nextHandoffShouldFail = false
          setInlineError(subjectId, "handoff", nextHandoffError)
          if (typeof onResult === "function") onResult(false, nextHandoffError, null)
          return
        }
        clearDraft(subjectId)
        openChat("env-local|agent-thread|" + (targetObj.providerId || "") + "|" + (targetObj.instanceId || "") + "|thread-copy-150")
        if (typeof onResult === "function") onResult(true, "", { result: { subjectId: selectedChatId } })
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
      var inContent = findByObjectName(rootItem.contentItem, name)
      if (inContent) return inContent
    }
    return null
  }

  function makeSubject(id, providerId, instanceId, model) {
    return {
      schemaVersion: 1,
      id: id,
      key: {
        environmentId: "env-local",
        kind: "agent-thread",
        providerId: providerId,
        providerInstanceId: instanceId,
        nativeId: "thread-150"
      },
      kind: "agent-thread",
      coverage: "managed",
      freshness: "current",
      execution: "idle",
      attention: [],
      capabilities: ["prompt", "settle"],
      title: "Unavailable chat 150",
      model: model
    }
  }

  function runChecks() {
    var ctrl = testControllerComp.createObject(harness)
    var chatId = "env-local|agent-thread|claudeAgent|claude:work|thread-150"

    // Exact AC1/AC2 prerequisite topology:
    // - Disabled source account (claude:work)
    // - Two ready accounts with different model & thinking capabilities (codex:default, claude:personal)
    // - Exhausted account (codex:limited)
    // - Unconfigured account (antigravity:setup)
    var providers = [
      {
        instanceId: "claude:work",
        providerId: "claudeAgent",
        label: "Claude Work",
        enabled: false,
        status: "disabled",
        defaultModel: "claude-sonnet-4-5"
      },
      {
        instanceId: "codex:default",
        providerId: "codex",
        label: "Codex Default",
        enabled: true,
        status: "ready",
        defaultModel: "gpt-5.4",
        models: [
          {
            slug: "gpt-5.4",
            shortName: "GPT-5.4",
            isDefault: true,
            defaultThinking: "medium",
            thinkingLevels: [
              { id: "low", label: "Low" },
              { id: "medium", label: "Medium", isDefault: true },
              { id: "high", label: "High" },
              { id: "xhigh", label: "Extra High" }
            ]
          },
          {
            slug: "gpt-5.4-mini",
            shortName: "GPT-5.4 Mini",
            thinkingLevels: []
          }
        ]
      },
      {
        instanceId: "claude:personal",
        providerId: "claudeAgent",
        label: "Claude Personal",
        enabled: true,
        status: "ready",
        defaultModel: "claude-sonnet-4-6",
        models: [
          {
            slug: "claude-sonnet-4-6",
            shortName: "Sonnet 4.6",
            isDefault: true,
            defaultThinking: "low",
            thinkingLevels: [
              { id: "low", label: "Low", isDefault: true },
              { id: "high", label: "High" }
            ]
          },
          {
            slug: "claude-haiku-4-5",
            shortName: "Haiku 4.5"
          }
        ]
      },
      {
        instanceId: "codex:limited",
        providerId: "codex",
        label: "Codex Limited",
        enabled: true,
        status: "rate_limited",
        rateLimitResetAt: "2099-05-01T12:00:00.000Z",
        defaultModel: "gpt-5.4"
      },
      {
        instanceId: "antigravity:setup",
        providerId: "antigravity",
        label: "Antigravity Setup",
        enabled: true,
        status: "unconfigured",
        defaultModel: "gemini-3"
      }
    ]

    var subj = makeSubject(chatId, "claudeAgent", "claude:work", "claude-sonnet-4-5")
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
      shell: ctrl, store: ctrl,
      subject: subj,
      subjectId: chatId,
      providersList: providers,
      detached: false
    })

    var destTriggerMouse = findByObjectName(view, "handoffDestTriggerMouse")
    var popover = findByObjectName(view, "handoffModelPickerPopover")
    var reasonRow = findByObjectName(view, "handoffReasonDividerRow")
    var routeRow = findByObjectName(view, "handoffRouteRow")
    var destModelTxt = findByObjectName(view, "handoffDestModelText")
    var chevron = findByObjectName(view, "handoffDestChevron")
    var promptInput = findByObjectName(view, "chatDetailPromptInput")
    var sendBtn = findByObjectName(view, "composerActionBtn_send")

    if (!destTriggerMouse || !popover || !reasonRow || !routeRow || !destModelTxt || !chevron || !promptInput || !sendBtn) {
      fail("Missing expected handoff picker UI elements")
      Qt.quit()
      return
    }

    // Initially popover is closed and default ready destination is Codex Default / GPT-5.4 · Medium
    if (popover.visible) fail("Popover must start closed")
    if (destModelTxt.text !== "GPT-5.4 · Medium") {
      fail("Expected initial destination 'GPT-5.4 · Medium', got '" + destModelTxt.text + "'")
    }

    // 1. AC1: Click destination trigger to open compact three-column popover above the bar
    destTriggerMouse.clicked(null)
    if (!popover.visible) fail("Clicking destination chevron/trigger must open popover")
    if (chevron.text !== "▴") fail("Chevron should flip up when popover is open")

    // Verify popover is positioned ABOVE the reason divider row and keeps reason & composer visible
    var popoverPos = popover.mapToItem(view, 0, 0)
    var reasonPos = reasonRow.mapToItem(view, 0, 0)
    var composerPos = promptInput.mapToItem(view, 0, 0)
    if (popoverPos.y + popover.height > reasonPos.y + 1) {
      fail("Popover must open above the reason row (popoverBottom=" + (popoverPos.y + popover.height) + ", reasonTop=" + reasonPos.y + ")")
    }
    if (!reasonRow.visible || !promptInput.visible) {
      fail("Reason row and composer must remain visible while popover is open")
    }
    if (reasonPos.y >= composerPos.y) {
      fail("Reason row must stay above composer")
    }

    // Verify excluded unavailable accounts (disabled, exhausted, unconfigured) are NOT in Provider column
    if (!findByObjectName(popover, "modelPickerProvider_codex:default")) fail("Ready codex:default missing from Provider column")
    if (!findByObjectName(popover, "modelPickerProvider_claude:personal")) fail("Ready claude:personal missing from Provider column")
    if (findByObjectName(popover, "modelPickerProvider_claude:work")) fail("Disabled claude:work must be excluded")
    if (findByObjectName(popover, "modelPickerProvider_codex:limited")) fail("Exhausted codex:limited must be excluded")
    if (findByObjectName(popover, "modelPickerProvider_antigravity:setup")) fail("Unconfigured antigravity:setup must be excluded")

    // Verify initial selection highlight on codex:default / gpt-5.4 / medium
    var codexProvItem = findByObjectName(popover, "modelPickerProvider_codex:default")
    var gptModelItem = findByObjectName(popover, "modelPickerModel_gpt-5.4")
    var medThinkItem = findByObjectName(popover, "modelPickerThinking_medium")
    if (!codexProvItem.selected || !gptModelItem.selected || !medThinkItem.selected) {
      fail("Current provider, model, and thinking selections must be highlighted")
    }

    // Switch provider to claude:personal -> models & thinking levels update (omitting unsupported medium/xhigh)
    var claudeProvMouse = findByObjectName(popover, "modelPickerProviderMouse_claude:personal")
    claudeProvMouse.clicked(null)
    if (!findByObjectName(popover, "modelPickerModel_claude-sonnet-4-6")) fail("Claude Sonnet 4.6 should appear after switching provider")
    if (!findByObjectName(popover, "modelPickerModel_claude-haiku-4-5")) fail("Claude Haiku 4.5 should appear after switching provider")
    if (!findByObjectName(popover, "modelPickerThinking_low") || !findByObjectName(popover, "modelPickerThinking_high")) {
      fail("Supported thinking levels (low, high) must appear for Claude Sonnet 4.6")
    }
    if (findByObjectName(popover, "modelPickerThinking_medium") || findByObjectName(popover, "modelPickerThinking_xhigh")) {
      fail("Unsupported thinking levels (medium, xhigh) must be omitted for Claude Sonnet 4.6")
    }

    // Select claude-haiku-4-5 (no thinking support) -> thinking levels omitted, "None" indicator shown
    var haikuMouse = findByObjectName(popover, "modelPickerModelMouse_claude-haiku-4-5")
    haikuMouse.clicked(null)
    var noneTxt = findByObjectName(popover, "modelPickerThinkingUnsupported")
    if (!noneTxt || !noneTxt.visible) fail("Unsupported thinking indicator must be visible for Haiku 4.5")
    if (findByObjectName(popover, "modelPickerThinking_low") || findByObjectName(popover, "modelPickerThinking_high")) {
      fail("No thinking levels may be shown for Haiku 4.5")
    }
    if (destModelTxt.text !== "Haiku 4.5") {
      fail("Destination label should show 'Haiku 4.5' without thinking suffix, got '" + destModelTxt.text + "'")
    }

    // Select claude-sonnet-4-6 + High thinking
    var sonnetMouse = findByObjectName(popover, "modelPickerModelMouse_claude-sonnet-4-6")
    sonnetMouse.clicked(null)
    var highThinkMouse = findByObjectName(popover, "modelPickerThinkingMouse_high")
    highThinkMouse.clicked(null)
    if (destModelTxt.text !== "Sonnet 4.6 · High") {
      fail("Destination label should update to 'Sonnet 4.6 · High', got '" + destModelTxt.text + "'")
    }

    // Check narrow tray width (320px): all three columns fit inside popover with zero overflow and chevron stays inside route row
    view.width = 320
    var provCol = findByObjectName(popover, "modelPickerProviderColumn")
    var modelCol = findByObjectName(popover, "modelPickerModelColumn")
    var thinkCol = findByObjectName(popover, "modelPickerThinkingColumn")
    if (provCol.width <= 0 || modelCol.width <= 0 || thinkCol.width <= 0) {
      fail("All three picker columns must have positive width at 320px")
    }
    if (provCol.width + modelCol.width + thinkCol.width + 4 !== popover.width) {
      fail("Picker columns + borders + dividers must exactly fit popover width at 320px (" + (provCol.width + modelCol.width + thinkCol.width + 4) + " vs " + popover.width + ")")
    }
    var chevronNarrow = chevron.mapToItem(routeRow, 0, 0)
    if (chevronNarrow.x + chevron.width > routeRow.width + 1) {
      fail("Chevron overflowed at 320px narrow width")
    }
    view.width = 440
    if (provCol.width + modelCol.width + thinkCol.width + 4 !== popover.width) {
      fail("Picker columns + borders + dividers must exactly fit popover width at 440px")
    }

    // Escape closes popover even when prompt input is focused
    promptInput.forceActiveFocus()
    if (!view.handleCardKey(Qt.Key_Escape, 0)) fail("Escape should close open handoff picker")
    if (popover.visible) fail("Popover should be closed after Escape")

    // 2. AC2: Global default is untouched; sending delivers exact chosen account, model, and thinking level
    if (ctrl.snapshot.settings.defaultProviderInstanceId !== "codex:default") {
      fail("Choosing a handoff model must not change global default provider")
    }
    promptInput.text = "Continue on Claude Sonnet High"
    sendBtn.clicked()
    if (harness.handoffCalls.length !== 1) {
      fail("Expected 1 handoff call, got " + harness.handoffCalls.length)
    } else {
      var call = harness.handoffCalls[0]
      if (call.targetInstanceId !== "claude:personal" || call.targetProviderId !== "claudeAgent" || call.targetModel !== "claude-sonnet-4-6" || call.targetThinking !== "high") {
        fail("Delivered handoff target mismatch: " + JSON.stringify(call))
      }
    }

    // 3. AC2: Repeat with chosen target disabled BEFORE Send -> keep draft, no silent rerouting
    ctrl.selectedChatId = chatId
    destTriggerMouse.clicked(null)
    findByObjectName(popover, "modelPickerProviderMouse_claude:personal").clicked(null)
    findByObjectName(popover, "modelPickerThinkingMouse_high").clicked(null)
    destTriggerMouse.clicked(null) // close

    promptInput.text = "Keep this draft when target disables"

    // Disable claude:personal while codex:default is still ready
    var providersAfterDisable = providers.map(function(p) {
      if (p.instanceId === "claude:personal") {
        return Object.assign({}, p, { enabled: false, status: "disabled" })
      }
      return p
    })
    view.providersList = providersAfterDisable
    ctrl.snapshot = Object.assign({}, ctrl.snapshot, {
      revision: 2,
      engine: { connected: true, providers: providersAfterDisable }
    })

    // Pending destination must NOT silently reroute to codex:default
    if (destModelTxt.text !== "Sonnet 4.6 · High") {
      fail("Invalidated selection must not silently reroute to default; got '" + destModelTxt.text + "'")
    }

    // Opening picker now excludes the disabled claude:personal
    destTriggerMouse.clicked(null)
    if (findByObjectName(popover, "modelPickerProvider_claude:personal")) {
      fail("Newly disabled claude:personal must be excluded from picker")
    }
    destTriggerMouse.clicked(null)

    // Clicking Send fails cleanly, shows inline error, preserves draft, and does NOT reroute to codex:default
    ctrl.nextHandoffShouldFail = true
    sendBtn.clicked()
    if (harness.handoffCalls.length !== 2) {
      fail("Expected 2nd handoff attempt against invalidated target, got " + harness.handoffCalls.length)
    } else if (harness.handoffCalls[1].targetInstanceId !== "claude:personal") {
      fail("Must not silently reroute to another account on send; got " + harness.handoffCalls[1].targetInstanceId)
    }
    if (ctrl.getDraft(chatId) !== "Keep this draft when target disables") {
      fail("Draft must be preserved on invalidated handoff send failure")
    }
    var errBanner = findByObjectName(view, "composerInlineError")
    if (!errBanner || !errBanner.visible) {
      fail("Inline error banner must be visible after invalidated handoff failure")
    }

    // 4. SPEC-2 regression: when chosen model is removed from a still-ready account,
    //    picker must NOT falsely highlight a fallback model or thinking level
    var providersModelRemoved = providers.map(function(p) {
      if (p.instanceId === "claude:personal") {
        return Object.assign({}, p, {
          defaultModel: "claude-haiku-4-5",
          models: [
            {
              slug: "claude-haiku-4-5",
              shortName: "Haiku 4.5",
              isDefault: true,
              thinkingLevels: [{ id: "high", label: "High" }]
            }
          ]
        })
      }
      return p
    })
    view.providersList = providersModelRemoved
    ctrl.snapshot = Object.assign({}, ctrl.snapshot, {
      revision: 3,
      engine: { connected: true, providers: providersModelRemoved }
    })
    destTriggerMouse.clicked(null)
    var fallbackHaikuItem = findByObjectName(popover, "modelPickerModel_claude-haiku-4-5")
    var fallbackHighItem = findByObjectName(popover, "modelPickerThinking_high")
    if (!fallbackHaikuItem || fallbackHaikuItem.selected) {
      fail("Fallback model must NOT be highlighted when selectedModel was removed")
    }
    if (!fallbackHighItem || fallbackHighItem.selected) {
      fail("Fallback thinking level must NOT be highlighted when selectedModel was removed")
    }
    destTriggerMouse.clicked(null)

    // 5. STD-1 / SPEC-1 regression: real CompanionClientStore.handoffSubject emits snapshotReloadRequested
    //    and invokes onResult without throwing on both success and failure
    var storeComp = Qt.createComponent("CompanionClientStore.qml")
    if (storeComp.status !== Component.Ready) {
      fail("Failed to load CompanionClientStore.qml: " + storeComp.errorString())
    } else {
      var reloadCount = 0
      var results = []
      var dispatchedArgs = []
      var realStore = storeComp.createObject(harness, {
        cliJsonOverride: function(tag, args, cb) {
          dispatchedArgs.push(args)
          var shouldFail = args.indexOf("fail-prompt") >= 0
          if (shouldFail) {
            cb(0, { ok: false, error: "Selected handoff account is disabled." })
          } else {
            cb(0, { ok: true, result: { type: "handed_off", subjectId: "copy-150" } })
          }
        }
      })
      realStore.snapshotReloadRequested.connect(function() { reloadCount += 1 })
      realStore.setDraft(chatId, "ok-prompt")
      realStore.handoffSubject(chatId, "ok-prompt", {
        instanceId: "claude:personal",
        providerId: "claudeAgent",
        model: "claude-sonnet-4-6",
        thinking: "high"
      }, function(ok) {
        results.push({ kind: "ok", ok: ok })
      })
      if (dispatchedArgs.length < 1 || dispatchedArgs[0][0] !== "handoff" || dispatchedArgs[0].indexOf("--thinking=high") === -1) {
        fail("CompanionClientStore.handoffSubject must pass --thinking=high; got " + JSON.stringify(dispatchedArgs))
      }
      realStore.setDraft(chatId, "fail-prompt")
      realStore.handoffSubject(chatId, "fail-prompt", {
        instanceId: "claude:personal",
        providerId: "claudeAgent",
        model: "claude-sonnet-4-6",
        thinking: "high"
      }, function(ok) {
        results.push({ kind: "fail", ok: ok })
      })
      if (reloadCount !== 2) {
        fail("CompanionClientStore.handoffSubject must emit snapshotReloadRequested on both success and failure; got " + reloadCount)
      }
      if (results.length !== 2 || results[0].ok !== true || results[1].ok !== false) {
        fail("CompanionClientStore.handoffSubject must invoke onResult callback on both success and failure; got " + JSON.stringify(results))
      }
      if (realStore.getDraft(chatId) !== "fail-prompt") {
        fail("CompanionClientStore.handoffSubject must preserve draft on failure")
      }
      realStore.destroy()
    }

    var widgetComp = Qt.createComponent("CompanionWidget.qml")
    if (widgetComp.status !== Component.Ready) {
      fail("Failed to load CompanionWidget.qml: " + widgetComp.errorString())
    } else {
      var realWidget = widgetComp.createObject(harness, { width: 44, height: 32 })
      if (!realWidget.store || typeof realWidget.store.handoffSubject !== "function") {
        fail("CompanionWidget.store missing method: handoffSubject")
      }
      realWidget.destroy()
    }

    if (harness.passed) {
      console.log("COMPANION PLUGIN DUAL-SURFACE SMOKE PASS (ISSUE #150 HANDOFF PICKER VERIFIED)")
    }
    Qt.quit()
  }

  Component.onCompleted: Qt.callLater(runChecks)
}
