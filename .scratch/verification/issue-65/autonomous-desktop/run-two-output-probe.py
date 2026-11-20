from pathlib import Path
import shutil, subprocess, tempfile
root=Path.cwd(); out=root/'.scratch/verification/issue-65/autonomous-desktop'
with tempfile.TemporaryDirectory(prefix='tomigarchy-verify-ui-') as tmp:
    dst=Path(tmp)
    shutil.copytree(root/'plugin',dst/'plugin')
    (dst/'tests/fixtures').mkdir(parents=True)
    shutil.copyfile(root/'tests/test_omarchy_plugin.sh',dst/'tests/test_omarchy_plugin.sh')
    source=(root/'tests/fixtures/dual_surface_smoke.qml').read_text()
    extra='''
    console.log("VERIFY live theme-token propagation...");
    var connComponent = Qt.createComponent(Qt.resolvedUrl("CompanionConnectionBadge.qml"));
    var countComponent = Qt.createComponent(Qt.resolvedUrl("CompanionBadge.qml"));
    var connProbe = connComponent.createObject(scene, { connected: true });
    var countProbe = countComponent.createObject(scene, { count: 2, stateName: "idle" });
    var originalAccent = Commons.Color.accent;
    var originalUrgent = Commons.Color.urgent;
    var originalBackground = Commons.Color.background;
    var originalScale = Commons.Style.spacingScale;
    var originalHeight = connProbe.height;
    Commons.Color.accent = Qt.rgba(0.2, 0.7, 0.4, 1);
    Commons.Color.urgent = Qt.rgba(0.9, 0.3, 0.2, 1);
    Commons.Color.background = Qt.rgba(0.1, 0.15, 0.25, 1);
    Commons.Style.spacingScale = originalScale * 1.5;
    if (connProbe.border.color.toString() !== Commons.Color.accent.toString()
        || connProbe.children[0].color.toString() !== Commons.Color.accent.toString()
        || countProbe.color.toString() !== Commons.Color.accent.toString()
        || countProbe.border.color.toString() !== Commons.Color.background.toString()
        || countProbe.children[0].color.toString() !== Commons.Color.background.toString()
        || connProbe.height !== Commons.Style.space(18) || connProbe.height === originalHeight) {
      fail("VERIFY theme colors and spacing must update existing component instances");
    }
    countProbe.stateName = "attention";
    if (countProbe.color.toString() !== Commons.Color.urgent.toString()) fail("VERIFY urgent token must stay live");
    Commons.Color.accent = originalAccent;
    Commons.Color.urgent = originalUrgent;
    Commons.Color.background = originalBackground;
    Commons.Style.spacingScale = originalScale;
    connProbe.destroy(); countProbe.destroy();
    console.log("VERIFY THEME PROPAGATION PASS");

    instance1.clearSelectedSubject(); instance1.activeTab = "chats"; instance1.detach();
    var switcher = findByObjectName(tray, "detachedScreenSwitchButton");
    var screenCount = Quickshell.screens.length;
    console.log("VERIFY SCREEN COUNT " + screenCount);
    if (!switcher || switcher.visible !== (screenCount > 1)) fail("VERIFY monitor switcher visibility mismatch");
    if (screenCount > 1) {
      var oldScreen = instance1.petScreen;
      var switchMouse = switcher.children[1];
      switchMouse.clicked(null);
      if (instance1.petScreen === oldScreen) fail("VERIFY screen click must cycle the target monitor");
      console.log("VERIFY MULTIMONITOR CLICK PASS");
    } else {
      console.log("VERIFY MULTIMONITOR CLICK BLOCKED: one display; single-display hidden control PASS");
    }
    instance1.dock();
'''
    source=source.replace('    // Flush settings synchronously before finishTimer shuts down',extra+'\n    // Flush settings synchronously before finishTimer shuts down',1)
    source=source.replace('  property bool passed: true', '  property bool passed: true\n  property var reloadInstance: null', 1)
    source=source.replace('''      console.log("Cycle 2: Destroying CompanionWidget...");
      instance2.destroy();''', '''      harness.reloadInstance = instance2;
      reloadCheck.start();
      return;''', 1)
    source=source.replace('  Component.onCompleted: {', '''  Timer {
    id: reloadCheck
    interval: 200
    onTriggered: {
      var reloaded = harness.reloadInstance;
      if (!reloaded || !reloaded.soundEnabled || reloaded.terminalCommand !== "ghostty" || reloaded.diffCommand !== "meld") {
        harness.fail("VERIFY settings must survive a new widget instance");
      } else {
        console.log("VERIFY SETTINGS RELOAD PASS");
      }
      if (reloaded) reloaded.destroy();
      if (harness.passed) console.log("COMPANION PLUGIN DUAL-SURFACE SMOKE PASS (VERIFICATION EXTENDED)");
      Quickshell.execDetached(["kill", "-TERM", String(Quickshell.processId)]);
    }
  }

  Component.onCompleted: {''', 1)

    (out/'presentation-probe.qml').write_text(source)
    (dst/'tests/fixtures/dual_surface_smoke.qml').write_text(source)
    result=subprocess.run(['bash','tests/test_omarchy_plugin.sh'],cwd=dst,text=True,stdout=subprocess.PIPE,stderr=subprocess.STDOUT)
    (out/'presentation.log').write_text(result.stdout)
    print('Presentation probe exit:',result.returncode)
    for line in result.stdout.splitlines():
        if any(marker in line for marker in ['VERIFY ', 'SMOKE FAIL', 'SMOKE PASS']): print(line)
