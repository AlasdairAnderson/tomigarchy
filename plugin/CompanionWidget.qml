import QtQuick
import QtQuick.Controls
import Quickshell
import Quickshell.Io
import qs.Ui
import qs.Commons as Commons
import qs.Commons
import "AvatarLoader.js" as Loader

Panel {
  id: root
  moduleName: "tomigarchy.companion"
  ipcTarget: "tomigarchy.companion"
  manageIpc: false

  readonly property string homeDir: Quickshell.env("HOME") || "/home"
  readonly property string xdgStateHome: Quickshell.env("XDG_STATE_HOME") || (homeDir + "/.local/state")
  readonly property string xdgDataHome: Quickshell.env("XDG_DATA_HOME") || (homeDir + "/.local/share")
  readonly property string xdgConfigHome: Quickshell.env("XDG_CONFIG_HOME") || (homeDir + "/.config")

  readonly property string snapshotPath: xdgStateHome + "/tomigarchy/snapshot.json"
  readonly property string userAvatarsDir: xdgDataHome + "/tomigarchy/avatars"
  readonly property string settingsPath: xdgConfigHome + "/tomigarchy/settings.json"

  // Resolved directory of this plugin component
  readonly property string pluginSourceDir: {
    var url = String(Qt.resolvedUrl(".")).replace(/\/$/, "")
    return url.replace(/^file:\/\//, "")
  }

  // Presentation snapshot state
  property var snapshot: null
  property string companionState: "stale"
  property string companionSummary: "Offline · Stale"
  property bool newThreadDrawerOpen: false

  // Avatar pack inventory
  property var availablePacks: []
  property string selectedAvatarId: "starter-sentinel"
  property var activeAvatarManifest: null

  // ----------------------------------------------------------- IPC Routing
  ShellIpc {
    target: "tomigarchy.companion"

    function open(): void { root.open() }
    function close(): void { root.close() }
    function show(): void { root.open() }
    function hide(): void { root.close() }
    function toggle(): void { root.toggle() }
    function selectAvatar(id: string): void { root.selectAvatarPack(id) }
    function acknowledge(subjectId: string): void { root.acknowledgeSubject(subjectId) }
    function reply(subjectId: string, message: string): void { root.replySubject(subjectId, message) }
    function resume(subjectId: string, prompt: string): void { root.resumeSubject(subjectId, prompt) }
    function approve(subjectId: string, requestId: string, turnId: string, decision: string): void { root.approveSubject(subjectId, requestId, turnId, decision) }
    function answer(subjectId: string, requestId: string, turnId: string, text: string): void { root.answerSubject(subjectId, requestId, turnId, text) }
    function startThread(workspace: string, prompt: string): void { root.startThread(workspace, prompt) }
    function configureProvider(setupMode: string): void { root.configureProvider(setupMode) }
    function authLogin(): void { root.authLogin() }
    function authLogout(): void { root.authLogout() }
  }

  // ------------------------------------------------------- State Ingestion
  FileView {
    id: snapshotView
    path: root.snapshotPath
    watchChanges: true
    printErrors: false
    onFileChanged: reload()
    onLoaded: root.parseSnapshot(text())
    onLoadFailed: root.handleSnapshotMissing()
  }

  Timer {
    id: snapshotPollTimer
    interval: 3000
    running: true
    repeat: true
    onTriggered: snapshotView.reload()
  }

  function handleSnapshotMissing() {
    root.snapshot = {
      schemaVersion: 1,
      revision: 0,
      generatedAt: new Date().toISOString(),
      engine: { mode: "managed-headless", connected: false, diagnostic: "Companion daemon offline" },
      aggregate: {
        priority: "idle",
        freshness: "stale",
        hasStaleSubjects: true,
        hasUnknownSubjects: false,
        counts: { total: 0, attention: 0, failed: 0, unreadOutcome: 0, running: 0, idle: 0, stale: 0, unknown: 0 }
      },
      subjects: []
    }
    root.companionState = "stale"
    root.companionSummary = "Offline · Stale"
  }

  function parseSnapshot(rawText) {
    var data = Loader.safeJsonParse(rawText, null)
    if (!data || typeof data !== "object" || data.schemaVersion !== 1) {
      handleSnapshotMissing()
      return
    }
    root.snapshot = data
    root.companionState = Loader.resolveCompanionState(data)
    root.companionSummary = Loader.statusSummary(data)
  }

  // ---------------------------------------------------- Avatar Pack Loader
  FileView {
    id: settingsView
    path: root.settingsPath
    watchChanges: true
    printErrors: false
    onLoaded: {
      var conf = Loader.safeJsonParse(text(), {})
      if (conf && conf.avatarPack && conf.avatarPack !== root.selectedAvatarId) {
        root.selectedAvatarId = conf.avatarPack
        root.refreshActiveAvatar()
      }
    }
  }

  function selectAvatarPack(packId) {
    root.selectedAvatarId = packId
    root.refreshActiveAvatar()
    saveSettings()
  }

  function refreshActiveAvatar() {
    for (var i = 0; i < availablePacks.length; i++) {
      if (availablePacks[i].manifest.id === root.selectedAvatarId) {
        root.activeAvatarManifest = availablePacks[i].manifest
        return
      }
    }
    // Fall back to first available pack
    if (availablePacks.length > 0) {
      root.activeAvatarManifest = availablePacks[0].manifest
    }
  }

  function loadBundledStarter() {
    var starterDir = root.pluginSourceDir + "/avatars/starter"
    loadManifestFromDir(starterDir, true)
  }

  function loadManifestFromDir(dirPath, isBundled) {
    var proc = Qt.createQmlObject('import Quickshell.Io; Process {}', root)
    var collector = Qt.createQmlObject('import Quickshell.Io; StdioCollector { waitForEnd: true }', proc)
    proc.stdout = collector
    proc.command = ["cat", dirPath + "/avatar.json"]
    proc.onExited.connect(function(code) {
      if (code === 0 && collector.text) {
        var raw = Loader.safeJsonParse(collector.text, null)
        var validated = Loader.validateManifest(raw, dirPath)
        if (validated) {
          addPack(validated, isBundled)
        }
      }
      proc.destroy()
    })
    proc.running = true
  }

  function addPack(manifest, isBundled) {
    var list = root.availablePacks.slice()
    for (var i = 0; i < list.length; i++) {
      if (list[i].manifest.id === manifest.id) {
        list[i] = { manifest: manifest, isBundled: isBundled }
        root.availablePacks = list
        refreshActiveAvatar()
        return
      }
    }
    list.push({ manifest: manifest, isBundled: isBundled })
    root.availablePacks = list
    refreshActiveAvatar()
  }

  Process {
    id: userPackScanner
    command: [
      "bash", "-c",
      "mkdir -m 700 -p \"$0\" 2>/dev/null; for d in \"$0\"/*/; do [[ -f \"$d/avatar.json\" ]] && printf '%s\\n' \"${d%/}\"; done; true",
      root.userAvatarsDir
    ]
    stdout: SplitParser {
      onRead: function(line) {
        var dir = String(line || "").trim()
        if (dir !== "") {
          loadManifestFromDir(dir, false)
        }
      }
    }
  }

  function scanUserPacks() {
    loadBundledStarter()
    userPackScanner.running = true
  }

  Process {
    id: settingsSaver
  }

  function saveSettings() {
    // Enforce 0700 dir and 0600 file permissions matching ADR-0004
    var script = "mkdir -m 700 -p \"$(dirname \"$0\")\" 2>/dev/null && (umask 077 && printf '{\"avatarPack\":\"%s\"}\\n' \"$1\" > \"$0\")"
    settingsSaver.command = ["bash", "-c", script, root.settingsPath, root.selectedAvatarId]
    settingsSaver.running = true
  }

  // ------------------------------------------------- Command Dispatcher
  function dispatchCli(actionArgs) {
    var proc = Qt.createQmlObject('import Quickshell.Io; Process {}', root)
    var script = 'PLUGIN_DIR="$1"; shift; ' +
      'if command -v tomigarchy-companion >/dev/null 2>&1; then tomigarchy-companion "$@"; ' +
      'elif [[ -x "$HOME/.local/bin/tomigarchy-companion" ]]; then "$HOME/.local/bin/tomigarchy-companion" "$@"; ' +
      'elif [[ -x "$PLUGIN_DIR/../bin/tomigarchy-companion" ]]; then "$PLUGIN_DIR/../bin/tomigarchy-companion" "$@"; ' +
      'elif [[ -x "$PLUGIN_DIR/bin/tomigarchy-companion" ]]; then "$PLUGIN_DIR/bin/tomigarchy-companion" "$@"; fi'
    proc.command = ["bash", "-c", script, "dispatch", root.pluginSourceDir].concat(actionArgs)
    proc.onExited.connect(function(code) {
      proc.destroy()
      snapshotView.reload()
    })
    proc.running = true
  }

  function acknowledgeSubject(subjectId) {
    if (!subjectId) return

    // Optimistically acknowledge in local memory for instant feedback
    if (root.snapshot && root.snapshot.subjects) {
      var list = root.snapshot.subjects
      for (var i = 0; i < list.length; i++) {
        if (list[i].id === subjectId) {
          if (list[i].unreadOutcome) {
            list[i].unreadOutcome.unread = false
          }
          break
        }
      }
      root.companionState = Loader.resolveCompanionState(root.snapshot)
      root.companionSummary = Loader.statusSummary(root.snapshot)
    }

    dispatchCli(["acknowledge", subjectId])
  }

  function replySubject(subjectId, message) {
    if (!subjectId || !message) return
    dispatchCli(["reply", subjectId, message])
  }

  function resumeSubject(subjectId, prompt) {
    if (!subjectId) return
    var args = ["resume", subjectId]
    if (prompt) args.push(prompt)
    dispatchCli(args)
  }

  function approveSubject(subjectId, requestId, turnId, decision) {
    if (!subjectId || !requestId || !turnId) return
    dispatchCli(["approve", subjectId, requestId, turnId, decision || "accept"])
  }

  function answerSubject(subjectId, requestId, turnId, answer, questionId) {
    if (!subjectId || !requestId || !turnId || !answer) return
    var args = ["answer", subjectId, requestId, turnId, answer]
    if (questionId) {
      args.push("--question-id=" + questionId)
    }
    dispatchCli(args)
  }

  function startThread(workspace, prompt) {
    var args = ["start"]
    if (workspace && workspace.trim() !== "") {
      args.push("--workspace=" + workspace.trim())
    }
    if (prompt && prompt.trim() !== "") {
      args.push("--prompt=" + prompt.trim())
    }
    dispatchCli(args)
  }

  function configureProvider(setupMode) {
    dispatchCli(["auth", "setup", setupMode === "managed" ? "chatgpt" : "cli"])
  }

  function authLogin() {
    dispatchCli(["auth", "login"])
  }

  function authLogout() {
    dispatchCli(["auth", "logout"])
  }

  Component.onCompleted: {
    scanUserPacks()
    snapshotView.reload()
  }

  // ---------------------------------------------------- Bar Widget Surface
  WidgetButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    tooltipText: "Tomigarchy Companion · " + root.companionSummary
    hasVisualContent: true

    onPressed: function(b) {
      root.toggle()
    }

    CompanionAvatar {
      anchors.centerIn: parent
      manifest: root.activeAvatarManifest
      stateName: root.companionState
      targetSize: root.bar && root.bar.vertical ? 24 : 26
    }
  }

  // ---------------------------------------------------- Activity Tray Popup
  KeyboardPanel {
    id: panel
    anchorItem: button
    owner: root
    bar: root.bar
    open: root.opened
    contentWidth: panel.fittedContentWidth(Style.space(440))
    contentHeight: panel.fittedContentHeight(Math.min(Style.space(560), panel.loadedContentHeight > 0 ? panel.loadedContentHeight : Style.space(320)))

    content: Rectangle {
      id: traySurface
      color: Commons.Color.popups ? Commons.Color.popups.background : Commons.Color.background
      radius: Commons.Style.cornerRadius
      border.width: 1
      border.color: Commons.Color.popups ? Commons.Color.popups.border : Qt.rgba(1, 1, 1, 0.12)
      implicitHeight: trayColumn.implicitHeight + Style.space(24)

      Flickable {
        anchors.fill: parent
        anchors.margins: Style.space(12)
        contentHeight: trayColumn.implicitHeight
        clip: true
        boundsBehavior: Flickable.StopAtBounds

        Column {
          id: trayColumn
          width: parent.width
          spacing: Style.space(12)

          // ---------------------------------- Header / Hero
          Item {
            width: parent.width
            implicitHeight: Math.max(heroAvatar.implicitHeight, heroInfo.implicitHeight)

            CompanionAvatar {
              id: heroAvatar
              anchors.left: parent.left
              anchors.verticalCenter: parent.verticalCenter
              manifest: root.activeAvatarManifest
              stateName: root.companionState
              targetSize: 44
            }

            Column {
              id: heroInfo
              anchors.left: heroAvatar.right
              anchors.leftMargin: Style.space(12)
              anchors.right: parent.right
              anchors.verticalCenter: parent.verticalCenter
              spacing: Style.space(2)

              Row {
                spacing: Style.space(8)
                Text {
                  text: root.activeAvatarManifest ? root.activeAvatarManifest.name : "Tomigarchy Sentinel"
                  color: Commons.Color.foreground
                  font.family: root.bar ? root.bar.fontFamily : Style.font.family
                  font.pixelSize: Style.font.heading
                  font.bold: true
                }

                // Connection badge
                Rectangle {
                  anchors.verticalCenter: parent.verticalCenter
                  height: Style.space(18)
                  width: connText.implicitWidth + Style.space(10)
                  radius: Style.space(9)
                  color: root.snapshot && root.snapshot.engine && root.snapshot.engine.connected
                    ? Qt.rgba(0.06, 0.72, 0.50, 0.2)
                    : Qt.rgba(0.94, 0.27, 0.27, 0.2)
                  border.width: 1
                  border.color: root.snapshot && root.snapshot.engine && root.snapshot.engine.connected
                    ? Commons.Color.accent
                    : Commons.Color.urgent

                  Text {
                    id: connText
                    anchors.centerIn: parent
                    text: root.snapshot && root.snapshot.engine && root.snapshot.engine.connected ? "Connected" : "Offline"
                    font.family: root.bar ? root.bar.fontFamily : Style.font.family
                    font.pixelSize: Style.font.caption
                    color: root.snapshot && root.snapshot.engine && root.snapshot.engine.connected
                      ? Commons.Color.accent
                      : Commons.Color.urgent
                  }
                }
              }

              Text {
                text: root.companionSummary
                color: root.companionState === "attention"
                  ? Commons.Color.urgent
                  : (root.companionState === "failed"
                    ? Commons.Color.urgent
                    : (root.companionState === "unread"
                      ? Commons.Color.accent
                      : Commons.Color.muted))
                font.family: root.bar ? root.bar.fontFamily : Style.font.family
                font.pixelSize: Style.font.body
              }
            }
          }

          // ---------------------------- Avatar Pack Hot Selector
          Column {
            width: parent.width
            spacing: Style.space(6)

            Text {
              text: "AVATAR PACKS"
              color: Commons.Color.muted
              font.family: root.bar ? root.bar.fontFamily : Style.font.family
              font.pixelSize: Style.font.caption
              font.bold: true
            }

            Flow {
              width: parent.width
              spacing: Style.space(6)

              Repeater {
                model: root.availablePacks

                Rectangle {
                  required property var modelData
                  height: Style.space(26)
                  width: packLabel.implicitWidth + Style.space(16)
                  radius: Style.space(13)
                  color: root.selectedAvatarId === modelData.manifest.id
                    ? Qt.rgba(Commons.Color.accent.r, Commons.Color.accent.g, Commons.Color.accent.b, 0.25)
                    : Qt.rgba(Commons.Color.foreground.r, Commons.Color.foreground.g, Commons.Color.foreground.b, 0.08)
                  border.width: root.selectedAvatarId === modelData.manifest.id ? 1 : 0
                  border.color: Commons.Color.accent

                  Text {
                    id: packLabel
                    anchors.centerIn: parent
                    text: modelData.manifest.name + (modelData.isBundled ? " (Starter)" : "")
                    color: root.selectedAvatarId === modelData.manifest.id
                      ? Commons.Color.accent
                      : Commons.Color.foreground
                    font.family: root.bar ? root.bar.fontFamily : Style.font.family
                    font.pixelSize: Style.font.caption
                  }

                  MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.selectAvatarPack(modelData.manifest.id)
                  }
                }
              }
            }
          }

          // ---------------------------- Provider Status
          Column {
            width: parent.width
            spacing: Style.space(6)
            visible: root.snapshot && root.snapshot.engine && root.snapshot.engine.providers && root.snapshot.engine.providers.length > 0

            Text {
              text: "CODEX PROVIDER"
              color: Commons.Color.muted
              font.family: root.bar ? root.bar.fontFamily : Style.font.family
              font.pixelSize: Style.font.caption
              font.bold: true
            }

            Repeater {
              model: root.snapshot && root.snapshot.engine && root.snapshot.engine.providers ? root.snapshot.engine.providers : []

              Rectangle {
                required property var modelData
                width: parent.width
                implicitHeight: provCol.implicitHeight + Style.space(12)
                radius: Style.space(6)
                color: Qt.rgba(Commons.Color.foreground.r, Commons.Color.foreground.g, Commons.Color.foreground.b, 0.04)
                border.width: 1
                border.color: Qt.rgba(Commons.Color.foreground.r, Commons.Color.foreground.g, Commons.Color.foreground.b, 0.08)

                Column {
                  id: provCol
                  anchors.left: parent.left
                  anchors.right: parent.right
                  anchors.top: parent.top
                  anchors.margins: Style.space(8)
                  spacing: Style.space(4)

                  Row {
                    width: parent.width
                    spacing: Style.space(8)

                    Text {
                      text: (modelData.providerId || "codex").toUpperCase() + " (" + (modelData.setupMode === "managed" ? "Managed ChatGPT" : "Existing CLI") + ")"
                      color: Commons.Color.foreground
                      font.family: root.bar ? root.bar.fontFamily : Style.font.family
                      font.pixelSize: Style.font.body
                      font.bold: true
                    }

                    Rectangle {
                      anchors.verticalCenter: parent.verticalCenter
                      height: Style.space(18)
                      width: pStatusText.implicitWidth + Style.space(8)
                      radius: Style.space(4)
                      color: modelData.status === "ready"
                        ? Qt.rgba(0.06, 0.72, 0.50, 0.2)
                        : (modelData.status === "error" || modelData.status === "unauthenticated"
                          ? Qt.rgba(Commons.Color.urgent.r, Commons.Color.urgent.g, Commons.Color.urgent.b, 0.2)
                          : Qt.rgba(Commons.Color.foreground.r, Commons.Color.foreground.g, Commons.Color.foreground.b, 0.1))
                      border.width: 1
                      border.color: modelData.status === "ready"
                        ? Commons.Color.accent
                        : (modelData.status === "error" || modelData.status === "unauthenticated" ? Commons.Color.urgent : Commons.Color.muted)

                      Text {
                        id: pStatusText
                        anchors.centerIn: parent
                        text: modelData.status ? modelData.status.toUpperCase() : "UNKNOWN"
                        color: modelData.status === "ready"
                          ? Commons.Color.accent
                          : (modelData.status === "error" || modelData.status === "unauthenticated" ? Commons.Color.urgent : Commons.Color.muted)
                        font.family: root.bar ? root.bar.fontFamily : Style.font.family
                        font.pixelSize: Style.font.caption
                        font.bold: true
                      }
                    }
                  }

                  Text {
                    visible: modelData.accountLabel !== undefined && modelData.accountLabel !== ""
                    text: "Account: " + (modelData.accountLabel || "")
                    color: Commons.Color.foreground
                    font.family: root.bar ? root.bar.fontFamily : Style.font.family
                    font.pixelSize: Style.font.caption
                  }

                  Text {
                    visible: modelData.message !== undefined && modelData.message !== ""
                    text: modelData.message || ""
                    color: Commons.Color.muted
                    font.family: root.bar ? root.bar.fontFamily : Style.font.family
                    font.pixelSize: Style.font.caption
                    wrapMode: Text.Wrap
                    width: parent.width
                  }

                  // Provider interactive actions
                  Row {
                    spacing: Style.space(6)
                    visible: root.snapshot && root.snapshot.engine && root.snapshot.engine.connected

                    // Sign In / Re-auth
                    Rectangle {
                      visible: modelData.status !== "ready"
                      height: Style.space(22)
                      width: signInText.implicitWidth + Style.space(12)
                      radius: Style.space(4)
                      color: Commons.Color.accent

                      Text {
                        id: signInText
                        anchors.centerIn: parent
                        text: "Sign In (ChatGPT)"
                        color: Commons.Color.background
                        font.family: root.bar ? root.bar.fontFamily : Style.font.family
                        font.pixelSize: Style.font.caption
                        font.bold: true
                      }

                      MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.authLogin()
                      }
                    }

                    // Switch Mode / Setup
                    Rectangle {
                      height: Style.space(22)
                      width: switchModeText.implicitWidth + Style.space(12)
                      radius: Style.space(4)
                      color: Qt.rgba(Commons.Color.foreground.r, Commons.Color.foreground.g, Commons.Color.foreground.b, 0.12)
                      border.width: 1
                      border.color: Qt.rgba(Commons.Color.foreground.r, Commons.Color.foreground.g, Commons.Color.foreground.b, 0.2)

                      Text {
                        id: switchModeText
                        anchors.centerIn: parent
                        text: modelData.setupMode === "managed" ? "Use Codex CLI" : "Use ChatGPT (Managed)"
                        color: Commons.Color.foreground
                        font.family: root.bar ? root.bar.fontFamily : Style.font.family
                        font.pixelSize: Style.font.caption
                      }

                      MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.configureProvider(modelData.setupMode === "managed" ? "existing" : "managed")
                      }
                    }

                    // Logout
                    Rectangle {
                      visible: modelData.status === "ready"
                      height: Style.space(22)
                      width: logoutText.implicitWidth + Style.space(12)
                      radius: Style.space(4)
                      color: Qt.rgba(Commons.Color.urgent.r, Commons.Color.urgent.g, Commons.Color.urgent.b, 0.15)
                      border.width: 1
                      border.color: Commons.Color.urgent

                      Text {
                        id: logoutText
                        anchors.centerIn: parent
                        text: "Sign Out"
                        color: Commons.Color.urgent
                        font.family: root.bar ? root.bar.fontFamily : Style.font.family
                        font.pixelSize: Style.font.caption
                        font.bold: true
                      }

                      MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.authLogout()
                      }
                    }
                  }
                }
              }
            }
          }

          // ---------------------------- New Managed Thread
          Column {
            width: parent.width
            spacing: Style.space(6)
            visible: root.snapshot && root.snapshot.engine && root.snapshot.engine.connected

            Row {
              width: parent.width
              spacing: Style.space(8)

              Text {
                text: "NEW MANAGED THREAD"
                color: Commons.Color.muted
                font.family: root.bar ? root.bar.fontFamily : Style.font.family
                font.pixelSize: Style.font.caption
                font.bold: true
                anchors.verticalCenter: parent.verticalCenter
              }

              Rectangle {
                height: Style.space(20)
                width: toggleDrawerText.implicitWidth + Style.space(12)
                radius: Style.space(4)
                color: root.newThreadDrawerOpen
                  ? Qt.rgba(Commons.Color.accent.r, Commons.Color.accent.g, Commons.Color.accent.b, 0.2)
                  : Qt.rgba(Commons.Color.foreground.r, Commons.Color.foreground.g, Commons.Color.foreground.b, 0.08)
                border.width: 1
                border.color: root.newThreadDrawerOpen
                  ? Commons.Color.accent
                  : Qt.rgba(Commons.Color.foreground.r, Commons.Color.foreground.g, Commons.Color.foreground.b, 0.15)
                anchors.verticalCenter: parent.verticalCenter

                Text {
                  id: toggleDrawerText
                  anchors.centerIn: parent
                  text: root.newThreadDrawerOpen ? "Hide" : "+ New"
                  color: root.newThreadDrawerOpen ? Commons.Color.accent : Commons.Color.foreground
                  font.family: root.bar ? root.bar.fontFamily : Style.font.family
                  font.pixelSize: Style.font.caption
                  font.bold: true
                }

                MouseArea {
                  anchors.fill: parent
                  cursorShape: Qt.PointingHandCursor
                  onClicked: root.newThreadDrawerOpen = !root.newThreadDrawerOpen
                }
              }
            }

            Rectangle {
              id: newThreadDrawer
              visible: root.newThreadDrawerOpen
              width: parent.width
              implicitHeight: visible ? (newThreadCol.implicitHeight + Style.space(16)) : 0
              radius: Style.space(6)
              color: Qt.rgba(Commons.Color.foreground.r, Commons.Color.foreground.g, Commons.Color.foreground.b, 0.04)
              border.width: 1
              border.color: Qt.rgba(Commons.Color.foreground.r, Commons.Color.foreground.g, Commons.Color.foreground.b, 0.08)

              Column {
                id: newThreadCol
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.margins: Style.space(8)
                spacing: Style.space(6)

                // Workspace path input
                Rectangle {
                  width: parent.width
                  height: Style.space(26)
                  radius: Style.space(4)
                  color: Qt.rgba(Commons.Color.background.r, Commons.Color.background.g, Commons.Color.background.b, 0.6)
                  border.width: 1
                  border.color: Qt.rgba(Commons.Color.foreground.r, Commons.Color.foreground.g, Commons.Color.foreground.b, 0.2)

                  TextInput {
                    id: workspaceInput
                    anchors.fill: parent
                    anchors.margins: Style.space(4)
                    verticalAlignment: TextInput.AlignVCenter
                    color: Commons.Color.foreground
                    font.family: root.bar ? root.bar.fontFamily : Style.font.family
                    font.pixelSize: Style.font.caption
                    clip: true
                    focus: false
                    text: ""

                    Text {
                      text: "Workspace directory (e.g. ~/projects/my-app)"
                      color: Commons.Color.muted
                      visible: !workspaceInput.text && !workspaceInput.activeFocus
                      font.family: root.bar ? root.bar.fontFamily : Style.font.family
                      font.pixelSize: Style.font.caption
                      anchors.verticalCenter: parent.verticalCenter
                    }
                  }
                }

                // Initial prompt & Launch
                Row {
                  width: parent.width
                  spacing: Style.space(6)

                  Rectangle {
                    width: parent.width - launchBtn.width - Style.space(6)
                    height: Style.space(26)
                    radius: Style.space(4)
                    color: Qt.rgba(Commons.Color.background.r, Commons.Color.background.g, Commons.Color.background.b, 0.6)
                    border.width: 1
                    border.color: Qt.rgba(Commons.Color.foreground.r, Commons.Color.foreground.g, Commons.Color.foreground.b, 0.2)

                    TextInput {
                      id: promptInput
                      anchors.fill: parent
                      anchors.margins: Style.space(4)
                      verticalAlignment: TextInput.AlignVCenter
                      color: Commons.Color.foreground
                      font.family: root.bar ? root.bar.fontFamily : Style.font.family
                      font.pixelSize: Style.font.caption
                      clip: true
                      focus: false
                      text: ""

                      Text {
                        text: "Prompt (optional)"
                        color: Commons.Color.muted
                        visible: !promptInput.text && !promptInput.activeFocus
                        font.family: root.bar ? root.bar.fontFamily : Style.font.family
                        font.pixelSize: Style.font.caption
                        anchors.verticalCenter: parent.verticalCenter
                      }

                      onAccepted: {
                        root.startThread(workspaceInput.text.trim(), promptInput.text.trim())
                        workspaceInput.text = ""
                        promptInput.text = ""
                        root.newThreadDrawerOpen = false
                      }
                    }
                  }

                  Rectangle {
                    id: launchBtn
                    width: launchText.implicitWidth + Style.space(16)
                    height: Style.space(26)
                    radius: Style.space(4)
                    color: Commons.Color.accent

                    Text {
                      id: launchText
                      anchors.centerIn: parent
                      text: "Launch"
                      color: Commons.Color.background
                      font.family: root.bar ? root.bar.fontFamily : Style.font.family
                      font.pixelSize: Style.font.caption
                      font.bold: true
                    }

                    MouseArea {
                      anchors.fill: parent
                      cursorShape: Qt.PointingHandCursor
                      onClicked: {
                        root.startThread(workspaceInput.text.trim(), promptInput.text.trim())
                        workspaceInput.text = ""
                        promptInput.text = ""
                        root.newThreadDrawerOpen = false
                      }
                    }
                  }
                }
              }
            }
          }

          Rectangle {
            width: parent.width
            height: 1
            color: Qt.rgba(Commons.Color.foreground.r, Commons.Color.foreground.g, Commons.Color.foreground.b, 0.1)
          }

          // -------------------------------- Watched Subjects List
          Column {
            width: parent.width
            spacing: Style.space(8)

            Text {
              text: "WATCHED SUBJECTS"
              color: Commons.Color.muted
              font.family: root.bar ? root.bar.fontFamily : Style.font.family
              font.pixelSize: Style.font.caption
              font.bold: true
            }

            // Empty state
            Text {
              visible: !root.snapshot || !root.snapshot.subjects || root.snapshot.subjects.length === 0
              text: "No active or watched subjects in companion snapshot."
              color: Commons.Color.muted
              font.family: root.bar ? root.bar.fontFamily : Style.font.family
              font.pixelSize: Style.font.body
            }

            Repeater {
              model: root.snapshot && root.snapshot.subjects ? root.snapshot.subjects : []

              Rectangle {
                id: subjectCard
                required property var modelData
                width: parent.width
                implicitHeight: cardContent.implicitHeight + Style.space(16)
                radius: Style.space(8)
                color: Qt.rgba(Commons.Color.foreground.r, Commons.Color.foreground.g, Commons.Color.foreground.b, 0.04)
                border.width: 1
                border.color: Qt.rgba(Commons.Color.foreground.r, Commons.Color.foreground.g, Commons.Color.foreground.b, 0.08)

                Column {
                  id: cardContent
                  anchors.left: parent.left
                  anchors.right: parent.right
                  anchors.top: parent.top
                  anchors.margins: Style.space(8)
                  spacing: Style.space(6)

                  // Title + Action Buttons
                  Row {
                    width: parent.width

                    Column {
                      width: parent.width - actionButtons.width - (actionButtons.width > 0 ? Style.space(8) : 0)
                      spacing: Style.space(2)

                      Text {
                        text: subjectCard.modelData.title || subjectCard.modelData.id
                        color: Commons.Color.foreground
                        font.family: root.bar ? root.bar.fontFamily : Style.font.family
                        font.pixelSize: Style.font.body
                        font.bold: true
                        elide: Text.ElideRight
                        width: parent.width
                      }

                      Text {
                        visible: subjectCard.modelData.workspaceLabel !== undefined && subjectCard.modelData.workspaceLabel !== ""
                        text: subjectCard.modelData.workspaceLabel || ""
                        color: Commons.Color.muted
                        font.family: root.bar ? root.bar.fontFamily : Style.font.family
                        font.pixelSize: Style.font.caption
                        elide: Text.ElideRight
                        width: parent.width
                      }
                    }

                    Row {
                      id: actionButtons
                      spacing: Style.space(6)

                      // Resume Button for historical subjects
                      Rectangle {
                        id: resumeBtn
                        visible: subjectCard.modelData.capabilities !== undefined && subjectCard.modelData.capabilities.indexOf("resume") !== -1
                        height: Style.space(24)
                        width: resumeText.implicitWidth + Style.space(16)
                        radius: Style.space(4)
                        color: Qt.rgba(Commons.Color.accent.r, Commons.Color.accent.g, Commons.Color.accent.b, 0.2)
                        border.width: 1
                        border.color: Commons.Color.accent

                        Text {
                          id: resumeText
                          anchors.centerIn: parent
                          text: "Resume"
                          color: Commons.Color.accent
                          font.family: root.bar ? root.bar.fontFamily : Style.font.family
                          font.pixelSize: Style.font.caption
                          font.bold: true
                        }

                        MouseArea {
                          anchors.fill: parent
                          cursorShape: Qt.PointingHandCursor
                          onClicked: root.resumeSubject(subjectCard.modelData.id)
                        }
                      }

                      // Acknowledge Action Button for unread outcomes
                      Rectangle {
                        id: ackBtn
                        visible: subjectCard.modelData.unreadOutcome && subjectCard.modelData.unreadOutcome.unread === true
                        height: Style.space(24)
                        width: ackText.implicitWidth + Style.space(16)
                        radius: Style.space(4)
                        color: Commons.Color.accent

                        Text {
                          id: ackText
                          anchors.centerIn: parent
                          text: "Acknowledge"
                          color: Commons.Color.background
                          font.family: root.bar ? root.bar.fontFamily : Style.font.family
                          font.pixelSize: Style.font.caption
                          font.bold: true
                        }

                        MouseArea {
                          anchors.fill: parent
                          cursorShape: Qt.PointingHandCursor
                          onClicked: root.acknowledgeSubject(subjectCard.modelData.id)
                        }
                      }
                    }
                  }

                  // Badges Row
                  Flow {
                    width: parent.width
                    spacing: Style.space(4)

                    // 1. Execution Badge
                    Rectangle {
                      height: Style.space(20)
                      width: execText.implicitWidth + Style.space(8)
                      radius: Style.space(4)
                      color: subjectCard.modelData.execution === "running"
                        ? Qt.rgba(Commons.Color.accent.r, Commons.Color.accent.g, Commons.Color.accent.b, 0.25)
                        : Qt.rgba(Commons.Color.foreground.r, Commons.Color.foreground.g, Commons.Color.foreground.b, 0.08)
                      Text {
                        id: execText
                        anchors.centerIn: parent
                        text: "Exec: " + subjectCard.modelData.execution
                        color: subjectCard.modelData.execution === "running" ? Commons.Color.accent : Commons.Color.foreground
                        font.family: root.bar ? root.bar.fontFamily : Style.font.family
                        font.pixelSize: Style.font.caption
                      }
                    }

                    // 2. Attention Badge
                    Rectangle {
                      property var liveAttn: (subjectCard.modelData.attention || []).filter(function(a) { return a.live })
                      visible: liveAttn.length > 0
                      height: Style.space(20)
                      width: attnText.implicitWidth + Style.space(8)
                      radius: Style.space(4)
                      color: Qt.rgba(Commons.Color.urgent.r, Commons.Color.urgent.g, Commons.Color.urgent.b, 0.25)
                      Text {
                        id: attnText
                        anchors.centerIn: parent
                        text: "Attention: " + (parent.liveAttn.length > 0 ? parent.liveAttn[0].kind : "")
                        color: Commons.Color.urgent
                        font.family: root.bar ? root.bar.fontFamily : Style.font.family
                        font.pixelSize: Style.font.caption
                        font.bold: true
                      }
                    }

                    // 3. Unread Outcome Badge
                    Rectangle {
                      visible: subjectCard.modelData.unreadOutcome && subjectCard.modelData.unreadOutcome.unread
                      height: Style.space(20)
                      width: unreadText.implicitWidth + Style.space(8)
                      radius: Style.space(4)
                      color: subjectCard.modelData.unreadOutcome && subjectCard.modelData.unreadOutcome.result === "failed"
                        ? Qt.rgba(Commons.Color.urgent.r, Commons.Color.urgent.g, Commons.Color.urgent.b, 0.2)
                        : Qt.rgba(0.06, 0.72, 0.50, 0.2)
                      Text {
                        id: unreadText
                        anchors.centerIn: parent
                        text: "Unread: " + (subjectCard.modelData.unreadOutcome ? subjectCard.modelData.unreadOutcome.result : "")
                        color: subjectCard.modelData.unreadOutcome && subjectCard.modelData.unreadOutcome.result === "failed"
                          ? Commons.Color.urgent
                          : Commons.Color.accent
                        font.family: root.bar ? root.bar.fontFamily : Style.font.family
                        font.pixelSize: Style.font.caption
                      }
                    }

                    // 4. Coverage Badge
                    Rectangle {
                      height: Style.space(20)
                      width: covText.implicitWidth + Style.space(8)
                      radius: Style.space(4)
                      color: Qt.rgba(Commons.Color.foreground.r, Commons.Color.foreground.g, Commons.Color.foreground.b, 0.08)
                      Text {
                        id: covText
                        anchors.centerIn: parent
                        text: "Coverage: " + subjectCard.modelData.coverage
                        color: Commons.Color.muted
                        font.family: root.bar ? root.bar.fontFamily : Style.font.family
                        font.pixelSize: Style.font.caption
                      }
                    }

                    // 5. Freshness Badge
                    Rectangle {
                      height: Style.space(20)
                      width: freshText.implicitWidth + Style.space(8)
                      radius: Style.space(4)
                      color: subjectCard.modelData.freshness === "stale"
                        ? Qt.rgba(Commons.Color.urgent.r, Commons.Color.urgent.g, Commons.Color.urgent.b, 0.2)
                        : Qt.rgba(Commons.Color.foreground.r, Commons.Color.foreground.g, Commons.Color.foreground.b, 0.08)
                      Text {
                        id: freshText
                        anchors.centerIn: parent
                        text: "Freshness: " + subjectCard.modelData.freshness
                        color: subjectCard.modelData.freshness === "stale" ? Commons.Color.urgent : Commons.Color.muted
                        font.family: root.bar ? root.bar.fontFamily : Style.font.family
                        font.pixelSize: Style.font.caption
                      }
                    }
                  }

                  // Actionable Attention Section
                  Column {
                    id: attnSection
                    property var liveAttnList: (subjectCard.modelData.attention || []).filter(function(a) { return a.live })
                    visible: liveAttnList.length > 0
                    width: parent.width
                    spacing: Style.space(6)

                    Repeater {
                      model: attnSection.liveAttnList

                      Rectangle {
                        id: attnCard
                        required property var modelData
                        width: parent.width
                        implicitHeight: attnCardCol.implicitHeight + Style.space(12)
                        radius: Style.space(6)
                        color: Qt.rgba(Commons.Color.urgent.r, Commons.Color.urgent.g, Commons.Color.urgent.b, 0.08)
                        border.width: 1
                        border.color: Qt.rgba(Commons.Color.urgent.r, Commons.Color.urgent.g, Commons.Color.urgent.b, 0.3)

                        Column {
                          id: attnCardCol
                          anchors.left: parent.left
                          anchors.right: parent.right
                          anchors.top: parent.top
                          anchors.margins: Style.space(8)
                          spacing: Style.space(6)

                          Row {
                            width: parent.width
                            spacing: Style.space(6)

                            Text {
                              text: attnCard.modelData.kind === "answer" ? "QUESTION" : "APPROVAL REQUIRED"
                              color: Commons.Color.urgent
                              font.family: root.bar ? root.bar.fontFamily : Style.font.family
                              font.pixelSize: Style.font.caption
                              font.bold: true
                            }

                            Text {
                              visible: attnCard.modelData.operation !== undefined && attnCard.modelData.operation !== ""
                              text: "• " + (attnCard.modelData.operation || "") + (attnCard.modelData.resource ? (" on " + attnCard.modelData.resource) : "")
                              color: Commons.Color.foreground
                              font.family: root.bar ? root.bar.fontFamily : Style.font.family
                              font.pixelSize: Style.font.caption
                              elide: Text.ElideRight
                              width: parent.width - Style.space(140)
                            }
                          }

                          Text {
                            visible: attnCard.modelData.prompt !== undefined && attnCard.modelData.prompt !== ""
                            text: attnCard.modelData.prompt || ""
                            color: Commons.Color.foreground
                            font.family: root.bar ? root.bar.fontFamily : Style.font.family
                            font.pixelSize: Style.font.body
                            wrapMode: Text.Wrap
                            width: parent.width
                          }

                          // Choices Buttons (for permission approvals or multiple choice questions)
                          Flow {
                            visible: attnCard.modelData.choices !== undefined && attnCard.modelData.choices.length > 0
                            width: parent.width
                            spacing: Style.space(6)

                            Repeater {
                              model: attnCard.modelData.choices || []

                              Rectangle {
                                id: choiceBtn
                                required property var modelData
                                height: Style.space(24)
                                width: choiceText.implicitWidth + Style.space(16)
                                radius: Style.space(4)
                                color: choiceBtn.modelData && choiceBtn.modelData.style === "urgent"
                                  ? Qt.rgba(Commons.Color.urgent.r, Commons.Color.urgent.g, Commons.Color.urgent.b, 0.25)
                                  : (choiceBtn.modelData && choiceBtn.modelData.style === "accent"
                                    ? Commons.Color.accent
                                    : Qt.rgba(Commons.Color.foreground.r, Commons.Color.foreground.g, Commons.Color.foreground.b, 0.15))
                                border.width: 1
                                border.color: choiceBtn.modelData && choiceBtn.modelData.style === "urgent"
                                  ? Commons.Color.urgent
                                  : (choiceBtn.modelData && choiceBtn.modelData.style === "accent" ? Commons.Color.accent : Qt.rgba(1, 1, 1, 0.1))

                                Text {
                                  id: choiceText
                                  anchors.centerIn: parent
                                  text: choiceBtn.modelData ? choiceBtn.modelData.label : ""
                                  color: choiceBtn.modelData && choiceBtn.modelData.style === "accent"
                                    ? Commons.Color.background
                                    : (choiceBtn.modelData && choiceBtn.modelData.style === "urgent" ? Commons.Color.urgent : Commons.Color.foreground)
                                  font.family: root.bar ? root.bar.fontFamily : Style.font.family
                                  font.pixelSize: Style.font.caption
                                  font.bold: true
                                }

                                MouseArea {
                                  anchors.fill: parent
                                  cursorShape: Qt.PointingHandCursor
                                  onClicked: {
                                    if (attnCard.modelData.kind === "answer") {
                                      root.answerSubject(
                                        subjectCard.modelData.id,
                                        attnCard.modelData.id,
                                        attnCard.modelData.turnId || "",
                                        choiceBtn.modelData.id,
                                        attnCard.modelData.questionId || ""
                                      )
                                    } else {
                                      root.approveSubject(
                                        subjectCard.modelData.id,
                                        attnCard.modelData.id,
                                        attnCard.modelData.turnId || "",
                                        choiceBtn.modelData.id
                                      )
                                    }
                                  }
                                }
                              }
                            }
                          }

                          // Freeform Text Input (for user_input questions without choices)
                          Row {
                            visible: attnCard.modelData.kind === "answer" && (!attnCard.modelData.choices || attnCard.modelData.choices.length === 0)
                            width: parent.width
                            spacing: Style.space(6)

                            Rectangle {
                              width: parent.width - submitBtn.width - Style.space(6)
                              height: Style.space(26)
                              radius: Style.space(4)
                              color: Qt.rgba(Commons.Color.background.r, Commons.Color.background.g, Commons.Color.background.b, 0.6)
                              border.width: 1
                              border.color: Qt.rgba(Commons.Color.foreground.r, Commons.Color.foreground.g, Commons.Color.foreground.b, 0.2)

                              TextInput {
                                id: answerInput
                                anchors.fill: parent
                                anchors.margins: Style.space(4)
                                verticalAlignment: TextInput.AlignVCenter
                                color: Commons.Color.foreground
                                font.family: root.bar ? root.bar.fontFamily : Style.font.family
                                font.pixelSize: Style.font.caption
                                clip: true
                                focus: false
                                onAccepted: {
                                  if (text.trim() !== "") {
                                    root.answerSubject(
                                      subjectCard.modelData.id,
                                      attnCard.modelData.id,
                                      attnCard.modelData.turnId || "",
                                      text.trim(),
                                      attnCard.modelData.questionId || ""
                                    )
                                    text = ""
                                  }
                                }
                              }
                            }

                            Rectangle {
                              id: submitBtn
                              height: Style.space(26)
                              width: submitText.implicitWidth + Style.space(12)
                              radius: Style.space(4)
                              color: Commons.Color.accent

                              Text {
                                id: submitText
                                anchors.centerIn: parent
                                text: "Submit"
                                color: Commons.Color.background
                                font.family: root.bar ? root.bar.fontFamily : Style.font.family
                                font.pixelSize: Style.font.caption
                                font.bold: true
                              }

                              MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                  if (answerInput.text.trim() !== "") {
                                    root.answerSubject(
                                      subjectCard.modelData.id,
                                      attnCard.modelData.id,
                                      attnCard.modelData.turnId || "",
                                      answerInput.text.trim(),
                                      attnCard.modelData.questionId || ""
                                    )
                                    answerInput.text = ""
                                  }
                                }
                              }
                            }
                          }
                        }
                      }
                    }
                  }

                  // Quick Reply / Active Turn Steering
                  Row {
                    visible: subjectCard.modelData.capabilities !== undefined && subjectCard.modelData.capabilities.indexOf("prompt") !== -1
                    width: parent.width
                    spacing: Style.space(6)

                    Rectangle {
                      width: parent.width - sendBtn.width - Style.space(6)
                      height: Style.space(26)
                      radius: Style.space(4)
                      color: Qt.rgba(Commons.Color.background.r, Commons.Color.background.g, Commons.Color.background.b, 0.4)
                      border.width: 1
                      border.color: Qt.rgba(Commons.Color.foreground.r, Commons.Color.foreground.g, Commons.Color.foreground.b, 0.15)

                      TextInput {
                        id: replyInput
                        anchors.fill: parent
                        anchors.margins: Style.space(4)
                        verticalAlignment: TextInput.AlignVCenter
                        color: Commons.Color.foreground
                        font.family: root.bar ? root.bar.fontFamily : Style.font.family
                        font.pixelSize: Style.font.caption
                        clip: true
                        onAccepted: {
                          if (text.trim() !== "") {
                            root.replySubject(subjectCard.modelData.id, text.trim())
                            text = ""
                          }
                        }
                      }
                    }

                    Rectangle {
                      id: sendBtn
                      height: Style.space(26)
                      width: sendText.implicitWidth + Style.space(12)
                      radius: Style.space(4)
                      color: Qt.rgba(Commons.Color.accent.r, Commons.Color.accent.g, Commons.Color.accent.b, 0.25)
                      border.width: 1
                      border.color: Commons.Color.accent

                      Text {
                        id: sendText
                        anchors.centerIn: parent
                        text: subjectCard.modelData.execution === "running" ? "Steer" : "Reply"
                        color: Commons.Color.accent
                        font.family: root.bar ? root.bar.fontFamily : Style.font.family
                        font.pixelSize: Style.font.caption
                        font.bold: true
                      }

                      MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                          if (replyInput.text.trim() !== "") {
                            root.replySubject(subjectCard.modelData.id, replyInput.text.trim())
                            replyInput.text = ""
                          }
                        }
                      }
                    }
                  }
                }
              }
            }
          }
        }
      }
    }
  }
}
