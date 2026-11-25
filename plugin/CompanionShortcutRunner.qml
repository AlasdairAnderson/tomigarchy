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
      root.spawnHook(actionId, opts)
      return
    }
    var argv = Launcher.buildWorkspaceShortcutCommand(actionId, {
      workspaceDir: opts.workspaceDir || "",
      overrideCmd: opts.overrideCmd !== undefined ? opts.overrideCmd : "",
      chatId: opts.chatId || "",
      terminalOverride: root.terminalCommand || ""
    })
    if (!argv || argv.length === 0) return
    var proc = Qt.createQmlObject('import Quickshell.Io; Process {}', root)
    proc.command = argv
    proc.onExited.connect(function() {
      proc.destroy()
    })
    proc.running = true
  }

  function resolveWorkspaceAndRun(subject, callback) {
    if (!subject || !subject.id) return
    var sid = String(subject.id)
    if (root.workspaceDirBySubjectId && typeof root.workspaceDirBySubjectId[sid] === "string" && root.workspaceDirBySubjectId[sid] !== "") {
      callback(root.workspaceDirBySubjectId[sid])
      return
    }
    if (typeof root.queryWorkspaceDir !== "function") return
    root.queryWorkspaceDir(sid, function(wsDir) {
      var trimmed = typeof wsDir === "string" ? wsDir.trim() : ""
      if (trimmed !== "") {
        var nextMap = Object.assign({}, root.workspaceDirBySubjectId)
        nextMap[sid] = trimmed
        root.workspaceDirBySubjectId = nextMap
        callback(trimmed)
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
      return
    }
    var overrideCmd = root.overrideFor(actionId)
    root.resolveWorkspaceAndRun(subject, function(workspaceDir) {
      root.spawn(actionId, { workspaceDir: workspaceDir, overrideCmd: overrideCmd, chatId: sid })
    })
  }
}
