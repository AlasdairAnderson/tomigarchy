import Quickshell
import QtQuick
import qs.Commons as Commons
import qs.Ui

ShellRoot {
  id: harness
  Item { id: scene; visible: true; width: 400; height: 400 }
  property bool passed: true

  function fail(msg) {
    console.error("SMOKE FAIL: " + msg);
    harness.passed = false;
  }

  function assertNear(actual, expected, tolerance, label) {
    if (Math.abs(actual - expected) > tolerance) {
      fail(label + ": expected " + expected + " (+/- " + tolerance + "), got " + actual);
    }
  }

  QtObject {
    id: mockHorizontalBar
    property bool vertical: false
    property int barSize: Commons.Style.bar.sizeHorizontal
    property string fontFamily: Commons.Style.font.family
    property color barForeground: Commons.Color.foreground
    property color foreground: Commons.Color.foreground
    property color urgent: Commons.Color.urgent
    property bool foregroundAnimationEnabled: false
    property int showTooltipCalls: 0
    property int hideTooltipCalls: 0
    property string lastTooltipText: ""
    function showTooltip(target, text) {
      showTooltipCalls += 1;
      lastTooltipText = String(text || "");
    }
    function hideTooltip(target) {
      hideTooltipCalls += 1;
    }
  }

  QtObject {
    id: mockCompactHorizontalBar
    property bool vertical: false
    property int barSize: 22
    property string fontFamily: Commons.Style.font.family
    property color barForeground: Commons.Color.foreground
    property color foreground: Commons.Color.foreground
    property color urgent: Commons.Color.urgent
    property bool foregroundAnimationEnabled: false
    function showTooltip(target, text) {}
    function hideTooltip(target) {}
  }

  QtObject {
    id: mockVerticalBar
    property bool vertical: true
    property int barSize: Commons.Style.bar.sizeVertical
    property string fontFamily: Commons.Style.font.family
    property color barForeground: Commons.Color.foreground
    property color foreground: Commons.Color.foreground
    property color urgent: Commons.Color.urgent
    property bool foregroundAnimationEnabled: false
    function showTooltip(target, text) {}
    function hideTooltip(target) {}
  }

  function verifyWidgetGeometry(widget, barObj, orientationLabel) {
    // Mimic Bar.qml ModuleSlot sizing the active widget from its implicit dimensions
    widget.width = widget.implicitWidth;
    widget.height = widget.implicitHeight;

    var btn = widget.barButtonRef;
    var avatar = widget.barAvatarRef;
    var badge = widget.barBadgeRef;

    if (!btn || !avatar || !badge) {
      fail(orientationLabel + ": missing barButtonRef, barAvatarRef, or barBadgeRef");
      return;
    }

    console.log(
      orientationLabel + " geometry: root=(" + widget.implicitWidth + "x" + widget.implicitHeight + ")"
      + " btn=(" + btn.width + "x" + btn.height + ")"
      + " avatar=(" + avatar.x + "," + avatar.y + " " + avatar.width + "x" + avatar.height + " target=" + avatar.targetSize + ")"
      + " barSize=" + barObj.barSize + " iconSlot=" + Commons.Style.bar.iconSlot
    );

    if (widget.implicitWidth !== btn.implicitWidth || widget.implicitHeight !== btn.implicitHeight) {
      fail(orientationLabel + ": root implicit size (" + widget.implicitWidth + "x" + widget.implicitHeight
        + ") must match button implicit size (" + btn.implicitWidth + "x" + btn.implicitHeight + ")");
    }

    if (barObj.vertical) {
      if (widget.implicitWidth !== barObj.barSize) {
        fail(orientationLabel + ": vertical implicitWidth (" + widget.implicitWidth + ") must equal barSize (" + barObj.barSize + ")");
      }
      if (widget.implicitHeight < Commons.Style.bar.iconSlot) {
        fail(orientationLabel + ": vertical implicitHeight (" + widget.implicitHeight + ") must be >= Style.bar.iconSlot (" + Commons.Style.bar.iconSlot + ")");
      }
      if (widget.implicitHeight <= avatar.targetSize) {
        fail(orientationLabel + ": vertical implicitHeight (" + widget.implicitHeight + ") must exceed avatar.targetSize (" + avatar.targetSize + ")");
      }
    } else {
      if (widget.implicitHeight !== barObj.barSize) {
        fail(orientationLabel + ": horizontal implicitHeight (" + widget.implicitHeight + ") must equal barSize (" + barObj.barSize + ")");
      }
      if (widget.implicitWidth < Commons.Style.bar.iconSlot) {
        fail(orientationLabel + ": horizontal implicitWidth (" + widget.implicitWidth + ") must be >= Style.bar.iconSlot (" + Commons.Style.bar.iconSlot + ")");
      }
      if (widget.implicitWidth <= avatar.targetSize) {
        fail(orientationLabel + ": horizontal implicitWidth (" + widget.implicitWidth + ") must exceed avatar.targetSize (" + avatar.targetSize + ")");
      }
    }

    if (btn.width !== widget.implicitWidth || btn.height !== widget.implicitHeight) {
      fail(orientationLabel + ": button (" + btn.width + "x" + btn.height + ") must fill root (" + widget.implicitWidth + "x" + widget.implicitHeight + ")");
    }

    if (avatar.width <= 0 || avatar.height <= 0) {
      fail(orientationLabel + ": avatar must have positive size");
    }
    if (avatar.x < 0 || avatar.y < 0 || (avatar.x + avatar.width) > btn.width || (avatar.y + avatar.height) > btn.height) {
      fail(orientationLabel + ": avatar bounds (" + avatar.x + "," + avatar.y + " " + avatar.width + "x" + avatar.height
        + ") clipped outside button (" + btn.width + "x" + btn.height + ")");
    }

    assertNear(avatar.x + avatar.width / 2, btn.width / 2, 0.5, orientationLabel + " avatar horizontal center");
    assertNear(avatar.y + avatar.height / 2, btn.height / 2, 0.5, orientationLabel + " avatar vertical center");
  }

  Component.onCompleted: {
    console.log("Issue #101: Loading CompanionWidget for docked bar sizing verification...");
    var comp = Qt.createComponent(Qt.resolvedUrl("CompanionWidget.qml"));
    if (comp.status !== Component.Ready) {
      fail("Failed to load CompanionWidget.qml: " + comp.errorString());
      finishAndExit();
      return;
    }

    // 1. Horizontal Omarchy bar (AC1)
    var hWidget = comp.createObject(scene, {
      moduleName: "tomigarchy.companion",
      bar: mockHorizontalBar
    });
    if (!hWidget) {
      fail("Could not instantiate CompanionWidget for horizontal bar");
      finishAndExit();
      return;
    }
    verifyWidgetGeometry(hWidget, mockHorizontalBar, "horizontal-default");

    // 1b. Compact horizontal bar (clamping check)
    var compactWidget = comp.createObject(scene, {
      moduleName: "tomigarchy.companion",
      bar: mockCompactHorizontalBar
    });
    if (!compactWidget) {
      fail("Could not instantiate CompanionWidget for compact horizontal bar");
    } else {
      verifyWidgetGeometry(compactWidget, mockCompactHorizontalBar, "horizontal-compact");
      compactWidget.destroy();
    }

    // 2. Vertical Omarchy bar (AC2)
    var vWidget = comp.createObject(scene, {
      moduleName: "tomigarchy.companion",
      bar: mockVerticalBar
    });
    if (!vWidget) {
      fail("Could not instantiate CompanionWidget for vertical bar");
    } else {
      verifyWidgetGeometry(vWidget, mockVerticalBar, "vertical-default");
      vWidget.destroy();
    }

    // 3. Badge positioning, hover tooltip, left-click tray toggle, right-click quick menu (AC3)
    var hBtn = hWidget.barButtonRef;
    var hBadge = hWidget.barBadgeRef;

    // Simulate unread attention snapshot so badge is visible with count
    hWidget.snapshot = {
      schemaVersion: 1,
      revision: 1,
      engine: { mode: "managed-headless", connected: true },
      aggregate: {
        priority: "attention",
        freshness: "current",
        counts: { total: 1, attention: 1, unreadOutcome: 1, failed: 0, running: 1, idle: 0, stale: 0, unknown: 0 }
      },
      subjects: []
    };
    if (!hBadge.visible || hWidget.unreadCount !== 2) {
      fail("AC3: expected unread badge visible with unreadCount=2, got visible=" + hBadge.visible + " count=" + hWidget.unreadCount);
    }
    if (hBadge.x < 0 || hBadge.y < 0 || (hBadge.x + hBadge.width) > hBtn.width || (hBadge.y + hBadge.height) > hBtn.height) {
      fail("AC3: unread badge bounds (" + hBadge.x + "," + hBadge.y + " " + hBadge.width + "x" + hBadge.height
        + ") out of button (" + hBtn.width + "x" + hBtn.height + ")");
    }

    // Detached dot-only badge check
    hWidget.snapshot = {
      schemaVersion: 1,
      revision: 2,
      engine: { mode: "managed-headless", connected: true },
      aggregate: {
        priority: "idle",
        freshness: "current",
        counts: { total: 0, attention: 0, unreadOutcome: 0, failed: 0, running: 0, idle: 0, stale: 0, unknown: 0 }
      },
      subjects: []
    };
    hWidget.detach();
    if (!hBadge.visible || !hBadge.dotOnly) {
      fail("AC3: expected detached dot-only badge visible when unreadCount=0 and detached=true");
    }
    if (hBadge.x < 0 || hBadge.y < 0 || (hBadge.x + hBadge.width) > hBtn.width || (hBadge.y + hBadge.height) > hBtn.height) {
      fail("AC3: detached dot badge bounds out of button");
    }
    hWidget.dock();

    // Tooltip text & full-slot MouseArea coverage check
    if (hBtn.tooltipText.indexOf("Docked Tomigarchy") === -1) {
      fail("AC3: docked tooltipText missing 'Docked Tomigarchy': " + hBtn.tooltipText);
    }
    var foundMouseArea = false;
    for (var i = 0; i < hBtn.children.length; i++) {
      var child = hBtn.children[i];
      if (child && typeof child.containsMouse === "boolean" && typeof child.hoverEnabled === "boolean") {
        foundMouseArea = true;
        if (child.width !== hBtn.width || child.height !== hBtn.height) {
          fail("AC3: button MouseArea (" + child.width + "x" + child.height + ") must span full button (" + hBtn.width + "x" + hBtn.height + ")");
        }
      }
    }
    if (!foundMouseArea) {
      fail("AC3: could not locate WidgetButton MouseArea");
    }

    // Left-click tray toggle
    if (hWidget.opened) {
      fail("AC3: widget should start closed");
    }
    var hideBefore = mockHorizontalBar.hideTooltipCalls;
    hBtn.triggerPress(Qt.LeftButton);
    if (!hWidget.opened) {
      fail("AC3: left-click on docked bar button must open tray");
    }
    if (mockHorizontalBar.hideTooltipCalls <= hideBefore) {
      fail("AC3: triggerPress must hide tooltip on bar");
    }
    hBtn.triggerPress(Qt.LeftButton);
    if (hWidget.opened) {
      fail("AC3: second left-click on docked bar button must close tray");
    }

    // Right-click quick menu toggle (and closing an open tray)
    hBtn.triggerPress(Qt.LeftButton);
    if (!hWidget.opened) {
      fail("AC3: expected tray open before right-click");
    }
    hBtn.triggerPress(Qt.RightButton);
    if (hWidget.opened) {
      fail("AC3: right-click must close open tray");
    }
    if (!hWidget.contextMenuOpen) {
      fail("AC3: right-click must open quick context menu");
    }
    hBtn.triggerPress(Qt.RightButton);
    if (hWidget.contextMenuOpen) {
      fail("AC3: second right-click must close quick context menu");
    }

    hWidget.destroy();
    finishAndExit();
  }

  function finishAndExit() {
    if (harness.passed) {
      console.log("COMPANION PLUGIN DUAL-SURFACE SMOKE PASS (DOCKED BAR SIZING ISSUE #101 VERIFIED)");
    } else {
      console.error("COMPANION PLUGIN DUAL-SURFACE SMOKE FAILED");
    }
    Quickshell.execDetached(["kill", "-TERM", String(Quickshell.processId)]);
  }
}
