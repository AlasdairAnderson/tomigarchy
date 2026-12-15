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
    if (item.objectName === name) return item
    for (var child of item.children) {
      var match = find(child, name)
      if (match) return match
    }
    return null
  }

  function fail(message) {
    console.error("SMOKE FAIL: " + message)
    Qt.quit()
  }

  CompanionNewChatDrawer {
    id: drawer
    width: 360
    controller: QtObject {
      property var lastLaunchConfig: null
      function startNewChat(payload, done) {
        test.launches.push(payload.workspace)
        done(!test.providerError, test.providerError)
      }
    }
  }

  WorkspaceRegistry {
    id: settings
    visible: false
    onErrorChanged: if (error) test.fail(error)
    onSelected: entry => {
      drawer.controller.lastLaunchConfig = {cwd: entry.path}
      drawer.open = true
    }
    onSaved: {
      if (test.phase === "repair") {
        test.phase = "recovered"
        drawer.visible = true
        return
      }
      if (test.phase === "prefill") drawer.open = true
      else drawer.visible = true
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
      test.find(drawer, "newChatPromptInput").text = "keep this draft"
      test.find(drawer, "newChatPromptInput").triggerSubmit()
      test.phase = "checkEnter"
    }
  }

  Timer {
    interval: 50
    running: true
    repeat: true
    onTriggered: {
      var choices = test.find(drawer, "newChatWorkspaceChoices")
      var buttons = Array.from(choices.children)
      var choice = buttons.find(item => item.modelData && item.modelData.id)
      var ready = buttons.some(item => item.text === "Add Workspace" && item.enabled)
      var launch = test.find(drawer, "newChatLaunchButton")
      var input = test.find(drawer, "newChatWorkspaceInput")
      if (test.phase === "select" && choice && choice.text === "original") {
        drawer.open = false
        test.phase = "prefill"
        settings.request("save", Object.assign({}, settings.entries[0], {path: test.home + "/intermediate", name: "intermediate"}))
      } else if (test.phase === "checkPrefill" && choice && choice.text === "intermediate") {
        drawer.controller.lastLaunchConfig = {cwd: test.home + "/original", model: "new-model"}
        if (input.text !== test.home + "/intermediate") return test.fail("Same as last retained a stale folder")
        drawer.open = false
        drawer.open = true
        test.phase = "reopened"
      } else if (test.phase === "reopened" && choice && choice.text === "intermediate" && ready) {
        if (input.text !== test.home + "/intermediate") return test.fail("Reopening restored the old folder")
        // A fresh drawer can receive an old cwd that never appeared in its list.
        drawer.controller.lastLaunchConfig = {cwd: test.home + "/before-restart", workspaceId: settings.entries[0].id}
        if (input.text !== test.home + "/intermediate") return test.fail("Lost persisted workspace identity")
        var prompt = test.find(drawer, "newChatPromptInput")
        for (var suffix of [" ", "\ufeff"]) {
          input.text = test.home + "/original" + suffix
          input.textEdited()
          prompt.text = "keep this draft"
          launch.clicked()
          if (test.launches.length || !drawer.newChatError.includes("whitespace") || prompt.text !== "keep this draft")
            return test.fail("Accepted a trimmed path or lost the draft")
        }
        prompt.clear()
        choice.clicked()
        drawer.visible = false
        test.phase = "saving"
        settings.request("save", Object.assign({}, settings.entries[0], {path: test.home + "/replacement", name: "updated"}))
      } else if (test.phase === "launch" && choice && choice.text === "updated") {
        launch.clicked()
        var draft = test.find(drawer, "newChatPromptInput")
        draft.text = "new edit"
        draft.textEdited()
        test.phase = "verifyEdit"
      } else if (test.phase === "verifyEdit") {
        if (test.launches.length || test.find(drawer, "newChatPromptInput").text !== "new edit") return test.fail("edited prompt was dispatched or lost")
        if (ready) {
          launch.clicked()
          test.phase = "checkPath"
        }
      } else if (test.phase === "checkPath" && test.launches.length) {
        if (test.launches[0] !== test.home + "/replacement") return test.fail("Launched stale path " + test.launches[0])
        test.phase = "moving"
        move.running = true
      } else if (test.phase === "checkEnter" || test.phase === "checkButton") {
        if (test.launches.length !== 1) return test.fail("Submitted missing folder")
        if (!drawer.newChatError) return
        if (!drawer.newChatError.includes("unavailable")) return test.fail(drawer.newChatError)
        if (test.find(drawer, "newChatPromptInput").text !== "keep this draft") return test.fail("Lost draft")
        if (test.phase === "checkEnter") {
          test.phase = "checkButton"
          launch.clicked()
          return
        }
        test.providerError = drawer.newChatError
        drawer.visible = false
        test.phase = "repair"
        settings.request("save", Object.assign({}, settings.entries[0], {path: test.home + "/moved"}))
      } else if (test.phase === "recovered" && input.text === test.home + "/moved" && ready) {
        if (drawer.newChatError || test.find(drawer, "newChatPromptInput").text !== "keep this draft")
          return test.fail("Repaired workspace retained an error or lost the prompt")
        launch.clicked()
        test.phase = "retry"
      } else if (test.phase === "retry" && test.launches.length === 2) {
        if (test.launches[1] !== test.home + "/moved") return test.fail("Retry used old path")
        // A provider can return the same text as the earlier local warning.
        drawer.syncWorkspaceSelection()
        if (drawer.newChatError !== test.providerError) return test.fail("Refresh cleared a provider error")
        test.providerError = ""
        test.phase = "finalRetry"
        launch.clicked()
      } else if (test.phase === "finalRetry" && test.launches.length === 3) {
        if (drawer.newChatError || test.launches[2] !== test.home + "/moved")
          return test.fail("Retry did not clear the provider error and launch in the repaired folder")
        console.log("COMPANION PLUGIN DUAL-SURFACE SMOKE PASS (workspace launch)")
        Qt.quit()
      }
    }
  }
}
