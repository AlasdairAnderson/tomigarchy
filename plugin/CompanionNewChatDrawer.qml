import QtQuick
import qs.Commons as Commons
import "AvatarLoader.js" as Helpers
import "ProviderHelpers.js" as ProviderHelpers

Rectangle {
  id: root
  readonly property bool pickerOpen: workspaces.pickerOpen
  objectName: "newChatDrawer"

  property var controller: null
  property var providersList: []
  readonly property var enabledProviders: providersList.filter(ProviderHelpers.isEnabled)
  readonly property bool selectionDisabled: ProviderHelpers.isInstanceDisabled(providersList, selectedLaunchInstanceId)
  property string uiFont: Commons.Style.font.family
  property bool open: false

  property string newChatMode: "same-as-last"
  property var legacyWorkspace: null
  property string selectedWorkspaceId: ""
  property var pendingLaunch: null
  property string selectedLaunchInstanceId: ""
  property bool _userEditedLaunchFields: false
  property bool launchingNewChat: false
  property string launchError: ""
  property string unavailableWorkspaceId: ""
  readonly property string newChatError: launchError || (unavailableWorkspaceId
    ? "Workspace unavailable. Change folder in Settings." : "")

  function clearLaunchError() {
    launchError = ""
    unavailableWorkspaceId = ""
  }

  readonly property var lastLaunchConfig: root.controller && root.controller.lastLaunchConfig
    ? root.controller.lastLaunchConfig
    : null
  readonly property string lastLaunchSummary: Helpers.formatLaunchSummary(root.lastLaunchConfig)

  signal closeDrawerRequested()

  readonly property bool primaryInputFocused: Boolean(newChatPromptInput && newChatPromptInput.inputFocused)

  function focusPrimaryInput() {
    if (!newChatPromptInput) return false
    newChatPromptInput.focusInput()
    return true
  }

  visible: root.open
  implicitHeight: visible ? (newThreadCol.implicitHeight + Commons.Style.space(16)) : 0
  radius: Commons.Style.cornerRadius > 0 ? Commons.Style.cornerRadius : Commons.Style.space(6)
  color: Commons.Util.alpha(Commons.Color.foreground, 0.04)
  border.width: 1
  border.color: Commons.Util.alpha(Commons.Color.foreground, 0.08)

  // Read the config directly. Its change signal can precede dependent bindings.
  function lastWorkspaceId() {
    var cfg = root.lastLaunchConfig
    if (!cfg || !cfg.cwd) return ""
    if (cfg.workspaceId) return cfg.workspaceId
    // Older launches only recorded a path. Keep the first matching ID across edits.
    if (root.legacyWorkspace?.path !== cfg.cwd)
      root.legacyWorkspace = workspaces.entries.find(entry => entry.path === cfg.cwd) || null
    return root.legacyWorkspace?.id || ""
  }

  function syncWorkspaceSelection() {
    if (!root.selectedWorkspaceId && workspaceInput.text === root.lastLaunchConfig?.cwd)
      root.selectedWorkspaceId = root.lastWorkspaceId()
    var current = workspaces.entries.find(entry => entry.id === root.selectedWorkspaceId)
    if (current) {
      workspaceInput.text = current.path
      if (current.available && current.id === root.unavailableWorkspaceId)
        root.unavailableWorkspaceId = ""
    }
  }

  function workspaceEdited(id) {
    root.pendingLaunch = null
    root.selectedWorkspaceId = id
    root._userEditedLaunchFields = true
    root.clearLaunchError()
  }

  function prefillWorkspace() {
    if (!workspaceInput) return
    workspaceInput.text = root.lastLaunchConfig?.cwd || ""
    root.selectedWorkspaceId = root.lastWorkspaceId()
    root.syncWorkspaceSelection()
  }

  function syncLaunchFieldsFromLast() {
    if (root._userEditedLaunchFields) return
    root.prefillWorkspace()
    var cfg = root.lastLaunchConfig
    if (modelInput) {
      modelInput.text = (cfg && cfg.model) ? cfg.model : ""
    }
    if (thinkingInput) thinkingInput.text = (cfg && cfg.thinking) ? cfg.thinking : ""
    root.selectedLaunchInstanceId = (cfg && cfg.providerInstanceId) ? cfg.providerInstanceId : ""
  }

  onLastLaunchConfigChanged: syncLaunchFieldsFromLast()

  onNewChatModeChanged: {
    root.clearLaunchError()
  }

  onOpenChanged: {
    if (root.open) {
      root.newChatMode = "same-as-last"
      root._userEditedLaunchFields = false
      root.launchingNewChat = false
      root.clearLaunchError()
      syncLaunchFieldsFromLast()
      if (root.controller && typeof root.controller.loadNewChatContext === "function") {
        root.controller.loadNewChatContext("")
      }
    }
  }

  function submitNewChat() {
    if (root.launchingNewChat) return
    var promptText = newChatPromptInput ? newChatPromptInput.text.trim() : ""
    root.clearLaunchError()

    var blank = root.newChatMode === "blank"
    if (blank && promptText === "") {
      root.launchError = "Enter a prompt to start a blank session."
      return
    }
    if (root.selectionDisabled) {
      root.launchError = "Choose an enabled provider."
      return
    }
    var payload = {
      mode: root.newChatMode,
      providerInstanceId: root.selectedLaunchInstanceId.trim(),
      model: modelInput.text.trim(),
      thinking: thinkingInput.text.trim(),
      prompt: promptText
    }

    var ws = blank ? "" : workspaceInput.text
    if (!blank) {
      if (!ws) ws = root.lastLaunchConfig?.cwd || ""
      if (workspaces.busy || !workspaces.loaded) {
        root.launchError = workspaces.error || "Loading workspaces…"
        return
      }
      var workspaceId = root.selectedWorkspaceId || (!workspaceInput.text && root.lastWorkspaceId())
          || workspaces.entries.find(entry => entry.path === ws)?.id
      if (workspaceId) {
        // Read again even if the drawer stayed open while the folder moved.
        root.pendingLaunch = {id: workspaceId, payload: payload}
        workspaces.request("list")
        return
      }
      if (ws === "") {
        root.launchError = "Enter a workspace directory or switch to Blank."
        return
      }
    }
    root.launch(payload, ws)
  }

  function launch(payload, ws) {
    // Downstream CLI parsing trims paths. Never redirect to a different sibling.
    if (ws !== ws.trim()) {
      root.launchError = "Workspace paths cannot start or end with whitespace."
      return
    }
    payload.workspace = ws
    if (root.controller && typeof root.controller.startNewChat === "function") {
      root.launchingNewChat = true
      root.controller.startNewChat(payload, function(ok, errMsg) {
        root.launchingNewChat = false
        if (ok) {
          root.clearLaunchError()
          if (newChatPromptInput.text.trim() !== payload.prompt) return
          newChatPromptInput.clear()
          root.closeDrawerRequested()
        } else {
          root.launchError = errMsg || "Could not start session."
        }
      })
    }
  }

  component SelectablePill: CompanionButton {
    id: pill
    property bool selected: false
    property string labelText: ""

    text: pill.labelText
    variant: "subtle"
    active: pill.selected
    bold: pill.selected
    compact: true
    horizontalPadding: Commons.Style.space(10)
    buttonRadius: Commons.Style.space(4)
    uiFont: root.uiFont
  }

  Column {
    id: newThreadCol
    anchors.left: parent.left
    anchors.right: parent.right
    anchors.top: parent.top
    anchors.margins: Commons.Style.space(8)
    spacing: Commons.Style.space(8)

    // Mode selector: Same as last (preselected) vs Blank (scratch workspace)
    Row {
      id: newChatModeRow
      width: parent.width
      spacing: Commons.Style.space(6)

      Repeater {
        model: [
          { id: "same-as-last", label: "Same as last", objName: "newChatModeSameAsLast" },
          { id: "blank", label: "Blank", objName: "newChatModeBlank" }
        ]

        SelectablePill {
          required property var modelData
          objectName: modelData.objName
          mouseAreaObjectName: modelData.objName + "MouseArea"
          height: Commons.Style.space(24)
          width: Math.floor((newChatModeRow.width - Commons.Style.space(6)) / 2)
          selected: root.newChatMode === modelData.id
          labelText: modelData.label
          onClicked: root.newChatMode = modelData.id
        }
      }
    }

    // Both modes share account, model and thinking controls.
    Column {
      width: parent.width
      spacing: Commons.Style.space(6)

      Text {
        visible: root.newChatMode === "same-as-last"
        objectName: "lastLaunchSummaryText"
        width: parent.width
        text: root.lastLaunchSummary !== ""
          ? ("Last: " + root.lastLaunchSummary)
          : "No previous launch yet — set a workspace or choose Blank."
        color: Commons.Color.muted
        font.family: root.uiFont
        font.pixelSize: Commons.Style.font.caption
        elide: Text.ElideRight
      }

      WorkspaceRegistry {
        visible: workspaceInput.visible
        id: workspaces
        onSelected: entry => {
          root.workspaceEdited(entry.id)
          workspaceInput.text = entry.path
        }
        onVisibleChanged: if (!visible) root.pendingLaunch = null
        onEntriesChanged: root.syncWorkspaceSelection()
        onLoadedChanged: {
          var pending = root.pendingLaunch
          if (!loaded || !pending) return
          var current = entries.find(entry => entry.id === pending.id)
          root.pendingLaunch = null
          if (!current || !current.available) {
            root.unavailableWorkspaceId = pending.id
            return
          }
          pending.payload.workspaceId = current.id
          root.launch(pending.payload, current.path)
        }
        onErrorChanged: {
          if (error) {
            root.pendingLaunch = null
            root.launchError = error
          }
        }
      }

      Flow {
        objectName: "newChatWorkspaceChoices"
        visible: workspaceInput.visible
        width: parent.width
        spacing: Commons.Style.space(4)
        CompanionButton {
          text: "Add Workspace"
          enabled: !workspaces.busy
          onClicked: workspaces.choose(false)
        }
        Repeater {
          model: workspaces.entries
          CompanionButton {
            required property var modelData
            text: modelData.name + (modelData.available ? "" : " · Unavailable")
            width: Math.min(implicitWidth, parent.width)
            elideMode: Text.ElideRight
            enabled: modelData.available
            active: workspaceInput.text === modelData.path
            onClicked: workspaces.selected(modelData)
          }
        }
      }

      CompanionTextInput {
        visible: root.newChatMode === "same-as-last"
        id: workspaceInput
        objectName: "newChatWorkspaceInput"
        width: parent.width
        uiFont: root.uiFont
        placeholder: "Workspace directory (e.g. ~/projects/my-app)"
        onTextEdited: root.workspaceEdited("")
        onSubmitted: root.submitNewChat()
      }

      // Optional inline provider instance pills
      Flow {
        visible: root.enabledProviders.length > 0
        width: parent.width
        spacing: Commons.Style.space(4)

        Repeater {
          model: root.enabledProviders

          SelectablePill {
            required property var modelData
            readonly property string instId: modelData.instanceId || modelData.providerId || ""
            height: Commons.Style.space(20)
            width: implicitWidth
            selected: root.selectedLaunchInstanceId === instId
            labelText: modelData.label || ProviderHelpers.formatProviderBadge(modelData.providerId, modelData.instanceId)
            mouseAreaObjectName: "launchProviderChip_" + instId
            onClicked: {
              var prevInst = root.selectedLaunchInstanceId
              root._userEditedLaunchFields = true
              if (prevInst !== instId) thinkingInput.text = ""
              root.selectedLaunchInstanceId = instId
              if (prevInst !== instId && root.lastLaunchConfig && modelInput && modelInput.text === root.lastLaunchConfig.model) {
                modelInput.text = ""
              }
            }
          }
        }
      }

      CompanionTextInput {
        id: modelInput
        objectName: "newChatModelInput"
        width: parent.width
        uiFont: root.uiFont
        placeholder: "Model (optional, defaults to last or provider default)"
        onTextEdited: root._userEditedLaunchFields = true
        onSubmitted: root.submitNewChat()
      }

      CompanionTextInput {
        id: thinkingInput
        objectName: "newChatThinkingInput"
        width: parent.width
        uiFont: root.uiFont
        placeholder: "Thinking level (optional)"
        onTextEdited: root._userEditedLaunchFields = true
        onSubmitted: root.submitNewChat()
      }
    }

    Text {
      id: blankModeHint
      objectName: "blankModeHintText"
      visible: root.newChatMode === "blank"
      width: parent.width
      wrapMode: Text.WordWrap
      text: "Each blank session gets its own folder."
      color: Commons.Color.muted
      font.family: root.uiFont
      font.pixelSize: Commons.Style.font.caption
    }

    // Prompt input + Launch CTA
    Row {
      width: parent.width
      spacing: Commons.Style.space(6)

      CompanionTextInput {
        id: newChatPromptInput
        objectName: "newChatPromptInput"
        width: parent.width - launchBtn.width - Commons.Style.space(6)
        uiFont: root.uiFont
        placeholder: root.newChatMode === "blank" ? "Ask anything (required)..." : "Prompt (optional)"
        onTextEdited: {
          root.pendingLaunch = null
          root.clearLaunchError()
        }
        onSubmitted: root.submitNewChat()
      }

      CompanionButton {
        id: launchBtn
        objectName: "newChatLaunchButton"
        mouseAreaObjectName: "newChatLaunchMouseArea"
        readonly property bool blankPromptEmpty: root.newChatMode === "blank" && newChatPromptInput.text.trim() === ""
        text: "Launch"
        busy: root.launchingNewChat
        busyText: "Launching..."
        variant: "accent"
        compact: true
        buttonHeight: Commons.Style.space(26)
        horizontalPadding: Commons.Style.space(16)
        buttonRadius: Commons.Style.space(4)
        opacity: (blankPromptEmpty || root.launchingNewChat) ? 0.5 : 1.0
        uiFont: root.uiFont
        onClicked: root.submitNewChat()
      }
    }

    Text {
      objectName: "newChatErrorText"
      visible: root.newChatError !== ""
      width: parent.width
      wrapMode: Text.WordWrap
      text: root.newChatError
      color: Commons.Color.urgent
      font.family: root.uiFont
      font.pixelSize: Commons.Style.font.caption
    }
  }
}
