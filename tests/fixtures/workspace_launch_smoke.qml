import QtQuick
import Quickshell
import Quickshell.Io

Item {
  id: test
  readonly property string home: Quickshell.env("HOME")
  property string phase: "select"
  property var launches: []
  property string providerError: ""

  function find(item, name) {
    if (!item) return null
    if (item.objectName === name) return item
    if (item.children) {
      for (var child of item.children) {
        var match = find(child, name)
        if (match) return match
      }
    }
    if (item.contentItem && item.contentItem !== item) {
      var contentMatch = find(item.contentItem, name)
      if (contentMatch) return contentMatch
    }
    return null
  }

  function fail(message) {
    console.error("SMOKE FAIL: " + message)
    Qt.exit(1)
  }

  CompanionNewSessionView {
    id: view
    width: 360
    height: 520
    controller: QtObject {
      property var lastLaunchConfig: null
      property var newSessionDraft: null
      function saveNewSessionDraft(d) { newSessionDraft = d }
      function discardNewSessionDraft() { newSessionDraft = null }
      function startNewChat(payload, done) {
        test.launches.push(payload.workspace)
        if (!test.providerError) newSessionDraft = null
        done(!test.providerError, test.providerError)
        return true
      }
    }
  }

  WorkspaceRegistry {
    id: settings
    visible: false
    onErrorChanged: if (error) test.fail(error)
    onSelected: entry => {
      view.controller.lastLaunchConfig = {cwd: entry.path, workspaceId: entry.id}
      view.open = true
    }
    onSaved: {
      if (test.phase === "repair") {
        test.phase = "recovered"
        view.open = true
        return
      }
      if (test.phase === "prefill") view.open = true
      else view.open = true
      test.phase = test.phase === "prefill" ? "checkPrefill" : "launch"
    }
  }

  Process {
    command: ["mkdir", "-p", test.home + "/original", test.home + "/intermediate", test.home + "/replacement"]
    running: true
    onExited: settings.request("add", {path: test.home + "/original"})
  }

  Process {
    id: move
    command: ["mv", test.home + "/replacement", test.home + "/moved"]
    onExited: {
      test.find(view, "newChatPromptInput").text = "keep this draft"
      view.submitNewSession()
      test.phase = "checkEnter"
    }
  }

  Timer {
    interval: 50
    running: true
    repeat: true
    onTriggered: {
      var wsLabel = test.find(view, "newSessionWorkspaceLabel")
      var launchMouse = test.find(view, "newChatLaunchMouseArea")
      var prompt = test.find(view, "newChatPromptInput")
      if (test.phase === "select" && !view.workspaceCheckPending && wsLabel && wsLabel.text === "original") {
        view.open = false
        test.phase = "prefill"
        settings.request("save", Object.assign({}, settings.entries[0], {path: test.home + "/intermediate", name: "intermediate"}))
      } else if (test.phase === "checkPrefill" && !view.workspaceCheckPending && wsLabel && wsLabel.text === "intermediate") {
        view.controller.lastLaunchConfig = {cwd: test.home + "/original", workspaceId: settings.entries[0].id, model: "new-model"}
        if (view.workspacePath !== test.home + "/intermediate") return test.fail("Prefill retained a stale folder: " + view.workspacePath)
        view.open = false
        view.open = true
        test.phase = "reopened"
      } else if (test.phase === "reopened" && !view.workspaceCheckPending && wsLabel && wsLabel.text === "intermediate") {
        if (view.workspacePath !== test.home + "/intermediate") return test.fail("Reopening restored the old folder")
        // A fresh view can receive an old cwd that never appeared in its list.
        view.controller.lastLaunchConfig = {cwd: test.home + "/before-restart", workspaceId: settings.entries[0].id}
        if (view.workspacePath !== test.home + "/intermediate") return test.fail("Lost persisted workspace identity")
        view.selectWorkspace(settings.entries[0].path, settings.entries[0].name, settings.entries[0].id)
        view.open = false
        test.phase = "saving"
        settings.request("save", Object.assign({}, settings.entries[0], {path: test.home + "/replacement", name: "updated"}))
      } else if (test.phase === "launch" && !view.workspaceCheckPending && wsLabel && wsLabel.text === "updated") {
        prompt.text = "initial prompt"
        launchMouse.clicked(null)
        prompt.text = "new edit"
        test.phase = "verifyEdit"
      } else if (test.phase === "verifyEdit") {
        if (test.launches.length || prompt.text !== "new edit") return test.fail("edited prompt was dispatched or lost")
        if (!view.workspaceCheckPending && view.canLaunch) {
          launchMouse.clicked(null)
          test.phase = "checkPath"
        }
      } else if (test.phase === "checkPath" && test.launches.length) {
        if (test.launches[0] !== test.home + "/replacement") return test.fail("Launched stale path " + test.launches[0])
        test.phase = "moving"
        move.running = true
      } else if (test.phase === "checkEnter" || test.phase === "checkButton") {
        if (test.launches.length !== 1) return test.fail("Submitted missing folder (launches=" + JSON.stringify(test.launches) + ", wsMissing=" + view.workspaceMissing + ", wsPath=" + view.workspacePath + ")")
        if (!view.blockingReason) return
        if (!view.blockingReason.includes("missing")) return test.fail("Unexpected blocking reason: " + view.blockingReason)
        if (prompt.text !== "keep this draft") return test.fail("Lost draft")
        if (test.phase === "checkEnter") {
          test.phase = "checkButton"
          launchMouse.clicked(null)
          return
        }
        test.providerError = view.blockingReason
        view.open = false
        test.phase = "repair"
        settings.request("save", Object.assign({}, settings.entries[0], {path: test.home + "/moved"}))
      } else if (test.phase === "recovered" && !view.workspaceCheckPending && view.workspacePath === test.home + "/moved") {
        if (view.blockingReason || view.launchError || prompt.text !== "keep this draft")
          return test.fail("Repaired workspace retained an error or lost the prompt")
        launchMouse.clicked(null)
        test.phase = "retry"
      } else if (test.phase === "retry" && test.launches.length === 2) {
        if (test.launches[1] !== test.home + "/moved") return test.fail("Retry used old path")
        // A provider can return the same text as the earlier local warning.
        view.syncWorkspaceSelection()
        if (view.launchError !== test.providerError) return test.fail("Refresh cleared a provider error")
        test.providerError = ""
        test.phase = "finalRetry"
        launchMouse.clicked(null)
      } else if (test.phase === "finalRetry" && test.launches.length === 3) {
        if (view.launchError || test.launches[2] !== test.home + "/moved")
          return test.fail("Retry did not clear the provider error and launch in the repaired folder")
        console.log("COMPANION PLUGIN DUAL-SURFACE SMOKE PASS (workspace launch)")
        Qt.exit(0)
      }
    }
  }
}
