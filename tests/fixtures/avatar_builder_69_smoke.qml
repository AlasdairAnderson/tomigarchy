import Quickshell
import QtQuick
import qs.Commons as Commons
import qs.Ui
import "AvatarLoader.js" as Helpers

ShellRoot {
  id: harness
  Item { id: scene; visible: true; width: 480; height: 720 }
  property bool passed: true
  property var widgetRef: null
  property var trayRef: null
  property int phase: 0
  property int waitAttempts: 0
  property int initialHotReloadToken: -1

  function fail(msg) {
    console.error("SMOKE FAIL: " + msg);
    harness.passed = false;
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

  function findPackById(packs, packId) {
    if (!packs) return null;
    for (var i = 0; i < packs.length; i++) {
      if (packs[i] && packs[i].manifest && packs[i].manifest.id === packId) {
        return packs[i];
      }
    }
    return null;
  }

  function finishAndExit() {
    if (harness.trayRef) harness.trayRef.destroy();
    if (harness.widgetRef) harness.widgetRef.destroy();

    if (harness.passed) {
      console.log("COMPANION PLUGIN DUAL-SURFACE SMOKE PASS (AVATAR BUILDER & HOT-RELOAD ISSUE #69 VERIFIED)");
    } else {
      console.error("COMPANION PLUGIN DUAL-SURFACE SMOKE FAILED");
    }
    Quickshell.execDetached(["kill", "-TERM", String(Quickshell.processId)]);
  }

  function writeGeneratedPack(packId, displayName, fpsVal, onDone) {
    var w = harness.widgetRef;
    var targetDir = w.userAvatarsDir + "/" + packId;
    var starterSprite = w.pluginSourceDir + "/avatars/starter/sprites.png";
    var manifestJson = JSON.stringify({
      schemaVersion: 1,
      id: packId,
      name: displayName,
      version: "1.0.0",
      author: "Avatar Builder",
      license: "CC0-1.0",
      description: "Live hot-reloaded pack",
      spriteSheet: "sprites.png",
      frameWidth: 32,
      frameHeight: 32,
      fps: fpsVal,
      smooth: false,
      animations: {
        idle: { row: 0, frameCount: 4, fps: fpsVal, loop: true },
        running: { row: 1, frameCount: 4, fps: fpsVal, loop: true },
        attention: { row: 2, frameCount: 4, fps: fpsVal, loop: true },
        unread: { row: 3, frameCount: 4, fps: fpsVal, loop: true },
        failed: { row: 4, frameCount: 4, fps: fpsVal, loop: true },
        stale: { row: 5, frameCount: 4, fps: fpsVal, loop: true }
      }
    });
    var proc = Qt.createQmlObject('import Quickshell.Io; Process {}', harness);
    proc.command = [
      "bash", "-c",
      'mkdir -p "$1" && cp "$2" "$1/sprites.png" && printf "%s\n" "$3" > "$1/avatar.json"',
      "write-pack", targetDir, starterSprite, manifestJson
    ];
    proc.onExited.connect(function() {
      proc.destroy();
      if (typeof onDone === "function") onDone();
    });
    proc.running = true;
  }

  Timer {
    id: stepTimer
    interval: 300
    repeat: false
    onTriggered: {
      var w = harness.widgetRef;
      var tray = harness.trayRef;

      if (harness.phase === 1) {
        if (!w || w.avatars.availablePacks.length < 1) {
          stepTimer.interval = 150;
          stepTimer.restart();
          return;
        }

        console.log("Issue #69: Testing Docked Avatars Builder UI, presets, palette toggle, and chat drill-down...");

        var avatarsTabMouse = findByObjectName(tray, "tabMouseArea_avatars");
        if (!avatarsTabMouse) {
          harness.fail("Missing tabMouseArea_avatars");
          harness.finishAndExit();
          return;
        }
        avatarsTabMouse.clicked(null);
        if (!tray.avatarsTabVisible) {
          harness.fail("Avatars tab did not become visible");
        }

        var builderCard = findByObjectName(tray, "avatarBuilderCard");
        var builderToggle = findByObjectName(tray, "avatarBuilderToggleMouseArea");
        if (!builderCard || !builderToggle) {
          harness.fail("Missing avatarBuilderCard or avatarBuilderToggleMouseArea");
          harness.finishAndExit();
          return;
        }

        // Default preset must be smooth-arcade
        if (builderCard.selectedPreset !== "smooth-arcade") {
          harness.fail("Expected default builder preset 'smooth-arcade', got " + builderCard.selectedPreset);
        }

        // Expand builder composer
        builderToggle.clicked(null);
        if (!builderCard.expanded) {
          harness.fail("Clicking + Generate New Tomigarchy did not expand builder form");
        }

        // Custom controls hidden until custom preset selected
        var customControls = findByObjectName(tray, "avatarBuilderCustomControls");
        if (!customControls || customControls.visible) {
          harness.fail("Custom controls should be hidden while smooth-arcade preset is selected");
        }

        // Cycle through Retro Pixel -> HD Illustrated -> Custom
        var retroBtn = findByObjectName(tray, "avatarPreset_retro-pixel");
        var hdBtn = findByObjectName(tray, "avatarPreset_hd-illustrated");
        var customBtn = findByObjectName(tray, "avatarPreset_custom");
        if (!retroBtn || !hdBtn || !customBtn) {
          harness.fail("Missing one or more preset buttons (retro-pixel, hd-illustrated, custom)");
          harness.finishAndExit();
          return;
        }

        retroBtn.clicked(null);
        if (builderCard.selectedPreset !== "retro-pixel") {
          harness.fail("Failed to select retro-pixel preset");
        }
        hdBtn.clicked(null);
        if (builderCard.selectedPreset !== "hd-illustrated") {
          harness.fail("Failed to select hd-illustrated preset");
        }
        customBtn.clicked(null);
        if (builderCard.selectedPreset !== "custom" || !customControls.visible) {
          harness.fail("Selecting custom preset must reveal custom controls");
        }

        // Configure custom controls: Clean Vector, 128x128, 24 fps, 10+ Extended Rows
        var styleBtn = findByObjectName(tray, "avatarArtStyle_clean-vector");
        var frameSizeBtn = findByObjectName(tray, "avatarFrameSize_128");
        var fpsBtn = findByObjectName(tray, "avatarFps_24");
        var rowSetBtn = findByObjectName(tray, "avatarRowSet_extended-10+");
        if (!styleBtn || !frameSizeBtn || !fpsBtn || !rowSetBtn) {
          harness.fail("Missing custom control chips (clean-vector, 128x128, 24fps, extended-10+)");
          harness.finishAndExit();
          return;
        }
        styleBtn.clicked(null);
        frameSizeBtn.clicked(null);
        fpsBtn.clicked(null);
        rowSetBtn.clicked(null);

        // Toggle Seed from Current Omarchy Theme palette
        var themeToggle = findByObjectName(tray, "avatarThemePaletteToggleMouseArea");
        if (!themeToggle) {
          harness.fail("Missing avatarThemePaletteToggleMouseArea");
        } else {
          themeToggle.clicked(null);
          if (builderCard.seedFromOmarchyTheme !== true) {
            harness.fail("Clicking theme palette toggle did not enable seedFromOmarchyTheme");
          }
        }

        // Fill character description & optional display name and submit
        var promptInput = findByObjectName(tray, "avatarBuilderPromptInput");
        var nameInput = findByObjectName(tray, "avatarBuilderNameInput");
        var submitBtn = findByObjectName(tray, "avatarBuilderSubmitMouseArea");
        if (!promptInput || !nameInput || !submitBtn) {
          harness.fail("Missing builder inputs or submit button");
          harness.finishAndExit();
          return;
        }
        promptInput.text = "Cyberpunk fox with glowing visor";
        nameInput.text = "Cyber Fox";
        submitBtn.clicked(null);

        harness.phase = 2;
        harness.waitAttempts = 0;
        stepTimer.interval = 200;
        stepTimer.restart();
        return;
      }

      if (harness.phase === 2) {
        // Wait for builder CLI response to transition Docked panel straight into Single-Chat Conversation View
        var expectedSubjectId = "env:agent-thread:codex:main:avatar-builder-1";
        if (w.store.selectedSubjectId !== expectedSubjectId && harness.waitAttempts < 40) {
          harness.waitAttempts += 1;
          stepTimer.interval = 120;
          stepTimer.restart();
          return;
        }
        if (w.store.selectedSubjectId !== expectedSubjectId) {
          harness.fail("Submitting builder did not open builder chat conversation view; selectedSubjectId=" + w.store.selectedSubjectId);
        }
        if (!tray.chatsTabVisible || !tray.inConversationView) {
          harness.fail("Expected immediate transition into Chats Single-Chat Conversation View after builder submit");
        }

        console.log("Issue #69: Verifying automatic discovery and live hot-reload on turn settlement...");
        harness.writeGeneratedPack("cyber-fox", "Cyber Fox", 8, function() {
          // Simulate turn settlement in snapshot (running 2 -> 1, new unread outcome)
          var settled = JSON.parse(JSON.stringify(w.snapshot));
          settled.revision = (settled.revision || 1) + 1;
          settled.generatedAt = new Date().toISOString();
          settled.aggregate.counts.running = 1;
          w.parseSnapshot(JSON.stringify(settled));

          harness.phase = 3;
          harness.waitAttempts = 0;
          stepTimer.interval = 200;
          stepTimer.restart();
        });
        return;
      }

      if (harness.phase === 3) {
        var foxPack = findPackById(w.avatars.availablePacks, "cyber-fox");
        if (!foxPack && harness.waitAttempts < 40) {
          harness.waitAttempts += 1;
          stepTimer.interval = 150;
          stepTimer.restart();
          return;
        }
        if (!foxPack) {
          harness.fail("Live hot-reload did not discover newly generated cyber-fox pack without restart");
          harness.finishAndExit();
          return;
        }
        if (foxPack.isBundled !== false || foxPack.manifest.name !== "Cyber Fox") {
          harness.fail("Hot-reloaded cyber-fox pack metadata mismatch: " + JSON.stringify(foxPack.manifest));
        }
        harness.initialHotReloadToken = foxPack.manifest._reloadToken;

        // Select cyber-fox, then refine it in-place on turn 2 + add a second custom pack (neon-owl)
        w.avatars.selectAvatarPack("cyber-fox");
        if (w.avatars.selectedAvatarId !== "cyber-fox" || !w.notifications.activeAvatarManifest || w.notifications.activeAvatarManifest.id !== "cyber-fox") {
          harness.fail("Could not select hot-reloaded cyber-fox pack");
        }

        harness.writeGeneratedPack("cyber-fox", "Cyber Fox v2", 16, function() {
          harness.writeGeneratedPack("neon-owl", "Neon Owl", 12, function() {
            w.avatars.checkUserPacksHotReload(false);
            harness.phase = 4;
            harness.waitAttempts = 0;
            stepTimer.interval = 200;
            stepTimer.restart();
          });
        });
        return;
      }

      if (harness.phase === 4) {
        var updatedFox = findPackById(w.avatars.availablePacks, "cyber-fox");
        var owlPack = findPackById(w.avatars.availablePacks, "neon-owl");
        if ((!updatedFox || updatedFox.manifest.name !== "Cyber Fox v2" || !owlPack) && harness.waitAttempts < 40) {
          harness.waitAttempts += 1;
          stepTimer.interval = 150;
          stepTimer.restart();
          return;
        }
        if (!updatedFox || updatedFox.manifest.name !== "Cyber Fox v2" || updatedFox.manifest.fps !== 16) {
          harness.fail("In-place refinement of cyber-fox did not hot-reload");
        } else if (updatedFox.manifest._reloadToken <= harness.initialHotReloadToken) {
          harness.fail("Hot-reload must bump _reloadToken for updated sprites");
        }
        if (!w.notifications.activeAvatarManifest || w.notifications.activeAvatarManifest.name !== "Cyber Fox v2") {
          harness.fail("Active avatar manifest did not hot-reload to refined Cyber Fox v2");
        }
        if (!owlPack || owlPack.manifest.name !== "Neon Owl") {
          harness.fail("Second custom pack neon-owl was not discovered alongside cyber-fox");
        }
        harness.finishAndExit();
      }
    }
  }

  Component.onCompleted: {
    var widgetComp = Qt.createComponent(Qt.resolvedUrl("CompanionWidget.qml"));
    var trayComp = Qt.createComponent(Qt.resolvedUrl("CompanionTrayContent.qml"));
    if (widgetComp.status !== Component.Ready || trayComp.status !== Component.Ready) {
      fail("Failed to load CompanionWidget or CompanionTrayContent");
      finishAndExit();
      return;
    }

    var w = widgetComp.createObject(scene, { moduleName: "tomigarchy.companion" });
    var tray = trayComp.createObject(scene, { shell: w, store: w.store, notifications: w.notifications, avatars: w.avatars, width: 440, height: 640 });
    harness.widgetRef = w;
    harness.trayRef = tray;

    harness.phase = 1;
    stepTimer.interval = 300;
    stepTimer.restart();
  }

  Timer {
    interval: 15000
    running: true
    onTriggered: {
      console.error("COMPANION PLUGIN TIMEOUT SHUTDOWN (ISSUE #69)");
      Quickshell.execDetached(["kill", "-TERM", String(Quickshell.processId)]);
    }
  }
}
