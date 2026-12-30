import Quickshell
import QtQuick
import qs.Commons as Commons
import qs.Ui

ShellRoot {
  id: harness
  Item { id: scene; visible: true; width: 480; height: 600 }
  property bool passed: true
  property int phase: 0
  property int retries: 0
  property var widgetRef: null
  property var widget2Ref: null
  property int screenCycleCount: 0

  QtObject {
    id: mockBar
    property bool barHidden: false
    property string position: "bottom"
    property int barSize: 36
    property var barSizes: ({})
    property string fontFamily: Commons.Style.font.family
    property bool vertical: position === "left" || position === "right"
    property color barForeground: Commons.Color.foreground
  }

  Component {
    id: testableWidgetComponent
    CompanionWidget {
      bar: mockBar
      function cyclePetScreen() {
        harness.screenCycleCount += 1;
      }
    }
  }

  function fail(msg) {
    console.error("SMOKE FAIL: " + msg);
    harness.passed = false;
  }

  function finishAndExit() {
    if (harness.widget2Ref) harness.widget2Ref.destroy();
    if (harness.widgetRef) harness.widgetRef.destroy();
    if (harness.passed) {
      console.log("COMPANION PLUGIN DUAL-SURFACE SMOKE PASS (PET POSITIONING & GRAVITY REMOVAL VERIFIED)");
    } else {
      console.error("COMPANION PLUGIN DUAL-SURFACE SMOKE FAILED");
    }
    Quickshell.execDetached(["kill", "-TERM", String(Quickshell.processId)]);
  }

  Timer {
    id: stepTimer
    interval: 50
    repeat: false
    onTriggered: {
      var w = harness.widgetRef;
      var pw = w ? w.petWindowItem : null;

      // Phase 0: Wait for CompanionPetWindow to receive headless Wayland output geometry
      if (harness.phase === 0) {
        if ((!pw || pw.width <= 0 || pw.height <= 0) && harness.retries++ < 40) {
          stepTimer.interval = 50;
          stepTimer.restart();
          return;
        }
        if (!pw || pw.width <= 0 || pw.height <= 0) {
          harness.fail("CompanionPetWindow did not receive valid screen geometry");
          harness.finishAndExit();
          return;
        }

        // --- Test 0: Fresh detach stays in free space (no gravity drop to bottom edge) ---
        console.log("Issue #124: Verifying fresh detached placement stays in free space...");
        if (pw.petItemRef.y >= pw.bottomEdgeY - 1.0) {
          harness.fail("Fresh detached pet must not be dropped onto bottomEdgeY=" + pw.bottomEdgeY + ", got y=" + pw.petItemRef.y);
        }
        if (pw.petItemRef.x <= pw.leftEdgeX + 40) {
          harness.fail("Fresh detached pet must not be pinned to left edge, got x=" + pw.petItemRef.x + " (width=" + pw.width + ", rightEdgeX=" + pw.rightEdgeX + ")");
        }

        // --- Test 1: Drag & drop mid-screen leaves pet strictly where dropped (no gravity, no slide, no edge latch) ---
        console.log("Issue #124: Testing drag and drop anywhere on screen without gravity or inertia drift...");
        mockBar.position = "bottom";
        mockBar.barSize = 36;
        var expectedBottomY = pw.height - pw.petSize - 36;
        if (Math.abs(pw.bottomEdgeY - expectedBottomY) > 0.5) {
          harness.fail("bottomEdgeY mismatch: expected " + expectedBottomY + ", got " + pw.bottomEdgeY);
        }

        pw.petItemRef.x = 300;
        pw.petItemRef.y = 120;
        pw.beginDrag();
        if (pw.petPoseOverride !== "pet:drag" || pw.avatarSpriteRef.effectiveRequestedState !== "pet:drag") {
          harness.fail("Dragging must set pet:drag pose override, got " + pw.petPoseOverride);
        }

        var dropResult = pw.releasePet();
        if (dropResult !== "settled" || pw.petPoseOverride !== "") {
          harness.fail("Mid-screen drop must settle immediately without gravity or slide, got res=" + dropResult + ", pose=" + pw.petPoseOverride);
        }
        if (Math.abs(pw.petItemRef.x - 300) > 0.5 || Math.abs(pw.petItemRef.y - 120) > 0.5) {
          harness.fail("Dropped pet must stay strictly at (300, 120), got (" + pw.petItemRef.x + ", " + pw.petItemRef.y + ")");
        }
        if (w.petX !== 300 || w.petY !== 120) {
          harness.fail("Dropped pet coordinates must persist as (300, 120), got (" + w.petX + ", " + w.petY + ")");
        }

        // Dropping near top/left/right edges stays strictly at dropped coordinates without magnetic latching
        pw.petItemRef.x = 400;
        pw.petItemRef.y = 18;
        var nearTopRes = pw.releasePet();
        if (nearTopRes !== "settled" || Math.abs(pw.petItemRef.y - 18) > 0.5) {
          harness.fail("Near-top drop must stay at y=18 without magnetic latch, got res=" + nearTopRes + ", y=" + pw.petItemRef.y);
        }

        // --- Test 2: Multi-monitor horizontal edge handoff (within 12px of usable edges, including with vertical bar) ---
        console.log("Issue #124: Testing multi-monitor horizontal edge handoff...");
        pw.screenCountOverride = 2;
        pw.petItemRef.x = pw.rightEdgeX - 8;
        pw.petItemRef.y = 240;
        var handoffR = pw.releasePet();
        if (handoffR !== "handoff-right" || harness.screenCycleCount !== 1 || pw.petItemRef.y !== 240 || pw.petItemRef.x > 40) {
          harness.fail("Right-edge monitor handoff failed: res=" + handoffR + ", cycles=" + harness.screenCycleCount + ", x=" + pw.petItemRef.x + ", y=" + pw.petItemRef.y);
        }

        // Vertical left bar (>12px) must not block left-edge multi-monitor handoff
        mockBar.position = "left";
        mockBar.barSize = 28;
        pw.petItemRef.x = pw.leftEdgeX + 8;
        pw.petItemRef.y = 280;
        var handoffL = pw.releasePet();
        if (handoffL !== "handoff-left" || harness.screenCycleCount !== 2 || pw.petItemRef.y !== 280 || pw.petItemRef.x < pw.width - pw.petSize - 40) {
          harness.fail("Left-edge monitor handoff with vertical bar failed: res=" + handoffL + ", cycles=" + harness.screenCycleCount + ", x=" + pw.petItemRef.x + ", y=" + pw.petItemRef.y);
        }
        mockBar.position = "bottom";
        mockBar.barSize = 36;
        pw.screenCountOverride = -1;

        // --- Test 3: Persist final coordinates + settings and prune legacy retired keys ---
        console.log("Issue #124: Testing settings persistence, legacy key pruning, and reload...");
        pw.petItemRef.x = 260;
        pw.petItemRef.y = 180;
        var finalDrop = pw.releasePet();
        if (finalDrop !== "settled" || w.petX !== 260 || w.petY !== 180) {
          harness.fail("Final drop must persist (260, 180), got res=" + finalDrop + ", pos=(" + w.petX + "," + w.petY + ")");
        }
        w.soundsEnabled = true;
        w.reducedMotion = true;
        w.store.performSaveSettings();

        harness.phase = 1;
        harness.retries = 0;
        stepTimer.interval = 250;
        stepTimer.restart();
        return;
      }

      // Phase 1: Re-instantiate CompanionWidget and verify persisted settings reload
      if (harness.phase === 1) {
        var comp2 = Qt.createComponent(Qt.resolvedUrl("CompanionWidget.qml"));
        var w2 = comp2.createObject(scene, { moduleName: "tomigarchy.companion" });
        if (!w2) {
          harness.fail("Could not instantiate second CompanionWidget for settings reload check");
          harness.finishAndExit();
          return;
        }
        harness.widget2Ref = w2;
        harness.phase = 2;
        harness.retries = 0;
        stepTimer.interval = 80;
        stepTimer.restart();
        return;
      }

      if (harness.phase === 2) {
        var w2 = harness.widget2Ref;
        if (w2.soundsEnabled !== true && harness.retries++ < 25) {
          stepTimer.interval = 80;
          stepTimer.restart();
          return;
        }
        if (w2.soundsEnabled !== true) {
          harness.fail("Reloaded soundsEnabled expected true, got " + w2.soundsEnabled);
        }
        if (w2.reducedMotion !== true) {
          harness.fail("Reloaded reducedMotion expected true, got " + w2.reducedMotion);
        }
        if (w2.petX !== 260 || w2.petY !== 180) {
          harness.fail("Reloaded pet position expected (260, 180), got (" + w2.petX + ", " + w2.petY + ")");
        }
        harness.finishAndExit();
      }
    }
  }

  Component.onCompleted: {
    console.log("Issue #124: Instantiating CompanionWidget for detached pet positioning verification...");
    var w = testableWidgetComponent.createObject(scene, { moduleName: "tomigarchy.companion" });
    if (!w) {
      fail("Could not instantiate CompanionWidget");
      finishAndExit();
      return;
    }
    harness.widgetRef = w;

    // Verify removed properties are absent and defaults are clean
    if (typeof w.petLocked !== "undefined") fail("petLocked must be removed from CompanionWidget");
    if (typeof w.petPhysicsMode !== "undefined") fail("petPhysicsMode must be removed from CompanionWidget");
    if (typeof w.petPerchedEdge !== "undefined") fail("petPerchedEdge must be removed from CompanionWidget");
    if (typeof w.petStrollEnabled !== "undefined") fail("petStrollEnabled must be removed from CompanionWidget");
    if (w.soundsEnabled !== false) fail("Default soundsEnabled must be false, got " + w.soundsEnabled);
    if (w.reducedMotion !== false) fail("Default reducedMotion must be false, got " + w.reducedMotion);

    w.companionState = "idle";
    w.detach();
    stepTimer.start();
  }

  Timer {
    interval: 10000
    running: true
    onTriggered: {
      console.error("SMOKE FAIL: Issue #124 pet positioning test timed out at phase " + harness.phase);
      harness.passed = false;
      harness.finishAndExit();
    }
  }
}
