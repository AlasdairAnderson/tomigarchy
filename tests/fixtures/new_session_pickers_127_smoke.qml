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
    console.error("NEW_SESSION_PICKERS_127_SMOKE FAIL: " + msg);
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

  function collectTexts(item, out) {
    if (!item || item.visible === false) return;
    if (typeof item.text === "string" && item.text.length > 0) out.push(item.text);
    if (item.children) {
      for (var i = 0; i < item.children.length; i++) collectTexts(item.children[i], out);
    }
    if (item.contentItem && item.contentItem !== item) collectTexts(item.contentItem, out);
  }

  readonly property string homeDir: Quickshell.env("HOME")
  readonly property string validWsPath: homeDir + "/ws-alpha-127"
  readonly property string missingWsPath: homeDir + "/ws-missing-127"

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
        { slug: "gpt-5.4-mini", name: "GPT-5.4 Mini", shortName: "GPT-5.4 Mini", thinkingLevels: [{ id: "low", label: "Low" }, { id: "medium", label: "Medium", isDefault: true }] },
        { slug: "gpt-5.3-codex", name: "GPT-5.3 Codex", shortName: "GPT-5.3 Codex", thinkingLevels: [{ id: "low", label: "Low" }, { id: "high", label: "High" }] },
        { slug: "gpt-5.2", name: "GPT-5.2", shortName: "GPT-5.2", thinkingLevels: [{ id: "medium", label: "Medium", isDefault: true }] },
        { slug: "gpt-5.1", name: "GPT-5.1", shortName: "GPT-5.1", thinkingLevels: [] },
        { slug: "gpt-5.0-nano", name: "GPT-5.0 Nano", shortName: "GPT-5.0 Nano", thinkingLevels: [] },
        { slug: "o4-mini-high-reasoning-very-long-name", name: "o4-mini High Reasoning Very Long Name", shortName: "o4-mini High Reasoning Very Long Name", thinkingLevels: [{ id: "medium", label: "Medium", isDefault: true }, { id: "xhigh", label: "Extra High" }] },
        { slug: "o3-deep-research", name: "o3 Deep Research", shortName: "o3 Deep Research", defaultThinking: "high", thinkingLevels: [{ id: "medium", label: "Medium" }, { id: "high", label: "High", isDefault: true }] }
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
      defaultModel: "claude-opus-4-6",
      models: [
        { slug: "claude-opus-4-6", name: "Claude Opus 4.6", shortName: "Opus 4.6", isDefault: true, defaultThinking: "medium", thinkingLevels: [{ id: "low", label: "Low" }, { id: "medium", label: "Medium", isDefault: true }, { id: "high", label: "High" }] },
        { slug: "claude-sonnet-4-6", name: "Claude Sonnet 4.6", shortName: "Sonnet 4.6", thinkingLevels: [{ id: "low", label: "Low" }, { id: "high", label: "High" }] },
        { slug: "claude-haiku-fast", name: "Claude Haiku Fast", shortName: "Haiku Fast", thinkingLevels: [] }
      ]
    },
    {
      instanceId: "codex:broken",
      providerId: "codex",
      label: "Codex Broken",
      setupMode: "existing",
      enabled: true,
      status: "error",
      installed: true,
      message: "Token expired",
      defaultModel: "gpt-5.4",
      models: [
        { slug: "gpt-5.4", name: "GPT-5.4", shortName: "GPT-5.4", isDefault: true, thinkingLevels: [{ id: "medium", label: "Medium", isDefault: true }] }
      ]
    },
    {
      instanceId: "claude:off",
      providerId: "claudeAgent",
      label: "Claude Disabled",
      setupMode: "existing",
      enabled: false,
      status: "disabled",
      installed: true,
      defaultModel: "claude-opus-4-6"
    },
    {
      instanceId: "antigravity:new",
      providerId: "antigravity",
      label: "Antigravity Unconfigured",
      setupMode: "managed",
      enabled: true,
      status: "unconfigured",
      installed: true
    }
  ]

  function makeSnap(providers, defaultInst, subjects) {
    return {
      schemaVersion: 1,
      revision: 1,
      generatedAt: "2026-12-18T00:00:00.000Z",
      engine: {
        mode: "managed-headless",
        connected: true,
        providers: providers
      },
      settings: defaultInst ? { defaultProviderInstanceId: defaultInst } : {},
      aggregate: {
        priority: "idle",
        freshness: "current",
        hasStaleSubjects: false,
        hasUnknownSubjects: false,
        counts: { total: subjects.length, attention: 0, failed: 0, unreadOutcome: 0, running: 0, idle: subjects.length, stale: 0, unknown: 0 }
      },
      subjects: subjects
    };
  }

  property var startCalls: []
  property bool failNextStart: false
  property int step: 0
  property var w1: null
  property var tray1: null
  property var w2: null
  property var tray2: null
  property var trayComp: null
  property string missingWsId: ""
  property string validWsId: ""

  PanelWindow {
    id: hostWin
    width: 440
    height: 640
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
      if (entry.path === harness.validWsPath) {
        harness.validWsId = entry.id;
        Qt.callLater(function() { wsSetup.request("add", { path: harness.missingWsPath }); });
      } else if (entry.path === harness.missingWsPath) {
        harness.missingWsId = entry.id;
        Qt.callLater(function() { rmMissingProc.running = true; });
      }
    }
  }

  Process {
    id: mkdirProc
    command: ["mkdir", "-p", harness.validWsPath, harness.missingWsPath]
    onExited: wsSetup.request("add", { path: harness.validWsPath })
  }

  Process {
    id: rmMissingProc
    command: ["rmdir", harness.missingWsPath]
    onExited: runner.start()
  }

  function createWidget() {
    var w = Qt.createQmlObject(
      'import QtQuick\n' +
      'import "."\n' +
      'CompanionWidget {\n' +
      '  function handleSnapshotMissing() {}\n' +
      '  function parseSnapshot(raw) {}\n' +
      '  function runCliJson(tag, args, onDone) { return harness.handleMockCli(this, tag, args, onDone) }\n' +
      '}\n',
      harness,
      "Mock127Widget"
    );
    w.snapshot = harness.makeSnap(harness.richProviders, "codex:main", []);
    return w;
  }

  function handleMockCli(w, tag, args, onDone) {
    if (tag === "new-thread-context") {
      onDone(0, {
        ok: true,
        context: {
          lastLaunch: null,
          defaultProviderInstanceId: "codex:main",
          scratchWorkspaceDir: "/tmp/scratch",
          historicalThreads: []
        }
      });
      return null;
    }
    if (tag === "start") {
      harness.startCalls.push(args.slice());
      if (harness.failNextStart) {
        harness.failNextStart = false;
        onDone(0, { ok: false, error: "Simulated engine rejection" });
      } else {
        var newKey = {
          environmentId: "env",
          kind: "agent-thread",
          providerId: "codex",
          providerInstanceId: "codex:main",
          nativeId: "started-" + harness.startCalls.length
        };
        onDone(0, { ok: true, result: { type: "started", subjectKey: newKey } });
      }
      return null;
    }
    if (tag === "history") {
      onDone(0, { ok: true, history: { subjectId: args[1] || "", entries: [], nextCursor: null, hasMore: false } });
      return null;
    }
    onDone(0, { ok: true });
    return null;
  }

  Timer {
    id: runner
    interval: 150
    repeat: false
    onTriggered: runNextStep()
  }

  function runNextStep() {
    var s = harness.step;
    harness.step += 1;

    if (s === 0) {
      harness.trayComp = Qt.createComponent("CompanionTrayContent.qml");
      assertEq(harness.trayComp.status, Component.Ready, "CompanionTrayContent must compile");
      if (!harness.passed) { finish(); return; }

      harness.w1 = harness.createWidget();
      harness.tray1 = harness.trayComp.createObject(scene, {
        width: 360,
        height: 600,
        shell: harness.w1, store: harness.w1.store, notifications: harness.w1.notifications, avatars: harness.w1.avatars
      });
      findByObjectName(harness.tray1, "newChatMouseArea").clicked(null);
      runner.interval = 250;
      runner.restart();
      return;
    }

    if (s === 1) {
      var ns = findByObjectName(harness.tray1, "newSessionView");
      var selRow = findByObjectName(harness.tray1, "newSessionSelectorRow");
      var wsBtn = findByObjectName(harness.tray1, "newSessionWorkspaceButton");
      var modelBtn = findByObjectName(harness.tray1, "newSessionModelButton");

      // AC1: Side by side at 360px and 440px
      for (var w of [360, 440]) {
        harness.tray1.width = w;
        if (selRow && typeof selRow.forceLayout === "function") selRow.forceLayout();
        var wsPos = wsBtn.mapToItem(harness.tray1, 0, 0);
        var modelPos = modelBtn.mapToItem(harness.tray1, 0, 0);
        assertTrue(Math.abs(wsPos.y - modelPos.y) <= 1, "AC1 (" + w + "px): controls must sit side by side");
        assertTrue(wsPos.x + wsBtn.width < modelPos.x, "AC1 (" + w + "px): Workspace left of Model");
        assertTrue(modelPos.x + modelBtn.width <= w + 1, "AC1 (" + w + "px): Model fits within width");
      }

      // AC1: Only one menu expanded at a time; workspace menu shows Add Workspace first, then No project, then saved entries, with NO paths
      findByObjectName(harness.tray1, "newSessionWorkspaceMouseArea").clicked(null);
      assertEq(ns.workspaceMenuOpen, true, "AC1: Workspace menu opens");
      assertEq(ns.modelMenuOpen, false, "AC1: Model menu closed when workspace menu open");

      var wsMenu = findByObjectName(harness.tray1, "newSessionWorkspaceMenu");
      var addBtn = findByObjectName(harness.tray1, "newSessionAddWorkspaceBtn");
      var noProjBtn = findByObjectName(harness.tray1, "newSessionNoProjectBtn");
      var validOpt = findByObjectName(harness.tray1, "newSessionWorkspaceOption_" + harness.validWsId);
      assertTrue(addBtn && noProjBtn && validOpt, "AC1: Add Workspace, No project, and saved workspace must exist");
      if (addBtn && addBtn.parent && typeof addBtn.parent.forceLayout === "function") addBtn.parent.forceLayout();
      assertTrue(addBtn.y < noProjBtn.y && noProjBtn.y < validOpt.y, "AC1: Order must be Add Workspace -> No project -> saved entries (y=" + addBtn.y + "," + noProjBtn.y + "," + validOpt.y + ")");

      var wsTexts = [];
      collectTexts(wsMenu, wsTexts);
      for (var ti = 0; ti < wsTexts.length; ti++) {
        assertTrue(wsTexts[ti].indexOf(harness.homeDir) === -1, "AC1: Workspace menu must not display directory paths: " + wsTexts[ti]);
      }

      // AC1: Missing folder offers Change folder in workspace dropdown
      var changeFolderBtn = findByObjectName(harness.tray1, "newSessionWorkspaceChangeFolder_" + harness.missingWsId);
      assertTrue(changeFolderBtn && changeFolderBtn.visible, "AC1: Missing folder must offer Change folder button");

      // Opening Model menu closes Workspace menu
      findByObjectName(harness.tray1, "newSessionModelMouseArea").clicked(null);
      assertEq(ns.modelMenuOpen, true, "AC1: Model menu opens");
      assertEq(ns.workspaceMenuOpen, false, "AC1: Opening Model menu closes Workspace menu");

      // AC2: Full-width shared CompanionModelPicker below controls with headings preserved
      var picker = findByObjectName(harness.tray1, "newSessionModelPicker");
      assertTrue(picker && picker.visible, "AC2: Shared CompanionModelPicker must be visible");
      assertTrue(Math.abs(picker.width - ns.width) <= 2, "AC2: Model picker must span full width");
      assertTrue(findByObjectName(picker, "modelPickerHeaderProvider") !== null, "AC2: Provider heading present");
      assertTrue(findByObjectName(picker, "modelPickerHeaderModel") !== null, "AC2: Model heading present");
      assertTrue(findByObjectName(picker, "modelPickerHeaderThinking") !== null, "AC2: Thinking heading present");

      // AC2: > 6 models on codex:main shows search input and scrolls independently
      var searchInput = findByObjectName(picker, "modelPickerSearchInput");
      assertTrue(searchInput && searchInput.visible, "AC2: Search must be shown above 6 models");
      var modelCol = findByObjectName(picker, "modelPickerModelColumn");
      assertTrue(modelCol.contentHeight > modelCol.height, "AC2: > 6 models must scroll inside Model column");

      // Test search filtering & STD-1: typing then resetting clears displayed TextInput text
      searchInput.text = "research";
      searchInput.textEdited();
      assertEq(picker.filteredModels.length, 1, "AC2: Search filters models");
      assertEq(picker.filteredModels[0].slug, "o3-deep-research", "AC2: Search matches o3-deep-research");
      picker.modelSearchQuery = "";
      assertEq(searchInput.text, "", "STD-1: Clearing modelSearchQuery must also clear displayed searchInput.text");

      // AC2: Reveal current selection for model at bottom of list
      findByObjectName(picker, "modelPickerModelMouse_o3-deep-research").clicked(null);
      assertEq(ns.selectedModel, "o3-deep-research", "AC2: Clicking model selects it");
      picker.revealSelection();
      assertTrue(modelCol.contentY > 0, "AC2: revealSelection scrolls to reveal bottom model");

      // AC4: Disabled and unconfigured accounts hidden; enabled configured error marked with Settings shortcut
      assertTrue(findByObjectName(picker, "modelPickerProvider_claude:off") === null, "AC4: Disabled account must be hidden");
      assertTrue(findByObjectName(picker, "modelPickerProvider_antigravity:new") === null, "AC4: Unconfigured account must be hidden");
      var brokenRow = findByObjectName(picker, "modelPickerProvider_codex:broken");
      var brokenSettingsMouse = findByObjectName(picker, "modelPickerProviderSettingsMouse_codex:broken");
      assertTrue(brokenRow !== null, "AC4: Enabled configured error account must be shown");
      assertTrue(brokenSettingsMouse !== null, "AC4: Errored account must have Settings shortcut");

      // AC3: ★ Favourites is first in Provider column
      var favRow = findByObjectName(picker, "modelPickerProvider___favourites__");
      var firstProvRow = findByObjectName(picker, "modelPickerProvider_codex:main");
      assertTrue(favRow && favRow.visible && favRow.y < firstProvRow.y, "AC3: ★ Favourites must be placed first");

      // Star a codex model and a claude model, then switch to claude:work (<= 6 models -> search hidden)
      findByObjectName(picker, "modelPickerStarMouse_codex:main_o3-deep-research").clicked(null);
      findByObjectName(picker, "modelPickerProviderMouse_claude:work").clicked(null);
      assertEq(picker.showModelSearch, false, "AC2: Search must be hidden for <= 6 models");

      // Select model with NO thinking levels -> hides unsupported levels
      findByObjectName(picker, "modelPickerModelMouse_claude-haiku-fast").clicked(null);
      assertEq(ns.selectedModel, "claude-haiku-fast", "AC2: Selected haiku fast");
      assertEq(ns.selectedThinking, "", "AC2: Model without thinking levels clears thinking");
      assertEq(findByObjectName(picker, "modelPickerThinkingUnsupported").visible, true, "AC2: Unsupported thinking levels hidden (shows None)");

      // Select claude-opus-4-6, star it, and choose thinking=high (persists global default thinking!)
      findByObjectName(picker, "modelPickerModelMouse_claude-opus-4-6").clicked(null);
      findByObjectName(picker, "modelPickerStarMouse_claude:work_claude-opus-4-6").clicked(null);
      findByObjectName(picker, "modelPickerThinkingMouse_high").clicked(null);
      assertEq(ns.selectedThinking, "high", "AC3: Thinking level selected");
      assertEq(harness.w1.store.getDefaultThinkingForModel("claude:work", "claude-opus-4-6"), "high", "AC3: Global default thinking persisted");

      // Switch to ★ Favourites and verify both starred models appear
      findByObjectName(picker, "modelPickerProviderMouse___favourites__").clicked(null);
      assertEq(picker.filteredModels.length, 2, "AC3: Favourites view lists both starred models");

      // SPEC-1: Reopening picker after viewing ★ Favourites with a non-favourite selection must reveal the active provider
      ns.modelMenuOpen = false;
      ns.selectedInstanceId = "codex:main";
      ns.selectedModel = "gpt-5.4-mini";
      ns.selectedThinking = "low";
      ns.modelMenuOpen = true;
      assertEq(picker.favouritesSelected, false, "SPEC-1: Reopening picker with non-favourite selection must exit Favourites view");

      // Re-select claude-opus-4-6 high & click Settings shortcut on broken provider -> navigates to Settings tab
      findByObjectName(picker, "modelPickerProviderMouse_claude:work").clicked(null);
      findByObjectName(picker, "modelPickerModelMouse_claude-opus-4-6").clicked(null);
      findByObjectName(picker, "modelPickerThinkingMouse_high").clicked(null);
      // Also persist default thinking "high" for codex:main::gpt-5.4 to verify SPEC-2 prefill across restart
      harness.w1.store.setDefaultThinkingForModel("codex:main", "gpt-5.4", "high");
      brokenSettingsMouse.clicked(null);
      assertEq(harness.w1.store.activeTab, "settings", "AC4: Provider error Settings shortcut opens Settings tab");

      // Wait for settings save to flush to disk before simulating restart
      runner.interval = 300;
      runner.restart();
      return;
    }

    if (s === 2) {
      // AC3: Simulate restart with brand new widget reading same settingsPath
      harness.w2 = harness.createWidget();
      harness.tray2 = harness.trayComp.createObject(scene, {
        width: 440,
        height: 600,
        shell: harness.w2, store: harness.w2.store, notifications: harness.w2.notifications, avatars: harness.w2.avatars
      });
      runner.interval = 300;
      runner.restart();
      return;
    }

    if (s === 3) {
      // AC3: Verify global favourites & default thinking survived restart and are exposed to Settings
      assertEq(harness.w2.store.favouriteModels.length, 2, "AC3: Favourites must persist across restart");
      assertEq(harness.w2.store.getDefaultThinkingForModel("claude:work", "claude-opus-4-6"), "high", "AC3: Default thinking must persist across restart");
      assertTrue(harness.w2.store.globalModelPreferences && harness.w2.store.globalModelPreferences.favouriteModels.length === 2, "AC3: globalModelPreferences exposed for Settings");

      // SPEC-2: Discard draft and open fresh New Session -> prefillFromLastLaunch applies persisted default thinking for codex:main::gpt-5.4
      harness.w2.store.discardNewSessionDraft();
      findByObjectName(harness.tray2, "newChatMouseArea").clicked(null);
      var ns2 = findByObjectName(harness.tray2, "newSessionView");
      assertEq(ns2.selectedInstanceId, "codex:main", "SPEC-2: Fresh New Session prefills default account");
      assertEq(ns2.selectedModel, "gpt-5.4", "SPEC-2: Fresh New Session prefills default model");
      assertEq(ns2.selectedThinking, "high", "SPEC-2: Fresh New Session applies persisted global default thinking");
      var prompt2 = findByObjectName(harness.tray2, "newChatPromptInput");
      prompt2.text = "Preserve this prompt";

      // AC4: Stale disabled account stays identifiable, blocks launch, never substitutes
      ns2.selectedInstanceId = "claude:off";
      assertEq(ns2.canLaunch, false, "AC4: Stale disabled account blocks launch");
      assertTrue(ns2.blockingReason.indexOf("disabled") !== -1, "AC4: Stale disabled account identifies issue");
      assertEq(prompt2.text, "Preserve this prompt", "AC4: Prompt preserved when blocked");

      // AC4: Errored account blocks launch and offers Open Settings in banner
      ns2.selectedInstanceId = "codex:broken";
      assertEq(ns2.canLaunch, false, "AC4: Errored account blocks launch");
      var bannerSettingsBtn = findByObjectName(harness.tray2, "newSessionBannerOpenSettingsBtn");
      assertTrue(bannerSettingsBtn && bannerSettingsBtn.visible, "AC4: Banner shows Open Settings for errored account");

      // AC5: Failed launch preserves prompt and explicit selections, reports error inline
      ns2.selectedInstanceId = "claude:work";
      ns2.selectedModel = "claude-opus-4-6";
      ns2.selectedThinking = "high";
      ns2.selectWorkspace("", "");
      harness.failNextStart = true;
      ns2.submitNewSession();
      assertEq(prompt2.text, "Preserve this prompt", "AC5: Failed launch preserves prompt");
      assertEq(ns2.selectedInstanceId, "claude:work", "AC5: Failed launch preserves account");
      assertEq(ns2.selectedModel, "claude-opus-4-6", "AC5: Failed launch preserves model");
      assertEq(ns2.selectedThinking, "high", "AC5: Failed launch preserves thinking");
      assertTrue(ns2.launchError.indexOf("Simulated engine rejection") !== -1, "AC5: Failed launch reports error inline");

      // AC5: Scratch session launch delivers exact instance, model, and thinking
      ns2.submitNewSession();
      var scratchArgs = harness.startCalls[harness.startCalls.length - 1];
      assertTrue(scratchArgs.indexOf("--blank") !== -1, "AC5: Scratch launches with --blank");
      assertTrue(scratchArgs.indexOf("--instance=claude:work") !== -1, "AC5: Scratch delivers exact instance");
      assertTrue(scratchArgs.indexOf("--model=claude-opus-4-6") !== -1, "AC5: Scratch delivers exact model");
      assertTrue(scratchArgs.indexOf("--thinking=high") !== -1, "AC5: Scratch delivers exact thinking");

      // AC5: Project session launch delivers exact workspace, instance, model, and thinking
      harness.w2.store.goBackToMenu();
      findByObjectName(harness.tray2, "newChatMouseArea").clicked(null);
      runner.interval = 300;
      runner.restart();
      return;
    }

    if (s === 4) {
      var nsProj = findByObjectName(harness.tray2, "newSessionView");
      var promptProj = findByObjectName(harness.tray2, "newChatPromptInput");
      nsProj.selectWorkspace(harness.validWsPath, "ws-alpha-127", harness.validWsId);
      nsProj.selectedInstanceId = "codex:main";
      nsProj.selectedModel = "o3-deep-research";
      nsProj.selectedThinking = "high";
      promptProj.text = "Launch project session";
      nsProj.submitNewSession();
      runner.interval = 300;
      runner.restart();
      return;
    }

    if (s === 5) {
      var projArgs = harness.startCalls[harness.startCalls.length - 1];
      assertTrue(projArgs.indexOf("--workspace=" + harness.validWsPath) !== -1, "AC5: Project launches with exact workspace");
      assertTrue(projArgs.indexOf("--instance=codex:main") !== -1, "AC5: Project delivers exact instance");
      assertTrue(projArgs.indexOf("--model=o3-deep-research") !== -1, "AC5: Project delivers exact model");
      assertTrue(projArgs.indexOf("--thinking=high") !== -1, "AC5: Project delivers exact thinking");

      // AC1: Missing workspace -> Change folder opens Settings tab for that workspace
      harness.w2.store.goBackToMenu();
      findByObjectName(harness.tray2, "newChatMouseArea").clicked(null);
      var ns3 = findByObjectName(harness.tray2, "newSessionView");
      ns3.selectWorkspace(harness.missingWsPath, "ws-missing-127", harness.missingWsId);
      runner.interval = 250;
      runner.restart();
      return;
    }

    if (s === 6) {
      var changeBtn = findByObjectName(harness.tray2, "newSessionBannerChangeFolderMouseArea");
      assertTrue(changeBtn !== null, "AC1: Banner shows Change folder button for missing workspace");
      if (changeBtn) changeBtn.clicked(null);
      assertEq(harness.w2.store.activeTab, "settings", "AC1: Change folder opens Settings tab");
      finish();
    }
  }

  function finish() {
    if (harness.tray1) harness.tray1.destroy();
    if (harness.w1) harness.w1.destroy();
    if (harness.tray2) harness.tray2.destroy();
    if (harness.w2) harness.w2.destroy();
    if (harness.passed) {
      console.log("COMPANION PLUGIN DUAL-SURFACE SMOKE PASS");
      Qt.exit(0);
    } else {
      console.error("NEW_SESSION_PICKERS_127_SMOKE FAILED: " + harness.failReason);
      Qt.exit(1);
    }
  }

  Component.onCompleted: mkdirProc.running = true
}
