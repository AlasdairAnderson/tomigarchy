import QtQuick
import Quickshell.Io
import "WorkspaceLauncher.js" as Launcher

Item {
  id: root
  visible: false
  width: 0
  height: 0

  property string terminalCommand: ""
  property string editorCommand: ""
  property string fileManagerCommand: ""
  property var diffCommand: ""
  property bool hasDiffCommand: false
  property var queryWorkspaceDir: null
  property var spawnHook: null
  property var workspaceDirBySubjectId: ({})

  signal launchSucceeded(string message)
  signal launchFailed(string message)

  function successMessageFor(actionId) {
    var labels = {
      open_terminal: "Opened terminal",
      open_editor: "Opened editor",
      open_file_manager: "Opened file manager",
      open_diff: "Opened diff",
      copy_workspace_path: "Copied workspace path",
      copy_chat_id: "Copied session ID"
    }
    return Object.prototype.hasOwnProperty.call(labels, actionId) ? labels[actionId] : "Launched shortcut"
  }

  function failureMessageFor(actionId) {
    var labels = {
      open_terminal: "Could not open terminal",
      open_editor: "Could not open editor",
      open_file_manager: "Could not open file manager",
      open_diff: "Could not open diff",
      copy_workspace_path: "Could not copy workspace path",
      copy_chat_id: "Could not copy session ID"
    }
    return Object.prototype.hasOwnProperty.call(labels, actionId) ? labels[actionId] : "Shortcut failed"
  }

  function overrideFor(actionId) {
    var overrides = {
      open_terminal: root.terminalCommand || "",
      open_editor: root.editorCommand || "",
      open_file_manager: root.fileManagerCommand || "",
      open_diff: root.diffCommand || ""
    }
    return Object.prototype.hasOwnProperty.call(overrides, actionId) ? overrides[actionId] : ""
  }

  function spawn(actionId, options) {
    var opts = options && typeof options === "object" ? options : {}
    if (typeof root.spawnHook === "function") {
      var hookResult = root.spawnHook(actionId, opts)
      if (hookResult === false) {
        root.launchFailed(root.failureMessageFor(actionId))
      } else if (hookResult && typeof hookResult === "object" && hookResult.ok === false) {
        root.launchFailed(hookResult.error ? String(hookResult.error) : root.failureMessageFor(actionId))
      } else {
        root.launchSucceeded(root.successMessageFor(actionId))
      }
      return
    }
    var argv = Launcher.buildWorkspaceShortcutCommand(actionId, {
      workspaceDir: opts.workspaceDir || "",
      overrideCmd: opts.overrideCmd !== undefined ? opts.overrideCmd : "",
      chatId: opts.chatId || "",
      terminalOverride: root.terminalCommand || ""
    })
    if (!argv || argv.length === 0) {
      root.launchFailed(actionId === "open_diff"
        ? "No diff tool configured in Settings"
        : "Shortcut command is not configured")
      return
    }
    var proc = Qt.createQmlObject('import Quickshell.Io; Process {}', root)
    proc.command = argv
    proc.onExited.connect(function(code) {
      proc.destroy()
      if (code === 0) {
        root.launchSucceeded(root.successMessageFor(actionId))
      } else {
        root.launchFailed(root.failureMessageFor(actionId))
      }
    })
    proc.running = true
  }

  function resolveWorkspaceAndRun(subject, callback, onError) {
    if (!subject || !subject.id) {
      if (typeof onError === "function") onError("Workspace unavailable")
      return
    }
    var sid = String(subject.id)
    if (root.workspaceDirBySubjectId && typeof root.workspaceDirBySubjectId[sid] === "string" && root.workspaceDirBySubjectId[sid] !== "") {
      callback(root.workspaceDirBySubjectId[sid])
      return
    }
    if (typeof root.queryWorkspaceDir !== "function") {
      if (typeof onError === "function") onError("Workspace lookup unavailable")
      return
    }
    root.queryWorkspaceDir(sid, function(wsDir, errMsg) {
      var trimmed = typeof wsDir === "string" ? wsDir.trim() : ""
      if (trimmed !== "") {
        var nextMap = Object.assign({}, root.workspaceDirBySubjectId)
        nextMap[sid] = trimmed
        root.workspaceDirBySubjectId = nextMap
        callback(trimmed)
      } else if (typeof onError === "function") {
        onError(errMsg || "Workspace directory unavailable")
      }
    })
  }

  function execute(subject, actionId) {
    if (!subject || !subject.id || !actionId) return
    var sid = String(subject.id)
    if (actionId === "copy_chat_id") {
      root.spawn("copy_chat_id", { chatId: sid })
      return
    }
    if (actionId === "open_diff" && !root.hasDiffCommand) {
      root.launchFailed("No diff tool configured in Settings")
      return
    }
    var overrideCmd = root.overrideFor(actionId)
    root.resolveWorkspaceAndRun(subject, function(workspaceDir) {
      root.spawn(actionId, { workspaceDir: workspaceDir, overrideCmd: overrideCmd, chatId: sid })
    }, function(errMsg) {
      root.launchFailed(errMsg || root.failureMessageFor(actionId))
    })
  }
}
