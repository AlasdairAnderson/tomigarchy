import QtQuick
import Quickshell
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

    // 2. WorkspaceLauncher TUI diff wrapping
    var tuiDiffCmd = WorkspaceLauncher.buildWorkspaceShortcutCommand("open_diff", {
      workspaceDir: "/tmp/repo",
      overrideCmd: "lazygit",
      terminalOverride: "ghostty"
    });
    if (tuiDiffCmd.length < 7 || tuiDiffCmd[2].indexOf("launch_in_term") === -1 || tuiDiffCmd[5] !== "lazygit" || tuiDiffCmd[6] !== "ghostty") {
      fail("Expected open_diff to wrap TUI diff tool via launch_in_term with terminalOverride, got " + JSON.stringify(tuiDiffCmd));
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

    // Inline side-by-side layout check
    var termLabel = findByObjectName(view, "toolOverrideLabel_terminalCommand");
    var termTrigger = findByObjectName(view, "toolDropdownTrigger_terminalCommand");
    if (!termLabel || !termTrigger) {
      fail("Missing terminal label or dropdown trigger");
    } else if (termTrigger.x <= termLabel.x) {
      fail("Expected trigger to be inline to the right of label, got label.x=" + termLabel.x + " trigger.x=" + termTrigger.x);
    }

    // Closed trigger text defaults
    var termTriggerText = findByObjectName(view, "toolDropdownTriggerText_terminalCommand");
    var diffTriggerText = findByObjectName(view, "toolDropdownTriggerText_diffCommand");
    if (!termTriggerText || termTriggerText.text !== "System Default") {
      fail("Expected Terminal closed label 'System Default', got " + (termTriggerText ? termTriggerText.text : "null"));
    }
    if (!diffTriggerText || diffTriggerText.text !== "None") {
      fail("Expected Diff Viewer closed label 'None', got " + (diffTriggerText ? diffTriggerText.text : "null"));
    }

    // Custom inputs hidden by default
    var termInput = findByObjectName(view, "toolOverrideInput_terminalCommand");
    if (!termInput || termInput.visible) {
      fail("Custom input must be hidden when System Default is selected");
    }

    // Open Terminal dropdown -> shows default hint & detected tools; opening Editor closes Terminal
    var termMouse = findByObjectName(view, "toolDropdownMouseArea_terminalCommand");
    var editorMouse = findByObjectName(view, "toolDropdownMouseArea_editorCommand");
    var termMenu = findByObjectName(view, "toolDropdownMenu_terminalCommand");
    var editorMenu = findByObjectName(view, "toolDropdownMenu_editorCommand");
    termMouse.clicked(null);
    if (!termMenu || !termMenu.visible) {
      fail("Clicking Terminal trigger must open Terminal dropdown menu");
    }
    var termHint = findByObjectName(view, "toolDropdownDefaultHint_terminalCommand");
    if (!termHint || !termHint.visible || termHint.text.indexOf("xdg-terminal-exec") === -1) {
      fail("Expected defaultHint '(xdg-terminal-exec)' inside open Terminal dropdown");
    }
    editorMouse.clicked(null);
    if (termMenu.visible || !editorMenu.visible) {
      fail("Opening Editor dropdown must close Terminal dropdown");
    }

    // Select detected tool (Neovim) -> saves immediately & closes dropdown
    var nvimOptMouse = findByObjectName(view, "toolDropdownOptionMouse_editorCommand_nvim");
    if (!nvimOptMouse) {
      fail("Missing Neovim option in Editor dropdown");
    } else {
      nvimOptMouse.clicked(null);
      if (ctrl.editorCommand !== "nvim" || editorMenu.visible) {
        fail("Selecting Neovim must save editorCommand='nvim' and close menu");
      }
      var editorTriggerText = findByObjectName(view, "toolDropdownTriggerText_editorCommand");
      if (!editorTriggerText || editorTriggerText.text !== "Neovim") {
        fail("Expected Editor trigger label 'Neovim', got " + (editorTriggerText ? editorTriggerText.text : "null"));
      }
    }

    // Select Custom command... -> reveals inline input; submitting empty reverts to System Default
    termMouse.clicked(null);
    var termCustomMouse = findByObjectName(view, "toolDropdownOptionMouse_terminalCommand_custom");
    if (!termCustomMouse) {
      fail("Missing Custom command option in Terminal dropdown");
    } else {
      termCustomMouse.clicked(null);
      if (!termInput.visible) {
        fail("Selecting Custom command must reveal inline text input");
      }
      termInput.text = "kitty --single-instance";
      termInput.triggerSubmit();
      if (ctrl.terminalCommand !== "kitty --single-instance" || !termInput.visible) {
        fail("Submitting custom command must save it and keep custom input visible");
      }
      termInput.text = "";
      termInput.triggerSubmit();
      if (ctrl.terminalCommand !== "" || termInput.visible || termTriggerText.text !== "System Default") {
        fail("Clearing custom command must revert to System Default and hide custom input");
      }
    }

    // Array diffCommand in userSettings falls back to Custom command without mutating settings
    var beforeCalls = ctrl.overrideCalls.length;
    ctrl.userSettings = { diffCommand: ["kitty", "-e", "lazygit"] };
    var diffInput = findByObjectName(view, "toolOverrideInput_diffCommand");
    if (!diffInput || !diffInput.visible || diffInput.text !== "kitty -e lazygit") {
      fail("Array diffCommand must reveal Custom input with joined display text, got visible=" + (diffInput ? diffInput.visible : "null") + " text=" + (diffInput ? diffInput.text : "null"));
    }
    if (ctrl.overrideCalls.length !== beforeCalls) {
      fail("Displaying array diffCommand must not overwrite companion-settings.json unless edited");
    }

    if (failures > 0) {
      console.error("Issue #132 smoke test FAILED with " + failures + " failure(s).");
      Qt.exit(1);
    } else {
      console.log("COMPANION PLUGIN DUAL-SURFACE SMOKE PASS (ISSUE #132 DEVELOPER TOOLS VERIFIED)");
      Qt.quit();
    }
  }
}
