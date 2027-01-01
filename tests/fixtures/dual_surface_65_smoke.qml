import Quickshell
import QtQuick
import qs.Commons as Commons
import qs.Ui

ShellRoot {
  id: harness
  Item { id: scene; visible: true; width: 480; height: 600 }
  property bool passed: true

  Component {
    id: ipcWidgetComponent
    CompanionWidget {
      property var dispatchedCommands: []
      property int detectionCalls: 0
      property var finishDetection: null
      property int diffLaunches: 0
      function dispatchCli(args) {
        dispatchedCommands = dispatchedCommands.concat([args]);
      }
      function runCliJson(tag, args, onDone) {
        if (tag === "detect-tools") {
          detectionCalls++;
          finishDetection = onDone;
          return true;
        }
        if (tag === "open-diff") {
          if (store.settingsSaveInFlight) harness.fail("Open Diff raced a settings write");
          diffLaunches++;
        }
        if (tag !== "history" && tag !== "detail" && tag !== "new-thread-context" && tag !== "historical") {
          dispatchedCommands = dispatchedCommands.concat([args]);
        }
        if (typeof onDone === "function") onDone(0, { ok: true });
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

  function makeSnapshot(providerStatus, extraFields, attentionRequestId) {
    var prov = {
      providerId: "codex",
      instanceId: "codex:main",
      setupMode: "existing",
      status: providerStatus,
      accountLabel: "CLI Login"
    };
    if (extraFields) {
      for (var k in extraFields) {
        prov[k] = extraFields[k];
      }
    }
    return {
      schemaVersion: 1,
      revision: 2,
      generatedAt: new Date().toISOString(),
      engine: {
        mode: "managed-headless",
        connected: true,
        providers: [prov]
      },
      aggregate: {
        priority: "attention",
        freshness: "current",
        hasStaleSubjects: false,
        hasUnknownSubjects: false,
        counts: { total: 1, attention: 1, failed: 0, unreadOutcome: 0, running: 1, idle: 0, stale: 0, unknown: 0 }
      },
      subjects: [
        {
          schemaVersion: 1,
          id: "env:agent-thread:codex:main:thread-1",
          key: {
            environmentId: "env",
            kind: "agent-thread",
            providerId: "codex",
            providerInstanceId: "main",
            nativeId: "thread-1"
          },
          kind: "agent-thread",
          coverage: "managed",
          freshness: "current",
          execution: "running",
          currentTurnId: "turn-1",
          attention: [
            {
              kind: "approval",
              requestId: attentionRequestId || "req-1",
              turnId: "turn-1",
              operation: "execute_command",
              resource: "npm test",
              prompt: "Run test suite?",
              live: true,
              choices: [
                { id: "accept", label: "Accept", style: "accent" },
                { id: "decline", label: "Decline", style: "urgent" }
              ]
            }
          ],
          capabilities: ["prompt", "approve"],
          title: "Implementing dual-surface companion UX",
          workspaceLabel: "tomigarchy"
        }
      ]
    };
  }

  property var instance1Ref: null
  property var trayRef: null

  Timer {
    id: finishTimer
    interval: 250
    repeat: false
    onTriggered: {
      if (harness.instance1Ref.store.settingsSaveInFlight) {
        finishTimer.restart();
        return;
      }
      if (harness.instance1Ref.diffLaunches !== 1) harness.fail("Expected one launch after settings saved");
      if (harness.trayRef) harness.trayRef.destroy();
      if (harness.instance1Ref) harness.instance1Ref.destroy();

      // --- Cycle 2: Repeatable reload ---
      console.log("Cycle 2: Re-instantiating CompanionWidget (repeatable reload)...");
      var component = Qt.createComponent(Qt.resolvedUrl("CompanionWidget.qml"));
      var instance2 = component.createObject(scene, {
        moduleName: "tomigarchy.companion"
      });
      if (!instance2) {
        harness.fail("could not instantiate CompanionWidget (cycle 2)");
        Quickshell.execDetached(["kill", "-TERM", String(Quickshell.processId)]);
        return;
      }
      if (instance2.moduleName !== "tomigarchy.companion") {
        harness.fail("unexpected moduleName in cycle 2: " + instance2.moduleName);
      }
      console.log("Cycle 2: Destroying CompanionWidget...");
      instance2.destroy();

      if (harness.passed) {
        console.log("COMPANION PLUGIN DUAL-SURFACE SMOKE PASS (REPEATABLE LOAD/UNLOAD VERIFIED)");
      } else {
        console.error("COMPANION PLUGIN DUAL-SURFACE SMOKE FAILED");
      }
      Quickshell.execDetached(["kill", "-TERM", String(Quickshell.processId)]);
    }
  }

  Component.onCompleted: {
    console.log("Loading CompanionWidget component...");
    var component = Qt.createComponent(Qt.resolvedUrl("CompanionWidget.qml"));
    if (component.status !== Component.Ready) {
      fail("CompanionWidget: " + component.errorString());
      Quickshell.execDetached(["kill", "-TERM", String(Quickshell.processId)]);
      return;
    }

    var trayComponent = Qt.createComponent(Qt.resolvedUrl("CompanionTrayContent.qml"));
    if (trayComponent.status !== Component.Ready) {
      fail("CompanionTrayContent: " + trayComponent.errorString());
      Quickshell.execDetached(["kill", "-TERM", String(Quickshell.processId)]);
      return;
    }

    // --- Cycle 1: Instantiation in Docked Mode ---
    console.log("Cycle 1: Instantiating CompanionWidget in Docked mode...");
    var instance1 = ipcWidgetComponent.createObject(scene, {
      moduleName: "tomigarchy.companion"
    });
    if (!instance1) {
      fail("could not instantiate CompanionWidget (cycle 1)");
      Quickshell.execDetached(["kill", "-TERM", String(Quickshell.processId)]);
      return;
    }
    harness.instance1Ref = instance1;

    if (instance1.moduleName !== "tomigarchy.companion") {
      fail("unexpected moduleName in cycle 1: " + instance1.moduleName);
    }
    if (instance1.detached !== false) {
      fail("initial mode must be docked (detached === false)");
    }

    // Exercise the same strict-arity IPC router used by omarchy-shell.
    var ipcCalls = [
      ["configureProvider", ["managed"], ["auth", "setup", "managed"]],
      ["authLogin", [], ["auth", "login"]],
      ["authLogout", [], ["auth", "logout"]],
      ["configureProviderInstance", ["existing", "claude:work", "claudeAgent"],
        ["auth", "setup", "existing", "--instance-id=claude:work", "--provider-id=claudeAgent"]],
      ["authLoginInstance", ["claude:work", "claudeAgent"],
        ["auth", "login", "--instance-id=claude:work", "--provider-id=claudeAgent"]],
      ["authLogoutInstance", ["claude:work", "claudeAgent"],
        ["auth", "logout", "--instance-id=claude:work", "--provider-id=claudeAgent"]]
    ];
    for (var ipcIndex = 0; ipcIndex < ipcCalls.length; ipcIndex++) {
      var ipcCase = ipcCalls[ipcIndex];
      var ipcResult = Commons.IpcRegistry.call("tomigarchy.companion", ipcCase[0], ipcCase[1]);
      if (!ipcResult.ran || JSON.stringify(instance1.dispatchedCommands[ipcIndex]) !== JSON.stringify(ipcCase[2])) {
        fail("IPC compatibility or instance routing failed for " + ipcCase[0]);
      }
    }

    // Seed snapshot with healthy provider and active subject
    instance1.snapshot = makeSnapshot("ready", null);
    instance1.companionState = "attention";
    instance1.companionSummary = "1 Needs Attention";

    var tray = trayComponent.createObject(scene, {
      shell: instance1, store: instance1.store, notifications: instance1.notifications, avatars: instance1.avatars,
      width: 440,
      height: 520
    });
    if (!tray) {
      fail("could not instantiate CompanionTrayContent");
      Quickshell.execDetached(["kill", "-TERM", String(Quickshell.processId)]);
      return;
    }
    harness.trayRef = tray;

    // --- Test 1: Docked 3-tab navigation & isolation of Avatars/Providers ---
    console.log("Cycle 1: Testing Docked 3-tab navigation (Chats, Avatars, Settings)...");
    var tabBar = findByObjectName(tray, "dockedTabBar");
    if (!tabBar || !tabBar.visible || !tray.tabBarVisible) {
      fail("Docked mode must render visible 3-tab header");
    }
    if (tray.effectiveTab !== "chats" || !tray.chatsTabVisible || tray.avatarsTabVisible || tray.settingsTabVisible) {
      fail("Docked mode must default to Chats tab");
    }
    if (!hasVisibleText(tray, "Sessions") || !hasVisibleText(tray, "Avatars") || !hasVisibleText(tray, "Settings")) {
      fail("Docked 3-tab header must render Chats, Avatars, and Settings tabs");
    }
    if (hasVisibleText(tray, "💬") || hasVisibleText(tray, "👾") || hasVisibleText(tray, "⚙")) {
      fail("Docked 3-tab header must not render color emoji icons");
    }
    var chatsTabBtn = findByObjectName(tray, "tabButton_chats");
    var avatarsTabBtn = findByObjectName(tray, "tabButton_avatars");
    var settingsTabBtn = findByObjectName(tray, "tabButton_settings");
    if (!chatsTabBtn || chatsTabBtn.iconText !== "\uf086" || !avatarsTabBtn || avatarsTabBtn.iconText !== "\uf477" || !settingsTabBtn || settingsTabBtn.iconText !== "\uf013") {
      fail("Docked 3-tab header must render monochrome Nerd Font icons");
    }
    if (chatsTabBtn.iconItem.color !== chatsTabBtn.labelItem.color || avatarsTabBtn.iconItem.color !== avatarsTabBtn.labelItem.color) {
      fail("Tab monochrome icons must follow active/inactive theme foreground color");
    }
    if (hasVisibleText(tray, "AVATAR PACKS")) {
      fail("Default Chats view must not show AVATAR PACKS");
    }
    if (hasVisibleText(tray, "PROVIDERS")) {
      fail("Default Chats view must not show PROVIDERS cards when healthy");
    }
    if (tray.providerAlertVisible) {
      fail("Healthy provider must not trigger providerAlertBanner");
    }
    if (!hasVisibleText(tray, "Codex (Main)")) {
      fail("Active chats list cards must display provider/profile badge in ADR-0006 format");
    }

    var dockedHeroItem = findByObjectName(tray, "dockedHero");
    var dockedCompactActions = findByObjectName(tray, "compactHeaderActions");
    var visibleSurfaceToggle = findByObjectName(dockedHeroItem, "surfaceToggleButton");
    if (!dockedHeroItem || !visibleSurfaceToggle || !visibleSurfaceToggle.visible || visibleSurfaceToggle.width <= 0 || visibleSurfaceToggle.height <= 0) {
      fail("Surface detach/dock control must live in dockedHero with a visible, non-zero pointer target");
    }
    if (findByObjectName(dockedCompactActions, "surfaceToggleButton")) {
      fail("Surface detach/dock control must not live in compactHeaderActions toolbar");
    }
    var toggleRightInHero = visibleSurfaceToggle.mapToItem(dockedHeroItem, visibleSurfaceToggle.width, 0).x;
    if (toggleRightInHero > dockedHeroItem.width + 1) {
      fail("Surface detach/dock control must fit within dockedHero width (right=" + toggleRightInHero + " > " + dockedHeroItem.width + ")");
    }

    // Switch to Avatars tab via click
    var avatarsTabMouse = findByObjectName(tray, "tabMouseArea_avatars");
    if (!avatarsTabMouse) fail("missing tabMouseArea_avatars");
    else avatarsTabMouse.clicked(null);
    if (tray.effectiveTab !== "avatars" || !tray.avatarsTabVisible || !hasVisibleText(tray, "AVATAR PACKS")) {
      fail("Clicking Avatars tab must show Avatars view");
    }

    // Switch to Settings tab via click
    var settingsTabMouse = findByObjectName(tray, "tabMouseArea_settings");
    if (!settingsTabMouse) fail("missing tabMouseArea_settings");
    else settingsTabMouse.clicked(null);
    findByObjectName(tray, "notificationsToggle").clicked();
    if (tray.effectiveTab !== "settings" || !tray.settingsTabVisible || !hasVisibleText(tray, "PROVIDERS") || !hasVisibleText(tray, "Attention Sound Chime") || !hasVisibleText(tray, "DEVELOPER TOOLS")) {
      fail("Clicking Settings tab must show Providers, Sound Chime, and Developer Tools");
    }

    // The real widget must share an outstanding probe and retain successful results on error.
    instance1.refreshDetectedDeveloperTools();
    if (instance1.detectionCalls !== 1) fail("Overlapping detection requests");
    instance1.finishDetection(0, {ok: true, categories: {
      terminalCommand: {defaultHint: "Kitty", tools: [{id: "kitty", label: "Kitty", command: "kitty"}]}
    }});
    if (!findByObjectName(tray, "toolDropdownOption_terminalCommand_kitty")) fail("Missing detected Kitty option");
    avatarsTabMouse.clicked(null);
    settingsTabMouse.clicked(null);
    if (instance1.detectionCalls !== 2) fail("Settings reopen did not refresh");
    if (!findByObjectName(tray, "toolDropdownOption_terminalCommand_kitty")) fail("Cache lost during refresh");
    instance1.finishDetection(1, null);
    if (!findByObjectName(tray, "toolDropdownOption_terminalCommand_kitty")) fail("Cache lost after failure");

    // Toggle sound chime & set tool overrides (verify external reload does not break binding after edit)
    var soundMouse = findByObjectName(tray, "soundToggleMouseArea");
    if (!soundMouse) fail("missing soundToggleMouseArea");
    else soundMouse.clicked(null);
    if (!instance1.soundEnabled) {
      fail("Clicking Attention Sound Chime toggle must enable soundEnabled");
    }
    var termInput = findByObjectName(tray, "toolOverrideInput_terminalCommand");
    if (!termInput) {
      fail("missing toolOverrideInput_terminalCommand");
    } else {
      var submitCount = 0;
      termInput.submitted.connect(function() { submitCount += 1; });
      termInput.text = "alacritty";
      termInput.triggerSubmit();
      // Simulate Qt TextInput emitting accepted + editingFinished on Return
      var innerTextInput = termInput.children[0];
      if (innerTextInput) {
        innerTextInput.accepted();
        innerTextInput.editingFinished();
      }
      if (submitCount !== 2) {
        fail("toolOverrideInput_terminalCommand must suppress duplicate editingFinished after accepted, got count=" + submitCount);
      }
      instance1.setToolOverride("terminalCommand", "ghostty");
      if (termInput.text !== "ghostty") {
        fail("toolOverrideInput_terminalCommand must re-sync on external update after user edit, got: " + termInput.text);
      }
    }
    // Keep externalText stale to test signal ordering independently of the controller.
    var inputComponent = Qt.createComponent(Qt.resolvedUrl("CompanionTextInput.qml"));
    var inputProbe = inputComponent.createObject(scene, {syncExternalText: true, externalText: "saved"});
    if (!inputProbe) {
      fail("could not create input signal-order probe");
    } else {
      var submittedValues = [];
      inputProbe.submitted.connect(function(value) { submittedValues.push(value); });
      var editor = inputProbe.children[0];
      inputProbe.text = "first";
      editor.accepted();
      editor.editingFinished();
      editor.editingFinished();
      if (JSON.stringify(submittedValues) !== JSON.stringify(["first"])) {
        fail("Return followed by editingFinished must submit once even before externalText updates");
      }
      inputProbe.text = "second";
      editor.accepted();
      // Deliberately omit editingFinished after Return, then change text and leave.
      inputProbe.text = "third";
      editor.textEdited();
      editor.editingFinished();
      if (JSON.stringify(submittedValues) !== JSON.stringify(["first", "second", "third"])) {
        fail("A later focus-out edit must not be swallowed by an earlier Return");
      }
      inputProbe.text = "saved";
      editor.textEdited();
      editor.editingFinished();
      if (submittedValues.length !== 3) fail("Unchanged external value must not be saved again");
      inputProbe.destroy();
    }

    instance1.snapshot = makeSnapshot("rate_limited", {label: "An extremely long provider profile name that must never displace the status pill"});
    var header = findByObjectName(tray, "providerHeader_codex:main");
    var title = findByObjectName(tray, "providerTitle_codex:main");
    var statusPill = findByObjectName(tray, "providerStatus_codex:main");
    if (!header || !title || !statusPill) {
      fail("missing provider header geometry probe");
    } else {
      // Force layout before measuring within this synchronous test turn.
      header.forceLayout();
      if (title.width >= title.implicitWidth || statusPill.x + statusPill.width > header.width + 1) {
        fail("Long provider label must elide and keep the status pill inside the card");
      }
    }
    instance1.snapshot = makeSnapshot("ready", null);
    instance1.setToolOverride("diffCommand", "tig");
    instance1.store.openDiff("env:agent-thread:codex:main:thread-1");
    instance1.setToolOverride("diffCommand", "meld");
    instance1.store.openDiff("env:agent-thread:codex:main:thread-1");
    if (instance1.diffLaunches !== 0) fail("Open Diff must wait for persisted tool choices");

    // Switch back to Chats tab
    var chatsTabMouse = findByObjectName(tray, "tabMouseArea_chats");
    if (!chatsTabMouse) fail("missing tabMouseArea_chats");
    else chatsTabMouse.clicked(null);
    if (tray.effectiveTab !== "chats" || !tray.chatsTabVisible) {
      fail("Clicking Chats tab must return to Chats view");
    }

    // --- Test 2: Docked Single-Pane Chat Drill-Down ---
    console.log("Cycle 1: Testing Docked single-pane chat drill-down...");
    var cardMouse = findByObjectName(tray, "chatCardOpenMouseArea");
    if (!cardMouse) fail("missing chatCardOpenMouseArea");
    else cardMouse.clicked(null);
    if (!tray.inConversationView || instance1.store.selectedSubjectId !== "env:agent-thread:codex:main:thread-1") {
      fail("Clicking chat card in Docked mode must open Single-Chat Conversation View");
    }
    if (!hasVisibleText(tray, "← Back to Sessions")) {
      fail("Single-Session Conversation View must show ← Back to Sessions button");
    }
    var backMouse = findByObjectName(tray, "backToChatsMouseArea");
    if (!backMouse) fail("missing backToChatsMouseArea");
    else backMouse.clicked(null);
    if (tray.inConversationView || instance1.store.selectedSubjectId !== "") {
      fail("Clicking ← Back to Chats in Docked mode must return to Chats list");
    }

    // --- Test 3: Detached Stripped-Back Operational HUD ---
    console.log("Cycle 1: Testing detach to stripped-back operational HUD...");
    instance1.detach();
    if (!instance1.detached) fail("instance.detached should be true after detach()");
    if (tray.tabBarVisible || (tabBar && tabBar.visible)) {
      fail("Detached mode must omit the 3-tab navigation bar");
    }
    tray.selectTab("settings");
    if (tray.effectiveTab !== "chats" || tray.avatarsTabVisible || tray.settingsTabVisible) {
      fail("Detached mode must never render Avatars or Settings tabs");
    }
    if (!hasVisibleText(tray, "Dock to Bar") || !hasVisibleText(tray, "+ New Session")) {
      fail("Detached operational header must render Dock to Bar and + New Session");
    }
    var compactHdr = findByObjectName(tray, "compactHeader");
    var compactActions = findByObjectName(tray, "compactHeaderActions");
    var detachedToggle = findByObjectName(compactHdr, "detachedSurfaceToggleButton");
    if (!detachedToggle || !detachedToggle.visible || detachedToggle.width <= 0 || detachedToggle.height <= 0) {
      fail("Detached Dock to Bar control must live in compactHeader top row");
    }
    if (findByObjectName(compactActions, "detachedSurfaceToggleButton")) {
      fail("Detached Dock to Bar control must not live in compactHeaderActions toolbar");
    }
    if (!compactHdr || !compactActions || compactHdr.width > tray.width || compactActions.width > tray.width) {
      fail("Detached compact header must fit cleanly within overlay width");
    }
    for (var hi = 0; hi < compactActions.children.length; hi++) {
      var hChild = compactActions.children[hi];
      if (hChild && hChild.visible && (hChild.x + hChild.width > compactActions.width + 1)) {
        fail("Detached compact header child overflowed width: " + (hChild.x + hChild.width) + " > " + compactActions.width);
      }
    }

    // --- Test 4: Detached Single-Pane Chat Drill-Down ---
    console.log("Cycle 1: Testing Detached single-pane chat drill-down...");
    var detachedCardMouse = findByObjectName(tray, "chatCardOpenMouseArea");
    if (!detachedCardMouse) fail("missing chatCardOpenMouseArea in Detached mode");
    else detachedCardMouse.clicked(null);
    if (!tray.inConversationView || !hasVisibleText(tray, "← Back to Sessions")) {
      fail("Clicking session card in Detached mode must open Single-Session Conversation View with ← Back to Sessions");
    }
    var detachedBackMouse = findByObjectName(tray, "backToChatsMouseArea");
    if (!detachedBackMouse) fail("missing backToChatsMouseArea in Detached mode");
    else detachedBackMouse.clicked(null);
    if (tray.inConversationView) {
      fail("Clicking ← Back to Chats in Detached mode must return to Chats list");
    }

    // --- Test 5: Compact Settings Issue Badge (Unauthenticated, Error, Rate-Limited) ---
    console.log("Cycle 1: Testing compact Settings issue badge...");
    if (findByObjectName(tray, "providerAlertBanner")) {
      fail("Full-width providerAlertBanner must be removed from CompanionChatsView");
    }
    instance1.snapshot = makeSnapshot("unauthenticated", null);
    if (!tray.providerAlertVisible) fail("Unauthenticated provider must trigger Settings issue badge");
    instance1.snapshot = makeSnapshot("error", null);
    if (!tray.providerAlertVisible) fail("Errored provider must trigger Settings issue badge");
    instance1.snapshot = makeSnapshot("rate_limited", null);
    if (!tray.providerAlertVisible) fail("Rate-limited provider must trigger Settings issue badge");
    if (tray.providerIssuesTooltip.indexOf("• Codex") === -1) {
      fail("providerIssuesTooltip must format Codex nicely per ADR-0006, got: " + tray.providerIssuesTooltip);
    }
    instance1.snapshot = makeSnapshot("rate_limited", { providerId: "claudeAgent", label: "", accountLabel: "" });
    if (tray.providerIssuesTooltip.indexOf("• Claude") === -1) {
      fail("providerIssuesTooltip must format claudeAgent as Claude, got: " + tray.providerIssuesTooltip);
    }
    instance1.snapshot = makeSnapshot("rate_limited", null);

    // Clicking detached Settings issue badge navigates to Settings (docking & opening if detached)
    var alertMouse = findByObjectName(tray, "detachedSettingsIssueBadgeMouseArea");
    if (!alertMouse) fail("missing detachedSettingsIssueBadgeMouseArea");
    else alertMouse.clicked(null);
    if (instance1.detached !== false || tray.effectiveTab !== "settings" || !tray.settingsTabVisible) {
      fail("Clicking Settings issue badge must navigate to Docked Settings tab");
    }
    if (!hasVisibleText(tray, "RATE LIMITED") || hasVisibleText(tray, "READY")) {
      fail("Rate-limited provider must display RATE LIMITED pill instead of READY");
    }
    if (!hasVisibleText(tray, "Sign Out") || hasVisibleText(tray, "Sign In")) {
      fail("Rate-limited provider must keep Sign Out visible and hide Sign In");
    }
    instance1.snapshot = makeSnapshot("error", null);
    if (!hasVisibleText(tray, "Sign In") || hasVisibleText(tray, "Sign Out")) {
      fail("Errored provider must keep Sign In visible and hide Sign Out");
    }

    // Clear back to healthy
    tray.selectTab("chats");
    instance1.snapshot = makeSnapshot("ready", null);
    if (tray.providerAlertVisible) fail("Healthy provider must hide Settings issue badge");

    // --- Test 6: Drag / Position Persistence & Toggle Detached ---
    console.log("Cycle 1: Testing pet position update and toggleDetached()...");
    instance1.updatePetPosition(220, 340);
    if (instance1.petX !== 220 || instance1.petY !== 340) {
      fail("pet coordinates mismatch: " + instance1.petX + ", " + instance1.petY);
    }
    instance1.toggleDetached();
    if (instance1.detached !== true) fail("instance.detached should be true after first toggleDetached()");
    instance1.toggleDetached();
    if (instance1.detached !== false) fail("instance.detached should be false after second toggleDetached()");

    // --- Test 7: + New Chat Drawer Toggle Round-Trip (No QML Binding Break) ---
    console.log("Cycle 1: Testing + New Session page open/back round-trips...");
    var newChatMouse = findByObjectName(tray, "newChatMouseArea");
    if (!newChatMouse) {
      fail("missing newChatMouseArea");
    } else {
      if (tray.inNewSessionView !== false) fail("inNewSessionView must start false");
      newChatMouse.clicked(null);
      if (tray.inNewSessionView !== true || !hasVisibleText(tray, "New Session")) {
        fail("First + New Session click must open New Session page");
      }
      var backMouse = findByObjectName(tray, "newSessionBackMouseArea");
      if (!backMouse) fail("missing newSessionBackMouseArea");
      backMouse.clicked(null);
      if (tray.inNewSessionView !== false || !hasVisibleText(tray, "+ New Session")) {
        fail("Back button must close New Session page and restore + New Session");
      }
      newChatMouse.clicked(null);
      if (tray.inNewSessionView !== true) {
        fail("Second + New Session click must reopen New Session page cleanly");
      }
      backMouse.clicked(null);
      if (tray.inNewSessionView !== false) {
        fail("Second Back click must return to Sessions list");
      }
    }

    // --- Test 8: Opt-in Attention Sound Chime Gating & Deduplication ---
    console.log("Cycle 1: Testing opt-in Attention Sound Chime gating & deduplication...");
    if (instance1.notifications.chimeTriggerCount !== 0) {
      fail("Repeated snapshots for initial requestId must not trigger chime: " + instance1.notifications.chimeTriggerCount);
    }
    instance1.snapshot = makeSnapshot("ready", null, "req-2");
    if (instance1.notifications.chimeTriggerCount !== 1) {
      fail("New live attention request with soundEnabled=true must trigger chime once, got " + instance1.notifications.chimeTriggerCount);
    }
    instance1.snapshot = makeSnapshot("ready", null, "req-2");
    if (instance1.notifications.chimeTriggerCount !== 1) {
      fail("Polling same live attention request must not re-trigger chime, got " + instance1.notifications.chimeTriggerCount);
    }
    instance1.setSoundEnabled(false);
    instance1.snapshot = makeSnapshot("ready", null, "req-3");
    if (instance1.notifications.chimeTriggerCount !== 1) {
      fail("New live attention request with soundEnabled=false must stay silent, got " + instance1.notifications.chimeTriggerCount);
    }
    instance1.setSoundEnabled(true);

    // Queue the final state while the first tool choice is still being written.
    instance1.store.performSaveSettings();
    finishTimer.start();
  }

  Timer {
    interval: 8000
    running: true
    onTriggered: {
      console.log("COMPANION PLUGIN TIMEOUT SHUTDOWN");
      Quickshell.execDetached(["kill", "-TERM", String(Quickshell.processId)]);
    }
  }
}
