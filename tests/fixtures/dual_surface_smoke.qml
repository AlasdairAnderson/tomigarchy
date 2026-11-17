import Quickshell
import QtQuick
import qs.Commons as Commons
import qs.Ui
import "AvatarLoader.js" as Loader

ShellRoot {
  id: harness
  Item { id: scene; visible: false }
  property bool passed: true

  Component.onCompleted: {
    console.log("Loading CompanionWidget component...");
    var component = Qt.createComponent(Qt.resolvedUrl("CompanionWidget.qml"));
    if (component.status !== Component.Ready) {
      console.error("SMOKE FAIL: CompanionWidget: " + component.errorString());
      harness.passed = false;
      Quickshell.execDetached(["kill", "-TERM", String(Quickshell.processId)]);
      return;
    }

    // --- Cycle 1: Instantiation in Docked Mode ---
    console.log("Cycle 1: Instantiating CompanionWidget in Docked mode...");
    var instance1 = component.createObject(scene, {
      moduleName: "tomigarchy.companion"
    });

    if (!instance1) {
      console.error("SMOKE FAIL: could not instantiate CompanionWidget (cycle 1)");
      harness.passed = false;
      Quickshell.execDetached(["kill", "-TERM", String(Quickshell.processId)]);
      return;
    }

    if (instance1.moduleName !== "tomigarchy.companion") {
      console.error("SMOKE FAIL: unexpected moduleName in cycle 1: " + instance1.moduleName);
      harness.passed = false;
    }

    if (instance1.detached !== false) {
      console.error("SMOKE FAIL: initial mode must be docked (detached === false)");
      harness.passed = false;
    }

    // --- Verify UI vocabulary: Tomigarchy & Docked/Detached surfaces ---
    console.log("Cycle 1: Testing UI surface vocabulary in tooltipText: " + instance1.tooltipText);
    if (instance1.tooltipText.indexOf("Docked Tomigarchy") === -1) {
      console.error("SMOKE FAIL: docked tooltip must contain 'Docked Tomigarchy', got: " + instance1.tooltipText);
      harness.passed = false;
    }
    if (instance1.tooltipText.toLowerCase().indexOf("companion") !== -1 || instance1.tooltipText.toLowerCase().indexOf("pet") !== -1) {
      console.error("SMOKE FAIL: tooltipText must retire companion/pet, got: " + instance1.tooltipText);
      harness.passed = false;
    }

    if (typeof instance1.stopSubject !== "function") {
      console.error("SMOKE FAIL: stopSubject must be a function on CompanionWidget");
      harness.passed = false;
    }
    if (typeof instance1.promptSubject !== "function") {
      console.error("SMOKE FAIL: promptSubject must be a function on CompanionWidget");
      harness.passed = false;
    }

    // --- Test Detach to Desktop Pet Mode ---
    console.log("Cycle 1: Testing detach to desktop mode...");
    instance1.detach();
    if (!instance1.detached) {
      console.error("SMOKE FAIL: instance.detached should be true after detach()");
      harness.passed = false;
    }
    if (instance1.tooltipText.indexOf("Detached Tomigarchy") === -1) {
      console.error("SMOKE FAIL: detached tooltip must contain 'Detached Tomigarchy', got: " + instance1.tooltipText);
      harness.passed = false;
    }

    // --- Test Drag / Position Persistence ---
    console.log("Cycle 1: Testing pet position update...");
    instance1.updatePetPosition(220, 340);
    if (instance1.petX !== 220 || instance1.petY !== 340) {
      console.error("SMOKE FAIL: pet coordinates mismatch: " + instance1.petX + ", " + instance1.petY);
      harness.passed = false;
    }

    // --- Test Dock back to Bar ---
    console.log("Cycle 1: Testing dock back to bar...");
    instance1.dock();
    if (instance1.detached !== false) {
      console.error("SMOKE FAIL: instance.detached should be false after dock()");
      harness.passed = false;
    }

    // --- Test Toggle Detached ---
    console.log("Cycle 1: Testing toggleDetached()...");
    instance1.toggleDetached();
    if (instance1.detached !== true) {
      console.error("SMOKE FAIL: instance.detached should be true after first toggleDetached()");
      harness.passed = false;
    }
    instance1.toggleDetached();
    if (instance1.detached !== false) {
      console.error("SMOKE FAIL: instance.detached should be false after second toggleDetached()");
      harness.passed = false;
    }

    // --- Test Destroy while Detached ---
    console.log("Cycle 1: Testing clean destruction while detached...");
    instance1.detach();
    instance1.destroy();

    // --- Cycle 2: Repeatable reload ---
    console.log("Cycle 2: Re-instantiating CompanionWidget (repeatable reload)...");
    var instance2 = component.createObject(scene, {
      moduleName: "tomigarchy.companion"
    });

    if (!instance2) {
      console.error("SMOKE FAIL: could not instantiate CompanionWidget (cycle 2)");
      harness.passed = false;
      Quickshell.execDetached(["kill", "-TERM", String(Quickshell.processId)]);
      return;
    }

    if (instance2.moduleName !== "tomigarchy.companion") {
      console.error("SMOKE FAIL: unexpected moduleName in cycle 2: " + instance2.moduleName);
      harness.passed = false;
    }

    console.log("Cycle 2: Destroying CompanionWidget...");
    instance2.destroy();

    // --- Cycle 3: Verify CompanionTrayContent instantiation and vocabulary ---
    console.log("Cycle 3: Testing CompanionTrayContent component...");
    var trayComponent = Qt.createComponent(Qt.resolvedUrl("CompanionTrayContent.qml"));
    if (trayComponent.status !== Component.Ready) {
      console.error("SMOKE FAIL: CompanionTrayContent: " + trayComponent.errorString());
      harness.passed = false;
      Quickshell.execDetached(["kill", "-TERM", String(Quickshell.processId)]);
      return;
    }
    var trayInstance = trayComponent.createObject(scene, {
      snapshot: {
        engine: { connected: true, mode: "managed-headless" },
        aggregate: { priority: "running" },
        subjects: [
          {
            id: "chat-running",
            title: "Running Chat",
            execution: "running",
            coverage: "managed",
            freshness: "current",
            capabilities: ["prompt", "stop"],
            attention: []
          },
          {
            id: "chat-idle",
            title: "Idle Chat",
            execution: "idle",
            coverage: "managed",
            freshness: "current",
            capabilities: ["prompt"],
            attention: []
          }
        ]
      }
    });
    if (!trayInstance) {
      console.error("SMOKE FAIL: could not instantiate CompanionTrayContent");
      harness.passed = false;
      Quickshell.execDetached(["kill", "-TERM", String(Quickshell.processId)]);
      return;
    }
    console.log("Cycle 3: CompanionTrayContent instantiated successfully.");
    trayInstance.destroy();

    // --- Cycle 4: AvatarLoader extended manifest validation & <state>:<substate> resolution ---
    console.log("Cycle 4: Testing AvatarLoader extended manifest & substate resolution...");
    var extendedRaw = {
      schemaVersion: 1,
      id: "extended-smoke",
      name: "Extended Smoke",
      version: "1.0.0",
      author: "Tomigarchy",
      license: "MIT",
      spriteSheet: "sprites.png",
      frameWidth: 32,
      frameHeight: 32,
      fps: 6,
      scalingMode: "smooth",
      sounds: {
        attention: "sfx/ping.ogg",
        "pet:land": "sfx/land.wav"
      },
      animations: {
        idle: { row: 0, frameCount: 4, fps: 3, loop: true, loopDelayMs: 2500 },
        "idle:blink": { row: 6, frameCount: 3, frameDurations: [60, 40, 60], loop: false, next: "idle" },
        running: { row: 1, frameCount: 4, fps: 6, loop: true },
        "running:searching": { row: 7, frameCount: 4, fps: 8, loop: true },
        unread: { row: 3, frameCount: 4, fps: 4, loop: true },
        "pet:walk": { row: 8, frameCount: 4, fps: 8, loop: true, flipX: false }
      }
    };
    var validatedExt = Loader.validateManifest(extendedRaw, "/tmp/pack");
    if (!validatedExt || validatedExt.scalingMode !== "smooth" || !validatedExt.sounds || validatedExt.sounds.attention !== "/tmp/pack/sfx/ping.ogg") {
      console.error("SMOKE FAIL: AvatarLoader.validateManifest failed on valid extended manifest");
      harness.passed = false;
    }

    // Reject bad scalingMode, bad sounds traversal, bad sound extension, bad frameDurations
    if (Loader.validateManifest({
      schemaVersion: 1, id: "bad-scale", name: "Bad", spriteSheet: "s.png", frameWidth: 32, frameHeight: 32,
      scalingMode: "blurry", animations: { idle: { row: 0, frameCount: 1 } }
    }, "/tmp/pack") !== null) {
      console.error("SMOKE FAIL: AvatarLoader should reject invalid scalingMode");
      harness.passed = false;
    }
    if (Loader.validateManifest({
      schemaVersion: 1, id: "bad-sound-path", name: "Bad", spriteSheet: "s.png", frameWidth: 32, frameHeight: 32,
      sounds: { attention: "../secret.ogg" }, animations: { idle: { row: 0, frameCount: 1 } }
    }, "/tmp/pack") !== null) {
      console.error("SMOKE FAIL: AvatarLoader should reject path traversal in sounds");
      harness.passed = false;
    }
    if (Loader.validateManifest({
      schemaVersion: 1, id: "bad-sound-ext", name: "Bad", spriteSheet: "s.png", frameWidth: 32, frameHeight: 32,
      sounds: { attention: "ping.mp3" }, animations: { idle: { row: 0, frameCount: 1 } }
    }, "/tmp/pack") !== null) {
      console.error("SMOKE FAIL: AvatarLoader should reject non-.ogg/.wav sound extension");
      harness.passed = false;
    }
    if (Loader.isValidAnimationDef({ row: 0, frameCount: 3, frameDurations: [100, 100] })) {
      console.error("SMOKE FAIL: isValidAnimationDef should reject mismatched frameDurations length");
      harness.passed = false;
    }
    if (Loader.validateManifest({
      schemaVersion: 1, id: "bad-nonidle-anim", name: "Bad", spriteSheet: "s.png", frameWidth: 32, frameHeight: 32,
      animations: { idle: { row: 0, frameCount: 1 }, running: { row: 1, frameCount: 3, frameDurations: [100, 100] } }
    }, "/tmp/pack") !== null) {
      console.error("SMOKE FAIL: AvatarLoader should reject manifest with invalid non-idle animationDef");
      harness.passed = false;
    }
    if (Loader.isValidAnimationDef({ row: 0, frameCount: 2, loopDelayMs: -5 })) {
      console.error("SMOKE FAIL: isValidAnimationDef should reject negative loopDelayMs");
      harness.passed = false;
    }

    // Deterministic <state>:<substate> fallback resolution
    if (validatedExt) {
      var resBlink = Loader.resolveAnimation(validatedExt, "idle:blink");
      if (resBlink.effectiveState !== "idle:blink" || resBlink.loop !== false || resBlink.next !== "idle" || !resBlink.frameDurations || resBlink.frameDurations.length !== 3) {
        console.error("SMOKE FAIL: resolveAnimation exact substate mismatch: " + JSON.stringify(resBlink));
        harness.passed = false;
      }
      var resPonder = Loader.resolveAnimation(validatedExt, "running:pondering");
      if (resPonder.effectiveState !== "running" || resPonder.row !== 1) {
        console.error("SMOKE FAIL: resolveAnimation substate->state fallback failed: " + JSON.stringify(resPonder));
        harness.passed = false;
      }
      var resUnread = Loader.resolveAnimation(validatedExt, "unread_outcome:celebrate");
      if (resUnread.effectiveState !== "unread" || resUnread.row !== 3) {
        console.error("SMOKE FAIL: resolveAnimation unread_outcome:celebrate->unread fallback failed: " + JSON.stringify(resUnread));
        harness.passed = false;
      }
      var resTap = Loader.resolveAnimation(validatedExt, "attention:tap_glass");
      if (resTap.effectiveState !== "idle" || resTap.loopDelayMs !== 2500) {
        console.error("SMOKE FAIL: resolveAnimation missing top-level->idle fallback failed: " + JSON.stringify(resTap));
        harness.passed = false;
      }
      var resWalkLeft = Loader.resolveAnimation(validatedExt, "pet:walk_left");
      if (resWalkLeft.effectiveState !== "pet:walk" || resWalkLeft.flipX !== true || resWalkLeft.row !== 8) {
        console.error("SMOKE FAIL: resolveAnimation pet:walk_left auto-flip failed: " + JSON.stringify(resWalkLeft));
        harness.passed = false;
      }
      var resWalkRight = Loader.resolveAnimation(validatedExt, "pet:walk_right");
      if (resWalkRight.effectiveState !== "pet:walk" || resWalkRight.flipX !== false || resWalkRight.row !== 8) {
        console.error("SMOKE FAIL: resolveAnimation pet:walk_right failed: " + JSON.stringify(resWalkRight));
        harness.passed = false;
      }
    }

    if (harness.passed) {
      console.log("Cycle 4: AvatarLoader extended manifest & substate resolution passed.");
    }

    // --- Cycle 5: CompanionAvatar variable-frame timing, loopDelayMs, chaining, flipX, scalingMode ---
    console.log("Cycle 5: Testing CompanionAvatar playback, mirroring, and scalingMode...");
    var avatarComponent = Qt.createComponent(Qt.resolvedUrl("CompanionAvatar.qml"));
    if (avatarComponent.status !== Component.Ready) {
      console.error("SMOKE FAIL: CompanionAvatar: " + avatarComponent.errorString());
      harness.passed = false;
      console.error("COMPANION PLUGIN DUAL-SURFACE SMOKE FAIL");
      Quickshell.execDetached(["kill", "-TERM", String(Quickshell.processId)]);
      return;
    }

    var testStage = Qt.createQmlObject('import QtQuick; Item { visible: true; width: 64; height: 64 }', harness);
    var playbackManifest = {
      schemaVersion: 1,
      id: "playback-smoke",
      name: "Playback Smoke",
      version: "1.0.0",
      author: "Tomigarchy",
      license: "MIT",
      spriteSheet: Qt.resolvedUrl("avatars/starter/sprites.png").toString(),
      frameWidth: 32,
      frameHeight: 32,
      fps: 10,
      scalingMode: "smooth",
      animations: {
        idle: { row: 0, frameCount: 2, frameDurations: [30, 40], loop: true, loopDelayMs: 300 },
        "idle:blink": { row: 0, frameCount: 2, frameDurations: [30, 40], loop: false, next: "idle" },
        "running:wake": { row: 1, frameCount: 2, frameDurations: [30, 30], loop: false },
        running: { row: 1, frameCount: 2, fps: 10, loop: true },
        "pet:walk": { row: 2, frameCount: 2, fps: 10, loop: true, flipX: false }
      }
    };

    var avatar = avatarComponent.createObject(testStage, {
      manifest: playbackManifest,
      stateName: "idle",
      targetSize: 32,
      visible: true
    });

    if (!avatar) {
      console.error("SMOKE FAIL: could not instantiate CompanionAvatar");
      harness.passed = false;
      console.error("COMPANION PLUGIN DUAL-SURFACE SMOKE FAIL");
      Quickshell.execDetached(["kill", "-TERM", String(Quickshell.processId)]);
      return;
    }

    // Check scalingMode: "smooth"
    if (avatar.spriteSmooth !== true || avatar.spriteMipmap !== true) {
      console.error("SMOKE FAIL: scalingMode 'smooth' must set spriteSmooth=true and spriteMipmap=true");
      harness.passed = false;
    }

    // Check scalingMode: "pixel"
    avatar.manifest = {
      schemaVersion: 1, id: "pixel-smoke", name: "Pixel", version: "1.0.0", author: "T", license: "MIT",
      spriteSheet: playbackManifest.spriteSheet, frameWidth: 32, frameHeight: 32, scalingMode: "pixel",
      animations: playbackManifest.animations
    };
    if (avatar.spriteSmooth !== false || avatar.spriteMipmap !== false) {
      console.error("SMOKE FAIL: scalingMode 'pixel' must set spriteSmooth=false and spriteMipmap=false");
      harness.passed = false;
    }

    // Check smooth: true shorthand without scalingMode
    avatar.manifest = {
      schemaVersion: 1, id: "shorthand-smooth", name: "Smooth", version: "1.0.0", author: "T", license: "MIT",
      spriteSheet: playbackManifest.spriteSheet, frameWidth: 32, frameHeight: 32, smooth: true,
      animations: playbackManifest.animations
    };
    if (avatar.spriteSmooth !== true || avatar.spriteMipmap !== true) {
      console.error("SMOKE FAIL: smooth=true shorthand must enable smooth + mipmap");
      harness.passed = false;
    }

    // Restore playbackManifest and test flipX
    avatar.manifest = playbackManifest;
    avatar.stateName = "pet:walk_left";
    if (avatar.animFlipX !== true || avatar.viewportFlipScaleX !== -1 || avatar.effectiveState !== "pet:walk") {
      console.error("SMOKE FAIL: pet:walk_left should set animFlipX=true and viewportFlipScaleX=-1");
      harness.passed = false;
    }
    avatar.stateName = "pet:walk_right";
    if (avatar.animFlipX !== false || avatar.viewportFlipScaleX !== 1) {
      console.error("SMOKE FAIL: pet:walk_right should set animFlipX=false and viewportFlipScaleX=1");
      harness.passed = false;
    }

    // Start async playback verification chain
    avatar.stateName = "idle:blink";
    if (avatar.currentFrameIntervalMs !== 30) {
      console.error("SMOKE FAIL: expected frame 0 duration 30ms, got " + avatar.currentFrameIntervalMs);
      harness.passed = false;
    }

    harness.activeAvatar = avatar;
    harness.playbackPhase = 1;
    playbackStepTimer.interval = 140;
    playbackStepTimer.restart();
  }

  property var activeAvatar: null
  property int playbackPhase: 0

  Timer {
    id: playbackStepTimer
    repeat: false
    onTriggered: {
      var av = harness.activeAvatar;
      if (!av) return;

      if (harness.playbackPhase === 1) {
        // idle:blink (30+40ms) should have chained to next: "idle"
        if (av.effectiveState !== "idle") {
          console.error("SMOKE FAIL: loop:false clip should chain to next='idle', got effectiveState=" + av.effectiveState);
          harness.passed = false;
        }
        // Now test loop:false without next -> transitions to base priority state "running"
        av.stateName = "running:wake";
        harness.playbackPhase = 2;
        playbackStepTimer.interval = 120;
        playbackStepTimer.restart();
        return;
      }

      if (harness.playbackPhase === 2) {
        if (av.effectiveState !== "running") {
          console.error("SMOKE FAIL: loop:false clip without next should chain to base state 'running', got " + av.effectiveState);
          harness.passed = false;
        }
        if (av.currentFrameIntervalMs !== 100) {
          console.error("SMOKE FAIL: expected fallback interval 100ms (10fps), got " + av.currentFrameIntervalMs);
          harness.passed = false;
        }
        // Now test variable frameDurations + loopDelayMs wrap sleep
        av.stateName = "idle";
        harness.playbackPhase = 3;
        playbackStepTimer.interval = 48; // after frame 0 (30ms), during frame 1 (40ms)
        playbackStepTimer.restart();
        return;
      }

      if (harness.playbackPhase === 3) {
        if (av.currentFrame !== 1 || av.currentFrameIntervalMs !== 40) {
          console.error("SMOKE FAIL: expected frame 1 with 40ms interval, got frame=" + av.currentFrame + " interval=" + av.currentFrameIntervalMs);
          harness.passed = false;
        }
        harness.playbackPhase = 4;
        playbackStepTimer.interval = 45; // after frame 1 (40ms) wraps to frame 0 + loopDelayMs (300ms)
        playbackStepTimer.restart();
        return;
      }

      if (harness.playbackPhase === 4) {
        if (av.currentFrame !== 0 || av.currentFrameIntervalMs !== 330) {
          console.error("SMOKE FAIL: expected wrap to frame 0 with 330ms (30+300) interval, got frame=" + av.currentFrame + " interval=" + av.currentFrameIntervalMs);
          harness.passed = false;
        }
        harness.playbackPhase = 5;
        playbackStepTimer.interval = 80; // still sleeping inside 330ms delay
        playbackStepTimer.restart();
        return;
      }

      if (harness.playbackPhase === 5) {
        if (av.currentFrame !== 0) {
          console.error("SMOKE FAIL: avatar should still sleep on frame 0 during loopDelayMs, got frame=" + av.currentFrame);
          harness.passed = false;
        }
        av.destroy();
        if (harness.passed) {
          console.log("COMPANION PLUGIN DUAL-SURFACE SMOKE PASS (REPEATABLE LOAD/UNLOAD VERIFIED)");
        } else {
          console.error("COMPANION PLUGIN DUAL-SURFACE SMOKE FAIL");
        }
        Quickshell.execDetached(["kill", "-TERM", String(Quickshell.processId)]);
      }
    }
  }

  Timer {
    interval: 8000
    running: true
    onTriggered: {
      console.log("COMPANION PLUGIN TIMEOUT SHUTDOWN");
      Quickshell.execDetached(["kill", "-TERM", String(Quickshell.processId)]);
    }
  }
}
