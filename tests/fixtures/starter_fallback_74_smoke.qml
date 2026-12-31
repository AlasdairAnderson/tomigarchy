import Quickshell
import Quickshell.Io
import QtQuick
import qs.Commons as Commons
import qs.Ui
import "AvatarLoader.js" as Helpers
import "SessionState.js" as SessionState

ShellRoot {
  id: harness
  Item { id: scene; visible: true; width: 320; height: 320 }
  property bool passed: true
  property int phase: 0
  property var starterAvatarRef: null
  property var fallbackAvatarRef: null
  property bool sawFallbackBlinkClosed: false
  property bool sawFallbackSpringStretch: false

  function fail(msg) {
    console.error("SMOKE FAIL: " + msg);
    harness.passed = false;
  }

  function finishAndExit() {
    if (harness.starterAvatarRef) harness.starterAvatarRef.destroy();
    if (harness.fallbackAvatarRef) harness.fallbackAvatarRef.destroy();
    if (harness.passed) {
      console.log("COMPANION PLUGIN DUAL-SURFACE SMOKE PASS (STARTER PACK & FALLBACK AVATAR ISSUE #74 VERIFIED)");
    } else {
      console.error("COMPANION PLUGIN DUAL-SURFACE SMOKE FAILED");
    }
    Quickshell.execDetached(["kill", "-TERM", String(Quickshell.processId)]);
  }

  FileView {
    id: starterManifestView
    path: Qt.resolvedUrl("avatars/starter/avatar.json").toString().replace(/^file:\/\//, "")
    watchChanges: false
    onLoaded: {
      var raw = SessionState.safeJsonParse(starterManifestView.text(), null);
      if (!raw || !raw.animations || !raw.spriteSheet) {
        harness.fail("Failed to parse bundled starter-tomigarchy manifest");
        harness.finishAndExit();
        return;
      }
      var validated = Object.assign({}, raw, {
        spriteSheet: Qt.resolvedUrl("avatars/starter").toString() + "/" + raw.spriteSheet
      });
      if (validated.id !== "starter-tomigarchy" || validated.name !== "Starter Tomigarchy" || validated.frameWidth !== 80 || validated.frameHeight !== 80) {
        harness.fail("Unexpected bundled starter manifest metadata: id=" + validated.id + ", name=" + validated.name + ", frame=" + validated.frameWidth + "x" + validated.frameHeight);
      }

      var avatarComp = Qt.createComponent(Qt.resolvedUrl("CompanionAvatar.qml"));
      if (avatarComp.status !== Component.Ready) {
        harness.fail("Failed to load CompanionAvatar.qml: " + avatarComp.errorString());
        harness.finishAndExit();
        return;
      }

      harness.starterAvatarRef = avatarComp.createObject(scene, {
        manifest: validated,
        stateName: "idle",
        choreographerEnabled: false,
        targetSize: 48
      });

      harness.fallbackAvatarRef = avatarComp.createObject(scene, {
        manifest: null,
        stateName: "idle",
        choreographerEnabled: true,
        choreoTimings: {
          idleBlinkMinMs: 25,
          idleBlinkMaxMs: 30,
          fallbackBlinkIntervalMs: 45,
          fallbackBlinkDurationMs: 40
        },
        targetSize: 48
      });

      function checkFallbackBlinkSlit() {
        if (harness.fallbackAvatarRef && harness.fallbackAvatarRef.fallbackBlinkActive && harness.fallbackAvatarRef.fallbackEyesClosed) {
          if (harness.fallbackAvatarRef.fallbackLeftEyeWidth > harness.fallbackAvatarRef.fallbackLeftEyeHeight) {
            harness.sawFallbackBlinkClosed = true;
          }
        }
      }
      harness.fallbackAvatarRef.onFallbackEyesClosedChanged.connect(checkFallbackBlinkSlit);
      harness.fallbackAvatarRef.onFallbackLeftEyeWidthChanged.connect(checkFallbackBlinkSlit);

      harness.fallbackAvatarRef.onFallbackSpringScaleYChanged.connect(function() {
        if (harness.fallbackAvatarRef && harness.fallbackAvatarRef.fallbackSpringScaleY > 1.01) {
          harness.sawFallbackSpringStretch = true;
        }
      });

      harness.phase = 1;
      stepTimer.interval = 220;
      stepTimer.restart();
    }
  }

  Timer {
    id: stepTimer
    interval: 220
    repeat: false
    onTriggered: {
      var starter = harness.starterAvatarRef;
      var fb = harness.fallbackAvatarRef;

      if (harness.phase === 1) {
        console.log("Issue #74: Verifying bundled starter-tomigarchy canonical states & sheet bounds...");
        var expectedStates = [
          "idle",
          "idle:fidget",
          "idle:read",
          "idle:look",
          "idle:music",
          "idle:stretch",
          "idle:sleep",
          "idle:wake",
          "running",
          "running:typing",
          "running:searching",
          "running:pondering",
          "attention",
          "attention:wave",
          "attention:bounce",
          "unread_outcome",
          "unread",
          "unread_outcome:celebrate",
          "failed",
          "failed:dizzy",
          "pet:drag"
        ];
        for (var i = 0; i < expectedStates.length; i++) {
          var st = expectedStates[i];
          var resolved = Helpers.resolveAnimation(starter.manifest, st, starter.sheetMetrics);
          if (resolved.effectiveState !== st) {
            harness.fail("AvatarLoader.resolveAnimation failed to resolve '" + st + "' in-bounds, got effectiveState=" + resolved.effectiveState);
          }
          var coords = Helpers.computeFrameCoords(resolved, 0, starter.sheetMetrics);
          if (coords.outOfBounds) {
            harness.fail("starter-tomigarchy state '" + st + "' reported outOfBounds");
          }
          starter.applyClip(st);
          if (starter.effectiveState !== st || starter.frameCoords.outOfBounds) {
            harness.fail("CompanionAvatar failed to apply '" + st + "' in-bounds, got effectiveState=" + starter.effectiveState);
          }
        }

        // Verify omitted perch poses fall back gracefully to idle
        starter.applyClip("pet:walk_left");
        if (starter.effectiveState !== "idle") {
          harness.fail("Omitted pet:walk_left on starter-tomigarchy must fall back to idle, got " + starter.effectiveState);
        }

        // Verify idle loopDelayMs and one-shot next targets
        starter.applyClip("idle");
        if (starter.animLoopDelayMs <= 0) {
          harness.fail("starter-tomigarchy idle must define loopDelayMs > 0");
        }
        var oneShotChains = [
          { state: "idle:fidget", next: "idle" },
          { state: "idle:look", next: "idle" },
          { state: "idle:music", next: "idle" },
          { state: "idle:stretch", next: "idle" },
          { state: "idle:wake", next: "idle" },
          { state: "unread_outcome:celebrate", next: "unread_outcome" },
          { state: "failed:dizzy", next: "failed" }
        ];
        for (var c = 0; c < oneShotChains.length; c++) {
          var chain = oneShotChains[c];
          starter.applyClip(chain.state);
          if (starter.animLoop !== false || starter.animNext !== chain.next) {
            harness.fail("starter-tomigarchy " + chain.state + " must be loop:false, next:'" + chain.next + "'");
          }
        }

        // Issue #122: Verify idle activity rotation covers all 5 Starter Tomigarchy idle activities
        var idleActivities = Helpers.availableIdleActivities(starter.manifest);
        var expectedIdleActivities = ["idle:fidget", "idle:look", "idle:read", "idle:music", "idle:stretch"];
        if (idleActivities.length !== expectedIdleActivities.length) {
          harness.fail("Expected 5 Starter Tomigarchy idle activities, got " + JSON.stringify(idleActivities));
        }
        for (var ia = 0; ia < expectedIdleActivities.length; ia++) {
          var nextAct = Helpers.nextIdleActivityState(starter.manifest, ia);
          if (nextAct !== expectedIdleActivities[ia]) {
            harness.fail("Expected idle activity[" + ia + "]=" + expectedIdleActivities[ia] + ", got " + nextAct);
          }
        }
        if (Helpers.nextIdleActivityState(starter.manifest, expectedIdleActivities.length) !== expectedIdleActivities[0]) {
          harness.fail("Idle activity rotation must wrap back to first activity");
        }
        if (!Helpers.isAnimationLooping(starter.manifest, "idle:read") || Helpers.isAnimationLooping(starter.manifest, "idle:fidget")) {
          harness.fail("isAnimationLooping must return true for idle:read and false for one-shot idle:fidget");
        }

        // Issue #122: Verify resolveCompanionState & statusSummary stay in Idle and never contradict Connected badge
        if (SessionState.resolveCompanionState(null) !== "idle") {
          harness.fail("resolveCompanionState(null) must return 'idle'");
        }
        if (SessionState.statusSummary(null) !== "Waiting for daemon") {
          harness.fail("statusSummary(null) must return 'Waiting for daemon'");
        }
        var offlineSnap = {
          generatedAt: "2020-01-01T00:00:00.000Z",
          engine: { connected: false },
          aggregate: { priority: "attention", freshness: "stale", counts: { total: 1, attention: 1, idle: 0 } }
        };
        if (SessionState.resolveCompanionState(offlineSnap) !== "idle") {
          harness.fail("Disconnected snapshot must stay in 'idle', got " + SessionState.resolveCompanionState(offlineSnap));
        }
        if (SessionState.statusSummary(offlineSnap) !== "Waiting for daemon") {
          harness.fail("Disconnected snapshot summary must be 'Waiting for daemon', got " + SessionState.statusSummary(offlineSnap));
        }
        var oldConnectedIdleSnap = {
          generatedAt: "2020-01-01T00:00:00.000Z",
          engine: { connected: true },
          aggregate: { priority: "idle", freshness: "current", counts: { total: 0, idle: 0 } }
        };
        if (SessionState.resolveCompanionState(oldConnectedIdleSnap) !== "idle") {
          harness.fail("Old connected idle snapshot (>30s) must stay in 'idle', got " + SessionState.resolveCompanionState(oldConnectedIdleSnap));
        }
        if (SessionState.statusSummary(oldConnectedIdleSnap) !== "Idle") {
          harness.fail("Old connected idle snapshot (>30s) must report 'Idle', got " + SessionState.statusSummary(oldConnectedIdleSnap));
        }
        var oldConnectedRunningSnap = {
          generatedAt: "2020-01-01T00:00:00.000Z",
          engine: { connected: true },
          aggregate: { priority: "running", freshness: "stale", counts: { total: 2, running: 2, idle: 0 } }
        };
        if (SessionState.resolveCompanionState(oldConnectedRunningSnap) !== "running") {
          harness.fail("Old connected running snapshot must stay in 'running', got " + SessionState.resolveCompanionState(oldConnectedRunningSnap));
        }
        if (SessionState.statusSummary(oldConnectedRunningSnap) !== "2 Running") {
          harness.fail("Old connected running snapshot must report '2 Running', got " + SessionState.statusSummary(oldConnectedRunningSnap));
        }

        console.log("Issue #74: Verifying procedural fallbackAvatar blinks, reducedMotion, sleeping slits, and transition spring...");
        if (!fb.fallbackVisible) {
          harness.fail("fallbackAvatar must be visible when manifest/spriteSheet is absent");
        }
        if (fb.fallbackBlinkCount < 1 || !harness.sawFallbackBlinkClosed) {
          harness.fail("fallbackAvatar did not animate periodic idle eye blinks (count=" + fb.fallbackBlinkCount + ", sawClosed=" + harness.sawFallbackBlinkClosed + ")");
        }

        // Verify choreographer idle:blink on null manifest never locks fallback eyes permanently closed
        // and reducedMotion suppresses procedural fallback blinks
        fb.reducedMotion = true;
        if (fb.fallbackEyesClosed) {
          harness.fail("fallbackAvatar eyes must remain open (not stuck closed) when reducedMotion=true in idle");
        }
        var blinkCountWhenReduced = fb.fallbackBlinkCount;

        // Verify idle:sleep renders closed horizontal slits (- -)
        fb.stateName = "idle:sleep";
        if (!fb.fallbackEyesClosed || fb.fallbackLeftEyeWidth <= fb.fallbackLeftEyeHeight) {
          harness.fail("fallbackAvatar idle:sleep must render closed horizontal slits, w=" + fb.fallbackLeftEyeWidth + ", h=" + fb.fallbackLeftEyeHeight);
        }

        // Re-enable motion and verify top-level priority transition triggers squash/stretch spring on fallbackAvatar
        fb.reducedMotion = false;
        if (fb.fallbackBlinkCount !== blinkCountWhenReduced) {
          harness.fail("fallbackAvatar must not blink while reducedMotion=true");
        }
        var springsBefore = fb.prioritySpringCount;
        harness.sawFallbackSpringStretch = false;
        fb.stateName = "attention";
        if (fb.prioritySpringCount !== springsBefore + 1) {
          harness.fail("fallbackAvatar priority state transition must trigger squash/stretch spring");
        }
        if (fb.fallbackEyesClosed || fb.fallbackLeftEyeWidth !== fb.fallbackLeftEyeHeight) {
          harness.fail("fallbackAvatar attention must open circular eyes, w=" + fb.fallbackLeftEyeWidth + ", h=" + fb.fallbackLeftEyeHeight);
        }

        harness.phase = 2;
        stepTimer.interval = 180;
        stepTimer.restart();
        return;
      }

      if (harness.phase === 2) {
        if (!harness.sawFallbackSpringStretch) {
          harness.fail("fallbackAvatar did not reflect transition squash/stretch spring on fallbackSpringScaleY");
        }
        if (Math.abs(fb.fallbackSpringScaleY - 1.0) > 0.01) {
          harness.fail("fallbackAvatar spring did not settle back to 1.0, got " + fb.fallbackSpringScaleY);
        }
        harness.finishAndExit();
      }
    }
  }

  Timer {
    interval: 12000
    running: true
    onTriggered: {
      console.error("COMPANION PLUGIN TIMEOUT SHUTDOWN (ISSUE #74)");
      Quickshell.execDetached(["kill", "-TERM", String(Quickshell.processId)]);
    }
  }
}
