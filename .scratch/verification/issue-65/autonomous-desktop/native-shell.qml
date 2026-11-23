import QtQuick
import QtQuick.Controls
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import qs.Commons as Commons

ShellRoot {
  id: harness
  property var widget: null
  property string providerState: "ready"
  function collect(item, found) {
    if (!item) return
    if (item.objectName && item.visible && item.width > 0 && item.height > 0) {
      var p = item.mapToItem(null, item.width / 2, item.height / 2)
      found[item.objectName] = {x: p.x + host.margins.left, y: p.y + host.margins.top, width: item.width, height: item.height}
    }
    var children = item.children || []
    for (var i = 0; i < children.length; i++) collect(children[i], found)
  }
  IpcHandler {
    target: "issue65.verify"
    function state(): string {
      var found = {}; harness.collect(stage, found)
      return JSON.stringify({detached: harness.widget ? harness.widget.detached : null,
        tab: harness.widget ? harness.widget.activeTab : null,
        subject: harness.widget ? harness.widget.selectedSubjectId : null,
        sound: harness.widget ? harness.widget.soundEnabled : null,
        terminal: harness.widget ? harness.widget.terminalCommand : null,
        petScreen: harness.widget && harness.widget.petScreen ? harness.widget.petScreen.name : null,
        screens: Quickshell.screens.length, drawer: nativeTray.newThreadDrawerOpen,
        alert: nativeTray.providerAlertVisible, conversation: nativeTray.inConversationView,
        targets: found})
    }
    function quitFixture(): void { harness.quit() }
  }

  function quit() {
    Quickshell.execDetached(["kill", "-TERM", String(Quickshell.processId)])
  }

  function applyProviderState() {
    if (!widget || !widget.snapshot || !widget.snapshot.engine || !widget.snapshot.engine.providers) return
    if (widget.snapshot.engine.providers[0].status === providerState) return
    var copy = JSON.parse(JSON.stringify(widget.snapshot))
    copy.engine.providers[0].status = providerState
    widget.snapshot = copy
  }
  onProviderStateChanged: applyProviderState()

  function loadWidget() {
    widget = widgetComponent.createObject(stage, { visible: false })
    if (!widget) { console.error("MANUAL FIXTURE LOAD FAILED"); quit(); return }
    console.log("MANUAL FIXTURE READY; screens=" + Quickshell.screens.length)
  }

  Component {
    id: widgetComponent
    CompanionWidget {
      // Record intended agent actions. Never send them to a real daemon/account.
      function dispatchCli(args) { console.log("RECORDED CLI " + JSON.stringify(args)) }
      onSnapshotChanged: harness.applyProviderState()
    }
  }

  Timer {
    id: reloadTimer
    interval: 100
    onTriggered: harness.loadWidget()
  }
  Timer {
    interval: 1500
    running: Quickshell.env("VERIFY_AUTO_CLOSE") === "1"
    onTriggered: { console.log("MANUAL FIXTURE LOAD SMOKE COMPLETE"); harness.quit() }
  }

  PanelWindow {
    id: host
    visible: true
    implicitWidth: 520
    implicitHeight: 700
    anchors { top: true; left: true }
    margins { top: 60; left: 30 }
    exclusionMode: ExclusionMode.Ignore
    color: Commons.Color.background
    WlrLayershell.namespace: "tomigarchy-issue65-verification"
    WlrLayershell.layer: WlrLayer.Top
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.OnDemand

    Item {
      id: stage
      anchors.fill: parent
      anchors.margins: 10
      Column {
        anchors.fill: parent
        spacing: 8
        Text {
          width: parent.width
          text: "Issue #65 isolated candidate. Controls below are fixture tools. Agent commands are recorded; sound is suppressed."
          color: Commons.Color.foreground
          wrapMode: Text.WordWrap
        }
        Flow {
          width: parent.width
          spacing: 4
          Button { objectName: "fixtureHealthy"; text: "Healthy"; onClicked: harness.providerState = "ready" }
          Button { objectName: "fixtureError"; text: "Provider error"; onClicked: harness.providerState = "error" }
          Button { objectName: "fixtureLimited"; text: "Rate limited"; onClicked: harness.providerState = "rate_limited" }
          Button {
            objectName: "fixtureTheme"
            text: "Theme tokens"
            onClicked: {
              Commons.Color.accent = Commons.Color.accent.toString() === "#1bc989" ? "#bb86fc" : "#1bc989"
              Commons.Style.spacingScale = Commons.Style.spacingScale === 1 ? 1.2 : 1
            }
          }
          Button {
            objectName: "fixtureReload"
            text: "Reload widget"
            onClicked: {
              var previous = harness.widget
              harness.widget = null
              if (previous) previous.destroy()
              reloadTimer.start()
            }
          }
          Button { objectName: "fixtureQuit"; text: "Quit fixture"; onClicked: harness.quit() }
        }
        CompanionTrayContent {
          id: nativeTray
          width: parent.width
          height: Math.max(100, stage.height - y)
          controller: harness.widget
          onCloseRequested: host.visible = false
        }
      }
    }
  }
  Component.onCompleted: loadWidget()
}
