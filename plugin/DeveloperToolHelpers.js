// Pure JS helpers for Developer Tools dropdown state and display in Settings.
.pragma library
.import "ListHelpers.js" as ListHelpers

var DEVELOPER_TOOL_CATEGORIES = [
  {
    key: "terminalCommand",
    label: "Terminal",
    defaultLabel: "System Default",
    closedDefaultLabel: "System Default",
    customPlaceholder: "Custom terminal command (e.g. ghostty, kitty)"
  },
  {
    key: "editorCommand",
    label: "Editor",
    defaultLabel: "System Default",
    closedDefaultLabel: "System Default",
    customPlaceholder: "Custom editor command (e.g. nvim, code --wait)"
  },
  {
    key: "fileManagerCommand",
    label: "File Manager",
    defaultLabel: "System Default",
    closedDefaultLabel: "System Default",
    customPlaceholder: "Custom file manager command (e.g. nautilus, yazi)"
  },
  {
    key: "diffCommand",
    label: "Diff Viewer",
    defaultLabel: "None (Disabled)",
    closedDefaultLabel: "None",
    customPlaceholder: "Custom diff command (e.g. meld ., lazygit)"
  }
];

function getCategoryInfo(detectedMap, key) {
  if (!detectedMap || typeof detectedMap !== "object") {
    return { defaultHint: "", tools: [] };
  }
  var entry = detectedMap[key];
  if (!entry || typeof entry !== "object") {
    return { defaultHint: "", tools: [] };
  }
  var tools = ListHelpers.toList(entry.tools);
  var hint = typeof entry.defaultHint === "string" ? entry.defaultHint.trim() : "";
  return { defaultHint: hint, tools: tools };
}

function normalizeSavedValue(rawValue) {
  if (ListHelpers.isList(rawValue)) {
    var items = ListHelpers.toList(rawValue);
    var parts = [];
    for (var i = 0; i < items.length; i++) {
      if (typeof items[i] === "string" && items[i].trim() !== "") {
        parts.push(items[i].trim());
      }
    }
    var joined = parts.join(" ");
    return {
      isArray: parts.length > 0,
      trimmed: joined,
      displayText: joined
    };
  }
  if (typeof rawValue === "string") {
    var trimmed = rawValue.trim();
    return {
      isArray: false,
      trimmed: trimmed,
      displayText: trimmed
    };
  }
  return {
    isArray: false,
    trimmed: "",
    displayText: ""
  };
}

function findMatchingTool(tools, savedTrimmed) {
  if (!savedTrimmed || !ListHelpers.isList(tools)) return null;
  for (var i = 0; i < tools.length; i++) {
    var tool = tools[i];
    if (!tool || typeof tool !== "object") continue;
    if (typeof tool.command === "string" && tool.command.trim() === savedTrimmed) {
      return tool;
    }
  }
  return null;
}

function resolveSelectionState(categoryDef, categoryInfo, rawValue, forcedCustom) {
  var saved = normalizeSavedValue(rawValue);
  var tools = categoryInfo ? ListHelpers.toList(categoryInfo.tools) : [];

  if (forcedCustom) {
    return {
      mode: "custom",
      matchedTool: null,
      triggerLabel: "Custom command…",
      customText: saved.displayText,
      isArrayValue: saved.isArray
    };
  }

  if (saved.isArray) {
    return {
      mode: "custom",
      matchedTool: null,
      triggerLabel: "Custom command…",
      customText: saved.displayText,
      isArrayValue: true
    };
  }

  if (saved.trimmed === "") {
    return {
      mode: "default",
      matchedTool: null,
      triggerLabel: categoryDef.closedDefaultLabel,
      customText: "",
      isArrayValue: false
    };
  }

  var matched = findMatchingTool(tools, saved.trimmed);
  if (matched) {
    return {
      mode: "tool",
      matchedTool: matched,
      triggerLabel: matched.label || matched.command || saved.trimmed,
      customText: saved.displayText,
      isArrayValue: false
    };
  }

  return {
    mode: "custom",
    matchedTool: null,
    triggerLabel: "Custom command…",
    customText: saved.displayText,
    isArrayValue: false
  };
}
