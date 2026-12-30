import Quickshell
import Quickshell.Wayland
import QtQuick
import qs.Commons as Commons
import qs.Commons
import qs.Ui
import "NotificationRouter.js" as Router

ShellRoot {
  id: harness
  Item { id: scene; visible: true; width: 900; height: 700 }
  property bool passed: true
  property bool mockNotifDnd: false

  ShellIpc {
    target: "notifications"
    function isDnd(): string { return harness.mockNotifDnd ? "on" : "off" }
  }

  Component {
    id: testWidgetComponent
    CompanionWidget {
      property var dispatchedCommands: []
      function dispatchCli(args) {
        dispatchedCommands = dispatchedCommands.concat([args]);
      }
      function runCliJson(tag, args, onDone) {
        if (tag !== "history" && tag !== "detail" && tag !== "new-thread-context" && tag !== "historical") {
          dispatchedCommands = dispatchedCommands.concat([args]);
        }
        if (typeof onDone === "function") onDone(0, { ok: true });
      }
      function parseSnapshot(rawText) {
        // Synthetic snapshots are injected directly by the test harness.
      }
      function handleSnapshotMissing() {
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
    var container = rootItem.contentItem ? rootItem.contentItem : rootItem;
    var kids = container.children || [];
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
    var container = rootItem.contentItem ? rootItem.contentItem : rootItem;
    var kids = container.children || [];
    for (var i = 0; i < kids.length; i++) {
      if (hasVisibleText(kids[i], textSubstr)) return true;
    }
    return false;
  }

  function makeSubject(id, title, opts) {
    var o = opts || {};
    var subj = {
      schemaVersion: 1,
      id: id,
      key: {
        environmentId: "env",
        kind: "agent-thread",
        providerId: "codex",
        providerInstanceId: "main",
        nativeId: id
      },
      kind: "agent-thread",
      coverage: "managed",
      freshness: "current",
      execution: o.execution || "idle",
      attention: o.attention || [],
      capabilities: o.capabilities || ["prompt"],
      title: title,
      workspaceLabel: "tomigarchy"
    };
    if (o.unreadOutcome) {
      subj.unreadOutcome = o.unreadOutcome;
    }
    return subj;
  }

  function makeSnap(rev, priority, subjects) {
    return {
      schemaVersion: 1,
      revision: rev,
      generatedAt: new Date().toISOString(),
      engine: { mode: "managed-headless", connected: true, providers: [] },
      aggregate: {
        priority: priority || "idle",
        freshness: "current",
        hasStaleSubjects: false,
        hasUnknownSubjects: false,
        counts: { total: subjects.length, attention: 0, failed: 0, unreadOutcome: 0, running: 0, idle: subjects.length, stale: 0, unknown: 0 }
      },
      subjects: subjects
    };
  }

  property var widgetRef: null
  property var clipWidgetRef: null

  Timer {
    id: clipReturnCheckTimer
    interval: 220
    repeat: false
    onTriggered: {
      var wReal = harness.clipWidgetRef;
      if (wReal) {
        var realPet = wReal.petWindowItem;
        if (!realPet || realPet.avatarActiveClipState !== "") {
          harness.fail("One-shot completed sprite clip must clear activeClipState back to base stateName after playback, got " + (realPet ? realPet.avatarActiveClipState : "null"));
        }
        wReal.destroy();
        harness.clipWidgetRef = null;
      }
      if (harness.passed) {
        console.log("COMPANION PLUGIN DUAL-SURFACE SMOKE PASS (ISSUE #62 SPEECH BUBBLES & ROUTING VERIFIED)");
      } else {
        console.error("COMPANION PLUGIN DUAL-SURFACE SMOKE FAILED");
      }
      Quickshell.execDetached(["kill", "-TERM", String(Quickshell.processId)]);
    }
  }

  Timer {
    id: expiryCheckTimer
    interval: 450
    repeat: false
    onTriggered: {
      var w = harness.widgetRef;
      if (!w) return;
      // After 450ms (with completedBubbleDurationMs=150 and failedBubbleDurationMs=220),
      // ephemeral failed and completed bubbles must have auto-faded, while attention bubble persists!
      var remainingKeys = [];
      for (var i = 0; i < w.notifications.speechBubbles.length; i++) {
        remainingKeys.push(w.notifications.speechBubbles[i].key);
      }
      if (remainingKeys.indexOf("outcome:s-comp-fade:t-cf:completed") !== -1) {
        harness.fail("Completed bubble must auto-fade after duration, still present: " + JSON.stringify(remainingKeys));
      }
      if (remainingKeys.indexOf("outcome:s-fail-fade:t-ff:failed") !== -1) {
        harness.fail("Failed bubble must auto-fade after duration, still present: " + JSON.stringify(remainingKeys));
      }
      if (remainingKeys.indexOf("attention:s-attn-persist:req-persist") === -1) {
        harness.fail("Unresolved attention bubble must persist until resolved or dismissed");
      }

      var disabled = harness.makeSnap(12, "attention", w.snapshot.subjects);
      disabled.engine.providers = [{ instanceId: "main", enabled: false, status: "disabled" }];
      w.snapshot = disabled;
      if (w.notifications.speechBubbles.length || Router.collectSnapshotUnresolvedEntries(disabled).length)
        harness.fail("Disabled account must clear existing bubbles and hotkey requests");
      var enabled = harness.makeSnap(13, "attention", [disabled.subjects[0]]);
      enabled.engine.providers = [{ instanceId: "main", enabled: true, status: "ready" }];
      w.snapshot = enabled;
      if (w.notifications.speechBubbles.length !== 1)
        harness.fail("Enabled account must restore its live attention bubble");

      // Now resolve the attention request via snapshot update -> bubble must disappear automatically
      w.snapshot = harness.makeSnap(20, "idle", [
        harness.makeSubject("s-attn-persist", "Persistent Attention", { attention: [] })
      ]);
      if (w.notifications.speechBubbles.length !== 0) {
        harness.fail("Resolved attention bubble must be removed automatically, remaining=" + w.notifications.speechBubbles.length);
      }

      // Destroy first widget before creating the second so the second owns the singleton ShellIpc handler.
      w.destroy();
      harness.widgetRef = null;

      // SPEC-2 regression: parseSnapshot() must update companionState BEFORE snapshot so
      // onStateNameChanged does not clear the one-shot completed-turn sprite clip.
      Qt.callLater(function() {
        var realComp = Qt.createComponent(Qt.resolvedUrl("CompanionWidget.qml"));
        var wReal = realComp.createObject(scene, {
          moduleName: "tomigarchy.companion",
          snapshotPath: ""
        });
        if (!wReal) {
          harness.fail("Could not instantiate real CompanionWidget for SPEC-2 regression");
        } else {
          wReal.avatars.selectedAvatarId = "test-completed-pack";
          var testCompletedManifest = {
            schemaVersion: 1,
            id: "test-completed-pack",
            name: "Test Pack",
            spriteSheet: "",
            frameWidth: 32,
            frameHeight: 32,
            fps: 6,
            animations: {
              idle: { row: 0, frameCount: 2, fps: 4, loop: true },
              running: { row: 1, frameCount: 2, fps: 6, loop: true },
              unread_outcome: { row: 2, frameCount: 2, fps: 4, loop: true },
              completed: { row: 3, frameCount: 2, fps: 40, loop: false }
            }
          };
          wReal.avatars.availablePacks = [{ manifest: testCompletedManifest, isBundled: true }];
          wReal.avatars.activeAvatarManifest = testCompletedManifest;
          wReal.detach();
          wReal.parseSnapshot(JSON.stringify(harness.makeSnap(1, "running", [
            harness.makeSubject("s-clip", "Clip Chat", { execution: "running" })
          ])));
          wReal.parseSnapshot(JSON.stringify(harness.makeSnap(2, "unread_outcome", [
            harness.makeSubject("s-clip", "Clip Chat", {
              execution: "idle",
              unreadOutcome: { unread: true, result: "completed", turnId: "t-clip-1" }
            })
          ])));
          var realPet = wReal.petWindowItem;
          if (!realPet || realPet.avatarActiveClipState !== "completed") {
            harness.fail("parseSnapshot() must preserve one-shot completed sprite clip across state transition, got activeClipState=" + (realPet ? realPet.avatarActiveClipState : "null"));
          }
          harness.clipWidgetRef = wReal;
        }
        clipReturnCheckTimer.start();
      });
    }
  }

  Timer {
    id: startTimer
    interval: 60
    repeat: false
    onTriggered: harness.runTests()
  }

  Component.onCompleted: {
    startTimer.start();
  }

  function runTests() {
    console.log("Loading CompanionWidget for Issue #62 smoke tests...");
    var w = testWidgetComponent.createObject(scene, {
      moduleName: "tomigarchy.companion"
    });
    if (!w) {
      fail("Could not instantiate CompanionWidget");
      Quickshell.execDetached(["kill", "-TERM", String(Quickshell.processId)]);
      return;
    }
    harness.widgetRef = w;

    // Default TTL checks
    if (w.notifications.failedBubbleDurationMs !== 8000) {
      fail("Expected default failedBubbleDurationMs=8000, got " + w.notifications.failedBubbleDurationMs);
    }
    if (w.notifications.completedBubbleDurationMs !== 4000) {
      fail("Expected default completedBubbleDurationMs=4000, got " + w.notifications.completedBubbleDurationMs);
    }
    if (w.soundEnabled !== false) {
      fail("Opt-in sound preference must be off by default");
    }

    // Seed initial connected snapshot (must not notify or chime on initial seed)
    w.snapshot = makeSnap(1, "idle", []);
    if (w.notifications.desktopNotificationCount !== 0 || w.notifications.chimeTriggerCount !== 0 || w.notifications.speechBubbles.length !== 0) {
      fail("Initial connected snapshot must not emit notifications, chimes, or bubbles");
    }

    // =========================================================================
    // 1. DOCKED MODE: attention & failed -> desktop notification; completed -> silent
    //    Opt-in sound chimes ONLY for attention requests when DND is off
    // =========================================================================
    console.log("Test 1: Docked mode urgency routing & opt-in sound...");
    w.setSoundEnabled(true);
    harness.mockNotifDnd = false;
    w.notifications.dndOverride = null; // Exercise live ShellIpc notifications.isDnd integration!
    if (w.notifications.isDoNotDisturbActive() !== false) {
      fail("isDoNotDisturbActive() must read false from ShellIpc notifications.isDnd");
    }

    var quiet = makeSnap(2, "attention", [makeSubject("quiet", "Quiet session", {
      attention: [{ kind: "remediation", requestId: "stale-quota", live: true }],
      unreadOutcome: { unread: true, turnId: "stale-failure", result: "failed" }
    })]);
    quiet.engine.providers = [{ instanceId: "main", enabled: false, status: "error" }];
    w.snapshot = quiet;
    if (w.notifications.desktopNotificationCount || w.notifications.chimeTriggerCount || w.notifications.speechBubbles.length)
      fail("Disabled account emitted a notification, chime or bubble");

    w.snapshot = makeSnap(2, "attention", [
      makeSubject("s-dock-attn", "Docked Approval Chat", {
        execution: "running",
        attention: [{
          kind: "approval",
          requestId: "req-dock-1",
          turnId: "t-1",
          prompt: "Run rm -rf build?",
          live: true,
          choices: [
            { id: "accept", label: "Approve" },
            { id: "acceptForSession", label: "Approve for session" },
            { id: "decline", label: "Decline" }
          ]
        }]
      })
    ]);
    if (w.notifications.desktopNotificationCount !== 1 || w.notifications.desktopNotificationsSent[0].tier !== "attention") {
      fail("Docked attention request must emit desktop notification");
    }
    if (w.notifications.chimeTriggerCount !== 1) {
      fail("New attention request with soundEnabled=true & DND=off must chime once, got " + w.notifications.chimeTriggerCount);
    }
    if (w.notifications.speechBubbles.length !== 0) {
      fail("Docked mode must not render speech bubbles");
    }

    // Failed outcome while docked -> desktop notification, NO chime
    w.snapshot = makeSnap(3, "failed", [
      makeSubject("s-dock-fail", "Docked Failed Chat", {
        unreadOutcome: { unread: true, result: "failed", turnId: "t-fail-1", diagnostic: "Build exited 1" }
      })
    ]);
    if (w.notifications.desktopNotificationCount !== 2 || w.notifications.desktopNotificationsSent[1].tier !== "failed") {
      fail("Docked failed outcome must emit desktop notification");
    }
    if (w.notifications.chimeTriggerCount !== 1) {
      fail("Failed outcome must NOT trigger attention chime, got " + w.notifications.chimeTriggerCount);
    }

    // Completed outcome while docked -> silent (no desktop notification, no chime, no bubble)
    w.snapshot = makeSnap(4, "unread_outcome", [
      makeSubject("s-dock-comp", "Docked Completed Chat", {
        unreadOutcome: { unread: true, result: "completed", turnId: "t-comp-1" }
      })
    ]);
    if (w.notifications.desktopNotificationCount !== 2) {
      fail("Docked completed outcome must NOT emit desktop notification, count=" + w.notifications.desktopNotificationCount);
    }
    if (w.notifications.chimeTriggerCount !== 1) {
      fail("Completed outcome must NOT trigger chime");
    }

    // =========================================================================
    // 2. DESKTOP DO-NOT-DISTURB: suppresses desktop notifications & chimes
    // =========================================================================
    console.log("Test 2: Desktop Do-Not-Disturb suppression via ShellIpc...");
    harness.mockNotifDnd = true;
    if (w.notifications.isDoNotDisturbActive() !== true) {
      fail("isDoNotDisturbActive() must read true from ShellIpc notifications.isDnd");
    }

    w.snapshot = makeSnap(5, "attention", [
      makeSubject("s-dnd-attn", "DND Attention Chat", {
        execution: "running",
        attention: [{
          kind: "approval",
          requestId: "req-dnd-1",
          turnId: "t-dnd-1",
          prompt: "Allow edit?",
          live: true
        }]
      }),
      makeSubject("s-dnd-fail", "DND Failed Chat", {
        unreadOutcome: { unread: true, result: "failed", turnId: "t-dnd-f1", diagnostic: "Crash" }
      })
    ]);
    if (w.notifications.desktopNotificationCount !== 2) {
      fail("DND must suppress desktop notifications for attention and failed outcomes, count=" + w.notifications.desktopNotificationCount);
    }
    if (w.notifications.chimeTriggerCount !== 1) {
      fail("DND must suppress audio chime for new attention request, count=" + w.notifications.chimeTriggerCount);
    }
    // Avatar state continues updating during DND
    w.companionState = "attention";
    if (w.companionState !== "attention") {
      fail("Avatar state must continue updating during DND, got " + w.companionState);
    }
    harness.mockNotifDnd = false;

    // =========================================================================
    // 3. DETACHED OFF FOCUSED MONITOR: desktop notifications (attention/failed), silent completed
    // =========================================================================
    console.log("Test 3: Detached Tomigarchy off focused monitor routing...");
    w.detach();
    w.focusedMonitorOverride = "UNFOCUSED-OTHER-DISPLAY";
    if (w.isDetachedOnFocusedMonitor !== false) {
      fail("isDetachedOnFocusedMonitor must be false when petScreenName !== focusedMonitorOverride");
    }

    w.snapshot = makeSnap(6, "attention", [
      makeSubject("s-off-attn", "Off-Monitor Attention", {
        execution: "running",
        attention: [{
          kind: "approval",
          requestId: "req-off-1",
          turnId: "t-off-1",
          prompt: "Run deploy?",
          live: true
        }]
      }),
      makeSubject("s-off-fail", "Off-Monitor Failure", {
        unreadOutcome: { unread: true, result: "failed", turnId: "t-off-f1", diagnostic: "Lint failed" }
      }),
      makeSubject("s-off-comp", "Off-Monitor Complete", {
        unreadOutcome: { unread: true, result: "completed", turnId: "t-off-c1" }
      })
    ]);
    if (w.notifications.desktopNotificationCount !== 4) {
      fail("Detached off focused monitor must emit desktop notifications for attention + failed (not completed), count=" + w.notifications.desktopNotificationCount);
    }
    if (w.notifications.speechBubbles.length !== 0) {
      fail("Detached off focused monitor must not emit speech bubbles, got " + w.notifications.speechBubbles.length);
    }
    if (w.notifications.chimeTriggerCount !== 2) {
      fail("Off-monitor new attention request with soundEnabled=true & DND=off must chime, got " + w.notifications.chimeTriggerCount);
    }

    // =========================================================================
    // 4. DETACHED ON FOCUSED MONITOR: Speech Bubbles, 3-bubble cap + overflow,
    //    restricted approval choices, inline question choices, click-to-open, completed hook
    // =========================================================================
    console.log("Test 4: Detached Tomigarchy on focused monitor Speech Bubbles...");
    w.focusedMonitorOverride = ""; // Matches single-screen HEADLESS-1
    if (w.isDetachedOnFocusedMonitor !== true) {
      fail("isDetachedOnFocusedMonitor must be true on focused monitor (petScreen=" + w.petScreenName + ", focused=" + w.focusedMonitorName + ")");
    }
    // Clear previous state cleanly
    w.snapshot = makeSnap(7, "idle", []);
    var notifBeforeFocused = w.notifications.desktopNotificationCount;
    var animBeforeFocused = w.notifications.completedAnimationTriggerCount;
    var petWin = w.petWindowItem;
    if (!petWin) {
      fail("petWindowItem must be instantiated when detached");
    }
    var avatarAnimBefore = petWin ? petWin.avatarCompletedAnimationCount : 0;

    // Emit 5 simultaneous events across all 3 urgency tiers
    w.snapshot = makeSnap(8, "attention", [
      makeSubject("s-b1", "Approval Chat", {
        execution: "running",
        attention: [{
          kind: "approval",
          requestId: "req-b1",
          turnId: "t-b1",
          prompt: "Execute migration script?",
          live: true,
          choices: [
            { id: "accept", label: "Approve" },
            { id: "acceptForSession", label: "Approve for session" },
            { id: "decline", label: "Decline" }
          ]
        }]
      }),
      makeSubject("s-b2", "Question Chat", {
        execution: "running",
        attention: [{
          kind: "answer",
          requestId: "req-b2",
          turnId: "t-b2",
          questionId: "q-env",
          prompt: "Which target environment?",
          live: true,
          choices: [
            { id: "staging", label: "Staging" },
            { id: "prod", label: "Production" }
          ]
        }]
      }),
      makeSubject("s-b3", "Failed Chat One", {
        unreadOutcome: { unread: true, result: "failed", turnId: "t-b3", diagnostic: "Unit tests failed" }
      }),
      makeSubject("s-b4", "Failed Chat Two", {
        unreadOutcome: { unread: true, result: "failed", turnId: "t-b4", diagnostic: "Typecheck error" }
      }),
      makeSubject("s-b5", "Completed Chat", {
        unreadOutcome: { unread: true, result: "completed", turnId: "t-b5" }
      })
    ]);

    if (w.notifications.desktopNotificationCount !== notifBeforeFocused) {
      fail("Detached on focused monitor must NOT emit desktop notifications, delta=" + (w.notifications.desktopNotificationCount - notifBeforeFocused));
    }
    if (w.notifications.speechBubbles.length !== 5) {
      fail("Expected 5 queued speech bubbles, got " + w.notifications.speechBubbles.length);
    }
    if (w.notifications.visibleSpeechBubbles.length !== 3) {
      fail("At most 3 speech bubbles may display simultaneously, got " + w.notifications.visibleSpeechBubbles.length);
    }
    if (w.notifications.overflowSpeechBubbleCount !== 2) {
      fail("Expected +2 overflow indicator, got +" + w.notifications.overflowSpeechBubbleCount);
    }
    // Priority ordering: first 2 must be attention, 3rd must be failed (completed is in overflow)
    if (w.notifications.visibleSpeechBubbles[0].tier !== "attention" || w.notifications.visibleSpeechBubbles[1].tier !== "attention" || w.notifications.visibleSpeechBubbles[2].tier !== "failed") {
      fail("Speech bubbles must be ordered by priority (attention > failed > completed)");
    }
    // Completed-turn animation hook triggered on widget AND avatar
    if (w.notifications.completedAnimationTriggerCount !== animBeforeFocused + 1) {
      fail("Completed turn on visible Detached Tomigarchy must trigger completedTurnAnimation hook");
    }
    if (petWin && petWin.avatarCompletedAnimationCount !== avatarAnimBefore + 1) {
      fail("Completed turn must invoke avatar one-shot completed-turn animation");
    }

    // Verify approval bubble strictly limits choices to Approve, Decline, Open chat (NO Approve for session)
    var approvalBubble = null;
    var questionBubble = null;
    for (var bi = 0; bi < w.notifications.visibleSpeechBubbles.length; bi++) {
      if (w.notifications.visibleSpeechBubbles[bi].subjectId === "s-b1") approvalBubble = w.notifications.visibleSpeechBubbles[bi];
      if (w.notifications.visibleSpeechBubbles[bi].subjectId === "s-b2") questionBubble = w.notifications.visibleSpeechBubbles[bi];
    }
    if (!approvalBubble) {
      fail("Approval bubble missing from visibleSpeechBubbles");
    } else {
      var labels = [];
      var ids = [];
      for (var ci = 0; ci < approvalBubble.choices.length; ci++) {
        labels.push(approvalBubble.choices[ci].label);
        ids.push(approvalBubble.choices[ci].id);
      }
      if (JSON.stringify(labels) !== JSON.stringify(["Approve", "Decline", "Open session"])) {
        fail("Approval bubble choices must be strictly [Approve, Decline, Open session], got " + JSON.stringify(labels));
      }
      if (ids.indexOf("acceptForSession") !== -1) {
        fail("Approval bubble must NEVER include acceptForSession");
      }
    }

    // Verify question bubble with 2 discrete options includes them + Open chat
    if (!questionBubble) {
      fail("Question bubble missing from visibleSpeechBubbles");
    } else {
      var qLabels = [];
      for (var qi = 0; qi < questionBubble.choices.length; qi++) {
        qLabels.push(questionBubble.choices[qi].label);
      }
      if (JSON.stringify(qLabels) !== JSON.stringify(["Staging", "Production", "Open session"])) {
        fail("Question bubble with 2 options must render [Staging, Production, Open session], got " + JSON.stringify(qLabels));
      }
    }

    // Verify visual elements in CompanionPetWindow: overflow badge, choice click, bubble click
    if (petWin) {
      var overflowBadge = findByObjectName(petWin, "speechBubbleOverflowBadge");
      if (!overflowBadge || !overflowBadge.visible || !hasVisibleText(overflowBadge, "+2")) {
        fail("Overflow indicator badge must be visible with +2");
      }
      if (hasVisibleText(petWin, "Approve for session") || hasVisibleText(petWin, "Approve for Chat")) {
        fail("Detached speech bubbles must never render Approve for session");
      }

      // SPEC-1 regression: Window must accept OnDemand keyboard focus BEFORE any choice is focused (no deadlock)
      if (!petWin.hasFocusableBubbleChoices || petWin.WlrLayershell.keyboardFocus !== WlrKeyboardFocus.OnDemand) {
        fail("Detached petWindow must set WlrKeyboardFocus.OnDemand when focusable bubble choices are visible");
      }

      // Keyboard focus on inline bubble choices via production ShellIpc entry point
      var ipcFocus = Commons.IpcRegistry.call("tomigarchy.companion", "focusBubbleChoices", []);
      if (!ipcFocus.ran || ipcFocus.output !== "ok") {
        fail("ShellIpc focusBubbleChoices must focus inline choices on attention bubble, got " + JSON.stringify(ipcFocus));
      }

      // Click Approve choice on approval bubble
      var approveMouse = findByObjectName(petWin, "speechBubbleChoiceMouse_attention:s-b1:req-b1_accept");
      if (!approveMouse) {
        fail("Missing Approve choice MouseArea on approval bubble");
      } else {
        var beforeCmds = w.dispatchedCommands.length;
        approveMouse.clicked(null);
        if (w.dispatchedCommands.length !== beforeCmds + 1 ||
            JSON.stringify(w.dispatchedCommands[beforeCmds]) !== JSON.stringify(["approve", "s-b1", "req-b1", "t-b1", "accept"])) {
          fail("Clicking Approve in bubble must dispatch approve accept, got " + JSON.stringify(w.dispatchedCommands[beforeCmds]));
        }
      }

      // Click discrete answer choice on question bubble
      var answerMouse = findByObjectName(petWin, "speechBubbleChoiceMouse_attention:s-b2:req-b2_staging");
      if (!answerMouse) {
        fail("Missing Staging choice MouseArea on question bubble");
      } else {
        var beforeAns = w.dispatchedCommands.length;
        answerMouse.clicked(null);
        if (w.dispatchedCommands.length !== beforeAns + 1 ||
            JSON.stringify(w.dispatchedCommands[beforeAns]) !== JSON.stringify(["answer", "s-b2", "req-b2", "t-b2", "staging", "--question-id=q-env"])) {
          fail("Clicking answer choice in bubble must dispatch answer, got " + JSON.stringify(w.dispatchedCommands[beforeAns]));
        }
      }

      // Click speech bubble body -> opens card directly into that chat
      var bubbleClick = findByObjectName(petWin, "speechBubbleClickArea_attention:s-b1:req-b1");
      if (!bubbleClick) {
        fail("Missing speechBubbleClickArea for approval bubble");
      } else {
        bubbleClick.clicked(null);
        if (!petWin.overlayOpen || w.store.selectedChatId !== "s-b1" || w.store.selectedSubjectId !== "s-b1") {
          fail("Clicking a Speech Bubble must open the card directly into that chat");
        }
      }
      petWin.overlayOpen = false;

      // Dismiss a bubble explicitly -> must not return on next snapshot poll
      var dismissMouse = findByObjectName(petWin, "speechBubbleDismissMouse_attention:s-b1:req-b1");
      if (!dismissMouse) {
        fail("Missing dismiss button on approval bubble");
      } else {
        dismissMouse.clicked(null);
        // Re-poll same snapshot
        w.snapshot = makeSnap(9, "attention", w.snapshot.subjects);
        for (var di = 0; di < w.notifications.speechBubbles.length; di++) {
          if (w.notifications.speechBubbles[di].key === "attention:s-b1:req-b1") {
            fail("Explicitly dismissed bubble must not reappear on snapshot poll");
          }
        }
      }
    }

    // =========================================================================
    // 5. AUTO-FADE TIMERS (failed & completed) vs PERSISTENT attention bubble
    // =========================================================================
    console.log("Test 5: Testing auto-fade expiration for failed & completed bubbles vs persistent attention...");
    w.notifications.completedBubbleDurationMs = 150;
    w.notifications.failedBubbleDurationMs = 220;
    w.snapshot = makeSnap(10, "idle", []);
    w.snapshot = makeSnap(11, "attention", [
      makeSubject("s-attn-persist", "Persistent Attention", {
        execution: "running",
        attention: [{
          kind: "approval",
          requestId: "req-persist",
          turnId: "t-p",
          prompt: "Stay visible",
          live: true
        }]
      }),
      makeSubject("s-fail-fade", "Fading Failure", {
        unreadOutcome: { unread: true, result: "failed", turnId: "t-ff", diagnostic: "Temporary failure" }
      }),
      makeSubject("s-comp-fade", "Fading Completion", {
        unreadOutcome: { unread: true, result: "completed", turnId: "t-cf" }
      })
    ]);
    if (w.notifications.speechBubbles.length !== 3) {
      fail("Expected 3 bubbles before expiry test, got " + w.notifications.speechBubbles.length);
    }
    expiryCheckTimer.start();
  }

  Timer {
    interval: 8000
    running: true
    onTriggered: {
      console.error("COMPANION PLUGIN TIMEOUT SHUTDOWN");
      Quickshell.execDetached(["kill", "-TERM", String(Quickshell.processId)]);
    }
  }
}
