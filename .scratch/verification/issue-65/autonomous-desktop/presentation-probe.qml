import Quickshell
import QtQuick
import qs.Commons as Commons
import qs.Ui

ShellRoot {
  id: harness
  Item { id: scene; visible: true; width: 480; height: 600 }
  property bool passed: true
  property var reloadInstance: null

  Component {
    id: ipcWidgetComponent
    CompanionWidget {
      property var dispatchedCommands: []
      function dispatchCli(args) {
        dispatchedCommands = dispatchedCommands.concat([args]);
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
      harness.reloadInstance = instance2;
      reloadCheck.start();
      return;

      if (harness.passed) {
        console.log("COMPANION PLUGIN DUAL-SURFACE SMOKE PASS (REPEATABLE LOAD/UNLOAD VERIFIED)");
      } else {
        console.error("COMPANION PLUGIN DUAL-SURFACE SMOKE FAILED");
      }
      Quickshell.execDetached(["kill", "-TERM", String(Quickshell.processId)]);
    }
  }

  Timer {
    id: reloadCheck
    interval: 200
    onTriggered: {
      var reloaded = harness.reloadInstance;
      if (!reloaded || !reloaded.soundEnabled || reloaded.terminalCommand !== "ghostty" || reloaded.diffCommand !== "meld") {
        harness.fail("VERIFY settings must survive a new widget instance");
      } else {
        console.log("VERIFY SETTINGS RELOAD PASS");
      }
      if (reloaded) reloaded.destroy();
      if (harness.passed) console.log("COMPANION PLUGIN DUAL-SURFACE SMOKE PASS (VERIFICATION EXTENDED)");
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
      controller: instance1,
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
    if (!hasVisibleText(tray, "💬 Chats") || !hasVisibleText(tray, "👾 Avatars") || !hasVisibleText(tray, "⚙ Settings")) {
      fail("Docked 3-tab header must render Chats, Avatars, and Settings tabs");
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
    if (tray.effectiveTab !== "settings" || !tray.settingsTabVisible || !hasVisibleText(tray, "PROVIDERS") || !hasVisibleText(tray, "Attention Sound Chime") || !hasVisibleText(tray, "DEVELOPER TOOL OVERRIDES")) {
      fail("Clicking Settings tab must show Providers, Sound Chime, and Developer Tool Overrides");
    }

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
    instance1.setToolOverride("diffCommand", "meld");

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
    if (!tray.inConversationView || instance1.selectedSubjectId !== "env:agent-thread:codex:main:thread-1") {
      fail("Clicking chat card in Docked mode must open Single-Chat Conversation View");
    }
    if (!hasVisibleText(tray, "← Back to Chats")) {
      fail("Single-Chat Conversation View must show ← Back to Chats button");
    }
    var backMouse = findByObjectName(tray, "backToChatsMouseArea");
    if (!backMouse) fail("missing backToChatsMouseArea");
    else backMouse.clicked(null);
    if (tray.inConversationView || instance1.selectedSubjectId !== "") {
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
    if (!hasVisibleText(tray, "Dock to Bar") || !hasVisibleText(tray, "+ New Chat")) {
      fail("Detached operational header must render Dock to Bar and + New Chat");
    }
    var compactHdr = findByObjectName(tray, "compactHeader");
    var compactActions = findByObjectName(tray, "compactHeaderActions");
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
    if (!tray.inConversationView || !hasVisibleText(tray, "← Back to Chats")) {
      fail("Clicking chat card in Detached mode must open Single-Chat Conversation View with ← Back to Chats");
    }
    var detachedBackMouse = findByObjectName(tray, "backToChatsMouseArea");
    if (!detachedBackMouse) fail("missing backToChatsMouseArea in Detached mode");
    else detachedBackMouse.clicked(null);
    if (tray.inConversationView) {
      fail("Clicking ← Back to Chats in Detached mode must return to Chats list");
    }

    // --- Test 5: Conditional Provider Alert Banner (Unauthenticated, Error, Rate-Limited) ---
    console.log("Cycle 1: Testing conditional provider alert banner...");
    instance1.snapshot = makeSnapshot("unauthenticated", null);
    if (!tray.providerAlertVisible) fail("Unauthenticated provider must show alert banner");
    instance1.snapshot = makeSnapshot("error", null);
    if (!tray.providerAlertVisible) fail("Errored provider must show alert banner");
    instance1.snapshot = makeSnapshot("rate_limited", null);
    if (!tray.providerAlertVisible) fail("Rate-limited provider must show alert banner");
    if (tray.providerAlertText.indexOf("Codex") !== 0) {
      fail("providerAlertText must format Codex nicely per ADR-0006, got: " + tray.providerAlertText);
    }
    instance1.snapshot = makeSnapshot("rate_limited", { providerId: "claudeAgent", label: "", accountLabel: "" });
    if (tray.providerAlertText.indexOf("Claude ") !== 0) {
      fail("providerAlertText must format claudeAgent as Claude, got: " + tray.providerAlertText);
    }
    instance1.snapshot = makeSnapshot("rate_limited", null);

    // Clicking alert banner navigates to Settings (docking & opening if detached)
    var alertMouse = findByObjectName(tray, "providerAlertMouseArea");
    if (!alertMouse) fail("missing providerAlertMouseArea");
    else alertMouse.clicked(null);
    if (instance1.detached !== false || tray.effectiveTab !== "settings" || !tray.settingsTabVisible) {
      fail("Clicking provider alert banner must navigate to Docked Settings tab");
    }
    if (!hasVisibleText(tray, "RATE LIMITED") || hasVisibleText(tray, "READY")) {
      fail("Rate-limited provider must display RATE LIMITED pill instead of READY");
    }
    if (!hasVisibleText(tray, "Sign Out") || hasVisibleText(tray, "Sign In")) {
      fail("Rate-limited provider must keep Sign Out visible and hide Sign In");
    }
    instance1.snapshot = makeSnapshot("error", null);
    if (!hasVisibleText(tray, "Sign In") || !hasVisibleText(tray, "Sign Out")) {
      fail("Errored provider must keep both Sign In and Sign Out accessible");
    }

    // Clear back to healthy
    tray.selectTab("chats");
    instance1.snapshot = makeSnapshot("ready", null);
    if (tray.providerAlertVisible) fail("Healthy provider must hide alert banner");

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
    console.log("Cycle 1: Testing + New Chat drawer toggle round-trips...");
    var newChatMouse = findByObjectName(tray, "newChatMouseArea");
    if (!newChatMouse) {
      fail("missing newChatMouseArea");
    } else {
      if (tray.newThreadDrawerOpen !== false) fail("newThreadDrawerOpen must start false");
      newChatMouse.clicked(null);
      if (tray.newThreadDrawerOpen !== true || !hasVisibleText(tray, "Hide")) {
        fail("First + New Chat click must open drawer and show Hide");
      }
      newChatMouse.clicked(null);
      if (tray.newThreadDrawerOpen !== false || !hasVisibleText(tray, "+ New Chat")) {
        fail("Second click must close drawer and restore + New Chat");
      }
      newChatMouse.clicked(null);
      if (tray.newThreadDrawerOpen !== true) {
        fail("Third click must reopen drawer without broken QML binding");
      }
      newChatMouse.clicked(null);
      if (tray.newThreadDrawerOpen !== false) {
        fail("Fourth click must close drawer again");
      }
    }

    // --- Test 8: Opt-in Attention Sound Chime Gating & Deduplication ---
    console.log("Cycle 1: Testing opt-in Attention Sound Chime gating & deduplication...");
    if (instance1.chimeTriggerCount !== 0) {
      fail("Repeated snapshots for initial requestId must not trigger chime: " + instance1.chimeTriggerCount);
    }
    instance1.snapshot = makeSnapshot("ready", null, "req-2");
    if (instance1.chimeTriggerCount !== 1) {
      fail("New live attention request with soundEnabled=true must trigger chime once, got " + instance1.chimeTriggerCount);
    }
    instance1.snapshot = makeSnapshot("ready", null, "req-2");
    if (instance1.chimeTriggerCount !== 1) {
      fail("Polling same live attention request must not re-trigger chime, got " + instance1.chimeTriggerCount);
    }
    instance1.setSoundEnabled(false);
    instance1.snapshot = makeSnapshot("ready", null, "req-3");
    if (instance1.chimeTriggerCount !== 1) {
      fail("New live attention request with soundEnabled=false must stay silent, got " + instance1.chimeTriggerCount);
    }
    instance1.setSoundEnabled(true);


    console.log("VERIFY live theme-token propagation...");
    var connComponent = Qt.createComponent(Qt.resolvedUrl("CompanionConnectionBadge.qml"));
    var countComponent = Qt.createComponent(Qt.resolvedUrl("CompanionBadge.qml"));
    var connProbe = connComponent.createObject(scene, { connected: true });
    var countProbe = countComponent.createObject(scene, { count: 2, stateName: "idle" });
    var originalAccent = Commons.Color.accent;
    var originalUrgent = Commons.Color.urgent;
    var originalBackground = Commons.Color.background;
    var originalScale = Commons.Style.spacingScale;
    var originalHeight = connProbe.height;
    Commons.Color.accent = Qt.rgba(0.2, 0.7, 0.4, 1);
    Commons.Color.urgent = Qt.rgba(0.9, 0.3, 0.2, 1);
    Commons.Color.background = Qt.rgba(0.1, 0.15, 0.25, 1);
    Commons.Style.spacingScale = originalScale * 1.5;
    if (connProbe.border.color.toString() !== Commons.Color.accent.toString()
        || connProbe.children[0].color.toString() !== Commons.Color.accent.toString()
        || countProbe.color.toString() !== Commons.Color.accent.toString()
        || countProbe.border.color.toString() !== Commons.Color.background.toString()
        || countProbe.children[0].color.toString() !== Commons.Color.background.toString()
        || connProbe.height !== Commons.Style.space(18) || connProbe.height === originalHeight) {
      fail("VERIFY theme colors and spacing must update existing component instances");
    }
    countProbe.stateName = "attention";
    if (countProbe.color.toString() !== Commons.Color.urgent.toString()) fail("VERIFY urgent token must stay live");
    Commons.Color.accent = originalAccent;
    Commons.Color.urgent = originalUrgent;
    Commons.Color.background = originalBackground;
    Commons.Style.spacingScale = originalScale;
    connProbe.destroy(); countProbe.destroy();
    console.log("VERIFY THEME PROPAGATION PASS");

    instance1.clearSelectedSubject(); instance1.activeTab = "chats"; instance1.detach();
    var switcher = findByObjectName(tray, "detachedScreenSwitchButton");
    var screenCount = Quickshell.screens.length;
    console.log("VERIFY SCREEN COUNT " + screenCount);
    if (!switcher || switcher.visible !== (screenCount > 1)) fail("VERIFY monitor switcher visibility mismatch");
    if (screenCount > 1) {
      var oldScreen = instance1.petScreen;
      var switchMouse = switcher.children[1];
      switchMouse.clicked(null);
      if (instance1.petScreen === oldScreen) fail("VERIFY screen click must cycle the target monitor");
      console.log("VERIFY MULTIMONITOR CLICK PASS");
    } else {
      console.log("VERIFY MULTIMONITOR CLICK BLOCKED: one display; single-display hidden control PASS");
    }
    instance1.dock();

    // Flush settings synchronously before finishTimer shuts down
    instance1.performSaveSettings();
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
