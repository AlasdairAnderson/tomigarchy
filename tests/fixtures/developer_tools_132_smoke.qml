import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons as Commons
import "DeveloperToolHelpers.js" as DeveloperToolHelpers
import "WorkspaceLauncher.js" as WorkspaceLauncher

Item {
  id: testRoot
  width: 420
  height: 700

  property int failures: 0

  function fail(msg) {
    console.error("SMOKE FAIL (Issue #132): " + msg);
    failures += 1;
  }

  function findByObjectName(item, name) {
    if (!item) return null;
    if (item.objectName === name) return item;
    var kids = item.children || [];
    for (var i = 0; i < kids.length; i++) {
      var found = findByObjectName(kids[i], name);
      if (found) return found;
    }
    return null;
  }

  function collectVisibleTexts(item, out) {
    if (!item || !item.visible) return;
    if (typeof item.text === "string" && item.text.length > 0) {
      out.push(item.text);
    }
    var kids = item.children || [];
    for (var i = 0; i < kids.length; i++) {
      collectVisibleTexts(kids[i], out);
    }
  }

  function hasVisibleText(rootItem, needle) {
    var texts = [];
    collectVisibleTexts(rootItem, texts);
    for (var i = 0; i < texts.length; i++) {
      if (texts[i].indexOf(needle) !== -1) return true;
    }
    return false;
  }

  function makeMockController() {
    return Qt.createQmlObject(
      'import QtQuick\n' +
      'QtObject {\n' +
      '  property bool soundEnabled: false\n' +
      '  property string terminalCommand: ""\n' +
      '  property string editorCommand: ""\n' +
      '  property string fileManagerCommand: ""\n' +
      '  property string diffCommand: ""\n' +
      '  property var userSettings: ({})\n' +
      '  property var detectedDeveloperTools: ({\n' +
      '    terminalCommand: { defaultHint: "xdg-terminal-exec", tools: [\n' +
      '      { id: "ghostty", label: "Ghostty", binary: "ghostty", command: "ghostty", tui: false },\n' +
      '      { id: "kitty", label: "Kitty", binary: "kitty", command: "kitty", tui: false }\n' +
      '    ] },\n' +
      '    editorCommand: { defaultHint: "Neovim", tools: [\n' +
      '      { id: "nvim", label: "Neovim", binary: "nvim", command: "nvim", tui: true },\n' +
      '      { id: "code", label: "VS Code", binary: "code", command: "code", tui: false }\n' +
      '    ] },\n' +
      '    fileManagerCommand: { defaultHint: "Nautilus", tools: [\n' +
      '      { id: "nautilus", label: "Nautilus", binary: "nautilus", command: "nautilus", tui: false },\n' +
      '      { id: "yazi", label: "Yazi", binary: "yazi", command: "yazi", tui: true }\n' +
      '    ] },\n' +
      '    diffCommand: { defaultHint: "", tools: [\n' +
      '      { id: "meld", label: "Meld", binary: "meld", command: "meld .", tui: false },\n' +
      '      { id: "lazygit", label: "Lazygit", binary: "lazygit", command: "lazygit", tui: true }\n' +
      '    ] }\n' +
      '  })\n' +
      '  property int refreshCalls: 0\n' +
      '  property var overrideCalls: []\n' +
      '  function setSoundEnabled(v) { soundEnabled = !!v }\n' +
      '  function refreshDetectedDeveloperTools() { refreshCalls += 1 }\n' +
      '  function setToolOverride(key, val) {\n' +
      '    var trimmed = String(val || "").trim();\n' +
      '    this[key] = trimmed;\n' +
      '    var nextCalls = overrideCalls.slice();\n' +
      '    nextCalls.push({ key: key, value: trimmed });\n' +
      '    overrideCalls = nextCalls;\n' +
      '  }\n' +
      '}',
      testRoot,
      "mockCtrl132"
    );
  }

  Component.onCompleted: {
    console.log("=== Issue #132 Developer Tools Inline Dropdowns Smoke Test ===");

    // 1. Pure helper tests
    var diffDef = DeveloperToolHelpers.DEVELOPER_TOOL_CATEGORIES[3];
    var diffInfo = { defaultHint: "", tools: [{ id: "meld", label: "Meld", command: "meld ." }] };

    var emptyState = DeveloperToolHelpers.resolveSelectionState(diffDef, diffInfo, "", false);
    if (emptyState.mode !== "default" || emptyState.triggerLabel !== "None") {
      fail("Expected default/None for empty diffCommand, got " + JSON.stringify(emptyState));
    }

    var matchedState = DeveloperToolHelpers.resolveSelectionState(diffDef, diffInfo, "meld .", false);
    if (matchedState.mode !== "tool" || matchedState.triggerLabel !== "Meld") {
      fail("Expected tool/Meld for 'meld .', got " + JSON.stringify(matchedState));
    }

    var customFlagState = DeveloperToolHelpers.resolveSelectionState(diffDef, diffInfo, "code --diff", false);
    if (customFlagState.mode !== "custom" || customFlagState.customText !== "code --diff") {
      fail("Expected custom mode for unmatched command, got " + JSON.stringify(customFlagState));
    }

    var arrayState = DeveloperToolHelpers.resolveSelectionState(diffDef, diffInfo, ["kitty", "-e", "lazygit"], false);
    if (arrayState.mode !== "custom" || !arrayState.isArrayValue || arrayState.customText !== "kitty -e lazygit") {
      fail("Expected custom mode preserving array diffCommand, got " + JSON.stringify(arrayState));
    }

    // 2. WorkspaceLauncher TUI diff wrapping & direct GUI/array parity (Issue #170 AC2)
    var tuiCases = ["lazygit", "gitui", "tig", "/usr/bin/gitui --watcher", "tig status", "tig\t--all"];
    for (var ti = 0; ti < tuiCases.length; ti++) {
      var tuiCmd = tuiCases[ti];
      var tuiDiffCmd = WorkspaceLauncher.buildWorkspaceShortcutCommand("open_diff", {
        workspaceDir: "/tmp/repo",
        overrideCmd: tuiCmd,
        terminalOverride: "ghostty"
      });
      if (
        tuiDiffCmd.length !== 7 ||
        tuiDiffCmd[0] !== "bash" ||
        tuiDiffCmd[1] !== "-c" ||
        tuiDiffCmd[2].indexOf("launch_in_term") === -1 ||
        tuiDiffCmd[4] !== "/tmp/repo" ||
        tuiDiffCmd[5] !== tuiCmd ||
        tuiDiffCmd[6] !== "ghostty"
      ) {
        fail("Expected open_diff to wrap TUI diff tool '" + tuiCmd + "' via launch_in_term with terminalOverride, got " + JSON.stringify(tuiDiffCmd));
      }
    }

    var guiCases = ["meld .", "smerge .", "kdiff3", "code ."];
    for (var gi = 0; gi < guiCases.length; gi++) {
      var guiCmd = guiCases[gi];
      var guiDiffCmd = WorkspaceLauncher.buildWorkspaceShortcutCommand("open_diff", {
        workspaceDir: "/tmp/repo",
        overrideCmd: guiCmd,
        terminalOverride: "ghostty"
      });
      if (guiDiffCmd.length !== 7 || guiDiffCmd[5] !== guiCmd || guiDiffCmd[2].indexOf('setsid -f bash -lc "$OV"') === -1) {
        fail("Expected open_diff to preserve direct shell launch branch for GUI diff '" + guiCmd + "', got " + JSON.stringify(guiDiffCmd));
      }
    }

    var arrDiffCmd = WorkspaceLauncher.buildWorkspaceShortcutCommand("open_diff", {
      workspaceDir: "/tmp/repo",
      overrideCmd: ["kitty", "-e", "lazygit"],
      terminalOverride: "ghostty"
    });
    if (
      arrDiffCmd.length !== 8 ||
      arrDiffCmd[2].indexOf("launch_in_term") !== -1 ||
      arrDiffCmd[2].indexOf('setsid -f "$@"') === -1 ||
      arrDiffCmd[4] !== "/tmp/repo" ||
      arrDiffCmd[5] !== "kitty" ||
      arrDiffCmd[6] !== "-e" ||
      arrDiffCmd[7] !== "lazygit"
    ) {
      fail("Expected open_diff array diffCommand to launch directly without terminal wrapping, got " + JSON.stringify(arrDiffCmd));
    }

    // 3. Mount CompanionSettingsView and verify inline layout + dropdown interactions
    var ctrl = makeMockController();
    var settingsComp = Qt.createComponent(Qt.resolvedUrl("CompanionSettingsView.qml"));
    if (settingsComp.status !== Component.Ready) {
      fail("Failed to load CompanionSettingsView.qml: " + settingsComp.errorString());
      Qt.quit();
      return;
    }
    var view = settingsComp.createObject(testRoot, {
      width: 400,
      shell: ctrl,
      store: ctrl,
      snapshot: { engine: { connected: true, providers: [] }, settings: {} }
    });
    if (!view) {
      fail("Failed to instantiate CompanionSettingsView");
      Qt.quit();
      return;
    }

    if (ctrl.refreshCalls < 1) {
      fail("Expected refreshDetectedDeveloperTools() to be called when SettingsView becomes visible");
    }

    if (!hasVisibleText(view, "DEVELOPER TOOLS")) {
      fail("Expected section header 'DEVELOPER TOOLS'");
    }
    if (hasVisibleText(view, "DEVELOPER TOOL OVERRIDES")) {
      fail("Legacy header 'DEVELOPER TOOL OVERRIDES' must be replaced");
    }

    // AC1: Inline side-by-side layout check for all four categories without overflow
    var categoryKeys = ["terminalCommand", "editorCommand", "fileManagerCommand", "diffCommand"];
    for (var ci = 0; ci < categoryKeys.length; ci++) {
      var catKey = categoryKeys[ci];
      var catLabel = findByObjectName(view, "toolOverrideLabel_" + catKey);
      var catTrigger = findByObjectName(view, "toolDropdownTrigger_" + catKey);
      if (!catLabel || !catTrigger) {
        fail("Missing label or dropdown trigger for " + catKey);
      } else {
        if (catTrigger.x < catLabel.x + catLabel.width) {
          fail("Expected trigger inline to the right of label for " + catKey + ", got label=[" + catLabel.x + "," + (catLabel.x + catLabel.width) + "] trigger.x=" + catTrigger.x);
        }
        if (catTrigger.x + catTrigger.width > view.width) {
          fail("Trigger overflowed tray width for " + catKey + ": right=" + (catTrigger.x + catTrigger.width) + " view.width=" + view.width);
        }
        var labelMidY = catLabel.y + catLabel.height / 2;
        var triggerMidY = catTrigger.y + catTrigger.height / 2;
        if (Math.abs(labelMidY - triggerMidY) > 2) {
          fail("Expected label and trigger vertically aligned for " + catKey + ", got labelMidY=" + labelMidY + " triggerMidY=" + triggerMidY);
        }
      }
    }

    // Closed trigger text defaults
    var termTriggerText = findByObjectName(view, "toolDropdownTriggerText_terminalCommand");
    var editorTriggerText = findByObjectName(view, "toolDropdownTriggerText_editorCommand");
    var fmTriggerText = findByObjectName(view, "toolDropdownTriggerText_fileManagerCommand");
    var diffTriggerText = findByObjectName(view, "toolDropdownTriggerText_diffCommand");
    if (!termTriggerText || termTriggerText.text !== "System Default") {
      fail("Expected Terminal closed label 'System Default', got " + (termTriggerText ? termTriggerText.text : "null"));
    }
    if (!editorTriggerText || editorTriggerText.text !== "System Default") {
      fail("Expected Editor closed label 'System Default', got " + (editorTriggerText ? editorTriggerText.text : "null"));
    }
    if (!fmTriggerText || fmTriggerText.text !== "System Default") {
      fail("Expected File Manager closed label 'System Default', got " + (fmTriggerText ? fmTriggerText.text : "null"));
    }
    if (!diffTriggerText || diffTriggerText.text !== "None") {
      fail("Expected Diff Viewer closed label 'None', got " + (diffTriggerText ? diffTriggerText.text : "null"));
    }

    // Custom inputs hidden by default
    var termInput = findByObjectName(view, "toolOverrideInput_terminalCommand");
    if (!termInput || termInput.visible) {
      fail("Custom input must be hidden when System Default is selected");
    }

    // AC2: Open Terminal dropdown -> shows default hint & detected tools; opening Editor closes Terminal
    var termMouse = findByObjectName(view, "toolDropdownMouseArea_terminalCommand");
    var editorMouse = findByObjectName(view, "toolDropdownMouseArea_editorCommand");
    var diffMouse = findByObjectName(view, "toolDropdownMouseArea_diffCommand");
    var termMenu = findByObjectName(view, "toolDropdownMenu_terminalCommand");
    var editorMenu = findByObjectName(view, "toolDropdownMenu_editorCommand");
    var diffMenu = findByObjectName(view, "toolDropdownMenu_diffCommand");
    termMouse.clicked(null);
    if (!termMenu || !termMenu.visible) {
      fail("Clicking Terminal trigger must open Terminal dropdown menu");
    }
    var termDefaultOpt = findByObjectName(view, "toolDropdownOption_terminalCommand_default");
    var termDefaultLabel = findByObjectName(view, "toolDropdownDefaultLabel_terminalCommand");
    var termHint = findByObjectName(view, "toolDropdownDefaultHint_terminalCommand");
    if (!termDefaultLabel || termDefaultLabel.text !== "System Default") {
      fail("Expected 'System Default' first option in Terminal dropdown");
    }
    if (!termHint || !termHint.visible || termHint.text.indexOf("xdg-terminal-exec") === -1) {
      fail("Expected defaultHint '(xdg-terminal-exec)' inside open Terminal dropdown");
    }
    if (termDefaultOpt && termHint && (termHint.x + termHint.width > termDefaultOpt.width)) {
      fail("Default hint overflowed Terminal dropdown row width");
    }
    // Toggle close by clicking same trigger again
    termMouse.clicked(null);
    if (termMenu.visible) {
      fail("Clicking open Terminal trigger again must close Terminal dropdown");
    }
    // Open Diff Viewer dropdown -> shows None (Disabled), no defaultHint, detected tools, and closes on Escape
    diffMouse.clicked(null);
    var diffDefaultLabel = findByObjectName(view, "toolDropdownDefaultLabel_diffCommand");
    var diffHint = findByObjectName(view, "toolDropdownDefaultHint_diffCommand");
    if (!diffMenu || !diffMenu.visible) {
      fail("Clicking Diff Viewer trigger must open Diff Viewer dropdown menu");
    }
    if (!diffDefaultLabel || diffDefaultLabel.text !== "None (Disabled)") {
      fail("Expected 'None (Disabled)' first option in Diff Viewer dropdown");
    }
    if (diffHint && diffHint.visible) {
      fail("Diff Viewer defaultHint should be hidden when empty");
    }
    // Escape closes open dropdown
    if (!view.handleEscape() || diffMenu.visible) {
      fail("Escape must close the open Diff Viewer dropdown");
    }
    // Opening Editor after Terminal enforces single-open mutual exclusion
    termMouse.clicked(null);
    editorMouse.clicked(null);
    if (termMenu.visible || !editorMenu.visible) {
      fail("Opening Editor dropdown must close Terminal dropdown");
    }

    // AC3: Select detected tool (Neovim) -> saves immediately & closes dropdown
    var nvimOptMouse = findByObjectName(view, "toolDropdownOptionMouse_editorCommand_nvim");
    if (!nvimOptMouse) {
      fail("Missing Neovim option in Editor dropdown");
    } else {
      nvimOptMouse.clicked(null);
      if (ctrl.editorCommand !== "nvim" || editorMenu.visible) {
        fail("Selecting Neovim must save editorCommand='nvim' and close menu");
      }
      if (!editorTriggerText || editorTriggerText.text !== "Neovim") {
        fail("Expected Editor trigger label 'Neovim', got " + (editorTriggerText ? editorTriggerText.text : "null"));
      }
    }
    // Picking System Default reverts immediately & closes dropdown
    editorMouse.clicked(null);
    var editorDefaultMouse = findByObjectName(view, "toolDropdownOptionMouse_editorCommand_default");
    if (!editorDefaultMouse) {
      fail("Missing System Default option in Editor dropdown");
    } else {
      editorDefaultMouse.clicked(null);
      if (ctrl.editorCommand !== "" || editorMenu.visible || editorTriggerText.text !== "System Default") {
        fail("Selecting System Default must clear editorCommand and close menu");
      }
    }
    // Picking detected diff tool (Meld) then None (Disabled) persists immediately
    diffMouse.clicked(null);
    var meldOptMouse = findByObjectName(view, "toolDropdownOptionMouse_diffCommand_meld");
    if (!meldOptMouse) {
      fail("Missing Meld option in Diff Viewer dropdown");
    } else {
      meldOptMouse.clicked(null);
      if (ctrl.diffCommand !== "meld ." || diffMenu.visible || diffTriggerText.text !== "Meld") {
        fail("Selecting Meld must save diffCommand='meld .' and update trigger");
      }
      diffMouse.clicked(null);
      var diffDefaultMouse = findByObjectName(view, "toolDropdownOptionMouse_diffCommand_default");
      diffDefaultMouse.clicked(null);
      if (ctrl.diffCommand !== "" || diffMenu.visible || diffTriggerText.text !== "None") {
        fail("Selecting None (Disabled) must clear diffCommand and show 'None'");
      }
    }

    // Helper to find inner QtQuick TextInput inside CompanionTextInput for focus-loss (editingFinished) testing
    function findInnerTextInput(wrapper) {
      var kids = wrapper ? (wrapper.children || []) : [];
      for (var i = 0; i < kids.length; i++) {
        if (kids[i] && typeof kids[i].editingFinished === "function") {
          return kids[i];
        }
      }
      return null;
    }

    // AC3: Select Custom command... -> reveals inline input; Enter and focus loss save; empty reverts to System Default
    termMouse.clicked(null);
    var termCustomMouse = findByObjectName(view, "toolDropdownOptionMouse_terminalCommand_custom");
    if (!termCustomMouse) {
      fail("Missing Custom command option in Terminal dropdown");
    } else {
      termCustomMouse.clicked(null);
      if (!termInput.visible || termMenu.visible) {
        fail("Selecting Custom command must close menu and reveal inline text input");
      }
      // Save on Enter
      termInput.text = "kitty --single-instance";
      termInput.triggerSubmit();
      if (ctrl.terminalCommand !== "kitty --single-instance" || !termInput.visible) {
        fail("Submitting custom command via Enter must save it and keep custom input visible");
      }
      // Save on focus loss (editingFinished)
      var termInnerInput = findInnerTextInput(termInput);
      if (!termInnerInput) {
        fail("Could not locate inner TextInput inside toolOverrideInput_terminalCommand");
      } else {
        termInnerInput.text = "wezterm start";
        termInnerInput.editingFinished();
        if (ctrl.terminalCommand !== "wezterm start" || !termInput.visible) {
          fail("Focus loss (editingFinished) must save edited custom command, got " + ctrl.terminalCommand);
        }
        // Clear to empty on focus loss -> reverts to System Default & hides input
        termInnerInput.text = "";
        termInnerInput.editingFinished();
        if (ctrl.terminalCommand !== "" || termInput.visible || termTriggerText.text !== "System Default") {
          fail("Clearing custom command on focus loss must revert to System Default and hide custom input");
        }
      }
    }

    // AC4: Existing unmatched custom string automatically selects Custom command without unsolicited writes
    var beforeUnmatchedCalls = ctrl.overrideCalls.length;
    ctrl.editorCommand = "emacs -nw";
    var editorInput = findByObjectName(view, "toolOverrideInput_editorCommand");
    if (!editorInput || !editorInput.visible || editorInput.text !== "emacs -nw" || editorTriggerText.text !== "Custom command…") {
      fail("Unmatched custom editorCommand must auto-select Custom command and display saved value");
    }
    if (ctrl.overrideCalls.length !== beforeUnmatchedCalls) {
      fail("Displaying unmatched custom editorCommand must not trigger unsolicited writes");
    }

    // AC4: Array diffCommand in userSettings falls back to Custom command without mutating settings
    var beforeCalls = ctrl.overrideCalls.length;
    ctrl.userSettings = { diffCommand: ["kitty", "-e", "lazygit"] };
    var diffInput = findByObjectName(view, "toolOverrideInput_diffCommand");
    if (!diffInput || !diffInput.visible || diffInput.text !== "kitty -e lazygit" || diffTriggerText.text !== "Custom command…") {
      fail("Array diffCommand must reveal Custom input with joined display text, got visible=" + (diffInput ? diffInput.visible : "null") + " text=" + (diffInput ? diffInput.text : "null"));
    }
    if (ctrl.overrideCalls.length !== beforeCalls) {
      fail("Displaying array diffCommand must not overwrite companion-settings.json unless edited");
    }
    if (!Array.isArray(ctrl.userSettings.diffCommand) || ctrl.userSettings.diffCommand.length !== 3) {
      fail("Array diffCommand in userSettings must remain intact until edited");
    }

    ctrl.userSettings = { diffCommand: ["meld", "folder one", "folder two"] };
    var diffEditor = findInnerTextInput(diffInput);
    diffEditor.accepted();
    diffEditor.editingFinished();
    if (ctrl.overrideCalls.length !== beforeCalls) {
      fail("Enter and blur must preserve an unchanged argument array");
    }
    diffEditor.text = "meld --newtab .";
    diffEditor.accepted();
    diffEditor.editingFinished();
    if (ctrl.overrideCalls.length !== beforeCalls + 1 || ctrl.diffCommand !== "meld --newtab .") {
      fail("An intentional array edit must save the replacement command once");
    }

    // AC2 (real wiring): Mount CompanionTrayContent on Settings tab and verify Escape key routing closes open dropdown
    var trayComp = Qt.createComponent(Qt.resolvedUrl("CompanionTrayContent.qml"));
    if (trayComp.status !== Component.Ready) {
      fail("Failed to load CompanionTrayContent.qml: " + trayComp.errorString());
    } else {
      var trayCtrl = makeMockController();
      var trayStore = Qt.createQmlObject(
        'import QtQuick\n' +
        'QtObject {\n' +
        '  property string activeTab: "settings"\n' +
        '  property string selectedSubjectId: ""\n' +
        '  property var userSettings: ({})\n' +
        '  property var snapshot: ({ engine: { connected: true, providers: [] }, settings: {} })\n' +
        '  function selectTab(t) { activeTab = t }\n' +
        '}',
        testRoot,
        "mockTrayStore132"
      );
      var tray = trayComp.createObject(testRoot, {
        width: 440,
        height: 600,
        shell: trayCtrl,
        store: trayStore,
        snapshot: trayStore.snapshot
      });
      if (!tray) {
        fail("Failed to instantiate CompanionTrayContent");
      } else {
        var trayTermMouse = findByObjectName(tray, "toolDropdownMouseArea_terminalCommand");
        var trayTermMenu = findByObjectName(tray, "toolDropdownMenu_terminalCommand");
        if (!trayTermMouse || !trayTermMenu) {
          fail("Missing Terminal dropdown inside mounted CompanionTrayContent");
        } else {
          trayTermMouse.clicked(null);
          if (!trayTermMenu.visible) {
            fail("Clicking Terminal trigger inside CompanionTrayContent must open dropdown");
          }
          if (!tray.handleKey(Qt.Key_Escape, Qt.NoModifier) || trayTermMenu.visible) {
            fail("CompanionTrayContent Escape key routing must close open Developer Tools dropdown");
          }
          if (tray.handleKey(Qt.Key_Escape, Qt.NoModifier)) {
            fail("CompanionTrayContent Escape key routing should return false when no dropdown is open");
          }
        }
        tray.destroy();
      }
    }

    if (failures > 0) {
      console.error("Issue #132 smoke test FAILED with " + failures + " failure(s).");
      Qt.exit(1);
    } else {
      runOpenDiffRuntimeVerification();
    }
  }

  function runOpenDiffRuntimeVerification() {
    var baseDir = (Quickshell.env("HOME") || "/tmp") + "/diff-170-runtime";
    var wsDir = baseDir + "/workspace";
    var fakeTerm = baseDir + "/fake-term";
    var fakeGnomeTerm = baseDir + "/gnome-terminal";
    var fakeGui = baseDir + "/fake-gui-diff";
    var termLog = baseDir + "/term.log";
    var directLog = baseDir + "/direct.log";

    function runCmd(argv, onDone) {
      var p = Qt.createQmlObject('import Quickshell.Io; Process {}', testRoot);
      p.command = argv;
      p.onExited.connect(function(code) {
        p.destroy();
        onDone(code);
      });
      p.running = true;
    }

    var setupScript =
      'set -euo pipefail; ' +
      'rm -rf "$1"; mkdir -p "$2"; ' +
      'printf \'#!/usr/bin/env bash\\nprintf "%%s|%%s\\n" "$PWD" "$*" >> "%s"\\n\' "$6" > "$3"; chmod +x "$3"; ' +
      'cp "$3" "$4"; chmod +x "$4"; ' +
      'printf \'#!/usr/bin/env bash\\nprintf "%%s|%%s\\n" "$PWD" "$*" >> "%s"\\n\' "$7" > "$5"; chmod +x "$5"';

    var steps = [
      {
        label: "setup",
        argv: ["bash", "-c", setupScript, "setup", baseDir, wsDir, fakeTerm, fakeGnomeTerm, fakeGui, termLog, directLog],
        expectZero: true
      }
    ];
    var runtimeTuiTools = ["lazygit", "gitui", "tig"];
    for (var rt = 0; rt < runtimeTuiTools.length; rt++) {
      steps.push({
        label: "tui-" + runtimeTuiTools[rt],
        argv: WorkspaceLauncher.buildWorkspaceShortcutCommand("open_diff", {
          workspaceDir: wsDir,
          overrideCmd: runtimeTuiTools[rt],
          terminalOverride: fakeTerm
        }),
        expectZero: true
      });
    }
    steps.push(
      {
        label: "tui-gnome-terminal",
        argv: WorkspaceLauncher.buildWorkspaceShortcutCommand("open_diff", { workspaceDir: wsDir, overrideCmd: "lazygit", terminalOverride: fakeGnomeTerm }),
        expectZero: true
      },
      {
        label: "gui-direct",
        argv: WorkspaceLauncher.buildWorkspaceShortcutCommand("open_diff", { workspaceDir: wsDir, overrideCmd: fakeGui + " .", terminalOverride: fakeTerm }),
        expectZero: true
      },
      {
        label: "array-direct",
        argv: WorkspaceLauncher.buildWorkspaceShortcutCommand("open_diff", { workspaceDir: wsDir, overrideCmd: [fakeGui, "--array", "lazygit"], terminalOverride: fakeTerm }),
        expectZero: true
      },
      {
        label: "tui-no-terminal-fails",
        argv: ["env", "-i", "PATH=/bin:/usr/bin"].concat(
          // Isolate PATH to a temp dir with only bash so no terminal emulator is found
          ["bash", "-c", 'BIN_DIR="$1/empty-bin"; mkdir -p "$BIN_DIR"; ln -sf "$(command -v bash)" "$BIN_DIR/bash"; PATH="$BIN_DIR" TERMINAL="" exec "$@"', "_", baseDir].concat(
            WorkspaceLauncher.buildWorkspaceShortcutCommand("open_diff", { workspaceDir: wsDir, overrideCmd: "lazygit", terminalOverride: "" })
          )
        ),
        expectZero: false
      }
    );

    var verifyScript =
      'WS="$1"; TERM_LOG="$2"; DIRECT_LOG="$3"; ' +
      'for _ in $(seq 1 40); do ' +
        'if [[ -f "$TERM_LOG" && -f "$DIRECT_LOG" ]] && [[ $(wc -l < "$TERM_LOG") -ge 4 ]] && [[ $(wc -l < "$DIRECT_LOG") -ge 2 ]]; then break; fi; ' +
        'sleep 0.05; ' +
      'done; ' +
      '[[ -f "$TERM_LOG" ]] || { echo "missing term.log" >&2; exit 1; }; ' +
      '[[ -f "$DIRECT_LOG" ]] || { echo "missing direct.log" >&2; exit 1; }; ' +
      'TERM_OUT="$(cat "$TERM_LOG")"; DIRECT_OUT="$(cat "$DIRECT_LOG")"; ' +
      '[[ $(wc -l < "$TERM_LOG") -eq 4 ]] || { echo "expected 4 terminal launches, got: $TERM_OUT" >&2; exit 1; }; ' +
      'grep -Fqx "$WS|-e bash -lc lazygit" "$TERM_LOG" || { echo "missing lazygit wrap: $TERM_OUT" >&2; exit 1; }; ' +
      'grep -Fqx "$WS|-e bash -lc gitui" "$TERM_LOG" || { echo "missing gitui wrap: $TERM_OUT" >&2; exit 1; }; ' +
      'grep -Fqx "$WS|-e bash -lc tig" "$TERM_LOG" || { echo "missing tig wrap: $TERM_OUT" >&2; exit 1; }; ' +
      'grep -Fqx "$WS|-- bash -lc lazygit" "$TERM_LOG" || { echo "missing gnome-terminal -- wrap: $TERM_OUT" >&2; exit 1; }; ' +
      '[[ $(wc -l < "$DIRECT_LOG") -eq 2 ]] || { echo "expected 2 direct launches, got: $DIRECT_OUT" >&2; exit 1; }; ' +
      'grep -Fqx "$WS|." "$DIRECT_LOG" || { echo "missing GUI direct launch: $DIRECT_OUT" >&2; exit 1; }; ' +
      'grep -Fqx "$WS|--array lazygit" "$DIRECT_LOG" || { echo "missing array direct launch: $DIRECT_OUT" >&2; exit 1; }';

    steps.push({
      label: "verify-logs",
      argv: ["bash", "-c", verifyScript, "verify", wsDir, termLog, directLog],
      expectZero: true
    });

    function runNext(index) {
      if (index >= steps.length) {
        if (failures > 0) {
          console.error("Issue #132/#170 smoke test FAILED with " + failures + " failure(s).");
          Qt.exit(1);
        } else {
          console.log("COMPANION PLUGIN DUAL-SURFACE SMOKE PASS (ISSUE #132 DEVELOPER TOOLS & ISSUE #170 TUI DIFF PARITY VERIFIED)");
          Qt.quit();
        }
        return;
      }
      var step = steps[index];
      runCmd(step.argv, function(code) {
        if (step.expectZero && code !== 0) {
          fail("Runtime open_diff step '" + step.label + "' exited with code " + code);
        } else if (!step.expectZero && code === 0) {
          fail("Runtime open_diff step '" + step.label + "' unexpectedly exited 0");
        }
        runNext(index + 1);
      });
    }

    runNext(0);
  }
}
