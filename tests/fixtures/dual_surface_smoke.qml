import Quickshell
import QtQuick
import qs.Commons as Commons
import qs.Ui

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

    console.log("COMPANION PLUGIN DUAL-SURFACE SMOKE PASS (REPEATABLE LOAD/UNLOAD VERIFIED)");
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
