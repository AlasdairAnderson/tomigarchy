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
  property var observedPoses: []
  property real freeStartX: 0
  property real freeStartY: 0
  property real strollStartX: 0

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
      console.log("COMPANION PLUGIN DUAL-SURFACE SMOKE PASS (PET PHYSICS ISSUE #73 VERIFIED)");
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

        pw.onPetPoseOverrideChanged.connect(function() {
          harness.observedPoses.push(pw.petPoseOverride);
        });

        // --- Test 0: Fresh detach initial placement perches on bottom floor (Issue #70 F-1 regression) ---
        console.log("Issue #73: Verifying initial detached perch placement on bottom floor...");
        if (Math.abs(pw.petItemRef.y - pw.floorY) > 1.0) {
          harness.fail("Fresh detached pet in perch/bottom mode must land on floorY=" + pw.floorY + ", got y=" + pw.petItemRef.y);
        }
        if (pw.petItemRef.x <= pw.leftEdgeX + 40) {
          harness.fail("Fresh detached pet must not be pinned to left edge, got x=" + pw.petItemRef.x + " (width=" + pw.width + ", rightEdgeX=" + pw.rightEdgeX + ")");
        }
        var prevState = w.companionState;
        w.companionState = "idle";
        if (!pw.canAutonomousStroll) {
          harness.fail("Fresh detached idle pet perched on bottom floor must allow autonomous strolling");
        }
        w.companionState = prevState;

        // --- Test 1: Perch mode drag + throw velocity + gravity drop onto bar-aware floor ---
        console.log("Issue #73: Testing perch mode drag, gravity drop, and bar-aware floor...");
        mockBar.position = "bottom";
        mockBar.barSize = 36;
        var expectedFloorY = pw.height - pw.petSize - 36;
        if (Math.abs(pw.floorY - expectedFloorY) > 0.5) {
          harness.fail("floorY mismatch: expected " + expectedFloorY + ", got " + pw.floorY);
        }

        pw.petItemRef.x = 300;
        pw.petItemRef.y = 120;
        pw.beginDrag();
        if (pw.petPoseOverride !== "pet:drag" || pw.avatarSpriteRef.effectiveRequestedState !== "pet:drag") {
          harness.fail("Dragging must set pet:drag pose override, got " + pw.petPoseOverride);
        }

        var dropResult = pw.releasePet(260, -120);
        if (dropResult !== "falling" || pw.petPoseOverride !== "pet:fall" || !pw.physicsActive) {
          harness.fail("Mid-screen release in perch mode must enter pet:fall gravity drop, got " + dropResult + " / " + pw.petPoseOverride);
        }

        harness.phase = 1;
        harness.retries = 0;
        stepTimer.interval = 40;
        stepTimer.restart();
        return;
      }

      // Phase 1: Wait for gravity drop to land on bar-aware floor
      if (harness.phase === 1) {
        if (pw.physicsActive && harness.retries++ < 60) {
          stepTimer.interval = 40;
          stepTimer.restart();
          return;
        }
        if (pw.physicsActive) {
          harness.fail("Gravity drop did not land within timeout");
          harness.finishAndExit();
          return;
        }
        if (Math.abs(pw.petItemRef.y - pw.floorY) > 1) {
          harness.fail("Pet did not land on bar-aware floorY=" + pw.floorY + ", landed at y=" + pw.petItemRef.y);
        }
        if (pw.petItemRef.x <= 300) {
          harness.fail("Horizontal throw velocity was not applied during gravity drop, x=" + pw.petItemRef.x);
        }
        if (harness.observedPoses.indexOf("pet:land") === -1) {
          harness.fail("Landing on floor did not trigger pet:land pose, observed=" + JSON.stringify(harness.observedPoses));
        }
        if (w.petPerchedEdge !== "bottom" || Math.abs(w.petY - Math.round(pw.floorY)) > 1) {
          harness.fail("Landing did not persist petY/petPerchedEdge: edge=" + w.petPerchedEdge + ", petY=" + w.petY);
        }

        // --- Test 2: Magnetic edge latching (top, left, right within 24px) ---
        console.log("Issue #73: Testing magnetic edge latching (top, left, right)...");
        pw.petItemRef.x = 400;
        pw.petItemRef.y = 18;
        var topRes = pw.releasePet(0, 0);
        if (topRes !== "latched-top" || pw.petItemRef.y !== pw.topEdgeY || w.petPerchedEdge !== "top" || pw.petPoseOverride !== "pet:land") {
          harness.fail("Top edge latch failed: res=" + topRes + ", y=" + pw.petItemRef.y + ", edge=" + w.petPerchedEdge);
        }

        pw.petItemRef.x = 16;
        pw.petItemRef.y = 260;
        var leftRes = pw.releasePet(0, 0);
        if (leftRes !== "latched-left" || pw.petItemRef.x !== pw.leftEdgeX || w.petPerchedEdge !== "left" || pw.petPoseOverride !== "pet:land") {
          harness.fail("Left edge latch failed: res=" + leftRes + ", x=" + pw.petItemRef.x + ", edge=" + w.petPerchedEdge);
        }

        pw.petItemRef.x = pw.rightEdgeX - 16;
        pw.petItemRef.y = 260;
        var rightRes = pw.releasePet(0, 0);
        if (rightRes !== "latched-right" || pw.petItemRef.x !== pw.rightEdgeX || w.petPerchedEdge !== "right" || pw.petPoseOverride !== "pet:land") {
          harness.fail("Right edge latch failed: res=" + rightRes + ", x=" + pw.petItemRef.x + ", edge=" + w.petPerchedEdge);
        }
        // Regression (R3-SPEC-C1): interrupting pet:land or pet:fall clears stale pose override
        pw.stopLandPose();
        if (pw.petPoseOverride !== "") {
          harness.fail("stopLandPose() must clear pet:land pose override, got " + pw.petPoseOverride);
        }
        pw.petPoseOverride = "pet:fall";
        pw.stopPhysics();
        if (pw.petPoseOverride !== "") {
          harness.fail("stopPhysics() must clear pet:fall pose override, got " + pw.petPoseOverride);
        }

        // --- Test 3: Multi-monitor horizontal edge handoff (within 12px of usable edges, including with vertical bar) ---
        console.log("Issue #73: Testing multi-monitor horizontal edge handoff...");
        pw.screenCountOverride = 2;
        pw.petItemRef.x = pw.rightEdgeX - 8;
        pw.petItemRef.y = 240;
        var handoffR = pw.releasePet(0, 0);
        if (handoffR !== "handoff-right" || harness.screenCycleCount !== 1 || pw.petItemRef.y !== 240 || pw.petItemRef.x > 40) {
          harness.fail("Right-edge monitor handoff failed: res=" + handoffR + ", cycles=" + harness.screenCycleCount + ", x=" + pw.petItemRef.x + ", y=" + pw.petItemRef.y);
        }
        // Regression (SPEC-C2): mid-air handoff must not enable autonomous floor strolling while floating
        w.petPerchedEdge = "bottom";
        if (pw.canAutonomousStroll) {
          harness.fail("Mid-air pet after multi-monitor handoff must not allow autonomous floor strolling");
        }

        // Regression (SPEC-C1): vertical left bar (>12px) must not block left-edge multi-monitor handoff
        mockBar.position = "left";
        mockBar.barSize = 28;
        pw.petItemRef.x = pw.leftEdgeX + 8;
        pw.petItemRef.y = 280;
        var handoffL = pw.releasePet(0, 0);
        if (handoffL !== "handoff-left" || harness.screenCycleCount !== 2 || pw.petItemRef.y !== 280 || pw.petItemRef.x < pw.width - pw.petSize - 40) {
          harness.fail("Left-edge monitor handoff with vertical bar failed: res=" + handoffL + ", cycles=" + harness.screenCycleCount + ", x=" + pw.petItemRef.x + ", y=" + pw.petItemRef.y);
        }
        mockBar.position = "bottom";
        mockBar.barSize = 36;
        pw.screenCountOverride = -1;

        // --- Test 4: Free-float mode damped inertia settle in 2D without gravity drop ---
        console.log("Issue #73: Testing free mode 2D placement without gravity drop...");
        w.petPhysicsMode = "free";
        pw.petItemRef.x = 320;
        pw.petItemRef.y = 220;
        harness.freeStartX = pw.petItemRef.x;
        harness.freeStartY = pw.petItemRef.y;
        var freeRes = pw.releasePet(180, -80);
        if (freeRes !== "free-inertia" || !pw.physicsActive) {
          harness.fail("Free mode release with velocity must run damped inertia settle, got " + freeRes);
        }

        harness.phase = 2;
        harness.retries = 0;
        stepTimer.interval = 40;
        stepTimer.restart();
        return;
      }

      // Phase 2: Verify free mode settled in 2D, then test autonomous idle strolling
      if (harness.phase === 2) {
        if (pw.physicsActive && harness.retries++ < 30) {
          stepTimer.interval = 40;
          stepTimer.restart();
          return;
        }
        if (pw.physicsActive) {
          harness.fail("Free mode inertia settle did not finish within timeout");
          harness.finishAndExit();
          return;
        }
        if (pw.petItemRef.y >= pw.floorY - 100) {
          harness.fail("Free mode must NOT fall to bottom floor, y=" + pw.petItemRef.y + ", floorY=" + pw.floorY);
        }
        if (pw.petItemRef.x <= harness.freeStartX) {
          harness.fail("Free mode inertia did not carry horizontal throw velocity, x=" + pw.petItemRef.x);
        }
        if (Math.abs(w.petX - Math.round(pw.petItemRef.x)) > 1 || Math.abs(w.petY - Math.round(pw.petItemRef.y)) > 1) {
          harness.fail("Free mode did not persist 2D coordinates: petX=" + w.petX + ", petY=" + w.petY);
        }

        // --- Test 5: Autonomous idle floor stroll & gating ---
        console.log("Issue #73: Testing autonomous idle floor stroll and interruption gating...");
        w.petPhysicsMode = "perch";
        w.petPerchedEdge = "bottom";
        w.companionState = "idle";
        w.petStrollEnabled = true;
        w.reducedMotion = false;
        pw.overlayOpen = false;
        pw.petItemRef.x = 400;
        pw.petItemRef.y = pw.floorY;
        pw.petPoseOverride = "";
        harness.strollStartX = pw.petItemRef.x;

        if (!pw.canAutonomousStroll) {
          harness.fail("canAutonomousStroll must be true when perched on bottom in idle state");
        }
        var startedR = pw.startAutonomousStroll(1, 80);
        if (!startedR || !pw.strollingActive || pw.petPoseOverride !== "pet:walk_right") {
          harness.fail("Autonomous stroll right did not start with pet:walk_right, started=" + startedR + ", pose=" + pw.petPoseOverride);
        }

        harness.phase = 3;
        harness.retries = 0;
        stepTimer.interval = 90;
        stepTimer.restart();
        return;
      }

      // Phase 3: Verify stroll moved pet, test interruptions & gating, then persist settings
      if (harness.phase === 3) {
        if (pw.petItemRef.x <= harness.strollStartX) {
          harness.fail("Autonomous stroll did not advance pet horizontally, x=" + pw.petItemRef.x);
        }

        // Overlay open stops strolling immediately
        pw.overlayOpen = true;
        if (pw.strollingActive || pw.petPoseOverride !== "") {
          harness.fail("Opening overlay must stop strolling and restore pose immediately");
        }
        pw.overlayOpen = false;

        // Walk left pose check + petStrollEnabled=false gate
        var startedL = pw.startAutonomousStroll(-1, 80);
        if (!startedL || pw.petPoseOverride !== "pet:walk_left") {
          harness.fail("Autonomous stroll left must use pet:walk_left, got " + pw.petPoseOverride);
        }
        w.petStrollEnabled = false;
        if (pw.strollingActive || pw.canAutonomousStroll || pw.startAutonomousStroll(1, 60)) {
          harness.fail("petStrollEnabled=false must stop and block autonomous strolling");
        }

        // reducedMotion=true gate
        w.petStrollEnabled = true;
        w.reducedMotion = true;
        if (pw.canAutonomousStroll || pw.startAutonomousStroll(1, 60)) {
          harness.fail("reducedMotion=true must block autonomous strolling");
        }

        // non-idle state gate
        w.reducedMotion = false;
        w.companionState = "running";
        if (pw.canAutonomousStroll) {
          harness.fail("non-idle companionState must block autonomous strolling");
        }

        // non-bottom perched edge gate
        w.companionState = "idle";
        w.petPerchedEdge = "left";
        if (pw.canAutonomousStroll) {
          harness.fail("non-bottom petPerchedEdge must block autonomous strolling");
        }

        // --- Test 6: Persist new settings and reload in a fresh CompanionWidget ---
        console.log("Issue #73: Testing settings persistence and reload...");
        w.petPhysicsMode = "free";
        w.petPerchedEdge = "top";
        w.petStrollEnabled = false;
        w.soundsEnabled = true;
        w.reducedMotion = true;
        w.performSaveSettings();

        harness.phase = 4;
        harness.retries = 0;
        stepTimer.interval = 250;
        stepTimer.restart();
        return;
      }

      // Phase 4: Re-instantiate CompanionWidget and verify persisted settings reload
      if (harness.phase === 4) {
        var comp2 = Qt.createComponent(Qt.resolvedUrl("CompanionWidget.qml"));
        var w2 = comp2.createObject(scene, { moduleName: "tomigarchy.companion" });
        if (!w2) {
          harness.fail("Could not instantiate second CompanionWidget for settings reload check");
          harness.finishAndExit();
          return;
        }
        harness.widget2Ref = w2;
        harness.phase = 5;
        harness.retries = 0;
        stepTimer.interval = 80;
        stepTimer.restart();
        return;
      }

      if (harness.phase === 5) {
        var w2 = harness.widget2Ref;
        if (w2.petPhysicsMode !== "free" && harness.retries++ < 25) {
          stepTimer.interval = 80;
          stepTimer.restart();
          return;
        }
        if (w2.petPhysicsMode !== "free") {
          harness.fail("Reloaded petPhysicsMode expected 'free', got '" + w2.petPhysicsMode + "'");
        }
        if (w2.petPerchedEdge !== "top") {
          harness.fail("Reloaded petPerchedEdge expected 'top', got '" + w2.petPerchedEdge + "'");
        }
        if (w2.petStrollEnabled !== false) {
          harness.fail("Reloaded petStrollEnabled expected false, got " + w2.petStrollEnabled);
        }
        if (w2.soundsEnabled !== true) {
          harness.fail("Reloaded soundsEnabled expected true, got " + w2.soundsEnabled);
        }
        if (w2.reducedMotion !== true) {
          harness.fail("Reloaded reducedMotion expected true, got " + w2.reducedMotion);
        }
        harness.finishAndExit();
      }
    }
  }

  Component.onCompleted: {
    console.log("Issue #73: Instantiating CompanionWidget for detached pet physics verification...");
    var w = testableWidgetComponent.createObject(scene, { moduleName: "tomigarchy.companion" });
    if (!w) {
      fail("Could not instantiate CompanionWidget");
      finishAndExit();
      return;
    }
    harness.widgetRef = w;

    // Verify defaults before detaching (free placement, no autonomous stroll)
    if (w.petPhysicsMode !== "free") fail("Default petPhysicsMode must be 'free', got " + w.petPhysicsMode);
    if (w.petPerchedEdge !== "bottom") fail("Default petPerchedEdge must be 'bottom', got " + w.petPerchedEdge);
    if (w.petStrollEnabled !== false) fail("Default petStrollEnabled must be false, got " + w.petStrollEnabled);
    if (w.soundsEnabled !== false) fail("Default soundsEnabled must be false, got " + w.soundsEnabled);
    if (w.reducedMotion !== false) fail("Default reducedMotion must be false, got " + w.reducedMotion);

    // Explicitly enable opt-in perch + stroll mode to exercise gravity, edge latch, and stroll physics
    w.petPhysicsMode = "perch";
    w.petStrollEnabled = true;

    w.companionState = "idle";
    w.detach();
    stepTimer.start();
  }

  Timer {
    interval: 10000
    running: true
    onTriggered: {
      console.error("SMOKE FAIL: Issue #73 pet physics test timed out at phase " + harness.phase);
      harness.passed = false;
      harness.finishAndExit();
    }
  }
}
