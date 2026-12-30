import QtQuick
import Quickshell
import "."
import qs.Commons as Commons

ShellRoot {
  id: harness

  property bool passed: true
  property string failReason: ""

  function fail(msg) {
    console.error("NEW_SESSION_128_SMOKE FAIL: " + msg);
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

  function makeSnap(providers, defaultInst, subjects) {
    return {
      schemaVersion: 1,
      revision: 1,
      generatedAt: "2026-12-15T00:00:00.000Z",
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

  readonly property var defaultProviders: [
    { instanceId: "codex:main", providerId: "codex", label: "Codex", setupMode: "existing", enabled: true, status: "ready", installed: true },
    { instanceId: "claude:work", providerId: "claudeAgent", label: "Claude (Work)", setupMode: "existing", enabled: true, status: "ready", installed: true },
    { instanceId: "claude:off", providerId: "claudeAgent", label: "Claude (Off)", setupMode: "existing", enabled: false, status: "disabled", installed: true }
  ]

  property var startCalls: []
  property var mockLastLaunch: null
  property string mockDefaultInst: "codex:main"
  property bool failNextStart: false
  property bool holdStart: false
  property var heldStartCallback: null
  property int step: 0
  property var w1: null
  property var tray1: null
  property var w2: null
  property var tray2: null
  property var trayComp: null

  PanelWindow {
    id: hostWin
    width: 440
    height: 600
    visible: false
    Item {
      id: scene
      anchors.fill: parent
    }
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
      "MockNewSessionWidget"
    );
    w.snapshot = harness.makeSnap(harness.defaultProviders, harness.mockDefaultInst, []);
    return w;
  }

  function handleMockCli(w, tag, args, onDone) {
    if (tag === "new-thread-context") {
      onDone(0, {
        ok: true,
        context: {
          lastLaunch: harness.mockLastLaunch,
          defaultProviderInstanceId: harness.mockDefaultInst,
          scratchWorkspaceDir: "/tmp/scratch",
          historicalThreads: []
        }
      });
      return null;
    }
    if (tag === "start") {
      harness.startCalls.push(args.slice());
      var complete = function() {
        if (harness.failNextStart) {
          harness.failNextStart = false;
          onDone(0, { ok: false, error: "Engine rejected thread launch" });
        } else {
          var newKey = {
            environmentId: "env",
            kind: "agent-thread",
            providerId: "codex",
            providerInstanceId: "codex:main",
            nativeId: "launched-" + harness.startCalls.length
          };
          var newId = "env:agent-thread:codex:codex:main:launched-" + harness.startCalls.length;
          var curSubjects = (w.snapshot && Array.isArray(w.snapshot.subjects)) ? w.snapshot.subjects.slice() : [];
          curSubjects.push({
            id: newId,
            key: newKey,
            title: "Launched Session",
            workspaceLabel: "No project",
            isScratch: true,
            coverage: "managed",
            freshness: "current",
            execution: "running",
            attention: [],
            capabilities: ["prompt", "stop"]
          });
          w.snapshot = harness.makeSnap(harness.defaultProviders, harness.mockDefaultInst, curSubjects);
          onDone(0, { ok: true, result: { type: "started", subjectKey: newKey } });
        }
      };
      if (harness.holdStart) {
        harness.heldStartCallback = complete;
      } else {
        complete();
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
    interval: 120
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

      // Instance 1: no prior launch -> workspace defaults to No project
      harness.mockLastLaunch = null;
      harness.mockDefaultInst = "codex:main";
      harness.w1 = harness.createWidget();
      harness.tray1 = harness.trayComp.createObject(scene, {
        width: 360,
        height: 560,
        shell: harness.w1, store: harness.w1.store, notifications: harness.w1.notifications, avatars: harness.w1.avatars
      });

      // AC1: Open New Session from + New Session button at 360px
      var newBtn = findByObjectName(harness.tray1, "newChatMouseArea");
      assertTrue(newBtn !== null, "newChatMouseArea must exist");
      newBtn.clicked(null);
      assertEq(harness.tray1.inNewSessionView, true, "AC1: + New Session opens New Session page");
      assertTrue(findByObjectName(harness.tray1, "newChatModeSameAsLast") === null, "AC1: Same as last removed");
      assertTrue(findByObjectName(harness.tray1, "newChatModeBlank") === null, "AC1: Blank removed");
      assertTrue(findByObjectName(harness.tray1, "lastLaunchSummaryText") === null, "AC1: last-launch summary removed");

      // AC1: Check single-row Workspace left and Model right above prompt at 360px and 440px
      var selRow = findByObjectName(harness.tray1, "newSessionSelectorRow");
      var wsBtn = findByObjectName(harness.tray1, "newSessionWorkspaceButton");
      var modelBtn = findByObjectName(harness.tray1, "newSessionModelButton");
      var promptBox = findByObjectName(harness.tray1, "newSessionPromptContainer");
      for (var widthVal of [360, 440]) {
        harness.tray1.width = widthVal;
        if (selRow && typeof selRow.forceLayout === "function") selRow.forceLayout();
        if (selRow && selRow.parent && typeof selRow.parent.forceLayout === "function") selRow.parent.forceLayout();
        var wsPos = wsBtn.mapToItem(harness.tray1, 0, 0);
        var modelPos = modelBtn.mapToItem(harness.tray1, 0, 0);
        var promptPos = promptBox.mapToItem(harness.tray1, 0, 0);
        assertTrue(Math.abs(wsPos.y - modelPos.y) <= 1, "AC1 (" + widthVal + "px): Workspace and Model must be on the same row");
        assertTrue(wsPos.x + wsBtn.width < modelPos.x, "AC1 (" + widthVal + "px): Workspace must be left of Model");
        assertTrue(modelPos.x + modelBtn.width <= widthVal + 1, "AC1 (" + widthVal + "px): Model must fit within width");
        assertTrue(wsPos.y + wsBtn.height < promptPos.y, "AC1 (" + widthVal + "px): Selectors must sit above prompt");
      }

      // AC2: No saved project -> No project
      var wsLbl = findByObjectName(harness.tray1, "newSessionWorkspaceLabel");
      assertEq(wsLbl.text, "No project", "AC2: With no saved project, workspace defaults to No project");

      // AC4: Whitespace-only prompt disables Launch and guards submit
      var nsView = findByObjectName(harness.tray1, "newSessionView");
      var promptEdit = findByObjectName(harness.tray1, "newChatPromptInput");
      var launchMouse = findByObjectName(harness.tray1, "newChatLaunchMouseArea");
      promptEdit.text = "   \n\t  ";
      assertEq(nsView.canLaunch, false, "AC4: Whitespace-only prompt must disable Launch");
      launchMouse.clicked(null);
      nsView.submitNewSession();
      assertEq(harness.startCalls.length, 0, "AC4: Whitespace-only prompt must never submit");

      // AC4: Prompt grows from 1 to 3 lines then scrolls
      promptEdit.text = "Line 1";
      var h1 = promptBox.height;
      promptEdit.text = "Line 1\nLine 2\nLine 3";
      var h3 = promptBox.height;
      promptEdit.text = "Line 1\nLine 2\nLine 3\nLine 4\nLine 5\nLine 6";
      var h6 = promptBox.height;
      assertTrue(h3 > h1, "AC4: Prompt box must grow from 1 to 3 lines (h1=" + h1 + ", h3=" + h3 + ")");
      assertEq(h6, h3, "AC4: Prompt box must cap height at 3 lines and scroll (h3=" + h3 + ", h6=" + h6 + ")");
      var flick = findByObjectName(harness.tray1, "newSessionPromptFlickable");
      assertTrue(flick.contentHeight > flick.height, "AC4: 6-line prompt must scroll inside Flickable");

      // AC2 + AC3: Set up a saved lastLaunchConfig and test Reset (keeps prompt, selects No project, restores defaults, does not overwrite lastLaunch)
      var origLast = {
        cwd: "/tmp",
        projectTitle: "tmp-proj",
        providerId: "claudeAgent",
        providerInstanceId: "claude:work",
        model: "claude-opus-5-5",
        thinking: "high"
      };
      harness.mockLastLaunch = origLast;
      harness.w1.store.lastLaunchConfig = origLast;
      nsView.workspacePath = "/tmp";
      nsView.workspaceName = "tmp-proj";
      nsView.selectedInstanceId = "claude:work";
      nsView.selectedModel = "claude-opus-5-5";
      nsView.selectedThinking = "high";
      promptEdit.text = "Keep my draft prompt\nSecond line";

      var resetMouse = findByObjectName(harness.tray1, "newSessionResetMouseArea");
      resetMouse.clicked(null);
      assertEq(promptEdit.text, "Keep my draft prompt\nSecond line", "AC2: Reset must keep the prompt");
      assertEq(wsLbl.text, "No project", "AC2: Reset must select No project");
      assertEq(nsView.selectedInstanceId, "codex:main", "AC2: Reset must restore configured default account");
      assertEq(nsView.selectedModel, "", "AC2: Reset must restore default model");
      assertEq(nsView.selectedThinking, "", "AC2: Reset must restore default thinking");
      assertEq(harness.w1.store.lastLaunchConfig.cwd, "/tmp", "AC2: Reset must not overwrite saved launch history");

      // AC3: Late settings / context refresh must NOT overwrite user edits
      harness.w1.store.lastLaunchConfig = {
        cwd: "/tmp/late-refresh",
        projectTitle: "late-refresh",
        providerId: "claudeAgent",
        providerInstanceId: "claude:work",
        model: "late-model",
        thinking: "medium"
      };
      assertEq(promptEdit.text, "Keep my draft prompt\nSecond line", "AC3: Late refresh must not overwrite prompt");
      assertEq(nsView.workspacePath, "", "AC3: Late refresh must not overwrite Reset workspace");
      assertEq(nsView.selectedInstanceId, "codex:main", "AC3: Late refresh must not overwrite Reset account");

      // AC3: Back preserves prompt & selections and shows Resume draft + Discard
      var backMouse = findByObjectName(harness.tray1, "newSessionBackMouseArea");
      backMouse.clicked(null);
      assertEq(harness.tray1.inNewSessionView, false, "AC3: Back returns to Sessions list");
      var resumeBanner = findByObjectName(harness.tray1, "resumeDraftBanner");
      var resumeBtn = findByObjectName(harness.tray1, "resumeDraftButton");
      var discardBtn = findByObjectName(harness.tray1, "discardDraftButton");
      assertTrue(resumeBanner && resumeBanner.visible, "AC3: Sessions list shows Resume draft banner");
      assertTrue(resumeBtn && resumeBtn.visible, "AC3: Resume draft button visible");
      assertTrue(discardBtn && discardBtn.visible, "AC3: Discard button visible");

      // Wait for atomic settings save to hit disk, then simulate restart in step 1
      runner.interval = 250;
      runner.restart();
      return;
    }

    if (s === 1) {
      // AC3: Simulate restart with a brand new CompanionWidget + CompanionTrayContent reading same settingsPath
      harness.mockLastLaunch = {
        cwd: "/tmp",
        projectTitle: "tmp-proj",
        providerId: "claudeAgent",
        providerInstanceId: "claude:work",
        model: "claude-opus-5-5",
        thinking: "high"
      };
      harness.mockDefaultInst = "codex:main";
      harness.w2 = harness.createWidget();
      harness.tray2 = harness.trayComp.createObject(scene, {
        width: 440,
        height: 560,
        shell: harness.w2, store: harness.w2.store, notifications: harness.w2.notifications, avatars: harness.w2.avatars
      });
      runner.interval = 250;
      runner.restart();
      return;
    }

    if (s === 2) {
      // Verify restarted instance restored the draft from disk
      assertEq(harness.w2.store.hasNewSessionDraft, true, "AC3: Restart must restore unfinished local draft from disk");
      var resumeBanner2 = findByObjectName(harness.tray2, "resumeDraftBanner");
      assertTrue(resumeBanner2 && resumeBanner2.visible, "AC3: Restarted Sessions list must show Resume draft banner");

      // Reopening via + New Session resumes that same draft
      findByObjectName(harness.tray2, "newChatMouseArea").clicked(null);
      var ns2 = findByObjectName(harness.tray2, "newSessionView");
      var prompt2 = findByObjectName(harness.tray2, "newChatPromptInput");
      assertEq(prompt2.text, "Keep my draft prompt\nSecond line", "AC3: Reopening New Session must resume persisted draft across restart");
      assertEq(ns2.workspacePath, "", "AC3: Resumed draft preserves No project selection");
      assertEq(ns2.selectedInstanceId, "codex:main", "AC3: Resumed draft preserves selected account");

      // AC5: Invalid (disabled) account stays visible, explains issue, and blocks launch
      ns2.selectedInstanceId = "claude:off";
      assertEq(ns2.canLaunch, false, "AC5: Disabled account must block Launch");
      assertTrue(ns2.blockingReason.indexOf("disabled") !== -1, "AC5: Disabled account must explain the issue");
      ns2.submitNewSession();
      assertEq(harness.startCalls.length, 0, "AC5: Disabled account must block submission");

      // AC5: Unknown/missing account stays visible, explains issue, and blocks launch
      ns2.selectedInstanceId = "ghost:account";
      assertEq(ns2.canLaunch, false, "AC5: Missing account must block Launch");
      assertTrue(ns2.blockingReason.indexOf("ghost:account") !== -1, "AC5: Missing account must identify saved selection");

      // AC5: Reset when configured default is disabled must still leave launch blocked
      harness.mockDefaultInst = "claude:off";
      harness.w2.store.defaultProviderInstanceId = "claude:off";
      findByObjectName(harness.tray2, "newSessionResetMouseArea").clicked(null);
      assertEq(ns2.selectedInstanceId, "claude:off", "AC2/AC5: Reset selects configured default even if disabled");
      assertEq(ns2.canLaunch, false, "AC2/AC5: Reset with unavailable default must leave launch blocked");

      // Restore valid default & test AC5 failed launch preserves draft, then retry succeeds + double-submit guard
      harness.mockDefaultInst = "codex:main";
      harness.w2.store.defaultProviderInstanceId = "codex:main";
      findByObjectName(harness.tray2, "newSessionResetMouseArea").clicked(null);
      assertEq(ns2.canLaunch, true, "Valid prompt + No project + enabled default must allow launch");

      // Failed launch preserves draft
      harness.failNextStart = true;
      ns2.submitNewSession();
      assertEq(harness.tray2.inNewSessionView, true, "AC5: Failed launch must stay on New Session page");
      assertEq(prompt2.text, "Keep my draft prompt\nSecond line", "AC5: Failed launch must preserve prompt");
      assertEq(harness.w2.store.hasNewSessionDraft, true, "AC5: Failed launch must preserve draft");
      var errTxt = findByObjectName(harness.tray2, "newChatErrorText");
      assertTrue(errTxt && errTxt.visible && errTxt.text.indexOf("session") !== -1, "AC5: Failed launch must show error without leaking 'thread'");

      // Double-submit guard while launch is in flight
      var callsBefore = harness.startCalls.length;
      harness.holdStart = true;
      ns2.submitNewSession();
      ns2.submitNewSession();
      findByObjectName(harness.tray2, "newChatLaunchMouseArea").clicked(null);
      assertEq(harness.startCalls.length, callsBefore + 1, "AC4: Double-submit while launching must dispatch only once");

      // Check that No project launched via --blank without --workspace=
      var lastArgs = harness.startCalls[harness.startCalls.length - 1];
      assertTrue(lastArgs.indexOf("--blank") !== -1, "AC5: No project must launch via --blank Scratch path");
      assertTrue(lastArgs.every(function(a) { return a.indexOf("--workspace=") !== 0; }), "AC5: No project must never pass --workspace=");

      // Complete the held launch -> clears draft and transitions directly into session with bottom-pinned composer
      harness.holdStart = false;
      harness.heldStartCallback();
      assertEq(harness.w2.store.hasNewSessionDraft, false, "AC3: Successful launch must clear draft");
      assertEq(harness.tray2.inNewSessionView, false, "AC5: Successful launch leaves New Session draft mode");
      assertEq(harness.tray2.inConversationView, true, "AC5: Successful launch transitions directly into session detail");
      assertTrue(harness.w2.store.selectedChatId.indexOf("launched-") !== -1, "AC5: Selected subject matches newly started session");
      var detailPrompt = findByObjectName(harness.tray2, "chatDetailPromptInput");
      assertTrue(detailPrompt && detailPrompt.visible, "AC5: Session detail view shows bottom-pinned composer");

      // AC3: Test explicit Discard clears draft
      harness.w2.store.goBackToMenu();
      findByObjectName(harness.tray2, "newChatMouseArea").clicked(null);
      findByObjectName(harness.tray2, "newChatPromptInput").text = "Temporary draft to discard";
      findByObjectName(harness.tray2, "newSessionBackMouseArea").clicked(null);
      assertEq(harness.w2.store.hasNewSessionDraft, true, "Draft created before discard");
      findByObjectName(harness.tray2, "discardDraftMouseArea").clicked(null);
      assertEq(harness.w2.store.hasNewSessionDraft, false, "AC3: Discard must clear draft");
      assertEq(findByObjectName(harness.tray2, "resumeDraftBanner").visible, false, "AC3: Discard hides Resume draft banner");

      // SPEC-3 regression: late initial savedDraft arrival hydrates an open untouched New Session page
      findByObjectName(harness.tray2, "newChatMouseArea").clicked(null);
      harness.w2.store.newSessionDraft = {
        prompt: "Hydrated from late initial load",
        workspacePath: "/nonexistent/unregistered-missing-dir",
        workspaceName: "unregistered-missing-dir",
        providerInstanceId: "codex:main",
        model: "",
        thinking: ""
      };
      assertEq(findByObjectName(harness.tray2, "newChatPromptInput").text, "Hydrated from late initial load", "SPEC-3: Late initial savedDraft must hydrate untouched open page");

      // Wait for WorkspaceRegistry checkPath worker to finish for unregistered missing folder (SPEC-1)
      runner.interval = 350;
      runner.restart();
      return;
    }

    if (s === 3) {
      var ns3 = findByObjectName(harness.tray2, "newSessionView");
      assertEq(ns3.workspaceMissing, true, "SPEC-1: Unregistered missing folder must be detected as missing");
      assertEq(ns3.canLaunch, false, "SPEC-1: Unregistered missing folder must block Launch");
      assertTrue(ns3.blockingReason.indexOf("missing") !== -1, "SPEC-1: Missing folder must explain the issue");

      // SPEC-2 regression: suppressed duplicate startNewChat returns false and does not wedge launching
      harness.w2.store.newSessionDraft = null;
      findByObjectName(harness.tray2, "newSessionResetMouseArea").clicked(null);
      var ret1 = harness.w2.store.startNewChat({ mode: "blank", prompt: "First in-flight" }, function() {});
      assertEq(ret1, true, "SPEC-2: First startNewChat returns true");
      harness.holdStart = true;
      harness.w2.store.startNewChat({ mode: "blank", prompt: "Held start" }, function() {});
      var retDup = harness.w2.store.startNewChat({ mode: "blank", prompt: "Duplicate start" }, function() {});
      assertEq(retDup, false, "SPEC-2: Suppressed duplicate startNewChat must return false through CompanionWidget");
      if (harness.heldStartCallback) harness.heldStartCallback();
      harness.holdStart = false;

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
      console.error("NEW_SESSION_128_SMOKE FAILED: " + harness.failReason);
      Qt.exit(1);
    }
  }

  Component.onCompleted: runner.start()
}
