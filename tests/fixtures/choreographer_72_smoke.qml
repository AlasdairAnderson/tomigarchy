import Quickshell
import QtQuick
import qs.Commons as Commons
import qs.Ui
import "AvatarLoader.js" as Helpers

ShellRoot {
  id: harness
  Item { id: scene; visible: true; width: 480; height: 600 }
  property bool passed: true
  property int phase: 0
  property var avatarRef: null
  property var widgetRef: null
  property var observedStates: []
  property var observedRunningStates: []
  property bool sawIdleBlink: false
  property bool sawIdleFidgetOrRead: false
  property bool sawIdleSleep: false
  property bool sawIdleWake: false
  property bool sawAttentionWave: false
  property bool sawAttentionBounce: false
  property bool sawAttentionTapGlass: false
  property int switchesBeforeSub: 0
  property int minimalBlinkCount: 0
  property var minimalAvatarRef: null

  QtObject {
    id: mockBar
    property bool barHidden: false
    property string position: "bottom"
    property int barSize: 36
    property var barSizes: ({})
    property string fontFamily: Commons.Style.font.family
    property bool vertical: false
    property color barForeground: Commons.Color.foreground
  }

  function fail(msg) {
    console.error("SMOKE FAIL: " + msg);
    harness.passed = false;
  }

  function finishAndExit() {
    if (harness.minimalAvatarRef) harness.minimalAvatarRef.destroy();
    if (harness.avatarRef) harness.avatarRef.destroy();
    if (harness.widgetRef) harness.widgetRef.destroy();
    if (harness.passed) {
      console.log("COMPANION PLUGIN DUAL-SURFACE SMOKE PASS (CHOREOGRAPHER & AUDIO ISSUE #72 VERIFIED)");
    } else {
      console.error("COMPANION PLUGIN DUAL-SURFACE SMOKE FAILED");
    }
    Quickshell.execDetached(["kill", "-TERM", String(Quickshell.processId)]);
  }

  function buildRichManifest(includeWake, includeSighOnly) {
    function clip(row, dur, loop, next) {
      var def = { row: row, frameCount: 2, frameDurations: [dur, dur], loop: loop };
      if (next) def.next = next;
      return def;
    }
    var anims = {
      idle: clip(0, 40, true),
      "idle:blink": clip(0, 25, false, "idle"),
      "idle:fidget": clip(0, 25, false, "idle"),
      "idle:read": clip(0, 35, true),
      "idle:sleep": clip(0, 50, true),
      running: clip(1, 60, true),
      "running:typing": clip(1, 60, true),
      "running:searching": clip(1, 60, true),
      "running:pondering": clip(1, 60, true),
      attention: clip(2, 40, true),
      "attention:wave": clip(2, 40, true),
      "attention:bounce": clip(2, 40, true),
      "attention:tap_glass": clip(2, 40, true),
      unread_outcome: clip(3, 40, true),
      "unread_outcome:celebrate": clip(3, 25, false, "unread_outcome"),
      failed: clip(4, 40, true)
    };
    if (includeWake) {
      anims["idle:wake"] = clip(0, 25, false);
    }
    if (includeSighOnly) {
      anims["failed:sigh"] = clip(4, 25, false, "failed");
    } else {
      anims["failed:dizzy"] = clip(4, 25, false, "failed");
    }
    return {
      schemaVersion: 1,
      id: "choreo-smoke",
      name: "Choreo Smoke",
      version: "1.0.0",
      author: "Tomigarchy",
      license: "MIT",
      spriteSheet: Qt.resolvedUrl("avatars/starter/sprites.png").toString(),
      frameWidth: 32,
      frameHeight: 32,
      fps: 10,
      scalingMode: "pixel",
      animations: anims
    };
  }

  Timer {
    id: stepTimer
    interval: 40
    repeat: false
    onTriggered: {
      var av = harness.avatarRef;

      // Phase 1: Idle progression -> blink, fidget/read, sleep
      if (harness.phase === 1) {
        if (!harness.sawIdleBlink) {
          harness.fail("Idle choreographer did not trigger idle:blink, observed=" + JSON.stringify(harness.observedStates));
        }
        if (!harness.sawIdleFidgetOrRead) {
          harness.fail("Idle choreographer did not trigger idle:fidget or idle:read, observed=" + JSON.stringify(harness.observedStates));
        }
        if (!harness.sawIdleSleep || av.effectiveState !== "idle:sleep") {
          harness.fail("Idle choreographer did not enter idle:sleep, effectiveState=" + av.effectiveState);
        }
        if (av.viewportOpacity !== 1.0) {
          harness.fail("Sub-state transitions must never dip viewport opacity, got " + av.viewportOpacity);
        }

        // Leave idle:sleep for running -> must play one-shot idle:wake then chain into running:typing
        console.log("Issue #72: Testing idle:sleep -> idle:wake -> running:typing and priority spring...");
        var springsBefore = av.prioritySpringCount;
        av.activityHint = "typing";
        av.stateName = "running";
        if (av.effectiveState !== "idle:wake") {
          harness.fail("Leaving idle:sleep with idle:wake defined must play idle:wake first, got " + av.effectiveState);
        }
        if (av.prioritySpringCount !== springsBefore + 1) {
          harness.fail("Top-level priority transition (idle -> running) must trigger 120ms squash/stretch spring");
        }
        if (av.viewportOpacity !== 1.0) {
          harness.fail("Priority state transition must have zero opacity dip, got " + av.viewportOpacity);
        }

        harness.phase = 2;
        stepTimer.interval = 120;
        stepTimer.restart();
        return;
      }

      // Phase 2: After idle:wake finishes -> running:typing, test frame-boundary hint switch & micro-cycle
      if (harness.phase === 2) {
        if (av.effectiveState !== "running:typing") {
          harness.fail("After idle:wake completes, must chain into running:typing, got " + av.effectiveState);
        }

        console.log("Issue #72: Testing frame-boundary sub-state switch (running:typing -> running:searching)...");
        var springsBeforeSub = av.prioritySpringCount;
        harness.switchesBeforeSub = av.frameBoundarySwitchCount;
        av.activityHint = "searching";
        // Must queue on pendingSubState instead of snapping mid-frame
        if (av.pendingSubState !== "running:searching") {
          harness.fail("Same-priority sub-state switch should queue pendingSubState='running:searching', got '" + av.pendingSubState + "'");
        }
        if (av.prioritySpringCount !== springsBeforeSub) {
          harness.fail("Sub-state transition within same priority must NOT trigger priority spring");
        }

        harness.phase = 3;
        stepTimer.interval = 120;
        stepTimer.restart();
        return;
      }

      // Phase 3: Confirm frame-boundary switch landed + micro-cycle weaves across running sub-states
      if (harness.phase === 3) {
        if (av.effectiveState !== "running:searching" || av.pendingSubState !== "") {
          harness.fail("Frame-boundary switch did not commit running:searching, effectiveState=" + av.effectiveState + ", pending=" + av.pendingSubState);
        }
        if (av.frameBoundarySwitchCount <= harness.switchesBeforeSub) {
          harness.fail("Expected frameBoundarySwitchCount to increment after sub-state switch");
        }
        if (av.viewportOpacity !== 1.0) {
          harness.fail("Viewport opacity must stay 1.0 across frame-boundary switch");
        }

        // Wait for running micro-cycle to weave away from running:searching
        harness.observedRunningStates = [av.effectiveState];
        harness.phase = 4;
        stepTimer.interval = 260;
        stepTimer.restart();
        return;
      }

      // Phase 4: Verify running micro-cycle occurred, then test attention escalation
      if (harness.phase === 4) {
        if (harness.observedRunningStates.length < 2) {
          harness.fail("Running choreographer did not weave micro-cycle across running sub-states, observed=" + JSON.stringify(harness.observedRunningStates));
        }

        console.log("Issue #72: Testing attention escalation (wave -> bounce -> tap_glass)...");
        av.stateName = "attention";
        if (av.effectiveState !== "attention:wave") {
          harness.fail("Entering attention must start at attention:wave, got " + av.effectiveState);
        }
        harness.phase = 5;
        stepTimer.interval = 340;
        stepTimer.restart();
        return;
      }

      // Phase 5: Verify attention escalation + test unread_outcome:celebrate & failed:dizzy
      if (harness.phase === 5) {
        if (!harness.sawAttentionWave || !harness.sawAttentionBounce || !harness.sawAttentionTapGlass) {
          harness.fail("Attention escalation incomplete: wave=" + harness.sawAttentionWave + ", bounce=" + harness.sawAttentionBounce + ", tap_glass=" + harness.sawAttentionTapGlass);
        }
        if (av.effectiveState !== "attention:tap_glass") {
          harness.fail("Attention should settle in attention:tap_glass, got " + av.effectiveState);
        }

        console.log("Issue #72: Testing unread_outcome:celebrate -> unread_outcome...");
        av.stateName = "unread_outcome";
        if (av.effectiveState !== "unread_outcome:celebrate") {
          harness.fail("Entering unread_outcome must play unread_outcome:celebrate first, got " + av.effectiveState);
        }
        harness.phase = 6;
        stepTimer.interval = 120;
        stepTimer.restart();
        return;
      }

      // Phase 6: Verify unread_outcome chained + test failed:dizzy -> failed & reducedMotion spring bypass
      if (harness.phase === 6) {
        if (av.effectiveState !== "unread_outcome") {
          harness.fail("unread_outcome:celebrate must chain into unread_outcome, got " + av.effectiveState);
        }

        console.log("Issue #72: Testing failed:dizzy -> failed and reducedMotion spring bypass...");
        av.reducedMotion = true;
        var springsWithReduced = av.prioritySpringCount;
        av.stateName = "failed";
        if (av.effectiveState !== "failed:dizzy") {
          harness.fail("Entering failed must play failed:dizzy first, got " + av.effectiveState);
        }
        if (av.prioritySpringCount !== springsWithReduced || av.viewportSpringScaleY !== 1.0) {
          harness.fail("reducedMotion=true must bypass priority spring, count=" + av.prioritySpringCount + ", scaleY=" + av.viewportSpringScaleY);
        }

        harness.phase = 7;
        stepTimer.interval = 120;
        stepTimer.restart();
        return;
      }

      // Phase 7: Verify failed chained + test failed:sigh fallback + opt-in PipeWire audio cooldown
      if (harness.phase === 7) {
        if (av.effectiveState !== "failed") {
          harness.fail("failed:dizzy must chain into failed, got " + av.effectiveState);
        }

        // Verify failed:sigh fallback when failed:dizzy is absent + SPEC-R3-C2 regression: clearing transient pet:* pose must NOT fire priority spring
        av.manifest = harness.buildRichManifest(false, true);
        av.stateName = "idle";
        av.reducedMotion = false;
        var springsBeforePet = av.prioritySpringCount;
        av.stateName = "pet:walk_left";
        av.stateName = "idle";
        if (av.prioritySpringCount !== springsBeforePet) {
          harness.fail("SPEC-R3-C2 regression: clearing transient pet:* pose back to same priority state must not fire priority spring");
        }
        av.stateName = "failed";
        if (av.effectiveState !== "failed:sigh") {
          harness.fail("When failed:dizzy is absent and failed:sigh is defined, must play failed:sigh, got " + av.effectiveState);
        }

        // Regression (SPEC-C2): pack with idle + idle:blink (no idle:fidget/idle:read) must keep blinking past idleFidgetDelayMs
        var avatarComp = Qt.createComponent(Qt.resolvedUrl("CompanionAvatar.qml"));
        var minAv = avatarComp.createObject(scene, {
          manifest: {
            schemaVersion: 1,
            id: "blink-only-smoke",
            name: "Blink Only",
            spriteSheet: Qt.resolvedUrl("avatars/starter/sprites.png").toString(),
            frameWidth: 32,
            frameHeight: 32,
            fps: 10,
            animations: {
              idle: { row: 0, frameCount: 2, frameDurations: [30, 30], loop: true },
              "idle:blink": { row: 0, frameCount: 2, frameDurations: [20, 20], loop: false, next: "idle" }
            }
          },
          stateName: "idle",
          targetSize: 32,
          visible: true,
          choreoTimings: {
            idleBlinkMinMs: 35,
            idleBlinkMaxMs: 40,
            idleFidgetDelayMs: 60,
            idleSleepDelayMs: 5000
          }
        });
        harness.minimalAvatarRef = minAv;
        minAv.onEffectiveStateChanged.connect(function() {
          if (minAv.effectiveState === "idle:blink") {
            harness.minimalBlinkCount += 1;
          }
        });

        // Test CompanionWidget opt-in PipeWire audio cues, monotonic Timer cooldown (SPEC-C1), & sub-state cues (SPEC-A1)
        console.log("Issue #72: Testing opt-in PipeWire audio cues, monotonic cooldown, & sub-state triggers...");
        var widgetComp = Qt.createComponent(Qt.resolvedUrl("CompanionWidget.qml"));
        if (widgetComp.status !== Component.Ready) {
          harness.fail("CompanionWidget load failed: " + widgetComp.errorString());
          harness.finishAndExit();
          return;
        }
        var w = widgetComp.createObject(scene, { bar: mockBar });
        harness.widgetRef = w;

        var soundDir = String(Qt.resolvedUrl(".")).replace(/^file:\/\//, "").replace(/\/$/, "");
        var soundFile = soundDir + "/test-cue.wav";
        var celebrateSoundFile = soundDir + "/test-celebrate.wav";
        w.notifications.packSoundCooldownMs = 160;
        var audioManifest = {
          schemaVersion: 1,
          id: "audio-smoke",
          name: "Audio Smoke",
          spriteSheet: Qt.resolvedUrl("avatars/starter/sprites.png").toString(),
          frameWidth: 32,
          frameHeight: 32,
          fps: 6,
          animations: {
            idle: { row: 0, frameCount: 1, fps: 2, loop: true },
            unread_outcome: { row: 3, frameCount: 2, frameDurations: [40, 40], loop: true },
            "unread_outcome:celebrate": { row: 3, frameCount: 2, frameDurations: [25, 25], loop: false, next: "unread_outcome" }
          },
          sounds: {
            attention: soundFile,
            failed: soundFile,
            unread_outcome: soundFile,
            "unread_outcome:celebrate": celebrateSoundFile,
            "pet:land": soundFile
          }
        };
        w.avatars.selectedAvatarId = "audio-smoke";
        w.avatars.addPack(audioManifest, false);

        // 1. soundsEnabled === false (default) -> must NOT trigger audio
        w.soundsEnabled = false;
        var playedDisabled = w.notifications.playAvatarStateSound("attention", false);
        if (playedDisabled !== false || w.notifications.packSoundTriggerCount !== 0) {
          harness.fail("soundsEnabled=false must not play audio or spawn subprocess");
        }

        // 2. soundsEnabled === true -> triggers audio on state entry & starts monotonic cooldown timer
        w.soundsEnabled = true;
        var played1 = w.notifications.playAvatarStateSound("attention", false);
        if (played1 !== true || w.notifications.packSoundTriggerCount !== 1 || w.notifications.lastPackSoundPath !== soundFile || !w.notifications.packSoundCooldownActive) {
          harness.fail("soundsEnabled=true must play validated state sound and activate monotonic cooldown");
        }

        // 3. While monotonic cooldown timer is active -> suppressed
        var playedCooldown = w.notifications.playAvatarStateSound("failed", false);
        if (playedCooldown !== false || w.notifications.packSoundTriggerCount !== 1) {
          harness.fail("Sound while monotonic cooldown is active must be suppressed");
        }

        // Wait for monotonic cooldown to elapse (160ms) + blink-only regression to blink multiple times
        harness.phase = 8;
        stepTimer.interval = 220;
        stepTimer.restart();
        return;
      }

      if (harness.phase === 8) {
        if (harness.minimalBlinkCount < 2) {
          harness.fail("SPEC-C2 regression: idle:blink stalled after idleFidgetDelayMs on pack without idle:fidget/idle:read, blinks=" + harness.minimalBlinkCount);
        }
        var w2 = harness.widgetRef;
        if (w2.notifications.packSoundCooldownActive) {
          harness.fail("Monotonic cooldown timer should have elapsed after 220ms");
        }
        // 4. After monotonic cooldown elapses, entering unread_outcome prefers specific unread_outcome:celebrate sound over base unread_outcome (SPEC-A1 & SPEC-R3-C1)
        w2.companionState = "unread_outcome";
        if (w2.notifications.packSoundTriggerCount !== 2 || w2.notifications.lastPackSoundState !== "unread_outcome:celebrate" || w2.notifications.lastPackSoundPath.indexOf("test-celebrate.wav") === -1) {
          harness.fail("Choreographed sub-state unread_outcome:celebrate should take precedence over base sound, count=" + w2.notifications.packSoundTriggerCount + ", state=" + w2.notifications.lastPackSoundState + ", path=" + w2.notifications.lastPackSoundPath);
        }
        harness.phase = 9;
        stepTimer.interval = 180;
        stepTimer.restart();
        return;
      }

      if (harness.phase === 9) {
        harness.finishAndExit();
      }
    }
  }

  Component.onCompleted: {
    // Pure helper checks
    if (Helpers.resolveActivityHint({ aggregate: { activityHint: "searching" } }) !== "searching") {
      harness.fail("resolveActivityHint should return 'searching'");
    }
    if (Helpers.resolveRunningSubState("pondering") !== "running:pondering") {
      harness.fail("resolveRunningSubState('pondering') mismatch");
    }
    if (Helpers.nextRunningMicroCycleState("running:typing", "typing", 0) !== "running:searching") {
      harness.fail("nextRunningMicroCycleState step 0 should cycle typing -> searching");
    }
    if (Helpers.nextRunningMicroCycleState("running:searching", "typing", 1) !== "running:typing") {
      harness.fail("nextRunningMicroCycleState should weave back to primary hint 'typing'");
    }
    if (Helpers.nextRunningMicroCycleState("running:typing", "typing", 1) !== "running:pondering") {
      harness.fail("nextRunningMicroCycleState step 1 should cycle typing -> pondering");
    }

    var avatarComp = Qt.createComponent(Qt.resolvedUrl("CompanionAvatar.qml"));
    if (avatarComp.status !== Component.Ready) {
      harness.fail("CompanionAvatar load failed: " + avatarComp.errorString());
      harness.finishAndExit();
      return;
    }

    var av = avatarComp.createObject(scene, {
      manifest: harness.buildRichManifest(true, false),
      stateName: "idle",
      targetSize: 32,
      visible: true,
      choreoTimings: {
        idleBlinkMinMs: 35,
        idleBlinkMaxMs: 45,
        idleFidgetDelayMs: 130,
        idleFidgetMinIntervalMs: 120,
        idleFidgetMaxIntervalMs: 140,
        idleReadDurationMs: 60,
        idleSleepDelayMs: 260,
        runningMicroCycleMinMs: 150,
        runningMicroCycleMaxMs: 170,
        attentionBounceDelayMs: 70,
        attentionTapGlassDelayMs: 170,
        subStateMaxWaitMs: 250
      }
    });
    harness.avatarRef = av;

    av.onEffectiveStateChanged.connect(function() {
      var st = av.effectiveState;
      harness.observedStates.push(st);
      if (st === "idle:blink") harness.sawIdleBlink = true;
      if (st === "idle:fidget" || st === "idle:read") harness.sawIdleFidgetOrRead = true;
      if (st === "idle:sleep") harness.sawIdleSleep = true;
      if (st === "idle:wake") harness.sawIdleWake = true;
      if (st === "attention:wave") harness.sawAttentionWave = true;
      if (st === "attention:bounce") harness.sawAttentionBounce = true;
      if (st === "attention:tap_glass") harness.sawAttentionTapGlass = true;
      if (harness.phase === 4 && st.indexOf("running:") === 0 && harness.observedRunningStates.indexOf(st) === -1) {
        harness.observedRunningStates.push(st);
      }
    });

    console.log("Issue #72: Testing idle choreographer (blink -> fidget/read -> sleep)...");
    harness.phase = 1;
    stepTimer.interval = 380;
    stepTimer.restart();
  }
}
