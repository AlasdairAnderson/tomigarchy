import Quickshell
import QtQuick
import QtQuick.Window
import QtTest
import qs.Commons as Commons
import qs.Ui
import "AvatarLoader.js" as Loader

ShellRoot {
  id: harness
  Item { id: scene; visible: false }
  Window {
    id: interactionWindow
    width: 440
    height: 540
    visible: false
    Item { id: focusSink; width: 10; height: 10 }
    TestCase { id: inputEvents; when: false }
  }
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
        runIssue56Cycle();
      }
    }
  }

  function collectTextNodes(node, out) {
    if (!node || node.visible === false) return;
    if (typeof node.text === "string" && node.text.length > 0) {
      out.push({ text: node.text, maximumLineCount: node.maximumLineCount, elide: node.elide, textFormat: node.textFormat });
    }
    if (node.children) {
      for (var i = 0; i < node.children.length; i++) {
        collectTextNodes(node.children[i], out);
      }
    }
  }

  property var issue56Widget: null
  property var issue56Tray: null
  property int issue56Phase: 0
  property int issue56Retries: 0

  function runIssue56Cycle() {
    console.log("Cycle 6: Testing Issue #56 active-chat filtering, priority sorting, history pagination, drafts, and focus-scoped cycling...");

    // 3. Instantiate live CompanionWidget backed by mock snapshot.json + mock CLI
    var widgetComp = Qt.createComponent(Qt.resolvedUrl("CompanionWidget.qml"));
    if (widgetComp.status !== Component.Ready) {
      console.error("SMOKE FAIL: CompanionWidget reload failed: " + widgetComp.errorString());
      harness.passed = false;
      finishSmoke();
      return;
    }
    var historyComponent = Quickshell.env("TOMIGARCHY_PLUGIN_SMOKE_FIXTURE") === "1"
      ? widgetComp : fallbackWidgetComponent;
    var w = historyComponent.createObject(scene, { moduleName: "tomigarchy.companion" });
    if (!w) {
      console.error("SMOKE FAIL: could not create Issue #56 CompanionWidget");
      harness.passed = false;
      finishSmoke();
      return;
    }
    harness.issue56Widget = w;
    harness.issue56Phase = 1;
    harness.issue56Retries = 0;
    issue56Timer.interval = 60;
    issue56Timer.restart();
  }

  Component {
    id: fallbackWidgetComponent
    CompanionWidget {
      // Seeded presentation checks must not ingest or dispatch live daemon data.
      function parseSnapshot(rawText) {}
      function fetchChatHistory(subjectId, cursor, appendOlder) {}
      function dispatchCli(actionArgs) {}
    }
  }

  function seedFallbackIssue56State(w) {
    w.snapshot = {
      schemaVersion: 1,
      revision: 99,
      generatedAt: new Date().toISOString(),
      engine: { mode: "managed-headless", connected: true },
      aggregate: { priority: "attention", freshness: "current", counts: { total: 6, attention: 1, failed: 1, unreadOutcome: 2, running: 2, idle: 4, stale: 0, unknown: 0 } },
      subjects: [
        { id: "env:agent-thread:codex:main:thread-idle-ack", coverage: "managed", freshness: "current", execution: "idle", unreadOutcome: { unread: false }, attention: [], capabilities: ["prompt"], title: "Idle Acknowledged Chat", workspaceLabel: "tomigarchy" },
        { id: "env:agent-thread:codex:main:thread-historical", coverage: "historical", freshness: "current", execution: "idle", attention: [], capabilities: ["resume"], title: "Historical Archived Chat", workspaceLabel: "tomigarchy" },
        { id: "env:agent-thread:codex:main:thread-running", coverage: "managed", freshness: "current", execution: "running", attention: [], capabilities: ["prompt", "stop"], title: "Running Background Chat", workspaceLabel: "tomigarchy" },
        { id: "env:agent-thread:codex:main:thread-unread", coverage: "managed", freshness: "current", execution: "idle", unreadOutcome: { unread: true, result: "completed" }, capabilities: ["prompt", "acknowledge"], title: "Unread Completed Chat", workspaceLabel: "tomigarchy" },
        { id: "env:agent-thread:codex:main:thread-failed", coverage: "managed", freshness: "current", execution: "idle", unreadOutcome: { unread: true, result: "failed" }, capabilities: ["prompt", "acknowledge"], title: "Failed Unread Chat", workspaceLabel: "tomigarchy" },
        { id: "env:agent-thread:codex:main:thread-attention", coverage: "managed", freshness: "current", execution: "running", attention: [{ kind: "approval", requestId: "req-1", turnId: "turn-1", operation: "execute_command", resource: "npm test", prompt: "Run test suite?", live: true, choices: [{ id: "accept", label: "Accept", style: "accent" }] }], capabilities: ["prompt", "approve", "stop"], title: "Implementing active chat history UX", workspaceLabel: "tomigarchy" }
      ]
    };
    var histMap = {};
    histMap["env:agent-thread:codex:main:thread-attention"] = {
      entries: [
        { id: "h-old-1", kind: "user_message", markdown: "Older prompt message", summary: "Older prompt message" },
        { id: "h-new-2", kind: "tool_activity", toolType: "command", status: "completed", summary: "npm test passed in 1.2s" },
        { id: "h-new-4", kind: "assistant_message", markdown: "**Ready!** Waiting on your approval.", summary: "Ready! Waiting on your approval." }
      ],
      nextCursor: null,
      hasMore: false,
      loading: false,
      loadingOlder: false,
      error: ""
    };
    w.historyBySubjectId = histMap;
  }

  function verifyActiveMenuAndCycling(w, tray, attnId, runId, hasFixtureEnv) {
    // Return to menu view & verify hidden idle-ack / historical chats are excluded
    w.goBackToMenu();
    var menuTexts = [];
    harness.collectTextNodes(tray, menuTexts);
    var menuJoined = menuTexts.map(function(t) { return t.text; }).join("\n");
    if (menuJoined.indexOf("Idle Acknowledged Chat") !== -1 || menuJoined.indexOf("Historical Archived Chat") !== -1) {
      console.error("SMOKE FAIL: active menu must hide idle acknowledged and historical chats");
      harness.passed = false;
    }
    if (menuJoined.indexOf("ACTIVE CHATS") === -1) {
      console.error("SMOKE FAIL: menu must label active list as ACTIVE CHATS");
      harness.passed = false;
    }

    var titles = ["Implementing active chat history UX", "Failed Unread Chat", "Unread Completed Chat", "Running Background Chat"];
    var lastPosition = -1;
    for (var t = 0; t < titles.length; t++) {
      var position = menuJoined.indexOf(titles[t]);
      if (position <= lastPosition) {
        console.error("SMOKE FAIL: rendered active-chat menu priority order incorrect");
        harness.passed = false;
      }
      lastPosition = position;
    }

    w.openChat(attnId);
    // Wrap around backwards: attnId -> runId
    w.cycleActiveChat(-1);
    if (!hasFixtureEnv) harness.seedFallbackIssue56State(w);
    if (w.selectedChatId !== runId) {
      console.error("SMOKE FAIL: wrap-around backward expected " + runId + ", got " + w.selectedChatId);
      harness.passed = false;
    }
    // Wrap around forwards: runId -> attnId
    w.cycleActiveChat(1);
    if (!hasFixtureEnv) harness.seedFallbackIssue56State(w);
    if (w.selectedChatId !== attnId) {
      console.error("SMOKE FAIL: wrap-around forward expected " + attnId + ", got " + w.selectedChatId);
      harness.passed = false;
    }
  }

  Timer {
    id: issue56Timer
    repeat: false
    onTriggered: {
      var w = harness.issue56Widget;
      if (!w) return;
      var hasFixtureEnv = Quickshell.env("TOMIGARCHY_PLUGIN_SMOKE_FIXTURE") === "1";

      var attnId = "env:agent-thread:codex:main:thread-attention";
      var failedId = "env:agent-thread:codex:main:thread-failed";
      var unreadId = "env:agent-thread:codex:main:thread-unread";
      var runId = "env:agent-thread:codex:main:thread-running";

      if (harness.issue56Phase === 1) {
        if (!hasFixtureEnv) {
          // This fallback checks seeded presentation state, not the daemon's live subjects.
          // Keep live FileView/CLI callbacks from replacing it mid keyboard journey.
          // The fixture-backed path above still exercises real CLI history and reloads.
          harness.seedFallbackIssue56State(w);
          harness.issue56Phase = 3;
          issue56Timer.interval = 20;
          issue56Timer.restart();
          return;
        }
        if (!w.activeChats || w.activeChats.length !== 4) {
          harness.issue56Retries += 1;
          if (harness.issue56Retries < 30) {
            issue56Timer.interval = 60;
            issue56Timer.restart();
            return;
          }
          console.error("SMOKE FAIL: CompanionWidget did not load 4 activeChats from snapshot.json");
          harness.passed = false;
          w.destroy();
          harness.finishSmoke();
          return;
        }
        // Check priority order from real snapshot.json
        if (w.activeChats[0].id !== attnId || w.activeChats[1].id !== failedId ||
            w.activeChats[2].id !== unreadId || w.activeChats[3].id !== runId) {
          console.error("SMOKE FAIL: activeChats snapshot order incorrect: " + JSON.stringify(w.activeChats.map(function(s) { return s.id; })));
          harness.passed = false;
        }
        if (w.selectedChatId !== "") {
          console.error("SMOKE FAIL: initial selectedChatId must be empty (menu view)");
          harness.passed = false;
        }

        // Open first active chat -> triggers CLI history load
        w.openChat(attnId);
        if (w.selectedChatId !== attnId) {
          console.error("SMOKE FAIL: openChat did not set selectedChatId");
          harness.passed = false;
        }
        harness.issue56Phase = 2;
        harness.issue56Retries = 0;
        issue56Timer.interval = 80;
        issue56Timer.restart();
        return;
      }

      if (harness.issue56Phase === 2) {
        var page1 = w.historyBySubjectId ? w.historyBySubjectId[attnId] : null;
        if (!page1 || !page1.entries || page1.entries.length < 4) {
          harness.issue56Retries += 1;
          if (harness.issue56Retries < 30) {
            issue56Timer.interval = 80;
            issue56Timer.restart();
            return;
          }
          console.error("SMOKE FAIL: history page 1 not loaded via CLI for " + attnId);
          harness.passed = false;
          w.destroy();
          harness.finishSmoke();
          return;
        }
        if (!page1.hasMore || page1.nextCursor !== "page-older-1") {
          console.error("SMOKE FAIL: expected hasMore=true and nextCursor=page-older-1");
          harness.passed = false;
        }
        // Trigger Load older turns
        w.loadOlderTurns(attnId);
        harness.issue56Phase = 3;
        harness.issue56Retries = 0;
        issue56Timer.interval = 80;
        issue56Timer.restart();
        return;
      }

      if (harness.issue56Phase === 3) {
        if (hasFixtureEnv) {
          var page2 = w.historyBySubjectId ? w.historyBySubjectId[attnId] : null;
          if (!page2 || !page2.entries || page2.entries.length < 6) {
            harness.issue56Retries += 1;
            if (harness.issue56Retries < 30) {
              issue56Timer.interval = 80;
              issue56Timer.restart();
              return;
            }
            console.error("SMOKE FAIL: older turns not prepended for " + attnId);
            harness.passed = false;
            w.destroy();
            harness.finishSmoke();
            return;
          }
          if (page2.entries[0].id !== "h-old-1" || page2.entries[2].id !== "h-new-1" || page2.hasMore !== false) {
            console.error("SMOKE FAIL: merged pagination entries order/hasMore mismatch");
            harness.passed = false;
          }
        } else {
          w.selectedChatId = attnId;
        }

        // Draft preservation across cycling, Back navigation, and Docked <-> Detached
        w.setDraft(attnId, "Draft A keep me");
        w.cycleActiveChat(1);
        if (!hasFixtureEnv) harness.seedFallbackIssue56State(w);
        if (w.selectedChatId !== failedId) {
          console.error("SMOKE FAIL: cycleActiveChat(1) expected " + failedId + ", got " + w.selectedChatId);
          harness.passed = false;
        }
        w.setDraft(failedId, "Unsent draft for failed chat");
        w.cycleActiveChat(-1);
        if (!hasFixtureEnv) harness.seedFallbackIssue56State(w);
        if (w.selectedChatId !== attnId || w.getDraft(attnId) !== "Draft A keep me") {
          console.error("SMOKE FAIL: cycle back failed or lost Draft A");
          harness.passed = false;
        }
        // Back navigation -> re-open -> draft still intact
        w.goBackToMenu();
        if (w.selectedChatId !== "") {
          console.error("SMOKE FAIL: goBackToMenu did not clear selectedChatId");
          harness.passed = false;
        }
        w.openChat(failedId);
        if (!hasFixtureEnv) harness.seedFallbackIssue56State(w);
        if (w.getDraft(failedId) !== "Unsent draft for failed chat") {
          console.error("SMOKE FAIL: draft lost after Back navigation");
          harness.passed = false;
        }

        // Docked -> Detached -> Docked preserves selectedChatId & drafts
        w.detach();
        if (!w.detached || w.selectedChatId !== failedId || w.getDraft(failedId) !== "Unsent draft for failed chat") {
          console.error("SMOKE FAIL: detach() lost selectedChatId or draft");
          harness.passed = false;
        }
        w.dock();
        if (w.detached || w.selectedChatId !== failedId || w.getDraft(failedId) !== "Unsent draft for failed chat") {
          console.error("SMOKE FAIL: dock() lost selectedChatId or draft");
          harness.passed = false;
        }

        // Submitting prompt clears draft ONLY for submitted chat
        w.promptSubject(attnId, "Ship it now");
        if (w.getDraft(attnId) !== "" || w.getDraft(failedId) !== "Unsent draft for failed chat") {
          console.error("SMOKE FAIL: promptSubject should clear submitted draft and keep others");
          harness.passed = false;
        }

        // 4. CompanionTrayContent view rendering + card-scoped keyboard shortcuts + vocabulary check
        var trayStage = interactionWindow.contentItem;
        var trayComp = Qt.createComponent(Qt.resolvedUrl("CompanionTrayContent.qml"));
        var tray = trayComp.createObject(trayStage, { controller: w, width: 420, height: 520 });
        harness.issue56Tray = tray;
        if (!tray) {
          console.error("SMOKE FAIL: failed to create CompanionTrayContent with Issue #56 controller");
          harness.passed = false;
        } else {
          interactionWindow.show();
          interactionWindow.requestActivate();
          inputEvents.wait(50);
          focusSink.forceActiveFocus();
          var beforeUnfocused = w.selectedChatId;
          inputEvents.keyClick(Qt.Key_Right, Qt.AltModifier);
          if (w.selectedChatId !== beforeUnfocused) {
            console.error("SMOKE FAIL: unfocused card must ignore cycling key");
            harness.passed = false;
          }
          var composer = harness.findComposer(tray);
          if (!composer) {
            console.error("SMOKE FAIL: missing visible chat composer");
            harness.passed = false;
          } else {
            inputEvents.mouseClick(composer, 10, 10);
            inputEvents.keyClick(Qt.Key_BracketRight);
            if (!composer.activeFocus || w.selectedChatId !== beforeUnfocused || composer.text.indexOf("]") === -1) {
              console.error("SMOKE FAIL: bracket key must type into focused composer without cycling");
              harness.passed = false;
            }
            inputEvents.keyClick(Qt.Key_Right, Qt.AltModifier);
            if (w.selectedChatId !== "env:agent-thread:codex:main:thread-unread") {
              console.error("SMOKE FAIL: focused Alt+Right must cycle active chat forward; got " + w.selectedChatId);
              harness.passed = false;
            }
            inputEvents.keyClick(Qt.Key_Left, Qt.AltModifier);
            inputEvents.keyClick(Qt.Key_Left, Qt.AltModifier);
            // Retain the docked presenter while the detached presenter is created,
            // matching KeyboardPanel's persistent Loader and the detached Loader lifetime.
            var otherDraft = w.getDraft(failedId);
            var dockedComposer = harness.findComposer(tray);
            inputEvents.mouseClick(dockedComposer, 10, 10);
            inputEvents.keyClick(Qt.Key_A, Qt.ControlModifier);
            inputEvents.keyClick("X");
            tray.visible = false;
            w.detach();
            var detachedTray = trayComp.createObject(trayStage, { controller: w, width: 420, height: 520 });
            var detachedComposer = harness.findComposer(detachedTray);
            if (!detachedComposer || detachedComposer.text !== "X") {
              console.error("SMOKE FAIL: detached composer must restore docked draft");
              harness.passed = false;
            } else {
              inputEvents.mouseClick(detachedComposer, 10, 10);
              inputEvents.keyClick(Qt.Key_A, Qt.ControlModifier);
              inputEvents.keyClick("Y");
            }
            w.dock();
            detachedTray.destroy();
            tray.visible = true;
            if (dockedComposer.text !== "Y") {
              console.error("SMOKE FAIL: retained docked composer must restore detached edits");
              harness.passed = false;
            }
            inputEvents.mouseClick(dockedComposer, 10, 10);
            inputEvents.keyClick("Z");
            var editedDraft = dockedComposer.text;
            if (editedDraft.indexOf("Y") === -1 || editedDraft.indexOf("X") !== -1) {
              console.error("SMOKE FAIL: docked typing must preserve newer detached draft");
              harness.passed = false;
            }
            tray.visible = false;
            w.detach();
            detachedTray = trayComp.createObject(trayStage, { controller: w, width: 420, height: 520 });
            detachedComposer = harness.findComposer(detachedTray);
            if (!detachedComposer || detachedComposer.text !== editedDraft) {
              console.error("SMOKE FAIL: detached composer lost edited draft");
              harness.passed = false;
            } else {
              inputEvents.mouseClick(detachedComposer, 10, 10);
              inputEvents.keyClick(Qt.Key_Return);
            }
            w.dock();
            detachedTray.destroy();
            tray.visible = true;
            if (dockedComposer.text !== "") {
              console.error("SMOKE FAIL: retained docked composer must clear submitted detached draft");
              harness.passed = false;
            }
            inputEvents.mouseClick(dockedComposer, 10, 10);
            inputEvents.keyClick(Qt.Key_Right, Qt.AltModifier);
            if (dockedComposer.text !== otherDraft) {
              console.error("SMOKE FAIL: submitting another chat must preserve its displayed draft");
              harness.passed = false;
            }
            inputEvents.keyClick(Qt.Key_Left, Qt.AltModifier);
            if (dockedComposer.text !== "") {
              console.error("SMOKE FAIL: returning to submitted chat must keep composer empty");
              harness.passed = false;
            }
          }

          var texts = [];
          harness.collectTextNodes(tray, texts);
          var joined = texts.map(function(t) { return t.text; }).join("\n");
          if (joined.indexOf("Back") === -1) {
            console.error("SMOKE FAIL: single-chat view missing Back control");
            harness.passed = false;
          }
          if (joined.indexOf("Ready! Waiting on your approval.") === -1 && joined.indexOf("**Ready!**") === -1) {
            console.error("SMOKE FAIL: single-chat view missing assistant markdown message");
            harness.passed = false;
          }
          var foundSingleLineTool = false;
          for (var j = 0; j < texts.length; j++) {
            if (texts[j].text.indexOf("npm test passed in 1.2s") !== -1) {
              if (texts[j].maximumLineCount === 1 && texts[j].elide === Text.ElideRight) {
                foundSingleLineTool = true;
              }
            }
          }
          if (!foundSingleLineTool) {
            console.error("SMOKE FAIL: tool_activity row must render as collapsed 1-line elided text");
            harness.passed = false;
          }
          var lowerJoined = joined.toLowerCase();
          if (lowerJoined.indexOf("companion") !== -1 || lowerJoined.indexOf("pet") !== -1 ||
              lowerJoined.indexOf("session") !== -1 || lowerJoined.indexOf("thread") !== -1 ||
              lowerJoined.indexOf("t3 code") !== -1 || lowerJoined.indexOf("t3code") !== -1) {
            console.error("SMOKE FAIL: retired or forbidden vocabulary found in rendered UI: " + joined);
            harness.passed = false;
          }

          // Issue #60: Before diffCommand is configured, Open diff MUST be hidden
          if (w.hasDiffCommand !== false || joined.indexOf("Open diff") !== -1) {
            console.error("SMOKE FAIL: Open diff button must be hidden when diffCommand is unconfigured");
            harness.passed = false;
          }
          // Issue #60: Inline attention card must stay compact by default (full command not shown yet)
          if (joined.indexOf("npm test -- --reporter=verbose") !== -1 || joined.indexOf("helperV2") !== -1) {
            console.error("SMOKE FAIL: full command/diff must not be expanded before user clicks Inspect");
            harness.passed = false;
          }
          // Issue #60: Rendered ArtifactChip ("↗ src/helper.ts") from history entry is visible on collapsed tool row
          if (hasFixtureEnv && joined.indexOf("↗ src/helper.ts") === -1) {
            console.error("SMOKE FAIL: workspace artifact chip '↗ src/helper.ts' missing in collapsed chat view");
            harness.passed = false;
          }

          if (hasFixtureEnv) {
            // Expand attention request + file change turn item on demand into memory
            w.toggleDetail({ subjectId: attnId, itemId: "h-new-3", requestId: "req-1", turnId: "turn-1" });
            w.toggleDetail({ subjectId: attnId, itemId: "h-old-2", requestId: "", turnId: "" });
            w.openArtifact(attnId, "src/helper.ts");
            harness.issue56Phase = 5;
            harness.issue56Retries = 0;
            issue56Timer.interval = 80;
            issue56Timer.restart();
            return;
          }

          harness.verifyActiveMenuAndCycling(w, tray, attnId, runId, hasFixtureEnv);
        }

        if (harness.issue56Tray) harness.issue56Tray.destroy();
        interactionWindow.hide();
        w.destroy();
        harness.finishSmoke();
      }

      if (harness.issue56Phase === 5) {
        var expandedTexts = [];
        harness.collectTextNodes(harness.issue56Tray, expandedTexts);
        var expandedJoined = expandedTexts.map(function(e) { return e.text; }).join("\n");
        var hasCmd = expandedJoined.indexOf("npm test -- --reporter=verbose") !== -1;
        var hasFileDiff = expandedJoined.indexOf("export const helperV2 = true;") !== -1;
        if ((!hasCmd || !hasFileDiff) && harness.issue56Retries++ < 30) {
          issue56Timer.interval = 80;
          issue56Timer.restart();
          return;
        }
        if (!hasCmd || !hasFileDiff) {
          console.error("SMOKE FAIL: expanded in-chat detail did not render full command and diff: " + expandedJoined);
          harness.passed = false;
        }
        var lowerExpanded = expandedJoined.toLowerCase();
        if (lowerExpanded.indexOf("t3 code") !== -1 || lowerExpanded.indexOf("t3code") !== -1) {
          console.error("SMOKE FAIL: expanded detail rendered forbidden T3 Code App reference");
          harness.passed = false;
        }

        // Configure diffCommand in companion-settings.json via atomic rename (matching real editors)
        // and verify openChat() picks it up without explicit reloadUserSettings()
        var cfgProc = Qt.createQmlObject('import Quickshell.Io; Process {}', harness);
        cfgProc.command = [
          "bash", "-c",
          "mkdir -m 700 -p \"$(dirname \"$1\")\" && printf '%s\\n' '{\"avatarPack\":\"starter-sentinel\",\"diffCommand\":\"meld .\"}' > \"$1.tmp\" && mv \"$1.tmp\" \"$1\"",
          "cfg", w.settingsPath
        ];
        cfgProc.onExited.connect(function() {
          cfgProc.destroy();
          w.openChat(attnId);
          harness.issue56Phase = 6;
          harness.issue56Retries = 0;
          issue56Timer.interval = 80;
          issue56Timer.restart();
        });
        cfgProc.running = true;
        return;
      }

      if (harness.issue56Phase === 6) {
        if (!w.hasDiffCommand && harness.issue56Retries++ < 30) {
          issue56Timer.interval = 80;
          issue56Timer.restart();
          return;
        }
        if (!w.hasDiffCommand) {
          console.error("SMOKE FAIL: hasDiffCommand did not turn true after configuring diffCommand in companion-settings.json");
          harness.passed = false;
        }
        var diffTexts = [];
        harness.collectTextNodes(harness.issue56Tray, diffTexts);
        var diffJoined = diffTexts.map(function(e) { return e.text; }).join("\n");
        if (diffJoined.indexOf("Open diff") === -1) {
          console.error("SMOKE FAIL: Open diff button not visible when diffCommand is configured");
          harness.passed = false;
        }
        w.openDiff(attnId);
        // Verify performSaveSettings preserves diffCommand in companion-settings.json, then verify removing diffCommand hides Open diff again
        w.performSaveSettings();
        harness.issue56Phase = 7;
        harness.issue56Retries = 0;
        issue56Timer.interval = 120;
        issue56Timer.restart();
        return;
      }

      if (harness.issue56Phase === 7) {
        // Confirm diffCommand survived performSaveSettings, then clear diffCommand from companion-settings.json and verify Open diff hides
        if (!w.hasDiffCommand) {
          console.error("SMOKE FAIL: diffCommand lost after performSaveSettings");
          harness.passed = false;
        }
        var clearProc = Qt.createQmlObject('import Quickshell.Io; Process {}', harness);
        clearProc.command = [
          "bash", "-c",
          "grep -q '\"diffCommand\"' \"$1\" && printf '%s\\n' '{\"avatarPack\":\"starter-sentinel\"}' > \"$1.tmp\" && mv \"$1.tmp\" \"$1\"",
          "clear-cfg", w.settingsPath
        ];
        clearProc.onExited.connect(function(code) {
          clearProc.destroy();
          if (code !== 0) {
            console.error("SMOKE FAIL: companion-settings.json did not preserve diffCommand across performSaveSettings");
            harness.passed = false;
          }
          w.openChat(attnId);
          harness.issue56Phase = 8;
          harness.issue56Retries = 0;
          issue56Timer.interval = 80;
          issue56Timer.restart();
        });
        clearProc.running = true;
        return;
      }

      if (harness.issue56Phase === 8) {
        if (w.hasDiffCommand && harness.issue56Retries++ < 30) {
          issue56Timer.interval = 80;
          issue56Timer.restart();
          return;
        }
        if (w.hasDiffCommand) {
          console.error("SMOKE FAIL: hasDiffCommand stayed true after removing diffCommand from companion-settings.json");
          harness.passed = false;
        }
        var afterClearTexts = [];
        harness.collectTextNodes(harness.issue56Tray, afterClearTexts);
        var afterClearJoined = afterClearTexts.map(function(e) { return e.text; }).join("\n");
        if (afterClearJoined.indexOf("Open diff") !== -1) {
          console.error("SMOKE FAIL: Open diff button remained visible after removing diffCommand from companion-settings.json");
          harness.passed = false;
        }

        // Verify active menu priority order and wrap-around cycling, then run delayed running-chat completion refresh regression
        harness.verifyActiveMenuAndCycling(w, harness.issue56Tray, attnId, runId, hasFixtureEnv);
        w.openChat(runId);
        harness.issue56Phase = 4;
        harness.issue56Retries = 0;
        issue56Timer.interval = 80;
        issue56Timer.restart();
        return;
      }

      if (harness.issue56Phase === 4) {
        var raceTexts = [];
        harness.collectTextNodes(harness.issue56Tray, raceTexts);
        var finalReply = raceTexts.some(function(e) {
          return e.text === "Final reply after completion";
        });
        if (!finalReply && harness.issue56Retries++ < 20) {
          issue56Timer.restart();
          return;
        }
        if (!finalReply) {
          console.error("SMOKE FAIL: completion refresh lost while latest history fetch was in flight");
          harness.passed = false;
        }
        // --- Cycle 7 (Issue #61): New chat (Same as last vs Blank) + Historical search/resume ---
        console.log("Cycle 7: Testing Issue #61 New chat (Same as last vs Blank) and historical search/resume...");
        w.goBackToMenu();
        var newChatBtnMouse = harness.findByObjectName(harness.issue56Tray, "newChatMouseArea");
        if (!newChatBtnMouse) {
          console.error("SMOKE FAIL: missing newChatMouseArea for Issue #61");
          harness.passed = false;
          if (harness.issue56Tray) harness.issue56Tray.destroy();
          interactionWindow.hide();
          w.destroy();
          harness.finishSmoke();
          return;
        }
        newChatBtnMouse.clicked(null);
        harness.issue56Phase = 61;
        harness.issue56Retries = 0;
        issue56Timer.interval = 80;
        issue56Timer.restart();
        return;
      }
      if (harness.issue56Phase === 61) {
        // Wait for new-thread-context to populate lastLaunchConfig and historicalSearchResults
        if ((!w.lastLaunchConfig || !w.historicalSearchResults || w.historicalSearchResults.length < 4) && harness.issue56Retries++ < 25) {
          issue56Timer.restart();
          return;
        }
        if (!w.lastLaunchConfig || w.lastLaunchConfig.cwd !== "/tmp/projects/tomigarchy" || w.lastLaunchConfig.model !== "claude-opus-5-5") {
          console.error("SMOKE FAIL: new-thread-context did not populate lastLaunchConfig");
          harness.passed = false;
        }
        var summaryNode = harness.findByObjectName(harness.issue56Tray, "lastLaunchSummaryText");
        if (!summaryNode || summaryNode.text.indexOf("tomigarchy") === -1 || summaryNode.text.indexOf("Claude (Work)") === -1 || summaryNode.text.indexOf("claude-opus-5-5") === -1) {
          console.error("SMOKE FAIL: Same as last summary must display last project, provider, and model; got: " + (summaryNode ? summaryNode.text : "<missing>"));
          harness.passed = false;
        }
        var wsInput = harness.findByObjectName(harness.issue56Tray, "newChatWorkspaceInput");
        var modelInputNode = harness.findByObjectName(harness.issue56Tray, "newChatModelInput");
        var promptInputNode = harness.findByObjectName(harness.issue56Tray, "newChatPromptInput");
        var launchMouse = harness.findByObjectName(harness.issue56Tray, "newChatLaunchMouseArea");
        if (!wsInput || !wsInput.visible || wsInput.text !== "/tmp/projects/tomigarchy") {
          console.error("SMOKE FAIL: Same as last must prefill workspaceInput; got: " + (wsInput ? wsInput.text : "<missing>"));
          harness.passed = false;
        }
        if (!modelInputNode || !modelInputNode.visible || modelInputNode.text !== "claude-opus-5-5") {
          console.error("SMOKE FAIL: Same as last must prefill modelInput; got: " + (modelInputNode ? modelInputNode.text : "<missing>"));
          harness.passed = false;
        }
        // Verify stale edits clear cleanly when lastLaunchConfig is null / omitted AND Same-as-last rejects empty workspace when no lastLaunch
        wsInput.text = "/stale/path";
        modelInputNode.text = "stale-model";
        w.lastLaunchConfig = null;
        if (wsInput.text !== "" || modelInputNode.text !== "") {
          console.error("SMOKE FAIL: clearing lastLaunchConfig must clear stale workspace/model fields");
          harness.passed = false;
        }
        if (promptInputNode && launchMouse) {
          promptInputNode.text = "Keep my unsent prompt";
          launchMouse.clicked(null);
          var missingWsErr = harness.findByObjectName(harness.issue56Tray, "newChatErrorText");
          if (!harness.issue56Tray.newThreadDrawerOpen || !missingWsErr || !missingWsErr.visible || promptInputNode.text !== "Keep my unsent prompt") {
            console.error("SMOKE FAIL: Same as last without prior launch or workspace must keep drawer open, keep prompt, and show error");
            harness.passed = false;
          }
        }
        w.lastLaunchConfig = {
          cwd: "/tmp/projects/tomigarchy",
          projectTitle: "tomigarchy",
          providerId: "claudeAgent",
          providerInstanceId: "claude:work",
          model: "claude-opus-5-5"
        };
        // Check vocabulary inside New chat drawer
        var drawerTexts = [];
        harness.collectTextNodes(harness.issue56Tray, drawerTexts);
        var drawerJoined = drawerTexts.map(function(t) { return t.text; }).join("\n").toLowerCase();
        if (drawerJoined.indexOf("thread") !== -1 || drawerJoined.indexOf("session") !== -1 || drawerJoined.indexOf("pet") !== -1) {
          console.error("SMOKE FAIL: retired vocabulary found in New chat drawer: " + drawerJoined);
          harness.passed = false;
        }
        // Trigger a failed start (bad inline workspace) -> must keep drawer open, preserve prompt, and show daemon error
        wsInput.text = "/nonexistent/bad-ws";
        promptInputNode.text = "Preserve prompt on error";
        launchMouse.clicked(null);
        harness.issue56Phase = 62;
        harness.issue56Retries = 0;
        issue56Timer.interval = 80;
        issue56Timer.restart();
        return;
      }
      if (harness.issue56Phase === 62) {
        var launchErrNode = harness.findByObjectName(harness.issue56Tray, "newChatErrorText");
        var promptAfterFail = harness.findByObjectName(harness.issue56Tray, "newChatPromptInput");
        if ((!launchErrNode || !launchErrNode.visible) && harness.issue56Retries++ < 25) {
          issue56Timer.restart();
          return;
        }
        if (!launchErrNode || !launchErrNode.visible || !harness.issue56Tray.newThreadDrawerOpen || !promptAfterFail || promptAfterFail.text !== "Preserve prompt on error") {
          console.error("SMOKE FAIL: failed start must keep drawer open, preserve prompt, and display daemon error");
          harness.passed = false;
        } else if (launchErrNode.text.toLowerCase().indexOf("thread") !== -1) {
          console.error("SMOKE FAIL: UI error text leaked domain vocabulary 'thread': " + launchErrNode.text);
          harness.passed = false;
        }
        // Fix workspace and launch Same-as-last cleanly -> waits for ok:true then closes drawer
        var wsInputOk = harness.findByObjectName(harness.issue56Tray, "newChatWorkspaceInput");
        var launchMouseOk = harness.findByObjectName(harness.issue56Tray, "newChatLaunchMouseArea");
        if (wsInputOk) wsInputOk.text = "/tmp/projects/tomigarchy";
        if (promptAfterFail) promptAfterFail.text = "Continue work";
        if (launchMouseOk) launchMouseOk.clicked(null);
        harness.issue56Phase = 63;
        harness.issue56Retries = 0;
        issue56Timer.interval = 80;
        issue56Timer.restart();
        return;
      }
      if (harness.issue56Phase === 63) {
        if (harness.issue56Tray.newThreadDrawerOpen && harness.issue56Retries++ < 25) {
          issue56Timer.restart();
          return;
        }
        if (harness.issue56Tray.newThreadDrawerOpen) {
          console.error("SMOKE FAIL: successful Same-as-last start must close New chat drawer");
          harness.passed = false;
        }

        // Reopen New chat drawer, switch to Blank mode, verify empty prompt stays open with error, then launch Blank chat
        var reopenMouse = harness.findByObjectName(harness.issue56Tray, "newChatMouseArea");
        if (reopenMouse) reopenMouse.clicked(null);
        var blankModeMouse = harness.findByObjectName(harness.issue56Tray, "newChatModeBlankMouseArea");
        var wsInputBlank = harness.findByObjectName(harness.issue56Tray, "newChatWorkspaceInput");
        var promptInputBlank = harness.findByObjectName(harness.issue56Tray, "newChatPromptInput");
        var launchMouseBlank = harness.findByObjectName(harness.issue56Tray, "newChatLaunchMouseArea");
        if (!blankModeMouse) {
          console.error("SMOKE FAIL: missing newChatModeBlankMouseArea");
          harness.passed = false;
        } else {
          blankModeMouse.clicked(null);
          if (wsInputBlank && wsInputBlank.visible) {
            console.error("SMOKE FAIL: Blank mode must hide workspaceInput");
            harness.passed = false;
          }
          var blankHint = harness.findByObjectName(harness.issue56Tray, "blankModeHintText");
          if (!blankHint || !blankHint.visible) {
            console.error("SMOKE FAIL: Blank mode must show scratch workspace hint");
            harness.passed = false;
          }
          // Empty Blank prompt must NOT close drawer or launch
          if (promptInputBlank && launchMouseBlank) {
            promptInputBlank.text = "   ";
            launchMouseBlank.clicked(null);
            var errText = harness.findByObjectName(harness.issue56Tray, "newChatErrorText");
            if (!harness.issue56Tray.newThreadDrawerOpen || !errText || !errText.visible) {
              console.error("SMOKE FAIL: Blank mode with empty prompt must keep drawer open and show inline error");
              harness.passed = false;
            }
            promptInputBlank.text = "Quick blank question";
            launchMouseBlank.clicked(null);
          }
        }
        harness.issue56Phase = 64;
        harness.issue56Retries = 0;
        issue56Timer.interval = 80;
        issue56Timer.restart();
        return;
      }
      if (harness.issue56Phase === 64) {
        if (harness.issue56Tray.newThreadDrawerOpen && harness.issue56Retries++ < 25) {
          issue56Timer.restart();
          return;
        }
        if (harness.issue56Tray.newThreadDrawerOpen) {
          console.error("SMOKE FAIL: successful Blank start must close New chat drawer");
          harness.passed = false;
        }

        // Reopen New chat drawer, put stray text in New Chat prompt (must NOT be hijacked by Resume), and search "payments"
        var reopenMouse2 = harness.findByObjectName(harness.issue56Tray, "newChatMouseArea");
        if (reopenMouse2) reopenMouse2.clicked(null);
        var promptInputStray = harness.findByObjectName(harness.issue56Tray, "newChatPromptInput");
        if (promptInputStray) promptInputStray.text = "STRAY NEW CHAT PROMPT";
        var histSearch = harness.findByObjectName(harness.issue56Tray, "historicalSearchInput");
        if (!histSearch) {
          console.error("SMOKE FAIL: missing historicalSearchInput");
          harness.passed = false;
        } else {
          histSearch.text = "payments";
          histSearch.triggerSubmit();
        }
        harness.issue56Phase = 65;
        harness.issue56Retries = 0;
        issue56Timer.interval = 80;
        issue56Timer.restart();
        return;
      }
      if (harness.issue56Phase === 65) {
        if ((!w.historicalSearchResults || w.historicalSearchResults.length !== 3 || w.historicalSearchResults[0].id !== "env:agent-thread:claudeAgent:claude:work:hist-billing") && harness.issue56Retries++ < 25) {
          issue56Timer.restart();
          return;
        }
        if (!w.historicalSearchResults || w.historicalSearchResults.length !== 3) {
          console.error("SMOKE FAIL: historical search for 'payments' did not filter to 3 matching results");
          harness.passed = false;
        }
        // Index 2 (hist-offline) has canResume=false -> MouseArea must be disabled
        var offlineResumeMouse = harness.findByObjectName(harness.issue56Tray, "resumeHistoricalMouseArea_2");
        if (!offlineResumeMouse || offlineResumeMouse.enabled !== false) {
          console.error("SMOKE FAIL: canResume=false historical chat must disable its Resume button");
          harness.passed = false;
        }
        // Index 1 (hist-fail) fails async resume -> must stay in drawer and surface error
        var failResumeMouse = harness.findByObjectName(harness.issue56Tray, "resumeHistoricalMouseArea_1");
        if (!failResumeMouse) {
          console.error("SMOKE FAIL: missing resumeHistoricalMouseArea_1");
          harness.passed = false;
        } else {
          failResumeMouse.clicked(null);
        }
        harness.issue56Phase = 66;
        harness.issue56Retries = 0;
        issue56Timer.interval = 80;
        issue56Timer.restart();
        return;
      }
      if (harness.issue56Phase === 66) {
        var resumeErrNode = harness.findByObjectName(harness.issue56Tray, "historicalResumeErrorText");
        if ((!resumeErrNode || !resumeErrNode.visible) && harness.issue56Retries++ < 25) {
          issue56Timer.restart();
          return;
        }
        if (!resumeErrNode || !resumeErrNode.visible || harness.issue56Tray.inConversationView || !harness.issue56Tray.newThreadDrawerOpen) {
          console.error("SMOKE FAIL: failed historical resume must stay in drawer and show error without entering chat view");
          harness.passed = false;
        }
        // Index 0 (hist-billing) succeeds async resume -> closes drawer and opens chat view
        var okResumeMouse = harness.findByObjectName(harness.issue56Tray, "resumeHistoricalMouseArea_0");
        if (!okResumeMouse) {
          console.error("SMOKE FAIL: missing resumeHistoricalMouseArea_0");
          harness.passed = false;
        } else {
          okResumeMouse.clicked(null);
        }
        harness.issue56Phase = 67;
        harness.issue56Retries = 0;
        issue56Timer.interval = 80;
        issue56Timer.restart();
        return;
      }
      if (harness.issue56Phase === 67) {
        if ((!harness.issue56Tray.inConversationView || w.selectedChatId !== "env:agent-thread:claudeAgent:claude:work:hist-billing") && harness.issue56Retries++ < 25) {
          issue56Timer.restart();
          return;
        }
        if (!harness.issue56Tray.inConversationView || w.selectedChatId !== "env:agent-thread:claudeAgent:claude:work:hist-billing") {
          console.error("SMOKE FAIL: successful historical resume must open it in the active chat view; got selectedChatId=" + w.selectedChatId);
          harness.passed = false;
        }
        if (harness.issue56Tray) harness.issue56Tray.destroy();
        interactionWindow.hide();
        w.destroy();
        harness.finishSmoke();
      }
    }
  }

  function findByObjectName(rootItem, name) {
    if (!rootItem) return null;
    if (rootItem.objectName === name) return rootItem;
    var kids = rootItem.children || [];
    for (var i = 0; i < kids.length; i++) {
      var found = findByObjectName(kids[i], name);
      if (found) return found;
    }
    return null;
  }

  function findComposer(item) {
    if (item.visible && typeof item.insert === "function" && item.cursorPosition !== undefined) return item;
    var children = item.children || [];
    for (var i = 0; i < children.length; i++) {
      var found = findComposer(children[i]);
      if (found) return found;
    }
    return null;
  }

  function finishSmoke() {
    if (harness.passed) {
      console.log("COMPANION PLUGIN DUAL-SURFACE SMOKE PASS (REPEATABLE LOAD/UNLOAD VERIFIED)");
    } else {
      console.error("COMPANION PLUGIN DUAL-SURFACE SMOKE FAIL");
    }
    Quickshell.execDetached(["kill", "-TERM", String(Quickshell.processId)]);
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
