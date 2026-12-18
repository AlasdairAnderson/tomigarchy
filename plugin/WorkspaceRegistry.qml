import QtQuick
import QtQuick.Dialogs
import QtCore
import Quickshell.Io

// Each surface reads the same registry when shown. Only accepted dialogs dispatch work.
Item {
  id: root
  readonly property url homeFolder: StandardPaths.writableLocation(StandardPaths.HomeLocation)
  readonly property bool pickerOpen: picker.visible
  property var entries: []
  property bool loaded: false
  property string error: ""
  property string checkPath: ""
  property string checkedPath: ""
  property var checkedPathAvailable: null
  property bool _pendingList: false
  readonly property bool busy: worker.running
  property string operation: ""
  signal selected(var entry)
  signal previewed(var entry)
  signal saved()

  function request(action, data) {
    if (busy) {
      if (action === "list") _pendingList = true
      return
    }
    error = ""
    operation = action
    var payload = data || {}
    if (action === "list") {
      loaded = false
      _pendingList = false
      if (checkPath && !payload.checkPath) {
        payload = Object.assign({}, payload, { checkPath: checkPath })
      }
    }
    worker.command = ["python3", decodeURIComponent(String(Qt.resolvedUrl("workspaces.py")).replace(/^file:\/\//, "")),
                      action, JSON.stringify(payload)]
    worker.running = true
  }

  function choose(replace) {
    picker.replaceFolder = replace
    picker.open()
  }

  Component.onCompleted: if (visible) request("list")
  onVisibleChanged: if (visible) request("list")
  onCheckPathChanged: if (visible && checkPath && checkedPath !== checkPath) request("list")

  FolderDialog {
    id: picker
    currentFolder: root.homeFolder
    property bool replaceFolder: false
    title: replaceFolder ? "Change folder" : "Add Workspace"
    onAccepted: {
      var url = String(selectedFolder)
      if (!url.startsWith("file:///")) {
        root.error = "Choose a local folder."
        return
      }
      root.request(replaceFolder ? "preview" : "add", {path: decodeURIComponent(url.slice(7))})
    }
  }

  Process {
    id: worker
    stdout: StdioCollector { id: output; waitForEnd: true }
    onExited: function(code) {
      var result
      try { result = JSON.parse(output.text) } catch (_) {}
      if (code || !result || result.error) {
        root.error = result && result.error || "Could not read workspace settings."
        return
      }
      root.entries = result.entries
      if (typeof result.checkPath === "string") {
        root.checkedPath = result.checkPath
        root.checkedPathAvailable = Boolean(result.checkPathAvailable)
      }
      root.loaded = true
      if (root.operation === "add") root.selected(result.selected)
      if (root.operation === "preview") root.previewed(result.selected)
      if (root.operation === "save" || root.operation === "remove" || root.operation === "set-favourites") root.saved()
      if (root._pendingList) {
        root._pendingList = false
        Qt.callLater(function() { root.request("list") })
      }
    }
  }
}
