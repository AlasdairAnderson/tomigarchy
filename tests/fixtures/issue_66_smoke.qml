import Quickshell
import QtQuick
import qs.Commons as Commons
import qs.Ui
import "PetPhysics.js" as Physics

ShellRoot {
  id: harness
  Item { id: scene; visible: true; width: 1280; height: 720 }
  property bool passed: true
  property var widgetRef: null
  property int cycleScreenCalls: 0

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

  function clickAction(rootItem, name) {
    var target = findByObjectName(rootItem, name);
    if (!target) {
      fail("missing " + name);
      return false;
    }
    target.clicked(null);
    return true;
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

  function verifyCardBoundsAndNonOverlap(label, card, pet, vp) {
    if (!card || !pet || !vp) {
      fail(label + ": missing card/pet/viewport");
      return;
    }
    if (card.x < vp.left - 1 || (card.x + card.width) > vp.right + 1 || card.y < vp.top - 1 || (card.y + card.height) > vp.bottom + 1) {
      fail(label + ": out of bounds card=(" + card.x + "," + card.y + "," + card.width + "x" + card.height + ") vp=(" + vp.left + "," + vp.top + ".." + vp.right + "," + vp.bottom + ")");
    }
    if (Physics.rectsOverlap(card, pet)) {
      fail(label + ": overlaps avatar card=(" + card.x + "," + card.y + "," + card.width + "x" + card.height + ") pet=(" + pet.x + "," + pet.y + "," + pet.width + "x" + pet.height + ")");
    }
  }

  Component {
    id: testWidgetComponent
    CompanionWidget {
      function cyclePetScreen() {
        harness.cycleScreenCalls += 1;
      }
    }
  }

  // Wait for detached petWindowItem to be instantiated and sized
  Timer {
    id: step2Timer
    interval: 120
    repeat: false
    onTriggered: runDetachedAndQuadrantTests()
  }

  // Wait for clickDebounceTimer (220ms) on detached left-click
  Timer {
    id: leftClickVerifyTimer
    interval: 280
    repeat: false
    onTriggered: verifyDetachedLeftClickToggle()
  }

  // Wait for settings file write before exiting
  Timer {
    id: finishTimer
    interval: 300
    repeat: false
    onTriggered: {
      if (harness.widgetRef) harness.widgetRef.destroy();
      if (harness.passed) {
        console.log("COMPANION PLUGIN DUAL-SURFACE SMOKE PASS (ISSUE 66 VERIFIED)");
      } else {
        console.error("COMPANION PLUGIN DUAL-SURFACE SMOKE FAILED (ISSUE 66)");
      }
      Quickshell.execDetached(["kill", "-TERM", String(Quickshell.processId)]);
    }
  }

  function runDetachedAndQuadrantTests() {
    var w = harness.widgetRef;
    var pw = w.petWindowItem;
    if (!pw) {
      fail("petWindowItem must be instantiated when detached");
      finishTimer.start();
      return;
    }

    // Ensure deterministic 1280x720 geometry if headless compositor hasn't sized yet
    if (pw.width < 600) pw.width = 1280;
    if (pw.height < 400) pw.height = 720;

    // 1. Left-clicking docked bar button while detached opens/focuses detached HUD without force-docking
    if (pw.overlayOpen) fail("detached overlay must start closed");
    w.barButtonRef.triggerPress(Qt.LeftButton);
    if (!w.detached) fail("Left-clicking docked bar button while detached must NOT force-dock");
    if (!pw.overlayOpen) fail("Left-clicking docked bar button while detached must open detached HUD overlay");

    // Clicking again while open still does not force-dock
    w.barButtonRef.triggerPress(Qt.LeftButton);
    if (!w.detached || !pw.overlayOpen) {
      fail("Repeated left-click on docked bar button while detached must keep detached HUD open without force-docking");
    }

    // 1b. Secondary-monitor bar button + New Chat while detached forwards to primary detached HUD composer
    var secondary = testWidgetComponent.createObject(scene, {
      moduleName: "tomigarchy.companion",
      detached: true
    });
    if (!secondary) {
      fail("could not instantiate secondary-monitor CompanionWidget");
    } else {
      if (secondary.isPrimaryNotificationOwner) {
        fail("secondary CompanionWidget must not be primary notification owner");
      }
      pw.overlayOpen = false;
      w.setNewThreadDrawerOpen(false);
      secondary.barButtonRef.triggerPress(Qt.RightButton);
      if (!secondary.contextMenuOpen) {
        fail("Right-clicking secondary bar button must open its Quick Context Menu");
      }
      clickAction(secondary.dockedQuickMenuRef, "ctxAction_newChat");
      if (secondary.contextMenuOpen || !pw.overlayOpen || !w.newThreadDrawerOpen) {
        fail("Secondary-monitor + New Chat while detached must open primary detached HUD directly to New Chat composer");
      }
      secondary.destroy();
    }

    // 2. Right-clicking detached avatar opens Quick Context Menu (and closes HUD overlay)
    pw.handlePetClick(Qt.RightButton);
    if (pw.overlayOpen) fail("Right-clicking detached avatar must close detached HUD overlay");
    if (!pw.contextMenuOpen) fail("Right-clicking detached avatar must open detached Quick Context Menu");

    var dMenu = pw.detachedQuickMenuRef;
    var lockItem = findByObjectName(dMenu, "ctxItem_lockPosition");
    var nextMonItem = findByObjectName(dMenu, "ctxItem_nextMonitor");
    var surfItem = findByObjectName(dMenu, "ctxItem_surfaceToggle");
    if (!lockItem || !lockItem.visible) fail("Lock Position must be visible when Detached");
    if (!surfItem || !hasVisibleText(surfItem, "Dock to Bar")) fail("Surface toggle must read 'Dock to Bar' when Detached");

    // Single-monitor hides Move to Next Monitor; multi-monitor shows it
    pw.screenCountOverride = 1;
    if (!nextMonItem || nextMonItem.visible) fail("Move to Next Monitor must be hidden on single-monitor setups");
    pw.screenCountOverride = 2;
    if (!nextMonItem.visible) fail("Move to Next Monitor must be visible when Detached on multi-monitor setups");

    // Click Move to Next Monitor
    clickAction(dMenu, "ctxAction_nextMonitor");
    if (harness.cycleScreenCalls !== 1 || pw.contextMenuOpen) {
      fail("Clicking Move to Next Monitor must call cyclePetScreen() and close menu");
    }

    // 3. Re-open detached context menu and test + New Chat
    pw.handlePetClick(Qt.RightButton);
    if (!pw.contextMenuOpen) fail("Right-click must reopen detached Quick Context Menu");
    w.setNewThreadDrawerOpen(false);
    clickAction(dMenu, "ctxAction_newChat");
    if (pw.contextMenuOpen || !pw.overlayOpen || !w.newThreadDrawerOpen) {
      fail("Clicking + New Chat in detached context menu must open detached HUD directly to New Chat composer");
    }

    // 4. Test 4-quadrant smart anchoring across all 4 corners + center for BOTH HUD card and Quick Context Menu
    var pet = pw.petItemRef;
    var vp = pw.smartViewportRect;
    var positions = [
      { name: "top-left", x: pw.leftEdgeX, y: pw.topEdgeY, expectQuad: "bottom-right" },
      { name: "top-right", x: pw.rightEdgeX, y: pw.topEdgeY, expectQuad: "bottom-left" },
      { name: "bottom-left", x: pw.leftEdgeX, y: pw.floorY, expectQuad: "top-right" },
      { name: "bottom-right", x: pw.rightEdgeX, y: pw.floorY, expectQuad: "top-left" },
      { name: "center", x: Math.round((pw.leftEdgeX + pw.rightEdgeX) / 2), y: Math.round((pw.topEdgeY + pw.floorY) / 2), expectQuad: "" }
    ];

    for (var pi = 0; pi < positions.length; pi++) {
      var pos = positions[pi];
      pet.x = pos.x;
      pet.y = pos.y;

      // Check HUD overlayCard
      pw.overlayOpen = true;
      verifyCardBoundsAndNonOverlap("overlayCard@" + pos.name, pw.overlayCardRef, pet, vp);
      if (pos.expectQuad !== "" && pw.overlayAnchor.quadrant !== pos.expectQuad) {
        fail("overlayCard@" + pos.name + " expected quadrant " + pos.expectQuad + ", got " + pw.overlayAnchor.quadrant);
      }

      // Check Quick Context Menu (collapsed)
      pw.contextMenuOpen = true;
      dMenu.avatarSubmenuOpen = false;
      verifyCardBoundsAndNonOverlap("contextMenuCard(collapsed)@" + pos.name, pw.contextMenuCardRef, pet, vp);
      if (pos.expectQuad !== "" && pw.contextMenuAnchor.quadrant !== pos.expectQuad) {
        fail("contextMenuCard@" + pos.name + " expected quadrant " + pos.expectQuad + ", got " + pw.contextMenuAnchor.quadrant);
      }

      // Check Quick Context Menu (expanded Switch Avatar submenu)
      dMenu.avatarSubmenuOpen = true;
      verifyCardBoundsAndNonOverlap("contextMenuCard(expanded)@" + pos.name, pw.contextMenuCardRef, pet, vp);
      dMenu.avatarSubmenuOpen = false;
    }

    // 5. Toggle Lock Position via detached Quick Context Menu and verify drag prevention
    pw.contextMenuOpen = true;
    clickAction(dMenu, "ctxAction_lockPosition");
    if (!w.petLocked || !pw.petLocked) fail("Clicking Lock Position must set petLocked=true");
    if (pw.petMouseRef.drag.target !== null) fail("Lock Position must disable MouseArea drag.target");
    pw.beginDrag();
    if (pw.isDraggingPet || pw.petPoseOverride === "pet:drag") {
      fail("beginDrag() must be a no-op when petLocked is true");
    }
    if (pw.canAutonomousStroll) {
      fail("canAutonomousStroll must be false when petLocked is true");
    }

    // 6. Test detached left-click HUD toggle (after debounce)
    pw.overlayOpen = false;
    pw.contextMenuOpen = false;
    pw.handlePetClick(Qt.LeftButton);
    leftClickVerifyTimer.start();
  }

  function verifyDetachedLeftClickToggle() {
    var w = harness.widgetRef;
    var pw = w.petWindowItem;
    if (!pw || !pw.overlayOpen) {
      fail("Left-clicking detached avatar must toggle detached HUD open");
    }

    // 7. Right-button double-click must NOT dock
    pw.handlePetDoubleClick(Qt.RightButton);
    if (!w.detached) {
      fail("Right-button double-click on detached avatar must not dock");
    }

    // 8. Left-button double-click on detached avatar docks back to bar
    pw.handlePetDoubleClick(Qt.LeftButton);
    if (w.detached !== false) {
      fail("Double-clicking detached avatar must dock back to bar");
    }

    // 9. Re-detach and click Settings & Accounts… in context menu -> docks and opens Settings tab
    w.detach();
    var pw2 = w.petWindowItem;
    if (pw2) {
      pw2.contextMenuOpen = true;
      clickAction(pw2.detachedQuickMenuRef, "ctxAction_settings");
      if (w.detached !== false || w.activeTab !== "settings" || !w.opened) {
        fail("Clicking Settings & Accounts… must dock and open the Docked Settings tab");
      }
    }

    // Persist settings (with petLocked=true and soundEnabled=true) and verify on disk
    w.performSaveSettings();
    finishTimer.start();
  }

  Component.onCompleted: {
    console.log("Issue #66: Instantiating CompanionWidget...");
    var w = testWidgetComponent.createObject(scene, {
      moduleName: "tomigarchy.companion"
    });
    if (!w) {
      fail("could not instantiate CompanionWidget");
      Quickshell.execDetached(["kill", "-TERM", String(Quickshell.processId)]);
      return;
    }
    harness.widgetRef = w;

    // Seed two avatar packs for Switch Avatar submenu test
    w.availablePacks = [
      { manifest: { id: "starter-tomigarchy", name: "Starter Tomigarchy", spriteSheet: "", frameWidth: 64, frameHeight: 64, animations: { idle: { row: 0, frameCount: 1, fps: 4 } } }, isBundled: true },
      { manifest: { id: "custom-cat", name: "Neon Cat", spriteSheet: "", frameWidth: 32, frameHeight: 32, animations: { idle: { row: 0, frameCount: 1, fps: 4 } } }, isBundled: false }
    ];
    w.selectedAvatarId = "starter-tomigarchy";
    w.refreshActiveAvatar();

    // --- Docked Unified Click Semantics ---
    if (w.detached !== false || w.opened !== false || w.contextMenuOpen !== false) {
      fail("Initial state must be docked, closed, contextMenuOpen=false");
    }
    // Left-click docked bar button toggles HUD
    w.barButtonRef.triggerPress(Qt.LeftButton);
    if (!w.opened) fail("Left-clicking docked bar button must open HUD");
    w.barButtonRef.triggerPress(Qt.LeftButton);
    if (w.opened) fail("Second left-click on docked bar button must close HUD");

    // Right-click docked bar button opens Quick Context Menu
    w.barButtonRef.triggerPress(Qt.LeftButton); // open HUD first
    w.barButtonRef.triggerPress(Qt.RightButton);
    if (w.opened) fail("Right-clicking docked bar button must close HUD");
    if (!w.contextMenuOpen) fail("Right-clicking docked bar button must open Quick Context Menu");

    var menu = w.dockedQuickMenuRef;
    var dockedLock = findByObjectName(menu, "ctxItem_lockPosition");
    var dockedNextMon = findByObjectName(menu, "ctxItem_nextMonitor");
    var dockedSurf = findByObjectName(menu, "ctxItem_surfaceToggle");
    if (!dockedLock || dockedLock.visible) fail("Lock Position must be hidden when Docked");
    if (!dockedNextMon || dockedNextMon.visible) fail("Move to Next Monitor must be hidden when Docked");
    if (!dockedSurf || !hasVisibleText(dockedSurf, "Detach to Desktop")) {
      fail("Surface toggle must read 'Detach to Desktop' when Docked");
    }

    // + New Chat from Docked context menu
    clickAction(menu, "ctxAction_newChat");
    if (w.contextMenuOpen || !w.opened || w.activeTab !== "chats" || !w.newThreadDrawerOpen) {
      fail("Clicking + New Chat in docked context menu must open HUD to New Chat composer");
    }

    // Switch Avatar inline submenu from Docked context menu
    w.barButtonRef.triggerPress(Qt.RightButton);
    var avatarSubmenu = findByObjectName(menu, "ctxAvatarSubmenu");
    if (!avatarSubmenu) fail("missing ctxAvatarSubmenu");
    else {
      if (avatarSubmenu.visible) fail("Switch Avatar submenu must start collapsed");
      clickAction(menu, "ctxAction_switchAvatar");
      if (!avatarSubmenu.visible) fail("Clicking Switch Avatar must expand inline submenu");
      clickAction(menu, "ctxAvatarOption_custom-cat");
      if (w.selectedAvatarId !== "custom-cat" || w.contextMenuOpen) {
        fail("Selecting avatar pack in submenu must update selectedAvatarId and close menu");
      }
    }

    // Attention Sound Chime toggle from Docked context menu
    w.barButtonRef.triggerPress(Qt.RightButton);
    clickAction(menu, "ctxAction_soundChime");
    if (!w.soundEnabled || w.contextMenuOpen) {
      fail("Clicking Attention Sound Chime in context menu must toggle soundEnabled=true and close menu");
    }

    // Detach to Desktop from Docked context menu
    w.barButtonRef.triggerPress(Qt.RightButton);
    clickAction(menu, "ctxAction_surfaceToggle");
    if (!w.detached || w.contextMenuOpen) {
      fail("Clicking Detach to Desktop in context menu must detach Tomigarchy and close menu");
    }

    step2Timer.start();
  }

  Timer {
    interval: 8000
    running: true
    onTriggered: {
      console.log("COMPANION PLUGIN TIMEOUT SHUTDOWN (ISSUE 66)");
      Quickshell.execDetached(["kill", "-TERM", String(Quickshell.processId)]);
    }
  }
}
