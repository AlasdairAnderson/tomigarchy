import Quickshell
import Quickshell.Wayland
import QtQuick
import qs.Commons as Commons
import qs.Commons
import qs.Ui

ShellRoot {
  id: harness
  Item { id: scene; visible: true; width: 900; height: 700 }
  property bool passed: true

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
      function handleSnapshotMissing() {}
    }
  }

  function fail(msg) {
    console.error("SMOKE FAIL: " + msg);
    harness.passed = false;
  }

  function assertEq(actual, expected, label) {
    if (actual !== expected) {
      fail(label + " (expected " + JSON.stringify(expected) + ", got " + JSON.stringify(actual) + ")");
    }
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
    if (o.unreadOutcome) subj.unreadOutcome = o.unreadOutcome;
    if (o.observedAt) subj.observedAt = o.observedAt;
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

  function invokeHotkey() {
    var res = Commons.IpcRegistry.call("tomigarchy.companion", "hotkey", []);
    if (!res || !res.ran) {
      fail("ShellIpc hotkey call did not run: " + JSON.stringify(res));
      return "";
    }
    return String(res.output || "");
  }

  property var widgetRef: null
  property int stepIndex: 0

  Timer {
    id: stepTimer
    interval: 50
    repeat: false
    onTriggered: harness.runNextStep()
  }

  Component.onCompleted: {
    stepTimer.start();
  }

  function finish() {
    if (harness.widgetRef) {
      harness.widgetRef.destroy();
      harness.widgetRef = null;
    }
    if (harness.passed) {
      console.log("COMPANION PLUGIN DUAL-SURFACE SMOKE PASS (ISSUE #63 GLOBAL HOTKEY ROUTING VERIFIED)");
    } else {
      console.error("COMPANION PLUGIN DUAL-SURFACE SMOKE FAILED");
    }
    Quickshell.execDetached(["kill", "-TERM", String(Quickshell.processId)]);
  }

  function runNextStep() {
    var s = harness.stepIndex;
    harness.stepIndex += 1;

    if (s === 0) {
      console.log("Step 0: Initialize detached CompanionWidget on focused monitor...");
      var w = testWidgetComponent.createObject(scene, { moduleName: "tomigarchy.companion" });
      if (!w) {
        fail("Could not instantiate CompanionWidget");
        finish();
        return;
      }
      harness.widgetRef = w;
      w.focusedMonitorOverride = w.petScreenName !== "" ? w.petScreenName : "HEADLESS-1";
      w.detach();
      w.snapshot = makeSnap(1, "idle", []);
      stepTimer.start();
      return;
    }

    var w = harness.widgetRef;
    var petWin = w.petWindowItem;
    if (s <= 9 && !petWin) {
      fail("Detached petWindowItem missing");
      finish();
      return;
    }

    if (s === 1) {
      console.log("Step 1: Rule 1 — 2-3 option Speech Bubble focus, Arrow navigation, Esc release, Enter accept, Open chat, 2nd press...");
      w.snapshot = makeSnap(2, "attention", [
        makeSubject("s-app", "Approval Chat", {
          execution: "running",
          capabilities: ["prompt", "approve", "stop"],
          attention: [{
            kind: "approval",
            requestId: "req-app",
            turnId: "t-app",
            prompt: "Run tests?",
            live: true,
            choices: [
              { id: "accept", label: "Approve", style: "accent" },
              { id: "acceptForSession", label: "Approve for session", style: "neutral" },
              { id: "decline", label: "Decline", style: "urgent" }
            ]
          }]
        })
      ]);

      // Press 1: focuses bubble inline choices
      assertEq(invokeHotkey(), "focus_bubble", "1st hotkey press focuses 2-3 option approval bubble");
      var bubble = findByObjectName(petWin, "speechBubble_attention:s-app:req-app");
      if (!bubble) {
        fail("Approval speech bubble item not found");
        finish();
        return;
      }
      assertEq(bubble.isChoicesFocused, true, "Bubble choices must be focused after 1st hotkey press");
      assertEq(bubble.focusedChoiceIndex, 0, "Initial focused choice index must be 0 (Approve)");
      assertEq(petWin.overlayOpen, false, "Overlay must stay closed while navigating inline bubble choices");

      // Arrow Right -> index 1 (Decline), Arrow Left -> index 0 (Approve), Arrow Down -> index 1 (Decline)
      var ev = { accepted: false };
      bubble.stepChoiceFocus(1, ev);
      assertEq(bubble.focusedChoiceIndex, 1, "Arrow Right moves to Decline (index 1)");
      bubble.stepChoiceFocus(-1, ev);
      assertEq(bubble.focusedChoiceIndex, 0, "Arrow Left moves back to Approve (index 0)");
      bubble.stepChoiceFocus(1, ev);
      assertEq(bubble.focusedChoiceIndex, 1, "Arrow Down moves to Decline (index 1)");

      // Enter accepts Decline
      var beforeCmds = w.dispatchedCommands.length;
      bubble.activateFocusedChoice(ev);
      assertEq(w.dispatchedCommands.length, beforeCmds + 1, "Enter on Decline must dispatch approve command");
      assertEq(JSON.stringify(w.dispatchedCommands[beforeCmds]), JSON.stringify(["approve", "s-app", "req-app", "t-app", "decline"]), "Decline command payload");

      // Esc releases both item focus and Wayland layer-shell keyboardFocus via Escape handler (SPEC-1 / SPEC-R3-3)
      var escEv = { accepted: false };
      bubble.releaseFocusOnEscape(escEv);
      assertEq(escEv.accepted, true, "releaseFocusOnEscape must accept the Escape event");
      assertEq(bubble.isChoicesFocused, false, "Esc must release bubble choice focus");
      assertEq(bubble.focusedChoiceIndex, -1, "Esc must reset focusedChoiceIndex to -1");
      assertEq(petWin.focusPrimed, false, "Esc must cancel Exclusive keyboard focus prime");
      assertEq(petWin.releasingKeyboardFocus, true, "Esc must trigger Wayland keyboardFocus release");
      assertEq(petWin.WlrLayershell.keyboardFocus, WlrKeyboardFocus.None, "Esc must drop WlrLayershell.keyboardFocus to None");

      // Re-focus via hotkey, then select Open chat (index 2) and press Enter
      assertEq(invokeHotkey(), "focus_bubble", "Hotkey re-focuses bubble after Esc");
      bubble.stepChoiceFocus(2, ev);
      assertEq(bubble.focusedChoiceIndex, 2, "Index 2 must be Open chat");
      bubble.activateFocusedChoice(ev);
      assertEq(petWin.overlayOpen, true, "Selecting Open chat must open detached card overlay");
      assertEq(w.store.selectedChatId, "s-app", "Selecting Open chat must open that chat");
      stepTimer.start();
      return;
    }

    if (s === 2) {
      console.log("Step 2: Pressing global hotkey a 2nd time while bubble is focused opens card directly to that chat...");
      assertEq(petWin.trayContentRef.detailLastFocusedControl, "attention_choices", "Open chat must focus response control in chat view");
      petWin.overlayOpen = false;

      // Press 1 focuses bubble, Press 2 opens card directly to that chat
      assertEq(invokeHotkey(), "focus_bubble", "1st press focuses bubble");
      assertEq(invokeHotkey(), "open_unresolved", "2nd press while bubble focused opens card directly to chat");
      assertEq(petWin.overlayOpen, true, "2nd press opens overlay");
      assertEq(w.store.selectedChatId, "s-app", "2nd press targets focused bubble chat");

      // Regression (SPEC-1): Direct Tab/keyboard focus on a bubble syncs focusedBubbleKey + focusedChoiceIndex to router
      petWin.overlayOpen = false;
      w.notifications.clearBubbleChoicesFocus();
      assertEq(w.notifications.focusedBubbleKey, "", "Cleared focus resets focusedBubbleKey");
      assertEq(w.notifications.focusedChoiceIndex, -1, "Cleared focus resets focusedChoiceIndex");
      var tabBubble = findByObjectName(petWin, "speechBubble_attention:s-app:req-app");
      if (!tabBubble) {
        fail("Approval speech bubble item not found for Tab-focus regression");
        finish();
        return;
      }
      tabBubble.forceActiveFocus();
      assertEq(w.notifications.focusedBubbleKey, "attention:s-app:req-app", "Direct focus on bubble must sync focusedBubbleKey to router");
      assertEq(w.notifications.focusedChoiceIndex, 0, "Direct focus on bubble must sync focusedChoiceIndex to router");
      assertEq(invokeHotkey(), "open_unresolved", "Hotkey after direct bubble focus must open that bubble's chat");
      assertEq(petWin.overlayOpen, true, "Hotkey after direct bubble focus must open overlay");
      assertEq(w.store.selectedChatId, "s-app", "Hotkey after direct bubble focus must target that bubble's chat");

      // Regression (BUG-1 & BUG-2): Snapshot refresh preserves focus, and moving focus between two bubbles keeps target focused
      petWin.overlayOpen = false;
      w.snapshot = makeSnap(18, "attention", [
        makeSubject("s-app", "Approval Chat", {
          execution: "running",
          capabilities: ["prompt", "approve", "stop"],
          attention: [{
            kind: "approval",
            requestId: "req-app",
            turnId: "t-app",
            prompt: "Run npm test?",
            live: true
          }]
        }),
        makeSubject("s-app2", "Second Approval Chat", {
          execution: "running",
          capabilities: ["prompt", "approve", "stop"],
          attention: [{
            kind: "approval",
            requestId: "req-app2",
            turnId: "t-app2",
            prompt: "Run lint?",
            live: true
          }]
        })
      ]);
      assertEq(invokeHotkey(), "focus_bubble", "Focus first bubble when two are visible");
      var bFirst = findByObjectName(petWin, "speechBubble_attention:s-app:req-app");
      var bSecond = findByObjectName(petWin, "speechBubble_attention:s-app2:req-app2");
      if (!bFirst || !bSecond) {
        fail("Both approval bubbles must exist for BUG-1/BUG-2 regression");
        finish();
        return;
      }
      var stepEv = { accepted: false };
      bFirst.stepChoiceFocus(1, stepEv);
      assertEq(w.notifications.focusedChoiceIndex, 1, "Choice index moved to 1 before snapshot refresh");

      // BUG-1: Snapshot refresh rebuilds Repeater model; focusedBubbleKey + focusedChoiceIndex must survive
      w.snapshot = makeSnap(19, "attention", [
        makeSubject("s-app", "Approval Chat", {
          execution: "running",
          capabilities: ["prompt", "approve", "stop"],
          attention: [{
            kind: "approval",
            requestId: "req-app",
            turnId: "t-app",
            prompt: "Run npm test?",
            live: true
          }]
        }),
        makeSubject("s-app2", "Second Approval Chat", {
          execution: "running",
          capabilities: ["prompt", "approve", "stop"],
          attention: [{
            kind: "approval",
            requestId: "req-app2",
            turnId: "t-app2",
            prompt: "Run lint?",
            live: true
          }]
        })
      ]);
      assertEq(w.notifications.focusedBubbleKey, "attention:s-app:req-app", "BUG-1: Snapshot refresh must preserve focusedBubbleKey");
      assertEq(w.notifications.focusedChoiceIndex, 1, "BUG-1: Snapshot refresh must preserve focusedChoiceIndex");

      // BUG-2: Transferring focus from bubble 1 to bubble 2 must keep bubble 2 focused (including after deferred Qt.callLater tick)
      var bSecondAfter = findByObjectName(petWin, "speechBubble_attention:s-app2:req-app2");
      if (!bSecondAfter) {
        fail("Second approval bubble must exist after snapshot refresh");
        finish();
        return;
      }
      bSecondAfter.forceActiveFocus();
      assertEq(w.notifications.focusedBubbleKey, "attention:s-app2:req-app2", "BUG-2: Focus transfer to bubble 2 must update focusedBubbleKey");
      assertEq(bSecondAfter.isChoicesFocused, true, "BUG-2: Focus transfer must not cancel focus on bubble 2");
      Qt.callLater(function() {
        if (w.notifications.focusedBubbleKey !== "attention:s-app2:req-app2" && w.notifications.focusedBubbleKey !== "attention:s-ans3:req-ans3") {
          fail("BUG-2 (deferred tick): Unexpected focusedBubbleKey=" + w.notifications.focusedBubbleKey);
        }
      });

      // Also verify 3-choice discrete answer bubble (SPEC-R3-2)
      petWin.overlayOpen = false;
      w.snapshot = makeSnap(20, "attention", [
        makeSubject("s-ans3", "3-Choice Answer Chat", {
          execution: "running",
          capabilities: ["prompt", "answer", "stop"],
          attention: [{
            kind: "answer",
            requestId: "req-ans3",
            turnId: "t-ans3",
            questionId: "q-env",
            prompt: "Target environment?",
            live: true,
            choices: [
              { id: "dev", label: "Dev" },
              { id: "staging", label: "Staging" },
              { id: "prod", label: "Prod" }
            ]
          }]
        })
      ]);
      assertEq(invokeHotkey(), "focus_bubble", "3-choice answer bubble must focus inline choices");
      var ansBubble = findByObjectName(petWin, "speechBubble_attention:s-ans3:req-ans3");
      if (!ansBubble) {
        fail("3-choice answer speech bubble item not found");
      } else {
        assertEq(ansBubble.isChoicesFocused, true, "3-choice answer bubble choices must be focused");
        var ansEv = { accepted: false };
        ansBubble.stepChoiceFocus(1, ansEv);
        assertEq(ansBubble.focusedChoiceIndex, 1, "Arrow moves to Staging (index 1)");
        var beforeAns = w.dispatchedCommands.length;
        ansBubble.activateFocusedChoice(ansEv);
        assertEq(w.dispatchedCommands.length, beforeAns + 1, "Enter submits 3-choice answer bubble choice");
        assertEq(JSON.stringify(w.dispatchedCommands[beforeAns]), JSON.stringify(["answer", "s-ans3", "req-ans3", "t-ans3", "staging", "--question-id=q-env"]), "3-choice answer bubble payload");
      }
      stepTimer.start();
      return;
    }

    if (s === 3) {
      console.log("Step 3: Rule 2 — Free-text question skips bubble focus and opens card with text input focused...");
      petWin.overlayOpen = false;
      w.snapshot = makeSnap(3, "attention", [
        makeSubject("s-free", "Free Text Question Chat", {
          execution: "running",
          capabilities: ["prompt", "answer", "stop"],
          attention: [{
            kind: "answer",
            requestId: "req-free",
            turnId: "t-free",
            questionId: "q-port",
            prompt: "Enter custom port number",
            live: true,
            choices: []
          }]
        })
      ]);
      assertEq(invokeHotkey(), "open_unresolved", "Free-text question must bypass bubble focus and open card directly");
      assertEq(petWin.overlayOpen, true, "Overlay must open for free-text question");
      assertEq(w.store.selectedChatId, "s-free", "Card must open to free-text question chat");
      stepTimer.start();
      return;
    }

    if (s === 4) {
      assertEq(petWin.trayContentRef.detailLastFocusedControl, "attention_input", "Free-text question must focus inline answer input");
      // SPEC-R5-1 regression: simulate async chat history arriving for free-text question while attnAnswerInput is focused
      w.store.historyBySubjectId = {
        "s-free": {
          loading: false,
          hasMore: false,
          entries: [{
            id: "hist-attn-free",
            kind: "attention",
            requestId: "req-free",
            turnId: "t-free",
            questionId: "q-port",
            attentionKind: "answer",
            prompt: "Enter custom port number",
            live: true,
            choices: []
          }]
        }
      };
      stepTimer.start();
      return;
    }

    if (s === 5) {
      var freeCard = findByObjectName(petWin, "inlineAttentionCard_req-free");
      if (!freeCard) {
        fail("InlineAttentionCard for req-free not found after async history arrival");
      } else {
        assertEq(freeCard.isInputFocused, true, "Free-text answer input must retain focus after async chat history arrives");
      }

      console.log("Step 5: Rule 2 — >3 options question skips bubble focus and opens card with inline choices focused...");
      petWin.overlayOpen = false;
      w.snapshot = makeSnap(4, "attention", [
        makeSubject("s-many", "Many Options Chat", {
          execution: "running",
          capabilities: ["prompt", "answer", "stop"],
          attention: [{
            kind: "answer",
            requestId: "req-many",
            turnId: "t-many",
            questionId: "q-region",
            prompt: "Pick deployment region",
            live: true,
            choices: [
              { id: "us-east", label: "US East" },
              { id: "us-west", label: "US West" },
              { id: "eu-west", label: "EU West" },
              { id: "ap-south", label: "AP South" }
            ]
          }]
        })
      ]);
      assertEq(invokeHotkey(), "open_unresolved", ">3 options question must bypass bubble focus and open card directly");
      assertEq(petWin.overlayOpen, true, "Overlay must open for >3 options question");
      assertEq(w.store.selectedChatId, "s-many", "Card must open to >3 options question chat");
      stepTimer.start();
      return;
    }

    if (s === 6) {
      assertEq(petWin.trayContentRef.detailLastFocusedControl, "attention_choices", ">3 options question must focus inline choices in chat detail");
      // SPEC-R4-1 regression: simulate async chat history arriving with req-many, migrating InlineAttentionCard from liveAttentionRepeater to historyRepeater
      w.store.historyBySubjectId = {
        "s-many": {
          loading: false,
          hasMore: false,
          entries: [{
            id: "hist-attn-many",
            kind: "attention",
            requestId: "req-many",
            turnId: "t-many",
            questionId: "q-region",
            attentionKind: "answer",
            prompt: "Pick deployment region",
            live: true,
            choices: [
              { id: "us-east", label: "US East" },
              { id: "us-west", label: "US West" },
              { id: "eu-west", label: "EU West" },
              { id: "ap-south", label: "AP South" }
            ]
          }]
        }
      };
      stepTimer.start();
      return;
    }

    if (s === 7) {
      var manyCard = findByObjectName(petWin, "inlineAttentionCard_req-many");
      if (!manyCard) {
        fail("InlineAttentionCard for req-many not found after async history arrival");
      } else {
        assertEq(manyCard.focusedChoiceIndex, 0, "Focus must be preserved on InlineAttentionCard after async chat history arrives");
        var ev2 = { accepted: false };
        manyCard.stepChoiceFocus(1, ev2);
        assertEq(manyCard.focusedChoiceIndex, 1, "Arrow moves to 2nd choice (us-west)");
        var beforeMany = w.dispatchedCommands.length;
        manyCard.activateFocusedChoice(ev2);
        assertEq(w.dispatchedCommands.length, beforeMany + 1, "Enter submits focused choice in card");
        assertEq(JSON.stringify(w.dispatchedCommands[beforeMany]), JSON.stringify(["answer", "s-many", "req-many", "t-many", "us-west", "--question-id=q-region"]), "Submitted choice payload");
      }

      console.log("Step 6: Recency ordering & advancing across multiple unresolved items -> then New chat menu...");
      petWin.overlayOpen = false;
      // Arrive item A first (rev 5)
      w.snapshot = makeSnap(5, "failed", [
        makeSubject("s-older", "Older Failed Chat", {
          capabilities: ["prompt", "acknowledge"],
          unreadOutcome: { unread: true, result: "failed", turnId: "t-old", diagnostic: "Lint failed" }
        })
      ]);
      // Arrive item B second (rev 6) -> B is more recent!
      w.snapshot = makeSnap(6, "attention", [
        makeSubject("s-older", "Older Failed Chat", {
          capabilities: ["prompt", "acknowledge"],
          unreadOutcome: { unread: true, result: "failed", turnId: "t-old", diagnostic: "Lint failed" }
        }),
        makeSubject("s-newer", "Newer Question Chat", {
          execution: "running",
          capabilities: ["prompt", "answer", "stop"],
          attention: [{
            kind: "answer",
            requestId: "req-newer",
            turnId: "t-newer",
            questionId: "q-note",
            prompt: "Provide release note",
            live: true,
            choices: []
          }]
        })
      ]);

      assertEq(invokeHotkey(), "open_unresolved", "Hotkey opens most recent unresolved item (s-newer)");
      assertEq(w.store.selectedChatId, "s-newer", "Most recent unresolved item must be s-newer");

      // Resolve s-newer -> press hotkey again while overlay is already open & unfocused -> must advance to s-older and reclaim Wayland keyboard focus!
      petWin.focusPrimed = false;
      w.snapshot = makeSnap(7, "failed", [
        makeSubject("s-older", "Older Failed Chat", {
          capabilities: ["prompt", "acknowledge"],
          unreadOutcome: { unread: true, result: "failed", turnId: "t-old", diagnostic: "Lint failed" }
        }),
        makeSubject("s-newer", "Newer Question Chat", {
          execution: "running",
          capabilities: ["prompt", "stop"],
          attention: []
        })
      ]);
      assertEq(invokeHotkey(), "open_unresolved", "After resolving newest, hotkey advances to next unresolved item (s-older)");
      assertEq(w.store.selectedChatId, "s-older", "Advanced unresolved item must be s-older");
      assertEq(petWin.focusPrimed, true, "Hotkey must re-prime Wayland keyboard focus even when detached overlay is already open");
      assertEq(petWin.WlrLayershell.keyboardFocus, WlrKeyboardFocus.Exclusive, "Detached overlay must pulse WlrLayershell.keyboardFocus to Exclusive on hotkey");
      stepTimer.start();
      return;
    }

    if (s === 8) {
      assertEq(petWin.trayContentRef.detailLastFocusedControl, "prompt", "Unread outcome chat must focus prompt composer");

      // Resolve s-older, emit a completed-turn Speech Bubble, verify hotkey opens it and immediately dismisses the non-attention bubble (SPEC-R3-1)
      petWin.overlayOpen = false;
      w.snapshot = makeSnap(8, "idle", [
        makeSubject("s-older", "Older Failed Chat", {
          capabilities: ["prompt"],
          unreadOutcome: { unread: false, result: "failed", turnId: "t-old" }
        }),
        makeSubject("s-done", "Completed Turn Chat", {
          capabilities: ["prompt", "acknowledge"],
          unreadOutcome: { unread: true, result: "completed", turnId: "t-done", summary: "Build succeeded" }
        })
      ]);
      assertEq(w.notifications.speechBubbles.length, 1, "Completed turn outcome must create a Speech Bubble");
      assertEq(invokeHotkey(), "open_unresolved", "Active completed Speech Bubble opens its chat on hotkey");
      assertEq(w.store.selectedChatId, "s-done", "Completed Speech Bubble opens s-done");
      assertEq(w.notifications.speechBubbles.length, 0, "Opening non-attention Speech Bubble via hotkey must dismiss it");

      // Acknowledge s-done in snapshot -> no remaining unresolved items -> next hotkey opens active-chat menu with New chat preselected!
      w.snapshot = makeSnap(9, "idle", [
        makeSubject("s-older", "Older Failed Chat", {
          capabilities: ["prompt"],
          unreadOutcome: { unread: false, result: "failed", turnId: "t-old" }
        }),
        makeSubject("s-done", "Completed Turn Chat", {
          capabilities: ["prompt"],
          unreadOutcome: { unread: false, result: "completed", turnId: "t-done", summary: "Build succeeded" }
        })
      ]);
      assertEq(invokeHotkey(), "open_new_chat", "After non-attention bubble is dismissed and acknowledged, next hotkey opens active-chat menu with New chat");
      assertEq(petWin.overlayOpen, true, "Overlay remains open on active-chat menu");
      assertEq(w.store.selectedChatId, "", "Must return to active-chat menu (no chat selected)");
      assertEq(w.store.activeTab, "chats", "Active tab must be chats");
      stepTimer.start();
      return;
    }

    if (s === 9) {
      assertEq(petWin.trayContentRef.inNewSessionView, true, "New session page must be preselected/open");
      assertEq(petWin.trayContentRef.newChatInputFocused, true, "New chat prompt input must be focused (detached)");

      // Rule 3 toggle: pressing hotkey again while already in active-chat menu with New chat open toggles closed
      assertEq(invokeHotkey(), "close_card", "Pressing hotkey again on empty New chat menu toggles card closed");
      assertEq(petWin.overlayOpen, false, "Card must close on toggle");

      // Pressing hotkey when closed with no unresolved items re-opens New chat menu
      assertEq(invokeHotkey(), "open_new_chat", "Pressing hotkey when closed with no unresolved items opens New chat menu");
      assertEq(petWin.overlayOpen, true, "Card re-opens");
      assertEq(w.store.selectedChatId, "", "Active-chat menu shown");
      stepTimer.start();
      return;
    }

    if (s === 10) {
      console.log("Step 10: Docked mode hotkey routing (unresolved item focus -> resolved -> New chat -> toggle close)...");
      w.dock();
      w.snapshot = makeSnap(10, "attention", [
        makeSubject("s-dock", "Docked Attention Chat", {
          execution: "running",
          capabilities: ["prompt", "approve", "stop"],
          attention: [{
            kind: "approval",
            requestId: "req-dock",
            turnId: "t-dock",
            prompt: "Run build?",
            live: true,
            choices: [
              { id: "accept", label: "Approve", style: "accent" },
              { id: "decline", label: "Decline", style: "urgent" }
            ]
          }]
        })
      ]);
      assertEq(invokeHotkey(), "open_unresolved", "Docked mode skips bubbles and opens unresolved chat directly");
      assertEq(w.opened, true, "Docked panel must open");
      assertEq(w.store.selectedChatId, "s-dock", "Docked panel opens to s-dock");
      stepTimer.start();
      return;
    }

    if (s === 11) {
      // SPEC-R4-2: Verify docked unresolved chat actually received response-control focus before resolving
      var dockTray = w.activeTrayContent();
      if (dockTray) {
        assertEq(dockTray.detailLastFocusedControl, "attention_choices", "Docked unresolved chat must focus inline attention choices");
      }
      // Resolve and press again -> New chat menu
      w.snapshot = makeSnap(11, "idle", []);
      assertEq(invokeHotkey(), "open_new_chat", "Docked mode with no unresolved items opens New chat menu");
      assertEq(w.opened, true, "Docked panel stays open");
      assertEq(w.store.selectedChatId, "", "Docked panel returns to active-chat menu");
      stepTimer.start();
      return;
    }

    if (s === 12) {
      // Wait one tick for lazy KeyboardPanel content to apply pending focus
      var tray = w.activeTrayContent();
      if (tray) {
        assertEq(tray.inNewSessionView, true, "Docked New session page must be open");
        assertEq(tray.newChatInputFocused, true, "New chat prompt input must be focused (docked)");
        assertEq(invokeHotkey(), "close_card", "Docked New chat menu toggles closed on second hotkey press");
        assertEq(w.opened, false, "Docked panel closes on toggle");
      }
      finish();
      return;
    }
  }

  Timer {
    interval: 10000
    running: true
    onTriggered: {
      console.error("COMPANION PLUGIN TIMEOUT SHUTDOWN");
      Quickshell.execDetached(["kill", "-TERM", String(Quickshell.processId)]);
    }
  }
}
