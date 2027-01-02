import QtQuick
import Quickshell
import "ListHelpers.js" as ListHelpers
import "SessionState.js" as SessionState
import "ProviderHelpers.js" as ProviderHelpers
import "NotificationRouter.js" as NotificationRouter
import "DeveloperToolHelpers.js" as DeveloperToolHelpers
import "AvatarLoader.js" as AvatarLoader
import "WorkspaceLauncher.js" as WorkspaceLauncher

Item {
  id: test

  function fail(message) {
    console.error("SMOKE FAIL: " + message)
    Qt.exit(1)
    throw new Error(message)
  }

  function assertEqual(actual, expected, label) {
    if (actual !== expected) {
      fail(label + ": expected " + JSON.stringify(expected) + ", got " + JSON.stringify(actual))
    }
  }

  function assertJsonEqual(actual, expected, label) {
    var a = JSON.stringify(actual)
    var e = JSON.stringify(expected)
    if (a !== e) {
      fail(label + ": expected " + e + ", got " + a)
    }
  }

  function makeVariantListLike(items) {
    var obj = { length: items.length }
    for (var i = 0; i < items.length; i++) {
      obj[i] = items[i]
    }
    return obj
  }

  CompanionNewSessionView {
    id: newSessionView
    width: 360
    height: 480
    providersList: test.makeVariantListLike([
      {
        instanceId: "codex:main",
        providerId: "codex",
        label: "Codex",
        enabled: true,
        status: "ready",
        defaultModel: "gpt-5.4",
        models: test.makeVariantListLike([
          { slug: "gpt-5.4", name: "GPT-5.4", isDefault: true, thinkingLevels: test.makeVariantListLike([{ id: "medium", label: "Medium" }]) }
        ])
      }
    ])
  }

  Timer {
    interval: 10
    running: true
    repeat: false
    onTriggered: {
      // 1. Direct ListHelpers.isList / toList with JS Array, QVariantList-like, and non-lists
    var jsArr = ["alpha", "beta"]
    var vlArr = makeVariantListLike(["alpha", "beta"])
    var emptyVl = makeVariantListLike([])

    assertEqual(ListHelpers.isList(jsArr), true, "isList(jsArr)")
    assertEqual(ListHelpers.isList([]), true, "isList([])")
    assertEqual(ListHelpers.isList(vlArr), true, "isList(QVariantList-like)")
    assertEqual(ListHelpers.isList(emptyVl), true, "isList(empty QVariantList-like)")
    assertEqual(ListHelpers.isList(test.children), true, "isList(Qt QML list property)")

    assertEqual(ListHelpers.isList(null), false, "isList(null)")
    assertEqual(ListHelpers.isList(undefined), false, "isList(undefined)")
    assertEqual(ListHelpers.isList("abc"), false, "isList(string)")
    assertEqual(ListHelpers.isList(""), false, "isList(empty string)")
    assertEqual(ListHelpers.isList(42), false, "isList(number)")
    assertEqual(ListHelpers.isList(true), false, "isList(boolean)")
    assertEqual(ListHelpers.isList({}), false, "isList({})")
    assertEqual(ListHelpers.isList({ a: 1 }), false, "isList(plain object)")
    assertEqual(ListHelpers.isList({ length: "2" }), false, "isList(string length)")
    assertEqual(ListHelpers.isList({ length: -1 }), false, "isList(negative length)")
    assertEqual(ListHelpers.isList({ length: NaN }), false, "isList(NaN length)")
    assertEqual(ListHelpers.isList({ length: Infinity }), false, "isList(Infinity length)")
    assertEqual(ListHelpers.isList({ length: 1.5 }), false, "isList(float length)")
    assertEqual(ListHelpers.isList({ length: 3 }), false, "isList(non-indexed object with numeric length)")
    assertEqual(ListHelpers.isList(function(a, b) { return a + b }), false, "isList(function)")

    var normJs = ListHelpers.toList(jsArr)
    var normVl = ListHelpers.toList(vlArr)
    assertJsonEqual(normJs, ["alpha", "beta"], "toList(jsArr)")
    assertJsonEqual(normVl, ["alpha", "beta"], "toList(QVariantList-like)")
    assertEqual(typeof normVl.map, "function", "toList(QVariantList-like) returns plain JS array with .map")
    assertJsonEqual(ListHelpers.toList(emptyVl), [], "toList(empty QVariantList-like)")
    assertJsonEqual(ListHelpers.toList(null), [], "toList(null)")
    assertJsonEqual(ListHelpers.toList("abc"), [], "toList(string)")
    assertJsonEqual(ListHelpers.toList({ a: 1 }), [], "toList(plain object)")

    // 2. SessionState helpers accept both JS Array and QVariantList-like inputs identically
    var subjAttention = {
      id: "s-attn",
      coverage: "managed",
      execution: "running",
      attention: makeVariantListLike([{ requestId: "req-1", live: true }]),
      capabilities: makeVariantListLike(["prompt", "approve"])
    }
    var subjIdle = {
      id: "s-idle",
      coverage: "managed",
      execution: "idle",
      attention: makeVariantListLike([]),
      capabilities: makeVariantListLike(["prompt"])
    }
    var subjectsJs = [subjIdle, subjAttention]
    var subjectsVl = makeVariantListLike([subjIdle, subjAttention])

    assertJsonEqual(
      SessionState.sortActiveChats(subjectsVl).map(function(s) { return s.id }),
      SessionState.sortActiveChats(subjectsJs).map(function(s) { return s.id }),
      "SessionState.sortActiveChats parity"
    )
    assertEqual(
      SessionState.findSubjectById(subjectsVl, "s-attn").id,
      "s-attn",
      "SessionState.findSubjectById(QVariantList-like)"
    )
    assertEqual(
      SessionState.getActiveChats({ subjects: subjectsVl }).length,
      2,
      "SessionState.getActiveChats(QVariantList-like)"
    )
    assertEqual(
      SessionState.nextWrappedChatId(subjectsVl, "s-idle", 1),
      "s-attn",
      "SessionState.nextWrappedChatId(QVariantList-like)"
    )
    assertEqual(
      SessionState.mergeHistoryEntries(makeVariantListLike([{ id: "2" }]), makeVariantListLike([{ id: "1" }]), true).length,
      2,
      "SessionState.mergeHistoryEntries(QVariantList-like, prependOlder=true)"
    )
    var mergedSettings = SessionState.mergeSettingsPayload(
      { keep: 1, dropMe: 2 },
      { added: 3 },
      makeVariantListLike(["dropMe"])
    )
    assertEqual(mergedSettings.keep, 1, "mergeSettingsPayload keeps existing")
    assertEqual(mergedSettings.added, 3, "mergeSettingsPayload applies updates")
    assertEqual("dropMe" in mergedSettings, false, "mergeSettingsPayload retires QVariantList-like keys")
    assertEqual(SessionState.normalizeLastLaunchConfig(vlArr), null, "normalizeLastLaunchConfig rejects QVariantList-like")
    assertEqual(SessionState.normalizeNewSessionDraft(vlArr), null, "normalizeNewSessionDraft rejects QVariantList-like")

    // 3. ProviderHelpers accepts QVariantList-like providers and rejects QVariantList-like maps
    var disabledProvidersVl = makeVariantListLike([
      { instanceId: "codex:main", providerId: "codex", enabled: false, status: "disabled" },
      { instanceId: "claude:work", providerId: "claudeAgent", enabled: true, status: "error" }
    ])
    assertEqual(ProviderHelpers.isInstanceDisabled(disabledProvidersVl, "codex:main"), true, "ProviderHelpers.isInstanceDisabled")
    assertEqual(ProviderHelpers.unhealthyProviders(disabledProvidersVl).length, 1, "ProviderHelpers.unhealthyProviders")
    assertEqual(ProviderHelpers.sortProviders(disabledProvidersVl).length, 2, "ProviderHelpers.sortProviders")
    assertJsonEqual(ProviderHelpers.normalizeDefaultThinkingByModel(vlArr), {}, "normalizeDefaultThinkingByModel rejects QVariantList-like")

    // 4. NotificationRouter accepts QVariantList-like subjects, attention, and keys
    var notifSnapshot = {
      engine: { providers: makeVariantListLike([]) },
      subjects: subjectsVl
    }
    assertEqual(NotificationRouter.notificationSubjects(notifSnapshot).length, 2, "NotificationRouter.notificationSubjects")
    assertJsonEqual(NotificationRouter.collectLiveAttentionIds(notifSnapshot), ["req-1"], "NotificationRouter.collectLiveAttentionIds")
    assertJsonEqual(
      NotificationRouter.findAddedKeys(makeVariantListLike(["a"]), makeVariantListLike(["a", "b"])),
      ["b"],
      "NotificationRouter.findAddedKeys"
    )

    // 5. DeveloperToolHelpers accepts QVariantList-like tools and command arrays
    var devNorm = DeveloperToolHelpers.normalizeSavedValue(makeVariantListLike(["meld", "--diff"]))
    assertEqual(devNorm.isArray, true, "DeveloperToolHelpers.normalizeSavedValue(QVariantList-like).isArray")
    assertEqual(devNorm.displayText, "meld --diff", "DeveloperToolHelpers.normalizeSavedValue(QVariantList-like).displayText")
    assertEqual(devNorm.trimmed, "meld --diff", "DeveloperToolHelpers.normalizeSavedValue(QVariantList-like).trimmed")
    var matchedTool = DeveloperToolHelpers.findMatchingTool(
      makeVariantListLike([{ command: "ghostty", label: "Ghostty" }]),
      "ghostty"
    )
    assertEqual(matchedTool && matchedTool.command, "ghostty", "DeveloperToolHelpers.findMatchingTool(QVariantList-like)")

    // 6. AvatarLoader handles QVariantList-like frameDurations and rejects QVariantList-like animation def
    var anim = AvatarLoader.resolveAnimation({
      animations: {
        idle: { row: 0, frameCount: 2, fps: 4, frameDurations: makeVariantListLike([100, 200]) }
      }
    }, "idle")
    assertJsonEqual(anim.frameDurations, [100, 200], "AvatarLoader.resolveAnimation(QVariantList-like frameDurations)")
    assertEqual(AvatarLoader.hasPlayableAnimationDef(vlArr), false, "AvatarLoader.hasPlayableAnimationDef rejects QVariantList-like")

    // 7. WorkspaceLauncher handles QVariantList-like diff override
    var diffCmd = WorkspaceLauncher.buildWorkspaceShortcutCommand("open_diff", {
      workspaceDir: "/tmp",
      overrideCmd: makeVariantListLike(["meld", "--diff"])
    })
    assertEqual(diffCmd.length > 0, true, "WorkspaceLauncher.buildWorkspaceShortcutCommand(QVariantList-like)")

    // 8. CompanionNewSessionView QML bindings handle QVariantList-like providersList
    assertEqual(newSessionView.pickerProviders.length, 1, "CompanionNewSessionView.pickerProviders with QVariantList-like")
    assertEqual(newSessionView.findProviderByInstanceId("codex:main").instanceId, "codex:main", "CompanionNewSessionView.findProviderByInstanceId")

    console.log("COMPANION PLUGIN DUAL-SURFACE SMOKE PASS (qvariantlist 221)")
    Qt.exit(0)
    }
  }
}
