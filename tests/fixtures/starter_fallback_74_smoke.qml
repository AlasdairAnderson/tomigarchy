import Quickshell
import Quickshell.Io
import QtQuick
import qs.Commons as Commons
import qs.Ui
import "AvatarLoader.js" as Helpers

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
      var raw = Helpers.safeJsonParse(starterManifestView.text(), null);
      var validated = Helpers.validateManifest(raw, Qt.resolvedUrl("avatars/starter").toString());
      if (!validated) {
        harness.fail("AvatarLoader.validateManifest rejected bundled starter-tomigarchy manifest");
        harness.finishAndExit();
        return;
      }
      if (validated.id !== "starter-tomigarchy" || validated.name !== "Starter Tomigarchy" || validated.frameWidth !== 64 || validated.frameHeight !== 64) {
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
          "idle:blink",
          "idle:fidget",
          "idle:read",
          "idle:sleep",
          "idle:wake",
          "stale",
          "running",
          "running:typing",
          "running:searching",
          "running:pondering",
          "attention",
          "attention:wave",
          "attention:bounce",
          "attention:tap_glass",
          "unread_outcome",
          "unread",
          "unread_outcome:celebrate",
          "failed",
          "failed:dizzy",
          "pet:drag",
          "pet:fall",
          "pet:land",
          "pet:walk"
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

        // Verify pet:walk_left / pet:walk_right automatic flipX mirroring
        starter.applyClip("pet:walk_left");
        if (starter.effectiveState !== "pet:walk" || starter.animFlipX !== true || starter.viewportFlipScaleX !== -1) {
          harness.fail("pet:walk_left must mirror pet:walk via flipX, got state=" + starter.effectiveState + ", flipX=" + starter.animFlipX);
        }
        starter.applyClip("pet:walk_right");
        if (starter.effectiveState !== "pet:walk" || starter.animFlipX !== false || starter.viewportFlipScaleX !== 1) {
          harness.fail("pet:walk_right must use unflipped pet:walk, got state=" + starter.effectiveState + ", flipX=" + starter.animFlipX);
        }

        // Verify idle loopDelayMs and one-shot next targets
        starter.applyClip("idle");
        if (starter.animLoopDelayMs <= 0) {
          harness.fail("starter-tomigarchy idle must define loopDelayMs > 0");
        }
        var oneShotChains = [
          { state: "idle:wake", next: "idle" },
          { state: "unread_outcome:celebrate", next: "unread_outcome" },
          { state: "failed:dizzy", next: "failed" },
          { state: "pet:land", next: "idle" }
        ];
        for (var c = 0; c < oneShotChains.length; c++) {
          var chain = oneShotChains[c];
          starter.applyClip(chain.state);
          if (starter.animLoop !== false || starter.animNext !== chain.next) {
            harness.fail("starter-tomigarchy " + chain.state + " must be loop:false, next:'" + chain.next + "'");
          }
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

        // Verify idle:sleep and stale render closed horizontal slits (- -)
        var slitStates = ["idle:sleep", "stale"];
        for (var s = 0; s < slitStates.length; s++) {
          fb.stateName = slitStates[s];
          if (!fb.fallbackEyesClosed || fb.fallbackLeftEyeWidth <= fb.fallbackLeftEyeHeight) {
            harness.fail("fallbackAvatar " + slitStates[s] + " must render closed horizontal slits, w=" + fb.fallbackLeftEyeWidth + ", h=" + fb.fallbackLeftEyeHeight);
          }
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
