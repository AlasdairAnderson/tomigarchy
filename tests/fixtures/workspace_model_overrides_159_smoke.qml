import QtQuick
import Quickshell
import Quickshell.Io
import "."
import qs.Commons as Commons

ShellRoot {
  id: harness

  property bool passed: true
  property string failReason: ""

  function fail(msg) {
    console.error("WORKSPACE_MODEL_OVERRIDES_159_SMOKE FAIL: " + msg);
    harness.passed = false;
    if (!harness.failReason) harness.failReason = msg;
  }

  function assertTrue(cond, msg) {
    if (!cond) fail(msg);
  }

  function assertEq(actual, expected, msg) {
    if (actual !== expected) {
      fail(msg + " (expected=" + JSON.stringify(expected) + ", actual=" + JSON.stringify(actual) + ")");
    }
  }

  function findByObjectName(item, targetName) {
    if (!item) return null;
    if (item.objectName === targetName) return item;
    if (item.children) {
      for (var i = 0; i < item.children.length; i++) {
        var found = findByObjectName(item.children[i], targetName);
        if (found) return found;
      }
    }
    if (item.contentItem && item.contentItem !== item) {
      var foundContent = findByObjectName(item.contentItem, targetName);
      if (foundContent) return foundContent;
    }
    return null;
  }

  readonly property string homeDir: Quickshell.env("HOME")
  readonly property string wsAPath: homeDir + "/ws-alpha-159"
  readonly property string wsAMovedPath: homeDir + "/ws-alpha-moved-159"
  readonly property string wsBPath: homeDir + "/ws-beta-159"

  readonly property var richProviders: [
    {
      instanceId: "codex:main",
      providerId: "codex",
      label: "Codex Main",
      setupMode: "existing",
      enabled: true,
      status: "ready",
      installed: true,
      defaultModel: "gpt-5.4",
      models: [
        { slug: "gpt-5.4", name: "GPT-5.4", shortName: "GPT-5.4", isDefault: true, defaultThinking: "medium", thinkingLevels: [{ id: "low", label: "Low" }, { id: "medium", label: "Medium", isDefault: true }, { id: "high", label: "High" }] },
        { slug: "gpt-5.1", name: "GPT-5.1", shortName: "GPT-5.1", thinkingLevels: [] },
        { slug: "o4-mini", name: "o4-mini", shortName: "o4-mini", thinkingLevels: [{ id: "medium", label: "Medium", isDefault: true }, { id: "xhigh", label: "Extra High" }] }
      ]
    },
    {
      instanceId: "claude:work",
      providerId: "claudeAgent",
      label: "Claude Work",
      setupMode: "existing",
      enabled: true,
      status: "ready",
      installed: true,
      defaultModel: "claude-sonnet-4-6",
      models: [
        { slug: "claude-sonnet-4-6", name: "Claude Sonnet 4.6", shortName: "Sonnet 4.6", isDefault: true, defaultThinking: "medium", thinkingLevels: [{ id: "low", label: "Low" }, { id: "medium", label: "Medium", isDefault: true }, { id: "high", label: "High" }] }
      ]
    }
  ]

  function makeSnap() {
    return {
      schemaVersion: 1,
      revision: 1,
      generatedAt: "2026-12-18T00:00:00.000Z",
      engine: {
        mode: "managed-headless",
        connected: true,
        providers: harness.richProviders
      },
      settings: { defaultProviderInstanceId: "codex:main" },
      aggregate: {
        priority: "idle",
        freshness: "current",
        hasStaleSubjects: false,
        hasUnknownSubjects: false,
        counts: { total: 0, attention: 0, failed: 0, unreadOutcome: 0, running: 0, idle: 0, stale: 0, unknown: 0 }
      },
      subjects: []
    };
  }

  property var startCalls: []
  property var mockLastLaunch: null
  property int step: 0
  property string wsAId: ""
  property string wsBId: ""
  property var w1: null
  property var tray1: null
  property var w2: null
  property var tray2: null
  property var trayComp: null

  PanelWindow {
    id: hostWin
    width: 440
    height: 680
    visible: false
    Item {
      id: scene
      anchors.fill: parent
    }
  }

  WorkspaceRegistry {
    id: wsSetup
    visible: false
    onSelected: function(entry) {
      if (!entry) return;
      if (entry.path === harness.wsAPath) {
        harness.wsAId = entry.id;
        Qt.callLater(function() { wsSetup.request("add", { path: harness.wsBPath }); });
      } else if (entry.path === harness.wsBPath) {
        harness.wsBId = entry.id;
        harness.bootWidget1();
      }
    }
  }

  Process {
    id: setupDirs
    command: ["bash", "-c", "mkdir -p \"$1\" \"$2\" \"$3\"", "setup", harness.wsAPath, harness.wsAMovedPath, harness.wsBPath]
    onExited: function(code) {
      if (code !== 0) {
        harness.fail("Failed to create temp workspace directories");
        Qt.quit();
        return;
      }
      wsSetup.request("add", { path: harness.wsAPath });
    }
  }

  function handleMockCli(tag, args, onDone) {
    if (tag === "new-thread-context") {
      onDone(0, {
        ok: true,
        context: {
          lastLaunch: harness.mockLastLaunch,
          defaultProviderInstanceId: "codex:main",
          scratchWorkspaceDir: "/tmp/scratch",
          historicalThreads: []
        }
      });
      return null;
    }
    if (tag === "start") {
      harness.startCalls.push(args.slice());
      if (typeof onDone === "function") {
        onDone(0, { ok: true, result: { subjectId: "local:thread:codex:codex:main:t-" + harness.startCalls.length } });
      }
      return null;
    }
    if (typeof onDone === "function") onDone(0, { ok: true });
    return null;
  }

  function createWidgetAndTray(tag) {
    var w = Qt.createQmlObject(
      'import QtQuick\n' +
      'import "."\n' +
      'CompanionWidget {\n' +
      '  function handleSnapshotMissing() {}\n' +
      '  function parseSnapshot(raw) {}\n' +
      '  function runCliJson(tag, args, onDone) { return harness.handleMockCli(tag, args, onDone) }\n' +
      '}\n',
      harness,
      "Mock159Widget_" + tag
    );
    w.snapshot = harness.makeSnap();
    if (!harness.trayComp) {
      harness.trayComp = Qt.createComponent("CompanionTrayContent.qml");
      if (harness.trayComp.status !== Component.Ready) {
        harness.fail("CompanionTrayContent load error: " + harness.trayComp.errorString());
        return null;
      }
    }
    var tray = harness.trayComp.createObject(scene, {
      shell: w, store: w.store, notifications: w.notifications, avatars: w.avatars,
      width: 420,
      height: 640
    });
    return { w: w, tray: tray };
  }

  function bootWidget1() {
    var pair = harness.createWidgetAndTray("w1");
    if (!pair) { Qt.quit(); return; }
    harness.w1 = pair.w;
    harness.tray1 = pair.tray;
    // Set global model preferences first
    harness.w1.store.toggleFavouriteModel("codex:main", "gpt-5.4");
    harness.w1.store.setDefaultThinkingForModel("codex:main", "gpt-5.4", "low");
    harness.w1.openSettingsTab();
    stepTimer.interval = 220;
    stepTimer.start();
  }

  Timer {
    id: stepTimer
    repeat: false
    onTriggered: harness.runStep()
  }

  function nextStep(delayMs) {
    harness.step += 1;
    stepTimer.interval = delayMs || 180;
    stepTimer.start();
  }

  function runStep() {
    if (!harness.passed) {
      Qt.quit();
      return;
    }

    if (harness.step === 0) {
      // AC1: Edit Workspace A in Settings -> verify both preferences default to Use global
      var wsSettings = harness.findByObjectName(harness.tray1, "workspaceSettings");
      harness.assertTrue(wsSettings !== null, "WorkspaceSettings found in Settings");
      if (!wsSettings) { Qt.quit(); return; }

      // Open wsA via pendingWorkspaceEditId (same path as Settings -> Workspaces -> Edit)
      harness.w1.openWorkspaceSettings(harness.wsAId);
      harness.nextStep(220);
      return;
    }

    if (harness.step === 1) {
      var wsSettings = harness.findByObjectName(harness.tray1, "workspaceSettings");
      harness.assertTrue(wsSettings && wsSettings.editing, "Workspace A editor opened");
      harness.assertEq(wsSettings.overrideFavourites, false, "AC1: Favourites defaults to Use global");
      harness.assertEq(wsSettings.draftThinkingOverride, "", "AC1: Thinking level defaults to Use global");

      var favBtn = harness.findByObjectName(wsSettings, "workspaceFavouritesModeBtn");
      var thinkBtn = harness.findByObjectName(wsSettings, "workspaceThinkingModeBtn");
      harness.assertTrue(favBtn && favBtn.text.indexOf("Use global") !== -1, "AC1: Favourites button shows Use global");
      harness.assertTrue(thinkBtn && thinkBtn.text.indexOf("Use global") !== -1, "AC1: Thinking button shows Use global");

      // Override Favourites to Workspace (claude:work / claude-sonnet-4-6) and Thinking to high independently
      wsSettings.overrideFavourites = true;
      wsSettings.toggleDraftFavourite("claude:work", "claude-sonnet-4-6");
      wsSettings.draftThinkingOverride = "high";
      harness.assertEq(wsSettings.draftFavourites.length, 1, "Workspace A has 1 favourite in draft");
      harness.assertEq(wsSettings.draftThinkingOverride, "high", "Workspace A thinking override set to high");

      // Save Workspace A
      var saveBtn = null;
      // Trigger save via editedEntry on internal registry by clicking Save or calling save
      // Find Save button by text in wsSettings
      function findBtnByText(item, label) {
        if (!item) return null;
        if (item.text === label && typeof item.clicked === "function") return item;
        if (item.children) {
          for (var c = 0; c < item.children.length; c++) {
            var res = findBtnByText(item.children[c], label);
            if (res) return res;
          }
        }
        return null;
      }
      saveBtn = findBtnByText(wsSettings, "Save");
      harness.assertTrue(saveBtn !== null, "Save button found in WorkspaceSettings");
      if (saveBtn) saveBtn.clicked();
      harness.nextStep(260);
      return;
    }

    if (harness.step === 2) {
      // Open New Session and compare Workspace A, Workspace B, and No project
      harness.w1.store.openNewSession();
      harness.nextStep(260);
      return;
    }

    if (harness.step === 3) {
      var view = harness.findByObjectName(harness.tray1, "newSessionView");
      harness.assertTrue(view !== null, "New Session view found");
      if (!view) { Qt.quit(); return; }

      // Select No project -> uses global favourites ([codex:main::gpt-5.4]) and global thinking (low)
      view.selectWorkspace("", "", "");
      harness.assertEq(view.effectiveFavouriteModels.length, 1, "AC2: No project uses global favourites count");
      harness.assertEq(view.effectiveFavouriteModels[0].model, "gpt-5.4", "AC2: No project uses global favourite model");
      harness.assertEq(view.selectedThinking, "low", "AC2: No project uses global thinking (low)");

      // Select Workspace A -> uses workspace favourites ([claude-sonnet-4-6]) and workspace thinking (high)
      view.selectWorkspace(harness.wsAPath, "ws-alpha-159", harness.wsAId);
      harness.assertEq(view.workspaceOverridesFavourites, true, "AC1: Workspace A overrides favourites");
      harness.assertEq(view.effectiveFavouriteModels.length, 1, "AC1: Workspace A favourite count");
      harness.assertEq(view.effectiveFavouriteModels[0].model, "claude-sonnet-4-6", "AC1: Workspace A favourite model reflected");
      harness.assertEq(view.selectedThinking, "high", "AC1: Workspace A thinking override reflected (high)");

      // Select Workspace B (Use global) -> follows global favourites and global thinking
      view.selectWorkspace(harness.wsBPath, "ws-beta-159", harness.wsBId);
      harness.assertEq(view.workspaceOverridesFavourites, false, "Workspace B uses global favourites");
      harness.assertEq(view.effectiveFavouriteModels[0].model, "gpt-5.4", "Workspace B reflects global favourite");
      harness.assertEq(view.selectedThinking, "low", "Workspace B reflects global thinking (low)");

      // Change global preferences -> Workspace B follows immediately, Workspace A unaffected
      harness.w1.store.toggleFavouriteModel("claude:work", "claude-sonnet-4-6");
      harness.w1.store.setDefaultThinkingForModel("codex:main", "gpt-5.4", "medium");
      harness.assertEq(view.effectiveFavouriteModels.length, 2, "AC2: Workspace B follows global favourite change");
      harness.assertEq(view.selectedThinking, "medium", "AC2: Workspace B follows global thinking change");

      // Switch back to Workspace A -> still has its own overrides!
      view.selectWorkspace(harness.wsAPath, "ws-alpha-159", harness.wsAId);
      harness.assertEq(view.effectiveFavouriteModels.length, 1, "AC2: Workspace A unaffected by global favourite change");
      harness.assertEq(view.selectedThinking, "high", "AC2: Workspace A unaffected by global thinking change");

      // AC1: Explicit draft selection must NOT be silently replaced!
      var picker = harness.findByObjectName(view, "newSessionModelPicker");
      harness.assertTrue(picker !== null, "Shared model picker found");
      view.modelMenuOpen = true;
      picker.selectThinking("low");
      harness.assertEq(view.selectedThinking, "low", "Explicit draft thinking set to low");
      harness.assertEq(view._explicitModelSelection, true, "Explicit draft selection flagged");
      // Global default thinking for gpt-5.4 must NOT have been overwritten by workspace-overridden selection
      harness.assertEq(harness.w1.store.getDefaultThinkingForModel("codex:main", "gpt-5.4"), "medium", "Workspace thinking selection did not mutate global default");

      // Switching workspace or changing global thinking does NOT silently replace explicit draft selection
      view.selectWorkspace(harness.wsBPath, "ws-beta-159", harness.wsBId);
      harness.assertEq(view.selectedThinking, "low", "AC1: Explicit draft thinking preserved across workspace switch");

      // AC3: Never send an unsupported thinking option!
      // Switch to Workspace A, reset explicit selection, select model with NO thinking levels (gpt-5.1)
      view.selectWorkspace(harness.wsAPath, "ws-alpha-159", harness.wsAId);
      picker.selectModel({
        instanceId: "codex:main",
        providerId: "codex",
        provider: harness.richProviders[0],
        slug: "gpt-5.1",
        label: "GPT-5.1",
        thinkingLevels: [],
        defaultThinking: ""
      });
      harness.assertEq(view.selectedModel, "gpt-5.1", "Selected model without thinking support");
      harness.assertEq(view.selectedThinking, "", "AC3: Unsupported workspace thinking override (high) not applied to gpt-5.1");

      // Launch on gpt-5.1 and verify --thinking is NOT sent
      view._setPromptInternal("Test unsupported thinking launch");
      view.submitNewSession();
      harness.nextStep(260);
      return;
    }

    if (harness.step === 4) {
      harness.assertEq(harness.startCalls.length, 1, "Launch dispatched once");
      var firstArgs = harness.startCalls[0] || [];
      var hasThinkingFlag = false;
      for (var a = 0; a < firstArgs.length; a++) {
        if (String(firstArgs[a]).indexOf("--thinking=") === 0) hasThinkingFlag = true;
      }
      harness.assertEq(hasThinkingFlag, false, "AC3: Never sent --thinking flag for model without thinking support");

      // AC3: Edit Workspace A display name & folder -> overrides must be retained!
      harness.w1.openWorkspaceSettings(harness.wsAId);
      harness.nextStep(450);
      return;
    }

    if (harness.step === 5) {
      var wsSettings = harness.findByObjectName(harness.tray1, "workspaceSettings");
      harness.assertTrue(
        wsSettings && wsSettings.editing,
        "Workspace A reopened for rename+move (vis=" + (wsSettings ? wsSettings.visible : "null") +
        ", tab=" + harness.w1.store.activeTab +
        ", pending=" + harness.w1.store.pendingWorkspaceEditId + ")"
      );
      // Simulate folder preview + display name change
      wsSettings.draft = Object.assign({}, wsSettings.draft, { path: harness.wsAMovedPath, available: true });
      var edited = Object.assign({}, wsSettings.editedEntry, { name: "Alpha Renamed", path: harness.wsAMovedPath });
      harness.assertEq(edited.thinkingLevelOverride, "high", "AC3: Thinking override preserved in editedEntry");
      harness.assertEq(edited.favouriteModelsOverride.length, 1, "AC3: Favourites override preserved in editedEntry");
      // Persist via wsSetup (same workspaces.py backend)
      wsSetup.request("save", edited);
      harness.nextStep(450);
      return;
    }

    if (harness.step === 6) {
      // AC2: Simulate full restart by destroying w1/tray1 and booting w2/tray2
      harness.tray1.destroy();
      harness.w1.destroy();
      harness.tray1 = null;
      harness.w1 = null;

      var pair2 = harness.createWidgetAndTray("w2");
      if (!pair2) { Qt.quit(); return; }
      harness.w2 = pair2.w;
      harness.tray2 = pair2.tray;
      harness.w2.store.openNewSession();
      harness.nextStep(300);
      return;
    }

    if (harness.step === 7) {
      var view2 = harness.findByObjectName(harness.tray2, "newSessionView");
      harness.assertTrue(view2 !== null, "New Session view found after restart");
      if (!view2) { Qt.quit(); return; }

      view2.selectWorkspace(harness.wsAMovedPath, "Alpha Renamed", harness.wsAId);
      harness.assertEq(view2.workspaceDisplayName, "Alpha Renamed", "AC3: Renamed workspace loaded after restart");
      harness.assertEq(view2.workspaceOverridesFavourites, true, "AC2/AC3: Favourites override restored after restart & move");
      harness.assertEq(view2.effectiveFavouriteModels.length, 1, "AC2/AC3: Restored favourite count");
      harness.assertEq(view2.effectiveFavouriteModels[0].model, "claude-sonnet-4-6", "AC2/AC3: Restored favourite model");
      harness.assertEq(view2.workspaceThinkingOverride, "high", "AC2/AC3: Thinking override restored after restart & move");
      harness.assertEq(view2.selectedThinking, "high", "AC2: Restored thinking override reflected in New Session");

      // Launch with supported model (gpt-5.4) -> sends --thinking=high
      view2._setPromptInternal("Launch with workspace thinking override");
      view2.submitNewSession();
      harness.nextStep(260);
      return;
    }

    if (harness.step === 8) {
      harness.assertEq(harness.startCalls.length, 2, "Second launch dispatched");
      var secondArgs = harness.startCalls[1] || [];
      harness.assertTrue(secondArgs.indexOf("--thinking=high") !== -1, "AC1/AC2: Launch sent --thinking=high from workspace override");

      // AC2: Revert thinking to Use global while keeping favourites override, then verify following future global changes
      var wsAEntry = null;
      for (var i = 0; i < wsSetup.entries.length; i++) {
        if (wsSetup.entries[i].id === harness.wsAId) wsAEntry = wsSetup.entries[i];
      }
      harness.assertTrue(wsAEntry !== null, "Found Workspace A in registry for revert");
      wsSetup.request("save", Object.assign({}, wsAEntry, { thinkingLevelOverride: "" }));
      harness.nextStep(240);
      return;
    }

    if (harness.step === 9) {
      harness.w2.store.notifyWorkspacesChanged();
      harness.w2.store.openNewSession();
      harness.nextStep(240);
      return;
    }

    if (harness.step === 10) {
      var view2 = harness.findByObjectName(harness.tray2, "newSessionView");
      view2.resetSelections();
      view2.selectWorkspace(harness.wsAMovedPath, "Alpha Renamed", harness.wsAId);
      harness.assertEq(view2.workspaceOverridesFavourites, true, "AC2: Favourites override kept when reverting thinking");
      harness.assertEq(view2.workspaceThinkingOverride, "", "AC2: Thinking reverted to Use global");
      harness.assertEq(view2.selectedThinking, "medium", "AC2: Reverted workspace follows current global thinking (medium)");

      // Future global thinking change is followed!
      harness.w2.store.setDefaultThinkingForModel("codex:main", "gpt-5.4", "low");
      harness.assertEq(view2.selectedThinking, "low", "AC2: Reverted workspace follows future global thinking change (low)");

      // SPEC-1 regression: fresh New Session with stale lastLaunch.thinking="high" after reverting to Use global
      // must follow global default thinking ("low") and subsequent global changes ("high" -> "medium").
      harness.w2.store.discardNewSessionDraft();
      harness.w2.store.newSessionOpen = false;
      harness.mockLastLaunch = {
        cwd: harness.wsAMovedPath,
        workspaceId: harness.wsAId,
        projectTitle: "Alpha Renamed",
        providerId: "codex",
        providerInstanceId: "codex:main",
        model: "gpt-5.4",
        thinking: "high"
      };
      harness.w2.store.openNewSession();
      harness.nextStep(220);
      return;
    }

    if (harness.step === 11) {
      var view2b = harness.findByObjectName(harness.tray2, "newSessionView");
      harness.assertEq(view2b.workspaceThinkingOverride, "", "SPEC-1: Fresh session on reverted workspace uses global");
      harness.assertEq(view2b.selectedThinking, "low", "SPEC-1: Global default (low) wins over stale lastLaunch.thinking (high)");
      harness.w2.store.setDefaultThinkingForModel("codex:main", "gpt-5.4", "medium");
      harness.assertEq(view2b.selectedThinking, "medium", "SPEC-1: Fresh session follows future global change (medium) despite stale lastLaunch");

      // Done!
      console.log("COMPANION PLUGIN DUAL-SURFACE SMOKE PASS (ISSUE #159 WORKSPACE MODEL OVERRIDES VERIFIED)");
      Qt.quit();
    }
  }

  Component.onCompleted: {
    setupDirs.running = true;
  }
}
