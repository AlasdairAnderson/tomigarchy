import QtQuick
import Quickshell
import qs.Commons as Commons
import "ProviderHelpers.js" as ProviderHelpers

Item {
  id: testRoot
  width: 420
  height: 640

  property int failures: 0

  function fail(msg) {
    console.error("SMOKE FAIL (Issue #130): " + msg);
    failures += 1;
  }

  function findByObjectName(item, name) {
    if (!item) return null;
    if (item.objectName === name) return item;
    var kids = item.children || [];
    for (var i = 0; i < kids.length; i++) {
      var found = findByObjectName(kids[i], name);
      if (found) return found;
    }
    return null;
  }

  function findAllCardsInOrder(container, out) {
    if (!container) return;
    var kids = container.children || [];
    for (var i = 0; i < kids.length; i++) {
      var child = kids[i];
      if (child && typeof child.objectName === "string" && child.objectName.indexOf("providerCard_") === 0) {
        out.push(child);
      }
      findAllCardsInOrder(child, out);
    }
  }

  function collectVisibleTexts(item, out) {
    if (!item || !item.visible) return;
    if (typeof item.text === "string" && item.text.length > 0) {
      out.push(item.text);
    }
    var kids = item.children || [];
    for (var i = 0; i < kids.length; i++) {
      collectVisibleTexts(kids[i], out);
    }
  }

  function hasVisibleText(rootItem, needle) {
    var texts = [];
    collectVisibleTexts(rootItem, texts);
    for (var i = 0; i < texts.length; i++) {
      if (texts[i].indexOf(needle) !== -1) return true;
    }
    return false;
  }

  function makeMockController() {
    return Qt.createQmlObject(
      'import QtQuick\n' +
      'QtObject {\n' +
      '  property var snapshot: null\n' +
      '  property string companionState: "idle"\n' +
      '  property string companionSummary: "Connected · 0 active"\n' +
      '  property var activeAvatarManifest: null\n' +
      '  property var availablePacks: []\n' +
      '  property string selectedAvatarId: "starter-tomigarchy"\n' +
      '  property bool detached: false\n' +
      '  property bool reducedMotion: false\n' +
      '  property bool soundEnabled: false\n' +
      '  property string activeTab: "chats"\n' +
      '  property string selectedSubjectId: ""\n' +
      '  property bool newSessionOpen: false\n' +
      '  property var newSessionDraft: null\n' +
      '  readonly property bool hasNewSessionDraft: newSessionDraft !== null\n' +
      '  property string defaultProviderInstanceId: ""\n' +
      '  readonly property string effectiveDefaultProviderInstanceId: snapshot && snapshot.settings && typeof snapshot.settings.defaultProviderInstanceId === "string" ? snapshot.settings.defaultProviderInstanceId : defaultProviderInstanceId\n' +
      '  property var lastLaunchConfig: null\n' +
      '  property var toggleCalls: []\n' +
      '  property var authLoginCalls: []\n' +
      '  property var authRespondCalls: []\n' +
      '  property string authRespondMode: "ok"\n' +
      '  property var authCancelCalls: []\n' +
      '  property var authLogoutCalls: []\n' +
      '  property string companionActivityHint: ""\n' +
      '  property string pendingFocusIntent: ""\n' +
      '  property string pendingFocusRequestId: ""\n' +
      '  property int focusRequestSeq: 0\n' +
      '  property var activeToast: null\n' +
      '  property bool hasDiffCommand: false\n' +
      '  function selectTab(t) { activeTab = t }\n' +
      '  function openSettingsTab() { detached = false; activeTab = "settings" }\n' +
      '  function selectSubject(id) { selectedSubjectId = id }\n' +
      '  function clearSelectedSubject() { selectedSubjectId = "" }\n' +
      '  function openNewSession() { newSessionOpen = true }\n' +
      '  function closeNewSession() { newSessionOpen = false }\n' +
      '  function saveNewSessionDraft(d) { newSessionDraft = d }\n' +
      '  function discardNewSessionDraft() { newSessionDraft = null }\n' +
      '  function setProviderEnabled(inst, prov, en) { toggleCalls = toggleCalls.concat([{ instanceId: inst, providerId: prov, enabled: en }]) }\n' +
      '  function authLogin(inst, prov) { authLoginCalls = authLoginCalls.concat([{ instanceId: inst, providerId: prov }]) }\n' +
      '  function authRespond(params, cb) {\n' +
      '    authRespondCalls = authRespondCalls.concat([params])\n' +
      '    if (authRespondMode === "suppress") return false\n' +
      '    if (authRespondMode === "error") { if (typeof cb === "function") cb(false, "Invalid Antigravity code."); return true }\n' +
      '    if (typeof cb === "function") cb(true, "")\n' +
      '    return true\n' +
      '  }\n' +
      '  function authCancel(inst, prov) { authCancelCalls = authCancelCalls.concat([{ instanceId: inst, providerId: prov }]) }\n' +
      '  function authLogout(inst, prov) { authLogoutCalls = authLogoutCalls.concat([{ instanceId: inst, providerId: prov }]) }\n' +
      '  function clearPendingFocus() { pendingFocusIntent = ""; pendingFocusRequestId = "" }\n' +
      '}',
      testRoot,
      "mockCtrl130"
    );
  }

  function sessionSnapshot(original, enabled) {
    var next = JSON.parse(JSON.stringify(original));
    next.revision++;
    next.engine.providers = [
      { providerId: "codex", instanceId: "codex:work", enabled: enabled, status: enabled ? "ready" : "disabled" },
      { providerId: "codex", instanceId: "codex:personal", enabled: true, status: "ready" },
      { providerId: "claudeAgent", instanceId: "claude", enabled: true, status: "unconfigured" }
    ];
    next.subjects = ["active", "historic"].map(function(id) {
      return {
        id: id, title: id === "active" ? "Current project" : "Archived project",
        key: { environmentId: "env", kind: "agent-thread", providerId: "codex", providerInstanceId: "codex:work", nativeId: id },
        coverage: id === "active" ? "managed" : "historical", freshness: "current",
        execution: id === "active" ? "running" : "idle", attention: [], capabilities: id === "active" ? ["stop"] : ["resume"]
      };
    });
    next.subjects[0].attention = [{ kind: "approval", requestId: "work-request", live: true, prompt: "Continue?" }];
    next.subjects.push({
      id: "failed", title: "Previous project", key: Object.assign({}, next.subjects[0].key, { nativeId: "failed" }),
      coverage: "managed", freshness: "current", execution: "idle", attention: [], capabilities: [],
      unreadOutcome: { unread: true, result: "failed", turnId: "work-failure" }
    });
    return next;
  }

  function checkForkTargets(menu, workEnabled, detached) {
    var work = hasVisibleText(menu, "Codex (Work)");
    var personal = hasVisibleText(menu, "Codex (Personal)");
    if (!menu.visible || !menu.forkSubmenuOpen || !personal || work !== workEnabled)
      fail("Open Fork menu must track account changes, Work enabled=" + workEnabled + ", detached=" + detached);
  }

  function checkSessionIdentity(tray) {
    for (var id of ["active", "historic"]) {
      var badge = findByObjectName(tray, "chatCardSubtitle_" + id);
      if (!badge || !badge.visible || !hasVisibleText(badge, "Codex (Work)"))
        fail("Lost Codex Work identity on " + id + " session");
    }
  }

  Component.onCompleted: {
    console.log("=== Issue #130 Settings UX Fixes Smoke Test ===");

    // 1. Pure helper tests: sorting (Ready -> Error -> Unconfigured, then Installed -> Not Installed)
    var unsorted = [
      { instanceId: "unconf-missing", providerId: "codex", label: "Unconf Missing", status: "unconfigured", installed: false },
      { instanceId: "err-missing", providerId: "claudeAgent", label: "Err Missing", status: "error", installed: false, message: "Binary missing" },
      { instanceId: "unconf-inst", providerId: "claudeAgent", label: "Unconf Inst", status: "unconfigured", installed: true },
      { instanceId: "ready-missing", providerId: "codex", label: "Ready Missing", status: "ready", installed: false },
      { instanceId: "err-inst", providerId: "codex", label: "Err Inst", status: "error", installed: true, message: "Crash on init" },
      { instanceId: "unauth-inst", providerId: "claudeAgent", label: "Unauth Inst", status: "unauthenticated", installed: true },
      { instanceId: "ready-inst", providerId: "codex", label: "Ready Inst", status: "ready", installed: true }
    ];
    var sorted = ProviderHelpers.sortProviders(unsorted);
    var expectedOrder = [
      "ready-inst",
      "ready-missing",
      "err-inst",
      "unauth-inst",
      "err-missing",
      "unconf-inst",
      "unconf-missing"
    ];
    var actualOrder = [];
    for (var i = 0; i < sorted.length; i++) actualOrder.push(sorted[i].instanceId);
    if (actualOrder.join(",") !== expectedOrder.join(",")) {
      fail("sortProviders order mismatch: expected " + expectedOrder.join(",") + ", got " + actualOrder.join(","));
    }

    // Tooltip text formatting and issue count cap
    if (ProviderHelpers.formatIssueCountBadge(0) !== "" ||
        ProviderHelpers.formatIssueCountBadge(3) !== "3" ||
        ProviderHelpers.formatIssueCountBadge(12) !== "9+") {
      fail("formatIssueCountBadge returned unexpected values");
    }
    var tip = ProviderHelpers.providerIssuesTooltip(unsorted);
    if (tip.indexOf("3 provider issues") === -1) {
      fail("providerIssuesTooltip should report 3 issues, got: " + tip);
    }
    if (tip.indexOf("Err Inst: Error — Crash on init") === -1 || tip.indexOf("Unauth Inst: Unauthenticated") === -1) {
      fail("providerIssuesTooltip missing expected provider details, got: " + tip);
    }

    // 2. Instantiate CompanionTrayContent with mixed providers
    var trayComp = Qt.createComponent(Qt.resolvedUrl("CompanionTrayContent.qml"));
    if (trayComp.status !== Component.Ready) {
      fail("CompanionTrayContent load error: " + trayComp.errorString());
      Qt.quit();
      return;
    }
    var ctrl = makeMockController();
    ctrl.snapshot = {
      schemaVersion: 1,
      revision: 1,
      generatedAt: "2026-12-03T21:30:00Z",
      engine: {
        mode: "managed-headless",
        connected: true,
        providers: unsorted.concat([{ instanceId: "codex:off", providerId: "codex", enabled: false,
          label: "Quiet account", status: "error", message: "stale failure" }])
      },
      aggregate: {
        priority: "idle",
        freshness: "current",
        hasStaleSubjects: false,
        hasUnknownSubjects: false,
        counts: { total: 0, attention: 0, failed: 0, unreadOutcome: 0, running: 0, idle: 0, stale: 0, unknown: 0 }
      },
      subjects: [],
      settings: { defaultProviderInstanceId: "ready-inst" }
    };

    var tray = trayComp.createObject(testRoot, {
      width: 380,
      height: 580,
      shell: ctrl, store: ctrl
    });
    if (!tray) {
      fail("Failed to instantiate CompanionTrayContent");
      Qt.quit();
      return;
    }

    // 3. Full-width providerAlertBanner must be gone
    if (findByObjectName(tray, "providerAlertBanner")) {
      fail("Full-width providerAlertBanner must not exist in CompanionChatsView");
    }

    // 4. Compact Settings issue-count badge must be visible on Settings tab with count 3
    var badge = findByObjectName(tray, "settingsIssueBadge");
    var badgeText = findByObjectName(tray, "settingsIssueBadgeText");
    var badgeMouse = findByObjectName(tray, "settingsIssueBadgeMouseArea");
    var tooltip = findByObjectName(tray, "settingsIssueTooltip");
    var tooltipText = findByObjectName(tray, "settingsIssueTooltipText");

    if (!badge || !badge.visible) fail("settingsIssueBadge must be visible when providers have issues");
    if (!badgeText || badgeText.text.indexOf("3") === -1) {
      fail("settingsIssueBadgeText must show count 3, got: " + (badgeText ? badgeText.text : "null"));
    }
    if (!tooltip || tooltip.visible) fail("settingsIssueTooltip must be hidden when badge is not hovered");

    // Simulate hovering the badge
    tray.settingsIssueBadgeHovered = true;
    if (!tooltip || !tooltip.visible) fail("settingsIssueTooltip must appear when Settings issue badge is hovered");
    if (!tooltipText || tooltipText.text.indexOf("Err Inst: Error — Crash on init") === -1) {
      fail("settingsIssueTooltipText must contain issue details, got: " + (tooltipText ? tooltipText.text : "null"));
    }
    tray.settingsIssueBadgeHovered = false;
    if (tooltip.visible) fail("settingsIssueTooltip must hide when hover ends");

    // 5. Clicking the Settings issue badge navigates to Settings tab
    if (!badgeMouse) fail("missing settingsIssueBadgeMouseArea");
    else badgeMouse.clicked(null);
    if (tray.effectiveTab !== "settings" || !tray.settingsTabVisible) {
      fail("Clicking settingsIssueBadge must open Settings tab");
    }

    // 6. Verify Providers section is sorted and displays CLI Installed / CLI Not Installed badges
    var providersContainer = findByObjectName(tray, "providersListContainer");
    if (!providersContainer || !providersContainer.visible) {
      fail("providersListContainer must be visible by default");
    }
    var more = findByObjectName(tray, "moreProvidersToggle");
    if (!more || !more.visible || more.text.indexOf("More providers (1)") < 0 ||
        findByObjectName(tray, "disabledProvider_codex:off") || tray.providerIssuesTooltip.indexOf("stale failure") >= 0)
      fail("Disabled account should start collapsed and quiet");
    more.clicked();
    var quiet = findByObjectName(tray, "disabledProvider_codex:off");
    var enableOffBtn = findByObjectName(tray, "providerEnableBtn_codex:off");
    if (!quiet || !quiet.visible || quiet.text !== "Quiet account" || findByObjectName(tray, "providerSignInBtn_codex:off") || !enableOffBtn || !enableOffBtn.visible)
      fail("Expanded More providers row should show account name and Enable button without Sign In");
    enableOffBtn.clicked();
    if (ctrl.toggleCalls.length !== 1 || ctrl.toggleCalls[0].instanceId !== "codex:off" || ctrl.toggleCalls[0].enabled !== true || ctrl.authLoginCalls.length !== 0)
      fail("Clicking Enable must dispatch setProviderEnabled(..., true) without opening authentication");
    var disableReadyBtn = findByObjectName(tray, "providerDisableBtn_ready-inst");
    if (!disableReadyBtn || !disableReadyBtn.visible || disableReadyBtn.text !== "Disable")
      fail("Enabled card must show subtle bottom-right Disable button");
    disableReadyBtn.clicked();
    if (ctrl.toggleCalls.length !== 2 || ctrl.toggleCalls[1].instanceId !== "ready-inst" || ctrl.toggleCalls[1].enabled !== false || ctrl.authLogoutCalls.length !== 0)
      fail("Clicking Disable must dispatch setProviderEnabled(..., false) immediately without logout");
    var cards = [];
    findAllCardsInOrder(providersContainer, cards);
    if (cards.length !== expectedOrder.length) {
      fail("Expected " + expectedOrder.length + " provider cards, found " + cards.length);
    } else {
      for (var c = 0; c < expectedOrder.length; c++) {
        var expectedName = "providerCard_" + expectedOrder[c];
        if (cards[c].objectName !== expectedName) {
          fail("Card index " + c + " mismatch: expected " + expectedName + ", got " + cards[c].objectName);
        }
      }
    }

    var instBadge = findByObjectName(tray, "providerInstalledBadge_ready-inst");
    var missingBadge = findByObjectName(tray, "providerInstalledBadge_unconf-missing");
    if (!instBadge || !hasVisibleText(instBadge, "CLI Installed")) {
      fail("Installed provider must display 'CLI Installed' badge");
    }
    if (!missingBadge || !hasVisibleText(missingBadge, "CLI Not Installed")) {
      fail("Uninstalled provider must display 'CLI Not Installed' badge");
    }

    // 7. Verify Providers section collapses & expands cleanly
    var toggleMouse = findByObjectName(tray, "providersSectionToggleMouseArea");
    var chevron = findByObjectName(tray, "providersSectionChevron");
    if (!toggleMouse) fail("missing providersSectionToggleMouseArea");
    if (!chevron || chevron.text !== "▾") fail("Expanded chevron should be ▾");

    toggleMouse.clicked(null);
    if (providersContainer.visible) fail("Clicking Providers header must collapse providersListContainer");
    if (chevron.text !== "▸") fail("Collapsed chevron should be ▸");

    toggleMouse.clicked(null);
    if (!providersContainer.visible) fail("Clicking Providers header again must expand providersListContainer");
    if (chevron.text !== "▾") fail("Re-expanded chevron should be ▾");

    ctrl.activeTab = "chats";
    ctrl.newSessionOpen = true;
    var modelMouse = findByObjectName(tray, "newSessionModelMouseArea");
    if (!modelMouse) fail("missing newSessionModelMouseArea");
    modelMouse.clicked(null);
    for (var detached of [false, true]) {
      ctrl.detached = detached;
      if (findByObjectName(tray, "modelPickerProvider_codex:off") ||
          !findByObjectName(tray, "modelPickerProvider_ready-inst"))
        fail("New Session must show only enabled accounts on both surfaces");
    }
    ctrl.newSessionOpen = false;
    findByObjectName(tray, "sessionFilterPopoverMouseArea").clicked(null);
    findByObjectName(tray, "sessionFilterAllMouseArea").clicked(null);
    for (var floating of [false, true]) {
      ctrl.detached = floating;
      ctrl.snapshot = sessionSnapshot(ctrl.snapshot, true);
      checkSessionIdentity(tray);
      var activeCard = findByObjectName(tray, "chatCard_active");
      var failedCard = findByObjectName(tray, "chatCard_failed");
      if (!activeCard || !failedCard || activeCard.statusLabel !== "Approval" || failedCard.statusLabel !== "Failed")
        fail("Enabled profile must retain session warnings");
      activeCard.forceHovered = true;
      failedCard.forceHovered = true;
      if (!hasVisibleText(activeCard, "Approval") || !hasVisibleText(failedCard, "Failed"))
        fail("Enabled profile must reveal Approval/Failed on hover");
      activeCard.forceHovered = false;
      failedCard.forceHovered = false;
      var newSession = findByObjectName(tray, "newSessionView");
      newSession.selectedInstanceId = "codex:work";
      if (newSession.selectionDisabled) fail("Enabled selection incorrectly blocked");
      var menu = findByObjectName(tray, "chatsListActionMenu");
      menu.openForSubject(ctrl.snapshot.subjects[0], 0);
      menu.triggerLifecycle("fork");
      checkForkTargets(menu, true, floating);
      ctrl.snapshot = sessionSnapshot(ctrl.snapshot, false);
      checkForkTargets(menu, false, floating);
      checkSessionIdentity(tray);
      activeCard = findByObjectName(tray, "chatCard_active");
      failedCard = findByObjectName(tray, "chatCard_failed");
      if (!activeCard || !failedCard || activeCard.statusLabel !== "Running" || failedCard.statusLabel !== "Idle" ||
          findByObjectName(tray, "chatCardAttentionSection_active").visible)
        fail("Disabled profile still warns on session cards, detached=" + floating);
      activeCard.forceHovered = true;
      failedCard.forceHovered = true;
      if (!hasVisibleText(activeCard, "Running") || !hasVisibleText(failedCard, "Idle"))
        fail("Disabled profile must reveal Running/Idle on hover, detached=" + floating);
      activeCard.forceHovered = false;
      failedCard.forceHovered = false;
      if (!newSession.selectionDisabled || findByObjectName(tray, "launchProviderChip_codex:work"))
        fail("Disabled selection must be blocked and removed");
      ctrl.snapshot = sessionSnapshot(ctrl.snapshot, true);
      checkForkTargets(menu, true, floating);
      menu.closeMenu();
    }
    ctrl.detached = false;
    ctrl.activeTab = "settings";

    // 8. Healthy providers hide the Settings issue badge; unknown installed hides CLI badge
    ctrl.snapshot = {
      schemaVersion: 1,
      revision: 2,
      generatedAt: "2026-12-03T21:31:00Z",
      engine: {
        mode: "managed-headless",
        connected: true,
        providers: [
          { instanceId: "ready-inst", providerId: "codex", label: "Codex", status: "ready", installed: true },
          { instanceId: "unknown-inst", providerId: "claudeAgent", label: "Claude", status: "ready" }
        ]
      },
      aggregate: ctrl.snapshot.aggregate,
      subjects: [],
      settings: { defaultProviderInstanceId: "ready-inst" }
    };
    if (badge.visible) fail("settingsIssueBadge must hide when all providers are healthy");
    var unknownBadge = findByObjectName(tray, "providerInstalledBadge_unknown-inst");
    if (unknownBadge && unknownBadge.visible) {
      fail("providerInstalledBadge must stay hidden when installed flag is unknown/omitted");
    }

    // 9. Issue #148 AC3: Zero enabled accounts clears default, points to More providers, and recovers in New Session on re-enable
    ctrl.lastLaunchConfig = { cwd: "", providerId: "codex", providerInstanceId: "ready-inst", model: "gpt-5" };
    ctrl.snapshot = {
      schemaVersion: 1,
      revision: 3,
      generatedAt: "2026-12-03T21:32:00Z",
      engine: {
        mode: "managed-headless",
        connected: true,
        providers: [
          { instanceId: "ready-inst", providerId: "codex", label: "Codex", enabled: false, status: "disabled", installed: true },
          { instanceId: "unknown-inst", providerId: "claudeAgent", label: "Claude", enabled: false, status: "disabled", installed: true }
        ]
      },
      aggregate: ctrl.snapshot.aggregate,
      subjects: [],
      settings: {}
    };
    var emptyStateText = findByObjectName(tray, "providersEmptyStateText");
    if (!emptyStateText || !emptyStateText.visible || emptyStateText.text.indexOf("More providers") === -1) {
      fail("Empty enabled list must point to More providers when disabled accounts exist");
    }
    var moreAtZero = findByObjectName(tray, "moreProvidersToggle");
    if (!moreAtZero || !moreAtZero.visible || moreAtZero.text.indexOf("More providers (2)") === -1) {
      fail("More providers toggle must show all 2 disabled accounts at zero enabled");
    }

    // Recover by enabling unknown-inst as the new default, then open New Session -> restores selection to unknown-inst
    ctrl.snapshot = {
      schemaVersion: 1,
      revision: 4,
      generatedAt: "2026-12-03T21:33:00Z",
      engine: {
        mode: "managed-headless",
        connected: true,
        providers: [
          { instanceId: "ready-inst", providerId: "codex", label: "Codex", enabled: false, status: "disabled", installed: true },
          { instanceId: "unknown-inst", providerId: "claudeAgent", label: "Claude", enabled: true, status: "ready", installed: true, defaultModel: "claude-sonnet-4-5" }
        ]
      },
      aggregate: ctrl.snapshot.aggregate,
      subjects: [],
      settings: { defaultProviderInstanceId: "unknown-inst" }
    };
    ctrl.activeTab = "chats";
    ctrl.newSessionOpen = true;
    var recoveredNewSession = findByObjectName(tray, "newSessionView");
    if (!recoveredNewSession || recoveredNewSession.selectedInstanceId !== "unknown-inst" || recoveredNewSession.selectionDisabled) {
      fail("Opening New Session after recovering an account must restore selection to the new enabled default, got: " + (recoveredNewSession ? recoveredNewSession.selectedInstanceId : "null"));
    }
    ctrl.newSessionOpen = false;

    // 10. Interactive provider auth code entry (Antigravity credentials interaction)
    function makeAgSnapshot(rev, flowId, withInteraction) {
      var prov = {
        instanceId: "antigravity",
        providerId: "antigravity",
        label: "Antigravity",
        enabled: true,
        status: "unauthenticated",
        installed: true,
        authMethod: "oauth",
        message: "Open the Google sign-in link, then paste the code from the Antigravity page here."
      };
      if (withInteraction) {
        prov.authInteraction = {
          type: "credentials",
          flowId: flowId,
          interactionId: flowId,
          fields: [{ name: "code", label: "Code from the Antigravity page", secret: false }]
        };
      }
      return {
        schemaVersion: 1,
        revision: rev,
        generatedAt: "2026-12-03T21:34:00Z",
        engine: { mode: "managed-headless", connected: true, providers: [prov] },
        aggregate: ctrl.snapshot.aggregate,
        subjects: [],
        settings: {}
      };
    }

    ctrl.snapshot = makeAgSnapshot(5, "ag-flow-ui", true);
    ctrl.activeTab = "settings";
    var agAuthBox = findByObjectName(tray, "providerAuthInteraction_antigravity");
    var agCodeInput = findByObjectName(tray, "providerAuthCodeInput_antigravity");
    var agErrorText = findByObjectName(tray, "providerAuthError_antigravity");
    var agSubmitBtn = findByObjectName(tray, "providerAuthSubmitBtn_antigravity");
    var agCancelBtn = findByObjectName(tray, "providerAuthCancelBtn_antigravity");
    var agSignInBtn = findByObjectName(tray, "providerSignInBtn_antigravity");
    if (!agAuthBox || !agAuthBox.visible || !agCodeInput || !agSubmitBtn || !agCancelBtn) {
      fail("Antigravity credentials interaction must render inline code input, Submit Code, and Cancel buttons");
    }
    if (agSignInBtn && agSignInBtn.visible) {
      fail("Sign In button should be hidden while interactive auth code input is active");
    }
    // 10a. Empty code: Submit button disabled, pressing Enter shows inline validation error
    if (agSubmitBtn && agSubmitBtn.enabled) {
      fail("Submit Code button must be disabled when input is empty");
    }
    if (agCodeInput) {
      agCodeInput.triggerSubmit();
      if (!agErrorText || !agErrorText.visible || agErrorText.text.indexOf("Paste") === -1) {
        fail("Submitting empty auth code must show inline validation error");
      }
    }
    // 10b. Draft survives snapshot refresh for the same flowId
    if (agCodeInput) {
      agCodeInput.text = "4/0DraftAcrossRefresh";
      agCodeInput.textEdited();
      ctrl.snapshot = makeAgSnapshot(6, "ag-flow-ui", true);
      agCodeInput = findByObjectName(tray, "providerAuthCodeInput_antigravity");
      agErrorText = findByObjectName(tray, "providerAuthError_antigravity");
      agSubmitBtn = findByObjectName(tray, "providerAuthSubmitBtn_antigravity");
      agCancelBtn = findByObjectName(tray, "providerAuthCancelBtn_antigravity");
      if (!agCodeInput || agCodeInput.text !== "4/0DraftAcrossRefresh") {
        fail("Draft must survive snapshot refresh for the same flowId; got " + (agCodeInput ? agCodeInput.text : "null"));
      }
    }
    // 10c. Rejected submit shows inline error and re-enables buttons
    ctrl.authRespondMode = "error";
    if (agCodeInput) {
      agCodeInput.triggerSubmit();
      if (!agErrorText || !agErrorText.visible || agErrorText.text !== "Invalid Antigravity code.") {
        fail("Rejected authRespond must show inline error; got " + (agErrorText ? agErrorText.text : "null"));
      }
      if (!agSubmitBtn || !agSubmitBtn.enabled || !agCancelBtn || !agCancelBtn.enabled) {
        fail("Submit and Cancel buttons must remain enabled after rejected authRespond");
      }
    }
    // 10d. Suppressed dispatch returning false must NOT stick buttons disabled
    ctrl.authRespondMode = "suppress";
    if (agCodeInput) {
      agCodeInput.triggerSubmit();
      if (!agSubmitBtn || !agSubmitBtn.enabled || !agCancelBtn || !agCancelBtn.enabled) {
        fail("Suppressed authRespond returning false must not leave buttons disabled");
      }
    }
    // 10e. New flowId prunes stale draft and error from previous flow
    ctrl.snapshot = makeAgSnapshot(7, "ag-flow-ui-2", true);
    agCodeInput = findByObjectName(tray, "providerAuthCodeInput_antigravity");
    agErrorText = findByObjectName(tray, "providerAuthError_antigravity");
    agCancelBtn = findByObjectName(tray, "providerAuthCancelBtn_antigravity");
    if (!agCodeInput || agCodeInput.text !== "" || (agErrorText && agErrorText.visible)) {
      fail("Changing flowId must clear stale draft and error");
    }
    // 10f. Valid submit invokes store.authRespond with options object
    ctrl.authRespondMode = "ok";
    ctrl.authRespondCalls = [];
    if (agCodeInput) {
      agCodeInput.text = "4/0Abco6UiTestCode";
      agCodeInput.triggerSubmit();
      if (ctrl.authRespondCalls.length !== 1 ||
          ctrl.authRespondCalls[0].instanceId !== "antigravity" ||
          ctrl.authRespondCalls[0].fieldName !== "code" ||
          ctrl.authRespondCalls[0].value !== "4/0Abco6UiTestCode" ||
          ctrl.authRespondCalls[0].flowId !== "ag-flow-ui-2") {
        fail("Submitting Antigravity code must invoke store.authRespond with options object; got " + JSON.stringify(ctrl.authRespondCalls));
      }
    }
    if (agCancelBtn) {
      agCancelBtn.clicked();
      if (ctrl.authCancelCalls.length !== 1 || ctrl.authCancelCalls[0].instanceId !== "antigravity") {
        fail("Clicking Cancel must invoke store.authCancel; got " + JSON.stringify(ctrl.authCancelCalls));
      }
    }

    // 11. Real wiring check (CODING_STANDARDS.md): CompanionClientStore + CompanionWidget setProviderEnabled, authRespond & authCancel
    var storeComp = Qt.createComponent("CompanionClientStore.qml");
    if (storeComp.status !== Component.Ready) {
      fail("Failed to load CompanionClientStore.qml: " + storeComp.errorString());
    } else {
      var enableCliCalls = [];
      var authCliCalls = [];
      var realStore = storeComp.createObject(testRoot, {
        cliJsonOverride: function(tag, args, cb) {
          enableCliCalls.push({ tag: tag, args: args });
          if (typeof cb === "function") cb(0, { ok: true, result: { type: "provider_instance_mutated" } });
        },
        dispatchCliOverride: function(args) {
          authCliCalls.push(args);
        }
      });
      realStore.setProviderEnabled("ready-inst", "codex", false);
      realStore.setProviderEnabled("ready-inst", "codex", true);
      realStore.authRespond({
        instanceId: "antigravity",
        providerId: "antigravity",
        fieldName: "code",
        value: "4/0Abco6StoreCode",
        flowId: "ag-f",
        interactionId: "ag-i"
      });
      realStore.authCancel("antigravity", "antigravity");
      if (enableCliCalls.length !== 3 ||
          enableCliCalls[0].args.indexOf("--disabled") === -1 ||
          enableCliCalls[1].args.indexOf("--enabled") === -1 ||
          enableCliCalls[2].args.indexOf("respond") === -1 ||
          enableCliCalls[2].args.indexOf("--value=4/0Abco6StoreCode") === -1) {
        fail("Real CompanionClientStore.setProviderEnabled/authRespond dispatch mismatch; got " + JSON.stringify(enableCliCalls));
      }
      if (authCliCalls.length !== 1 ||
          authCliCalls[0].indexOf("auth") === -1 ||
          authCliCalls[0].indexOf("cancel") === -1 ||
          authCliCalls[0].indexOf("--instance-id=antigravity") === -1) {
        fail("Real CompanionClientStore.authCancel dispatch mismatch; got " + JSON.stringify(authCliCalls));
      }
      realStore.destroy();
    }

    var widgetComp = Qt.createComponent("CompanionWidget.qml");
    if (widgetComp.status !== Component.Ready) {
      fail("Failed to load CompanionWidget.qml: " + widgetComp.errorString());
    } else {
      var realWidget = widgetComp.createObject(testRoot, { width: 44, height: 32 });
      if (!realWidget.store || typeof realWidget.store.setProviderEnabled !== "function") {
        fail("CompanionWidget.store missing method: setProviderEnabled");
      }
      realWidget.destroy();
    }

    if (failures === 0) {
      console.log("COMPANION PLUGIN DUAL-SURFACE SMOKE PASS (SETTINGS UX ISSUE #130 VERIFIED)");
    } else {
      console.error("SMOKE FAIL (Issue #130): " + failures + " failure(s).");
    }
    Qt.quit();
  }
}
