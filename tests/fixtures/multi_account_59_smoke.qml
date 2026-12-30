import Quickshell
import QtQuick
import qs.Commons as Commons
import qs.Ui
import "AvatarLoader.js" as Helpers
import "SessionState.js" as SessionState
import "ProviderHelpers.js" as ProviderHelpers

ShellRoot {
  id: harness
  Item { id: scene; visible: true; width: 480; height: 640 }
  property bool passed: true

  Component {
    id: testWidgetComponent
    CompanionWidget {
      property var dispatchedCommands: []
      function dispatchCli(args) {
        dispatchedCommands = dispatchedCommands.concat([args]);
      }
      function dispatchCliWithResult(tag, args, fallbackError, onResult) {
        dispatchedCommands = dispatchedCommands.concat([args]);
        if (typeof onResult === "function") {
          onResult(true, "");
        }
      }
      function runCliJson(tag, args, onDone) {
        if (tag === "history") {
          onDone(0, { ok: true, history: { entries: [], nextCursor: null, hasMore: false } });
          return;
        }
        if (tag !== "detail" && tag !== "new-thread-context" && tag !== "historical") {
          dispatchedCommands = dispatchedCommands.concat([args]);
        }
        onDone(0, { ok: true });
      }
    }
  }

  function fail(msg) {
    console.error("SMOKE FAIL: " + msg);
    harness.passed = false;
  }

  function findByObjectName(rootItem, name) {
    if (!rootItem) return null;
    if (rootItem.objectName === name) return rootItem;
    var kids = rootItem.children || [];
    for (var i = 0; i < kids.length; i++) {
      var found = findByObjectName(kids[i], name);
      if (found) return found;
    }
    return null;
  }

  function hasVisibleText(rootItem, textSubstr) {
    if (!rootItem || !rootItem.visible) return false;
    if (typeof rootItem.text === "string" && rootItem.text.indexOf(textSubstr) !== -1) {
      return true;
    }
    var kids = rootItem.children || [];
    for (var i = 0; i < kids.length; i++) {
      if (hasVisibleText(kids[i], textSubstr)) return true;
    }
    return false;
  }

  function hasDispatchedCommand(cmds, expectedStr) {
    for (var i = 0; i < cmds.length; i++) {
      if (cmds[i].join(" ") === expectedStr) return true;
    }
    return false;
  }

  property var _widget: null
  property var _tray: null

  Component.onCompleted: {
    _widget = testWidgetComponent.createObject(scene, { moduleName: "tomigarchy.companion" });
    if (!_widget) {
      fail("could not instantiate testWidgetComponent");
      Quickshell.execDetached(["kill", "-TERM", String(Quickshell.processId)]);
      return;
    }
    runTimer.start();
  }

  Timer {
    id: runTimer
    interval: 150
    repeat: false
    onTriggered: harness.runAssertions()
  }

  function runAssertions() {
    // 1. Pure JS helper assertions for provider badging, auth methods, and rate-limit countdowns
    if (ProviderHelpers.formatProviderBadge("claudeAgent", "claude:work") !== "Claude (Work)") {
      fail("Expected Claude (Work) badge, got: " + ProviderHelpers.formatProviderBadge("claudeAgent", "claude:work"));
    }
    if (ProviderHelpers.formatProviderBadge("codex", "codex:personal") !== "Codex (Personal)") {
      fail("Expected Codex (Personal) badge, got: " + ProviderHelpers.formatProviderBadge("codex", "codex:personal"));
    }
    if (ProviderHelpers.formatAuthMethodLabel("oauth") !== "OAuth" ||
        ProviderHelpers.formatAuthMethodLabel("api_key") !== "API Key" ||
        ProviderHelpers.formatAuthMethodLabel("cli") !== "CLI" ||
        ProviderHelpers.formatAuthMethodLabel("chatgpt") !== "ChatGPT") {
      fail("Auth method label formatting mismatch");
    }

    var baseNow = Date.parse("2026-11-30T12:00:00.000Z");
    if (ProviderHelpers.formatRateLimitCountdown("2026-11-30T13:15:00.000Z", baseNow) !== "Resets in 1h 15m") {
      fail("Expected 'Resets in 1h 15m', got: " + ProviderHelpers.formatRateLimitCountdown("2026-11-30T13:15:00.000Z", baseNow));
    }
    if (ProviderHelpers.formatRateLimitCountdown("2026-11-30T12:14:32.000Z", baseNow) !== "Resets in 14m 32s") {
      fail("Expected 'Resets in 14m 32s', got: " + ProviderHelpers.formatRateLimitCountdown("2026-11-30T12:14:32.000Z", baseNow));
    }
    if (ProviderHelpers.formatRateLimitCountdown("2026-11-30T12:00:45.000Z", baseNow) !== "Resets in 45s") {
      fail("Expected 'Resets in 45s', got: " + ProviderHelpers.formatRateLimitCountdown("2026-11-30T12:00:45.000Z", baseNow));
    }
    if (ProviderHelpers.formatRateLimitCountdown("2026-11-30T11:59:00.000Z", baseNow) !== "Resetting now") {
      fail("Expected 'Resetting now' for past reset timestamp");
    }

    var widget = _widget;

    var trayComp = Qt.createComponent(Qt.resolvedUrl("CompanionTrayContent.qml"));
    if (trayComp.status !== Component.Ready) {
      fail("CompanionTrayContent error: " + trayComp.errorString());
      Quickshell.execDetached(["kill", "-TERM", String(Quickshell.processId)]);
      return;
    }

    var futureResetIso = new Date(Date.now() + (14 * 60 + 35) * 1000).toISOString();
    var claudeWorkId = "env:agent-thread:claudeAgent:claude:work:thread-claude-rl";
    var claudePersonalId = "env:agent-thread:claudeAgent:claude:personal:thread-claude-approve";
    var codexPersonalId = "env:agent-thread:codex:codex:personal:thread-codex-run";

    var multiAccountSnapshot = {
      schemaVersion: 1,
      revision: 10,
      generatedAt: new Date().toISOString(),
      settings: {
        defaultProviderInstanceId: "claude:personal"
      },
      engine: {
        mode: "managed-headless",
        connected: true,
        providers: [
          {
            providerId: "claudeAgent",
            instanceId: "claude:work",
            label: "Claude (Work)",
            setupMode: "managed",
            status: "rate_limited",
            authMethod: "oauth",
            accountLabel: "work@acme.io",
            message: "Usage limit reached on work org.",
            rateLimitResetAt: futureResetIso
          },
          {
            providerId: "claudeAgent",
            instanceId: "claude:personal",
            label: "Claude (Personal)",
            setupMode: "managed",
            status: "ready",
            authMethod: "oauth",
            accountLabel: "personal@example.com"
          },
          {
            providerId: "codex",
            instanceId: "codex:personal",
            label: "Codex (Personal)",
            setupMode: "existing",
            status: "unauthenticated",
            authMethod: "cli",
            message: "Sign in to Codex CLI to continue."
          },
          {
            providerId: "codex",
            instanceId: "codex:api",
            label: "Codex (API)",
            setupMode: "managed",
            status: "error",
            authMethod: "api_key",
            message: "API key rejected."
          },
          {
            providerId: "antigravity",
            instanceId: "antigravity",
            label: "Antigravity",
            setupMode: "existing",
            supportsSetupMode: false,
            status: "unauthenticated",
            authMethod: "oauth",
            message: "Sign in with Google to use Antigravity."
          }
        ]
      },
      aggregate: {
        priority: "attention",
        freshness: "current",
        hasStaleSubjects: false,
        hasUnknownSubjects: false,
        counts: { total: 3, attention: 2, failed: 0, unreadOutcome: 0, running: 3, idle: 0, stale: 0, unknown: 0 }
      },
      subjects: [
        {
          schemaVersion: 1,
          id: claudePersonalId,
          key: {
            environmentId: "env",
            kind: "agent-thread",
            providerId: "claudeAgent",
            providerInstanceId: "claude:personal",
            nativeId: "thread-claude-approve"
          },
          kind: "agent-thread",
          coverage: "managed",
          freshness: "current",
          execution: "running",
          currentTurnId: "turn-claude-1",
          attention: [
            {
              kind: "approval",
              requestId: "req-session-1",
              turnId: "turn-claude-1",
              operation: "execute_command",
              resource: "npm test",
              prompt: "Allow Bash tool to run npm test?",
              live: true,
              choices: [
                { id: "accept", label: "Accept", style: "accent" },
                { id: "acceptForSession", label: "Approve for Chat", style: "neutral" },
                { id: "decline", label: "Decline", style: "urgent" }
              ]
            }
          ],
          capabilities: ["prompt", "approve", "stop"],
          title: "Claude tool approval chat",
          workspaceLabel: "tomigarchy"
        },
        {
          schemaVersion: 1,
          id: claudeWorkId,
          key: {
            environmentId: "env",
            kind: "agent-thread",
            providerId: "claudeAgent",
            providerInstanceId: "claude:work",
            nativeId: "thread-claude-rl"
          },
          kind: "agent-thread",
          coverage: "managed",
          freshness: "current",
          execution: "running",
          currentTurnId: "turn-rl-1",
          attention: [
            {
              kind: "remediation",
              requestId: "req-rl-1",
              turnId: "turn-rl-1",
              prompt: "Claude (Work) hit a rate limit. Wait for reset or fork this chat to another account.",
              live: true,
              rateLimitResetAt: futureResetIso,
              choices: [
                {
                  id: "fork:claude:personal",
                  label: "Fork to Claude (Personal)",
                  style: "accent",
                  action: "fork",
                  targetProviderId: "claudeAgent",
                  targetInstanceId: "claude:personal"
                },
                {
                  id: "wait",
                  label: "Wait for reset",
                  style: "neutral",
                  action: "wait"
                }
              ]
            }
          ],
          capabilities: ["prompt", "stop"],
          title: "Work quota degraded chat",
          workspaceLabel: "billing-service"
        },
        {
          schemaVersion: 1,
          id: codexPersonalId,
          key: {
            environmentId: "env",
            kind: "agent-thread",
            providerId: "codex",
            providerInstanceId: "codex:personal",
            nativeId: "thread-codex-run"
          },
          kind: "agent-thread",
          coverage: "managed",
          freshness: "current",
          execution: "running",
          currentTurnId: "turn-codex-1",
          attention: [],
          capabilities: ["prompt", "stop"],
          title: "Codex refactor chat",
          workspaceLabel: "tomigarchy"
        }
      ]
    };

    widget.snapshot = multiAccountSnapshot;
    widget.companionState = SessionState.resolveCompanionState(multiAccountSnapshot);
    widget.companionSummary = SessionState.statusSummary(multiAccountSnapshot);

    var tray = trayComp.createObject(scene, { shell: widget, store: widget.store, notifications: widget.notifications, avatars: widget.avatars, width: 440, height: 600 });
    if (!tray) {
      fail("could not instantiate CompanionTrayContent");
      Quickshell.execDetached(["kill", "-TERM", String(Quickshell.processId)]);
      return;
    }

    // 2. Verify provider & account profile badges on chat cards in overlay
    var badgeClaudePersonal = findByObjectName(tray, "chatCardSubtitle_" + claudePersonalId);
    var badgeClaudeWork = findByObjectName(tray, "chatCardSubtitle_" + claudeWorkId);
    var badgeCodexPersonal = findByObjectName(tray, "chatCardSubtitle_" + codexPersonalId);
    if (!badgeClaudePersonal || !hasVisibleText(badgeClaudePersonal, "Claude (Personal)")) {
      fail("Missing or mismatched Claude (Personal) provider badge on chat card");
    }
    if (!badgeClaudeWork || !hasVisibleText(badgeClaudeWork, "Claude (Work)")) {
      fail("Missing or mismatched Claude (Work) provider badge on chat card");
    }
    if (!badgeCodexPersonal || !hasVisibleText(badgeCodexPersonal, "Codex (Personal)")) {
      fail("Missing or mismatched Codex (Personal) provider badge on chat card");
    }

    // 3. Verify attention cards render acceptForSession & rate-limit fork remediation buttons + countdown
    var approveCard = findByObjectName(tray, "chatCardAttentionSection_" + claudePersonalId);
    if (!approveCard) {
      fail("Missing attention section on Claude approval card");
    } else {
      var acceptSessionBtn = findByObjectName(approveCard, "attentionChoiceBtn_acceptForSession");
      var acceptSessionMouse = findByObjectName(approveCard, "attentionChoiceMouse_acceptForSession");
      if (!acceptSessionBtn || !acceptSessionBtn.visible || !hasVisibleText(acceptSessionBtn, "Approve for Chat")) {
        fail("Approval attention card must render visible acceptForSession option");
      } else if (acceptSessionMouse) {
        acceptSessionMouse.clicked(null);
      }
    }

    var remediationCard = findByObjectName(tray, "chatCardAttentionSection_" + claudeWorkId);
    if (!remediationCard) {
      fail("Missing attention section on rate-limited Claude (Work) card");
    } else {
      var attnCountdown = findByObjectName(remediationCard, "attentionRateLimitCountdown_req-rl-1");
      if (!attnCountdown || !attnCountdown.visible || attnCountdown.text.indexOf("Resets in ") === -1) {
        fail("Rate-limit remediation card must display live countdown");
      }
      var forkBtn = findByObjectName(remediationCard, "attentionChoiceBtn_fork:claude:personal");
      var forkMouse = findByObjectName(remediationCard, "attentionChoiceMouse_fork:claude:personal");
      var waitMouse = findByObjectName(remediationCard, "attentionChoiceMouse_wait");
      if (!forkBtn || !forkBtn.visible || !hasVisibleText(forkBtn, "Fork to Claude (Personal)")) {
        fail("Rate-limit remediation card must render fork remediation button");
      } else if (forkMouse) {
        forkMouse.clicked(null);
      }
      if (!waitMouse) {
        fail("Rate-limit remediation card must render Wait for reset button");
      } else {
        waitMouse.clicked(null);
      }
    }

    if (!hasDispatchedCommand(widget.dispatchedCommands, "approve " + claudePersonalId + " req-session-1 turn-claude-1 acceptForSession")) {
      fail("Clicking acceptForSession did not dispatch expected approve command");
    }
    if (!hasDispatchedCommand(widget.dispatchedCommands, "fork " + claudeWorkId + " --instance=claude:personal --provider=claudeAgent")) {
      fail("Clicking Fork remediation button did not dispatch expected fork command");
    }
    if (!hasDispatchedCommand(widget.dispatchedCommands, "dismiss-remediation " + claudeWorkId + " --request-id=req-rl-1")) {
      fail("Clicking Wait for reset did not dispatch expected dismiss-remediation command");
    }

    // 3b. Verify drill-down Single-Chat Conversation View renders provider badge + Context handoff countdown (avoiding duplicate remediation card)
    widget.store.selectSubject(claudeWorkId);
    var detailProviderBadge = findByObjectName(tray, "detailSessionSubtitle");
    if (!detailProviderBadge || !hasVisibleText(detailProviderBadge, "Claude (Work)")) {
      fail("Conversation detail view must display Claude (Work) provider badge");
    }
    var handoffReason = findByObjectName(tray, "handoffReasonText");
    if (!handoffReason || !handoffReason.visible || handoffReason.text.indexOf("Resets in ") === -1) {
      fail("Conversation detail Context handoff must display live rate-limit countdown");
    }
    var handoffRoute = findByObjectName(tray, "handoffRouteRow");
    if (!handoffRoute || !handoffRoute.visible) {
      fail("Conversation detail Context handoff must render destination route row");
    }
    if (findByObjectName(tray, "inlineAttentionCard_req-rl-1") !== null) {
      fail("Conversation detail view must not render duplicate inline remediation card alongside Context handoff");
    }
    widget.store.clearSelectedSubject();

    // 4. Verify Settings / Providers view displays instance-aware cards with auth states, setup mode, auth method, default badge, and rate-limit countdown
    tray.selectTab("settings");
    if (!tray.settingsTabVisible) {
      fail("Selecting settings tab did not activate settingsTabVisible");
    }

    var workProvCard = findByObjectName(tray, "providerCard_claude:work");
    var personalProvCard = findByObjectName(tray, "providerCard_claude:personal");
    var codexProvCard = findByObjectName(tray, "providerCard_codex:personal");
    var codexApiCard = findByObjectName(tray, "providerCard_codex:api");
    var antigravityCard = findByObjectName(tray, "providerCard_antigravity");
    if (!workProvCard || !personalProvCard || !codexProvCard || !codexApiCard || !antigravityCard) {
      fail("Settings view must render status cards for all configured provider instances");
    } else {
      if (!hasVisibleText(workProvCard, "RATE LIMITED") || hasVisibleText(workProvCard, "Managed Auth") || !hasVisibleText(workProvCard, "Auth: OAuth")) {
        fail("claude:work provider card has incorrect rate limit or auth labels");
      }
      var workSignOut = findByObjectName(workProvCard, "providerSignOutBtn_claude:work");
      var workSignIn = findByObjectName(workProvCard, "providerSignInBtn_claude:work");
      if (!workSignOut || !workSignOut.visible || (workSignIn && workSignIn.visible)) {
        fail("rate_limited provider must show Sign Out and hide Sign In");
      }
      var workCountdown = findByObjectName(workProvCard, "providerRateLimitCountdown_claude:work");
      if (!workCountdown || !workCountdown.visible || !hasVisibleText(workCountdown, "Resets in ")) {
        fail("claude:work provider card must render live rate-limit countdown");
      }
      var defaultBadge = findByObjectName(personalProvCard, "providerDefaultBadge_claude:personal");
      if (!defaultBadge || !defaultBadge.visible || !hasVisibleText(defaultBadge, "DEFAULT")) {
        fail("claude:personal provider card must display DEFAULT badge");
      }
      if (!hasVisibleText(personalProvCard, "READY")) {
        fail("claude:personal provider card missing READY status");
      }
      var personalSignOut = findByObjectName(personalProvCard, "providerSignOutBtn_claude:personal");
      var personalSignIn = findByObjectName(personalProvCard, "providerSignInBtn_claude:personal");
      if (!personalSignOut || !personalSignOut.visible || (personalSignIn && personalSignIn.visible)) {
        fail("ready provider must show Sign Out and hide Sign In");
      }
      if (!hasVisibleText(codexProvCard, "UNAUTHENTICATED") || hasVisibleText(codexProvCard, "Existing CLI") || !hasVisibleText(codexProvCard, "Auth: CLI")) {
        fail("codex:personal provider card has incorrect sign-in or auth labels");
      }
      var codexSignIn = findByObjectName(codexProvCard, "providerSignInBtn_codex:personal");
      var codexSignOut = findByObjectName(codexProvCard, "providerSignOutBtn_codex:personal");
      if (!codexSignIn || !codexSignIn.visible || (codexSignOut && codexSignOut.visible)) {
        fail("unauthenticated provider must show Sign In and hide Sign Out");
      }
      if (!hasVisibleText(codexApiCard, "ERROR") || !hasVisibleText(codexApiCard, "Auth: API Key")) {
        fail("codex:api provider card missing ERROR or Auth: API Key");
      }
      var codexApiSignIn = findByObjectName(codexApiCard, "providerSignInBtn_codex:api");
      var codexApiSignOut = findByObjectName(codexApiCard, "providerSignOutBtn_codex:api");
      if (!codexApiSignIn || !codexApiSignIn.visible || (codexApiSignOut && codexApiSignOut.visible)) {
        fail("error provider must show Sign In and hide Sign Out");
      }
      if (!hasVisibleText(antigravityCard, "UNAUTHENTICATED") || !hasVisibleText(antigravityCard, "Auth: OAuth")) {
        fail("antigravity provider card missing UNAUTHENTICATED or Auth: OAuth");
      }
      var agSignIn = findByObjectName(antigravityCard, "providerSignInBtn_antigravity");
      var agSignOut = findByObjectName(antigravityCard, "providerSignOutBtn_antigravity");
      var agSetupMode = findByObjectName(antigravityCard, "providerSetupModeBtn_antigravity");
      if (!agSignIn || !agSignIn.visible || (agSignOut && agSignOut.visible)) {
        fail("unauthenticated antigravity card must show Sign In and hide Sign Out");
      }
      if (agSetupMode && agSetupMode.visible) {
        fail("antigravity card must hide setupMode toggle button");
      }
      agSignIn.clicked();
      if (!hasDispatchedCommand(widget.dispatchedCommands, "auth login --instance-id=antigravity --provider-id=antigravity")) {
        fail("Clicking Antigravity Sign In must dispatch auth login for antigravity");
      }
    }

    // 5. Verify dual-surface transitions (docked -> detached -> docked) with active Claude and Codex threads
    tray.selectTab("chats");
    if (widget.companionState !== "attention") {
      fail("Expected aggregate companionState === 'attention' with active Claude + Codex threads, got: " + widget.companionState);
    }

    widget.detach();
    if (!widget.detached) {
      fail("widget.detach() did not switch to detached surface");
    }
    var petWin = widget.petWindowItem;
    if (!petWin) {
      fail("Detached CompanionPetWindow did not instantiate with active Claude and Codex threads");
    } else {
      petWin.overlayOpen = true;
      if (petWin.companionState !== "attention") {
        fail("Detached petWindow must project aggregate priority 'attention', got: " + petWin.companionState);
      }
      var resolvedAnim = Helpers.resolveAnimation(widget.notifications.activeAvatarManifest, petWin.companionState);
      if (!resolvedAnim || resolvedAnim.effectiveState !== "attention") {
        fail("Detached petWindow avatar must resolve 'attention' animation clip, got: " + (resolvedAnim ? resolvedAnim.effectiveState : "null"));
      }
      var detachedTray = petWin.trayContentRef;
      if (!detachedTray || !hasVisibleText(detachedTray, "Claude (Work)") || !hasVisibleText(detachedTray, "Codex (Personal)")) {
        fail("Detached overlay must display Claude (Work) and Codex (Personal) badges");
      }
      petWin.overlayOpen = false;
    }

    widget.dock();
    if (widget.detached) {
      fail("widget.dock() did not return cleanly to docked surface");
    }
    if (widget.companionState !== "attention") {
      fail("Docked surface must preserve aggregate priority 'attention' after re-docking");
    }

    tray.destroy();
    widget.destroy();

    if (harness.passed) {
      console.log("COMPANION PLUGIN DUAL-SURFACE SMOKE PASS (ISSUE 59 VERIFIED)");
    } else {
      console.error("COMPANION PLUGIN DUAL-SURFACE SMOKE FAILED");
    }
    Quickshell.execDetached(["kill", "-TERM", String(Quickshell.processId)]);
  }
}
