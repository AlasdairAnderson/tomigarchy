import QtQuick
import Quickshell
import Quickshell.Io

Item {
  id: test
  readonly property string home: Quickshell.env("HOME")
  property string phase: "select"
  property var launches: []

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
        done(true, "")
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
      drawer.visible = true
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
      var choice = Array.from(choices.children).find(item => item.modelData && item.modelData.id)
      var launch = test.find(drawer, "newChatLaunchButton")
      if (test.phase === "select" && choice && choice.text === "original") {
        drawer.visible = false
        test.phase = "prefill"
        settings.request("save", Object.assign({}, settings.entries[0], {path: test.home + "/intermediate", name: "intermediate"}))
      } else if (test.phase === "checkPrefill" && choice && choice.text === "intermediate") {
        drawer.controller.lastLaunchConfig = {cwd: test.home + "/original", model: "new-model"}
        var input = test.find(drawer, "newChatWorkspaceInput")
        if (input.text !== test.home + "/intermediate") return test.fail("Same as last retained a stale folder")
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
        if (Array.from(choices.children).some(item => item.text === "Add Workspace" && item.enabled)) {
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
        console.log("COMPANION PLUGIN DUAL-SURFACE SMOKE PASS (workspace launch)")
        Qt.quit()
      }
    }
  }
}
