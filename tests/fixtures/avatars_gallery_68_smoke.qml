import Quickshell
import QtQuick
import qs.Commons as Commons
import qs.Ui
import "AvatarLoader.js" as Helpers

ShellRoot {
  id: harness
  Item { id: scene; visible: true; width: 480; height: 640 }
  property bool passed: true
  property var widgetRef: null
  property var trayRef: null
  property int phase: 0
  property int deleteWaitAttempts: 0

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

  function hasVisibleText(rootItem, textSubstr) {
    if (!rootItem || !rootItem.visible) return false;
    if (typeof rootItem.text === "string" && rootItem.text.indexOf(textSubstr) !== -1) {
      return true;
    }
    var kids = rootItem.children || [];
    for (var i = 0; i < kids.length; i++) {
      if (hasVisibleText(kids[i], textSubstr)) return true;
    }
    return false;
  }

  function finishAndExit() {
    if (harness.trayRef) harness.trayRef.destroy();
    if (harness.widgetRef) harness.widgetRef.destroy();

    if (harness.passed) {
      console.log("COMPANION PLUGIN DUAL-SURFACE SMOKE PASS (AVATARS GALLERY & MULTI-ROW ISSUE #68 VERIFIED)");
    } else {
      console.error("COMPANION PLUGIN DUAL-SURFACE SMOKE FAILED");
    }
    Quickshell.execDetached(["kill", "-TERM", String(Quickshell.processId)]);
  }

  Timer {
    id: stepTimer
    interval: 350
    repeat: false
    onTriggered: {
      var w = harness.widgetRef;
      var tray = harness.trayRef;

      if (harness.phase === 1) {
        // Wait until both starter-tomigarchy and custom-highres-pack are discovered from disk
        if (!w || w.availablePacks.length < 2) {
          stepTimer.interval = 150;
          stepTimer.restart();
          return;
        }

        console.log("Issue #68: Testing Docked Avatars gallery cards, live previews, selection, and deletion...");

        // Switch to Docked Avatars tab
        var avatarsTabMouse = findByObjectName(tray, "tabMouseArea_avatars");
        if (!avatarsTabMouse) {
          harness.fail("Missing tabMouseArea_avatars");
          harness.finishAndExit();
          return;
        }
        avatarsTabMouse.clicked(null);
        if (!tray.avatarsTabVisible || !hasVisibleText(tray, "AVATAR PACKS")) {
          harness.fail("Avatars tab did not become visible");
        }
        if (!hasVisibleText(tray, "Starter Tomigarchy") || !hasVisibleText(tray, "High-Res Multi-Row Mascot")) {
          harness.fail("Gallery must display both bundled and custom user avatar packs");
        }

        // Bundled starter-tomigarchy must NOT expose a visible Delete action (and legacy starter-sentinel alias must also be rejected)
        var starterDelete = findByObjectName(tray, "deleteAvatarMouseArea_starter-tomigarchy");
        if (starterDelete && starterDelete.visible) {
          harness.fail("Bundled starter-tomigarchy pack must never show a Delete button");
        }
        if (w.deleteAvatarPack("starter-tomigarchy") !== false || w.deleteAvatarPack("starter-sentinel") !== false) {
          harness.fail("deleteAvatarPack must refuse to delete bundled starter-tomigarchy or legacy starter-sentinel");
        }

        // Live state preview controls on custom pack BEFORE selecting it
        var customPreview = findByObjectName(tray, "avatarCardPreview_custom-highres-pack");
        if (!customPreview) {
          harness.fail("Missing avatarCardPreview_custom-highres-pack");
        } else {
          if (customPreview.spriteSmooth !== true || customPreview.spriteMipmap !== true) {
            harness.fail("Custom pack with smooth:true must render with smooth=true and mipmap=true");
          }
          var statesToPreview = ["running", "attention", "completed", "failed", "dragging", "waving", "jumping", "sleeping"];
          for (var i = 0; i < statesToPreview.length; i++) {
            var st = statesToPreview[i];
            var chipMouse = findByObjectName(tray, "previewState_custom-highres-pack_" + st);
            if (!chipMouse) {
              harness.fail("Missing preview state chip for " + st);
            } else {
              chipMouse.clicked(null);
              if (customPreview.stateName !== st) {
                harness.fail("Clicking preview chip '" + st + "' failed to update stateName=" + customPreview.stateName);
              }
              // custom-highres-pack uses starter's 23-row sprites.png; rows 0..13 all resolve directly.
              if (customPreview.effectiveState !== st) {
                harness.fail("Preview chip '" + st + "' expected effectiveState=" + st + ", got " + customPreview.effectiveState);
              }
              if (st === "completed" && customPreview.animLoop !== false) {
                harness.fail("Preview chip 'completed' must default to animLoop=false");
              }
            }
          }
        }

        // Previewing an omitted extended state on starter-tomigarchy must fall back gracefully to idle
        var starterPreview = findByObjectName(tray, "avatarCardPreview_starter-tomigarchy");
        var starterWaveChip = findByObjectName(tray, "previewState_starter-tomigarchy_waving");
        if (!starterPreview || !starterWaveChip) {
          harness.fail("Missing starter-tomigarchy preview or waving chip");
        } else {
          if (starterPreview.spriteSmooth !== false) {
            harness.fail("starter-tomigarchy (pixel default) must keep smooth=false");
          }
          starterWaveChip.clicked(null);
          if (starterPreview.stateName !== "waving" || starterPreview.effectiveState !== "idle") {
            harness.fail("Omitted waving state on starter-tomigarchy must fall back to idle, got " + starterPreview.effectiveState);
          }
        }

        // Selecting legacy starter-sentinel ID must alias cleanly to starter-tomigarchy
        w.selectAvatarPack("starter-sentinel");
        if (w.selectedAvatarId !== "starter-tomigarchy" || !w.activeAvatarManifest || w.activeAvatarManifest.id !== "starter-tomigarchy") {
          harness.fail("Legacy starter-sentinel selection must alias to starter-tomigarchy, got " + w.selectedAvatarId);
        }

        // One-click switching to custom-highres-pack
        var selectCustom = findByObjectName(tray, "selectAvatarMouseArea_custom-highres-pack");
        if (!selectCustom) {
          harness.fail("Missing selectAvatarMouseArea_custom-highres-pack");
        } else {
          selectCustom.clicked(null);
          if (w.selectedAvatarId !== "custom-highres-pack" || !w.activeAvatarManifest || w.activeAvatarManifest.id !== "custom-highres-pack") {
            harness.fail("One-click select did not activate custom-highres-pack, selected=" + w.selectedAvatarId);
          }
        }

        // Delete active custom pack -> async disk deletion must remove pack & fall back to starter-sentinel
        var deleteCustom = findByObjectName(tray, "deleteAvatarMouseArea_custom-highres-pack");
        if (!deleteCustom || !deleteCustom.visible) {
          harness.fail("Custom pack must show a visible Delete button");
        } else {
          deleteCustom.clicked(null);
        }

        harness.phase = 2;
        stepTimer.interval = 350;
        stepTimer.restart();
        return;
      }

      if (harness.phase === 2) {
        if (w.availablePacks.length > 1 && harness.deleteWaitAttempts < 50) {
          harness.deleteWaitAttempts += 1;
          stepTimer.interval = 150;
          stepTimer.restart();
          return;
        }
        if (w.selectedAvatarId !== "starter-tomigarchy") {
          harness.fail("Deleting active custom pack must fall back to starter-tomigarchy, got " + w.selectedAvatarId);
        }
        if (!w.activeAvatarManifest || w.activeAvatarManifest.id !== "starter-tomigarchy") {
          harness.fail("Active avatar manifest must fall back to starter-tomigarchy after deletion");
        }
        if (w.availablePacks.length !== 1 || w.availablePacks[0].manifest.id !== "starter-tomigarchy") {
          harness.fail("Deleted custom pack must be removed from availablePacks, count=" + w.availablePacks.length);
        }
        w.performSaveSettings();
        harness.phase = 3;
        stepTimer.interval = 250;
        stepTimer.restart();
        return;
      }

      if (harness.phase === 3) {
        harness.finishAndExit();
      }
    }
  }

  Component.onCompleted: {
    // 1. Validate AvatarLoader.js multi-row, 64-frame, fps 0.5..60, smooth, and extended state contract
    var multiManifestRaw = {
      schemaVersion: 1,
      id: "multi-row-test",
      name: "Multi Row Test",
      version: "1.0.0",
      author: "Tomigarchy",
      license: "MIT",
      spriteSheet: Qt.resolvedUrl("avatars/starter/sprites.png").toString(),
      frameWidth: 32,
      frameHeight: 32,
      fps: 0.5,
      smooth: true,
      animations: {
        idle: { row: 0, frameCount: 4, fps: 4, loop: true },
        running: { row: 1, frameCount: 64, rowSpan: 4, columnsPerRow: 16, fps: 60, loop: true },
        completed: { row: 6, frameCount: 7, rowSpan: 2, columnsPerRow: 4, fps: 10 },
        dragging: { row: 8, frameCount: 4, fps: 8 },
        "dragging-left": { row: 9, frameCount: 4, fps: 8 },
        "dragging-right": { row: 10, frameCount: 4, fps: 8 },
        waving: { row: 11, frameCount: 4, fps: 8 },
        jumping: { row: 12, frameCount: 4, fps: 12 },
        sleeping: { row: 13, frameCount: 4, fps: 0.5 }
      }
    };
    var validated = Helpers.validateManifest(multiManifestRaw, "");
    if (!validated) {
      fail("validateManifest rejected valid >6-row, 64-frame, smooth manifest");
    } else {
      if (validated.smooth !== true || Helpers.isSmoothScaling(validated) !== true) {
        fail("Expected smooth=true on validated manifest");
      }
      var compAnim = Helpers.resolveAnimation(validated, "completed");
      if (compAnim.effectiveState !== "completed" || compAnim.loop !== false || compAnim.rowSpan !== 2 || compAnim.columnsPerRow !== 4) {
        fail("completed animation resolution mismatch: " + JSON.stringify(compAnim));
      }
      // Verify multi-row frame coordinate wrapping
      var tallSheet = { frameWidth: 32, frameHeight: 32, sheetWidth: 128, sheetHeight: 512 };
      var c0 = Helpers.computeFrameCoords(compAnim, 0, tallSheet);
      var c4 = Helpers.computeFrameCoords(compAnim, 4, tallSheet);
      var c6 = Helpers.computeFrameCoords(compAnim, 6, tallSheet);
      if (c0.row !== 6 || c0.col !== 0 || c4.row !== 7 || c4.col !== 0 || c6.row !== 7 || c6.col !== 2) {
        fail("Multi-row computeFrameCoords mismatch: c0=" + JSON.stringify(c0) + ", c4=" + JSON.stringify(c4) + ", c6=" + JSON.stringify(c6));
      }
      // Verify out-of-sheet-bounds falls back cleanly to idle in resolveAnimation and clamps to (0,0) in computeFrameCoords
      var shortSheet = { frameWidth: 32, frameHeight: 32, sheetWidth: 128, sheetHeight: 192 };
      var oobResolved = Helpers.resolveAnimation(validated, "completed", shortSheet);
      if (oobResolved.effectiveState !== "idle" || oobResolved.row !== 0 || oobResolved.loop !== true) {
        fail("resolveAnimation out-of-bounds must fall back cleanly to idle: " + JSON.stringify(oobResolved));
      }
      var oob = Helpers.computeFrameCoords(
        Helpers.resolveAnimation(validated, "sleeping"),
        2, shortSheet
      );
      if (!oob.outOfBounds || oob.row !== 0 || oob.col !== 0) {
        fail("Out-of-bounds computeFrameCoords must clamp safely to (0,0): " + JSON.stringify(oob));
      }
      // Verify 60fps interval is not capped at 20ms (50fps) and replayAnimation clears chained activeClipState
      var avatarComp = Qt.createComponent(Qt.resolvedUrl("CompanionAvatar.qml"));
      var fpsProbe = avatarComp.createObject(scene, {
        manifest: validated,
        stateName: "running",
        choreographerEnabled: false,
        targetSize: 32
      });
      if (!fpsProbe || fpsProbe.currentFrameIntervalMs > 18) {
        fail("60fps animation must not be clamped to 20ms, got " + (fpsProbe ? fpsProbe.currentFrameIntervalMs : "null"));
      }
      if (fpsProbe) {
        fpsProbe.stateName = "completed";
        fpsProbe.activeClipState = "idle";
        fpsProbe.replayAnimation();
        if (fpsProbe.activeClipState !== "" || fpsProbe.effectiveRequestedState !== "completed") {
          fail("replayAnimation must clear activeClipState so chained one-shot previews replay from stateName");
        }
        fpsProbe.destroy();
      }
    }

    // Invalid bounds must be rejected
    if (Helpers.isValidAnimationDef({ row: 0, frameCount: 65 })) {
      fail("frameCount > 64 must be rejected");
    }
    if (Helpers.isValidAnimationDef({ row: 0, frameCount: 4, fps: 0.4 }) || Helpers.isValidAnimationDef({ row: 0, frameCount: 4, fps: 61 })) {
      fail("fps outside 0.5..60 must be rejected");
    }
    if (Helpers.isValidAnimationDef({ row: 0, frameCount: 10, rowSpan: 2, columnsPerRow: 4 })) {
      fail("frameCount exceeding rowSpan * columnsPerRow must be rejected");
    }

    // 2. Instantiate CompanionWidget & CompanionTrayContent to exercise Docked Avatars Gallery
    var widgetComp = Qt.createComponent(Qt.resolvedUrl("CompanionWidget.qml"));
    var trayComp = Qt.createComponent(Qt.resolvedUrl("CompanionTrayContent.qml"));
    if (widgetComp.status !== Component.Ready || trayComp.status !== Component.Ready) {
      fail("Failed to load CompanionWidget or CompanionTrayContent");
      finishAndExit();
      return;
    }

    var w = widgetComp.createObject(scene, { moduleName: "tomigarchy.companion" });
    var tray = trayComp.createObject(scene, { controller: w, width: 440, height: 560 });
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
      console.error("COMPANION PLUGIN TIMEOUT SHUTDOWN (ISSUE #68)");
      Quickshell.execDetached(["kill", "-TERM", String(Quickshell.processId)]);
    }
  }
}
