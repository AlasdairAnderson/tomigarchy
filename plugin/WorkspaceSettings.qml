import QtQuick
import QtQuick.Dialogs
import Quickshell
import qs.Commons as Commons
import "AvatarLoader.js" as Helpers
import "ProviderHelpers.js" as ProviderHelpers

Column {
  id: root
  property var controller: null
  property var providersList: []
  readonly property var globalModelPreferences: root.controller && root.controller.globalModelPreferences
    ? root.controller.globalModelPreferences
    : ({ favouriteModels: [], defaultThinkingByModel: ({}) })
  readonly property bool pickerOpen: registry.pickerOpen || iconPicker.visible
  property var draft: null
  readonly property bool editing: !!draft
  property bool expanded: true
  enum IconMode { Auto, Custom, File }
  property int iconMode: WorkspaceSettings.Auto
  property string iconFile: ""
  readonly property bool custom: iconMode === WorkspaceSettings.Custom
  property bool removing: false
  property int iconIndex: 0
  property int colourIndex: 0
  property bool overrideFavourites: false
  property var draftFavourites: []
  property string draftThinkingOverride: ""
  property string openMenu: ""
  readonly property var availableModelOptions: ProviderHelpers.availableModelOptionsAcrossProviders(root.providersList)
  readonly property var availableThinkingLevels: ProviderHelpers.availableThinkingLevelsAcrossProviders(
    root.providersList,
    root.draftThinkingOverride
  )
  readonly property string uiFont: Commons.Style.font.family
  // The shell exposes yellow and red directly, but green and violet only in its theme file.
  readonly property var colours: {
    var theme = Commons.Color.colorsFile.text()
    var green = theme.match(/^\s*(?:green|color2)\s*=\s*["']?(#[0-9a-f]{6})/im)
    var violet = theme.match(/^\s*(?:bright_magenta|color13)\s*=\s*["']?(#[0-9a-f]{6})/im)
    return ["accent", green ? green[1] : "mediumseagreen", Commons.Color.warning.toString(),
            violet ? violet[1] : "plum", Commons.Color.urgent.toString(), "foreground"]
  }

  readonly property var editedEntry: Object.assign({}, draft || {}, {
    name: nameField.text,
    iconFile: iconMode === WorkspaceSettings.File ? iconFile : "",
    icon: custom ? (icons[iconIndex] || draft?.icon || icons[0]) : "",
    colour: colours[colourIndex] || draft?.colour || "accent",
    favouriteModelsOverride: root.overrideFavourites ? root.draftFavourites : null,
    thinkingLevelOverride: root.draftThinkingOverride
  })

  function displayPath(path) {
    var home = Quickshell.env("HOME")
    return home && path.startsWith(home + "/") ? "~" + path.slice(home.length) : path
  }

  function favouriteChipLabel(fav) {
    if (!fav) return ""
    var inst = String(fav.instanceId || "").trim()
    var slug = String(fav.model || "").trim()
    var matched = null
    var sameLabelCount = 0
    for (var i = 0; i < root.availableModelOptions.length; i++) {
      var opt = root.availableModelOptions[i]
      if (opt && opt.instanceId === inst && opt.slug === slug) {
        matched = opt
        break
      }
    }
    var baseLabel = matched ? matched.label : ProviderHelpers.formatShortModelName(slug, "")
    if (matched) {
      for (var j = 0; j < root.availableModelOptions.length; j++) {
        var other = root.availableModelOptions[j]
        if (other && other.label === baseLabel && other.instanceId !== inst) {
          sameLabelCount += 1
          break
        }
      }
    }
    if (matched && sameLabelCount > 0 && matched.providerLabel) {
      return baseLabel + " (" + matched.providerLabel + ")"
    }
    return baseLabel || slug
  }

  function thinkingLevelDisplayLabel(levelId) {
    var clean = String(levelId || "").trim()
    if (!clean) return "Use global"
    return ProviderHelpers.formatThinkingLabel(clean, root.availableThinkingLevels)
  }

  function toggleDraftFavourite(instanceId, modelSlug) {
    root.draftFavourites = Helpers.withToggledFavouriteModel(root.draftFavourites, instanceId, modelSlug)
  }

  function toggleMenu(name) {
    root.openMenu = root.openMenu === name ? "" : name
  }

  function edit(entry) {
    draft = entry;
    nameField.text = entry.name;
    iconFile = entry.iconFile || ""
    iconMode = iconFile ? WorkspaceSettings.File : entry.icon ? WorkspaceSettings.Custom : WorkspaceSettings.Auto
    iconIndex = entry.icon ? icons.indexOf(entry.icon) : 0;
    colourIndex = colours.indexOf(entry.colour);
    overrideFavourites = ProviderHelpers.hasWorkspaceFavouriteOverride(entry)
    draftFavourites = overrideFavourites ? Helpers.normalizeFavouriteModels(entry.favouriteModelsOverride) : []
    draftThinkingOverride = ProviderHelpers.workspaceThinkingOverride(entry)
    openMenu = ""
    removing = false;
    registry.error = "";
  }
  FileDialog {
    id: iconPicker
    currentFolder: registry.homeFolder
    title: "Choose workspace icon"
    fileMode: FileDialog.OpenFile
    nameFilters: ["Images (*.png *.jpg *.jpeg *.webp *.svg *.ico)", "All files (*)"]
    onAccepted: {
      var url = String(selectedFile)
      if (!url.startsWith("file:///")) {
        registry.error = "Choose a local image."
        return
      }
      registry.error = ""
      root.iconFile = url
      root.iconMode = WorkspaceSettings.File
    }
  }

  function applyPendingWorkspaceEdit() {
    if (!root.visible || !registry.loaded) return
    var targetId = root.controller && typeof root.controller.pendingWorkspaceEditId === "string"
      ? root.controller.pendingWorkspaceEditId.trim()
      : ""
    if (!targetId) return
    if (typeof root.controller.clearPendingWorkspaceEdit === "function") {
      root.controller.clearPendingWorkspaceEdit()
    }
    root.expanded = true
    if (!Array.isArray(registry.entries)) return
    for (var i = 0; i < registry.entries.length; i++) {
      var entry = registry.entries[i]
      if (entry && entry.id === targetId) {
        root.edit(entry)
        return
      }
    }
  }

  onVisibleChanged: if (root.visible) root.applyPendingWorkspaceEdit()

  Connections {
    target: root.controller
    ignoreUnknownSignals: true
    function onPendingWorkspaceEditIdChanged() { root.applyPendingWorkspaceEdit() }
  }

  WorkspaceRegistry {
    id: registry
    onLoadedChanged: if (loaded) root.applyPendingWorkspaceEdit()
    onSelected: root.expanded = true
    onSaved: {
      root.draft = null
      if (root.controller && typeof root.controller.notifyWorkspacesChanged === "function") {
        root.controller.notifyWorkspacesChanged()
      }
    }
    onPreviewed: entry => root.draft = Object.assign({}, root.draft, entry)
  }
  readonly property var icons: ["\uf07b", "\uf1b2", "\uf121", "\uf0ac", "\uf005", "\uf135"]
  spacing: 10
  component Label: Text {
    textFormat: Text.PlainText
    color: Commons.Color.foreground
    font.family: root.uiFont
    font.pixelSize: Commons.Style.font.bodySmall
  }
  component Hint: Label {
    color: Commons.Util.alpha(Commons.Color.foreground, .76)
    font.pixelSize: Commons.Style.font.caption
  }
  component WorkspaceDetails: Column {
    id: details
    required property var entry
    property bool showFullPath: false
    spacing: 2
    Label {
      width: parent.width
      text: details.entry.name
      font.bold: true
      elide: Text.ElideRight
    }
    Hint {
      width: parent.width
      text: details.entry.path
        ? (details.entry.available ? "" : "Unavailable · ") + (details.showFullPath ? details.entry.path : root.displayPath(details.entry.path))
        : ""
      wrapMode: details.showFullPath ? Text.WrapAnywhere : Text.NoWrap
      elide: details.showFullPath ? Text.ElideNone : Text.ElideMiddle
    }
  }
  component ActionButton: CompanionButton {
    disabled: registry.busy
    compact: true
    horizontalPadding: 14
    buttonHeight: 24
  }
  component MenuPopup: Rectangle {
    width: parent.width
    radius: 6
    color: Commons.Color.popups ? Commons.Color.popups.background : Commons.Color.background
    border.width: 1
    border.color: Commons.Color.popups ? Commons.Color.popups.border : Commons.Util.alpha(Commons.Color.foreground, .18)
  }
  Hint {
    visible: !!registry.error
    text: registry.error
    width: parent.width
    wrapMode: Text.Wrap
    color: Commons.Color.urgent
  }
  Column {
    width: parent.width
    spacing: 8
    visible: !root.editing
    Row {
      width: parent.width
      CompanionInteractiveSurface {
        width: parent.width - add.width
        height: 24
        color: Commons.Color.background
        onClicked: root.expanded = !root.expanded
        Label {
          text: (root.expanded ? "▾  " : "▸  ") + "WORKSPACES"
          color: root.expanded ? Commons.Color.accent : Commons.Color.muted
          anchors.verticalCenter: parent.verticalCenter
        }
      }
      ActionButton {
        id: add
        text: "+ Add Workspace"
        onClicked: registry.choose(false)
      }
    }
    Repeater {
      model: root.expanded ? registry.entries : []
      Rectangle {
        required property var modelData
        width: parent.width
        height: 52
        radius: 6
        color: Commons.Util.alpha(Commons.Color.foreground, .04)
        border.color: Commons.Util.alpha(Commons.Color.foreground, .1)
        WorkspaceIcon {
          entry: modelData
          x: 10
          anchors.verticalCenter: parent.verticalCenter
        }
        WorkspaceDetails {
          entry: modelData
          x: 44
          width: parent.width - 62 - editBtn.width
          anchors.verticalCenter: parent.verticalCenter
        }
        ActionButton {
          id: editBtn
          text: modelData.available ? "Edit" : "Change folder"
          anchors.right: parent.right
          anchors.rightMargin: 9
          anchors.verticalCenter: parent.verticalCenter
          onClicked: {
            root.edit(modelData);
            if (!modelData.available)
              registry.choose(true);
          }
        }
      }
    }
  }
  Column {
    visible: root.editing
    width: parent.width
    spacing: 9
    Row {
      width: parent.width
      ActionButton {
        id: back
        text: "← Back"
        onClicked: {
          registry.error = ""
          root.draft = null
        }
      }
      Item {
        width: parent.width - back.width - save.width
        height: 1
      }
      ActionButton {
        id: save
        text: "Save"
        variant: "accent"
        disabled: registry.busy || !root.draft?.available || !nameField.text.trim()
                  || (root.iconMode === WorkspaceSettings.File && !preview.imageReady && root.iconFile !== root.draft?.iconFile)
        onClicked: registry.request("save", root.editedEntry)
      }
    }
    Row {
      width: parent.width
      spacing: 10
      WorkspaceIcon {
        id: preview
        width: 26
        entry: root.editedEntry
        anchors.verticalCenter: parent.verticalCenter
      }
      WorkspaceDetails {
        showFullPath: true
        entry: root.editedEntry
        width: parent.width - 46 - changeFolder.width
      }
      ActionButton {
        id: changeFolder
        text: "Change folder"
        anchors.verticalCenter: parent.verticalCenter
        onClicked: registry.choose(true)
      }
    }
    Hint {
      text: "DISPLAY NAME"
      color: Commons.Color.accent
    }
    CompanionTextInput {
      id: nameField
      width: parent.width
    }
    Hint {
      text: "ICON"
      color: Commons.Color.accent
    }
    Row {
      spacing: 6
      ActionButton {
        text: "Auto"
        active: root.iconMode === WorkspaceSettings.Auto
        onClicked: root.iconMode = WorkspaceSettings.Auto
      }
      ActionButton {
        text: "Custom"
        active: root.custom
        onClicked: root.iconMode = WorkspaceSettings.Custom
      }
      ActionButton {
        id: chooseIcon
        text: root.iconMode === WorkspaceSettings.File ? "Change file…" : "Choose file…"
        active: root.iconMode === WorkspaceSettings.File
        onClicked: iconPicker.open()
      }
    }
    Hint {
      visible: root.iconMode !== WorkspaceSettings.Custom
      width: parent.width
      elide: Text.ElideMiddle
      color: root.iconMode === WorkspaceSettings.File && preview.imageFailed ? Commons.Color.urgent : Commons.Util.alpha(Commons.Color.foreground, .76)
      text: root.iconMode === WorkspaceSettings.File
        ? (preview.imageFailed ? "Cannot load image. Choose another file or Auto." : decodeURIComponent(root.iconFile.split("/").pop()))
        : preview.imageReady ? "Repository favicon detected" : "Folder icon"
    }
    Row {
      visible: root.custom
      spacing: 6
      Repeater {
        model: root.icons
        ActionButton {
          required property int index
          required property string modelData
          width: 33
          iconText: modelData
          iconPixelSize: 14
          active: root.iconIndex === index
          onClicked: root.iconIndex = index
        }
      }
    }
    Row {
      visible: root.custom
      spacing: 12
      Repeater {
        model: root.colours
        CompanionInteractiveSurface {
          required property int index
          required property string modelData
          width: 22
          height: 22
          radius: 11
          color: preview.resolveColour(modelData)
          Label {
            anchors.centerIn: parent
            text: "✓"
            visible: root.colourIndex === index
            color: Commons.Color.background
            font.bold: true
          }
          onClicked: root.colourIndex = index
        }
      }
    }
    Rectangle {
      width: parent.width
      height: 1
      color: Commons.Util.alpha(Commons.Color.foreground, .13)
    }
    Hint {
      text: "MODEL PREFERENCES"
      color: Commons.Color.accent
    }
    Item {
      width: parent.width
      height: Math.max(favouritesRowLabel.implicitHeight, favouritesModeBtn.height)
      Label {
        id: favouritesRowLabel
        text: "Favourites"
        anchors.left: parent.left
        anchors.verticalCenter: parent.verticalCenter
      }
      ActionButton {
        id: favouritesModeBtn
        objectName: "workspaceFavouritesModeBtn"
        mouseAreaObjectName: "workspaceFavouritesModeMouseArea"
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        text: (root.overrideFavourites ? "Workspace" : "Use global") + " ▾"
        active: root.overrideFavourites || root.openMenu === "favouritesMode"
        onClicked: root.toggleMenu("favouritesMode")
      }
    }
    MenuPopup {
      id: favouritesModeMenu
      objectName: "workspaceFavouritesModeMenu"
      visible: root.openMenu === "favouritesMode"
      implicitHeight: visible ? (favModeCol.implicitHeight + 8) : 0
      Column {
        id: favModeCol
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.margins: 4
        spacing: 2
        ActionButton {
          objectName: "workspaceFavouritesUseGlobalOpt"
          mouseAreaObjectName: "workspaceFavouritesUseGlobalMouseArea"
          width: parent.width
          text: "Use global"
          active: !root.overrideFavourites
          onClicked: {
            root.overrideFavourites = false
            root.openMenu = ""
          }
        }
        ActionButton {
          objectName: "workspaceFavouritesWorkspaceOpt"
          mouseAreaObjectName: "workspaceFavouritesWorkspaceMouseArea"
          width: parent.width
          text: "Workspace"
          active: root.overrideFavourites
          onClicked: {
            root.overrideFavourites = true
            root.openMenu = ""
          }
        }
      }
    }
    Flow {
      id: favouritesChipsFlow
      objectName: "workspaceFavouritesChipsFlow"
      visible: root.overrideFavourites
      width: parent.width
      spacing: 6
      Repeater {
        model: root.overrideFavourites ? root.draftFavourites : []
        ActionButton {
          required property int index
          required property var modelData
          objectName: "workspaceFavChip_" + index
          mouseAreaObjectName: "workspaceFavChipMouseArea_" + index
          text: "★ " + root.favouriteChipLabel(modelData)
          active: true
          horizontalPadding: 10
          onClicked: root.toggleDraftFavourite(modelData.instanceId, modelData.model)
        }
      }
      ActionButton {
        id: addFavouriteBtn
        objectName: "workspaceAddFavouriteBtn"
        mouseAreaObjectName: "workspaceAddFavouriteMouseArea"
        text: "+ Add"
        active: root.openMenu === "addFavourite"
        horizontalPadding: 10
        onClicked: root.toggleMenu("addFavourite")
      }
    }
    MenuPopup {
      id: addFavouriteMenu
      objectName: "workspaceAddFavouriteMenu"
      visible: root.overrideFavourites && root.openMenu === "addFavourite"
      readonly property real maxListHeight: 168
      implicitHeight: visible ? (Math.min(maxListHeight, addFavListCol.implicitHeight) + 8) : 0
      clip: true
      Flickable {
        anchors.fill: parent
        anchors.margins: 4
        contentWidth: width
        contentHeight: addFavListCol.implicitHeight
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        Column {
          id: addFavListCol
          width: parent.width
          spacing: 2
          Hint {
            visible: root.availableModelOptions.length === 0
            width: parent.width
            text: "No models available from enabled accounts."
            wrapMode: Text.WordWrap
          }
          Repeater {
            model: root.overrideFavourites && root.openMenu === "addFavourite" ? root.availableModelOptions : []
            ActionButton {
              required property var modelData
              readonly property bool isFav: ProviderHelpers.isFavouriteModel(root.draftFavourites, modelData.instanceId, modelData.slug)
              objectName: "workspaceAddFavOpt_" + modelData.instanceId + "_" + modelData.slug
              mouseAreaObjectName: "workspaceAddFavOptMouse_" + modelData.instanceId + "_" + modelData.slug
              width: parent.width
              active: isFav
              text: (isFav ? "★ " : "☆ ") + modelData.label + (modelData.providerLabel ? (" · " + modelData.providerLabel) : "")
              onClicked: root.toggleDraftFavourite(modelData.instanceId, modelData.slug)
            }
          }
        }
      }
    }
    Item {
      width: parent.width
      height: Math.max(thinkingRowLabel.implicitHeight, thinkingModeBtn.height)
      Label {
        id: thinkingRowLabel
        text: "Thinking level"
        anchors.left: parent.left
        anchors.verticalCenter: parent.verticalCenter
      }
      ActionButton {
        id: thinkingModeBtn
        objectName: "workspaceThinkingModeBtn"
        mouseAreaObjectName: "workspaceThinkingModeMouseArea"
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        text: root.thinkingLevelDisplayLabel(root.draftThinkingOverride) + " ▾"
        active: root.draftThinkingOverride !== "" || root.openMenu === "thinking"
        onClicked: root.toggleMenu("thinking")
      }
    }
    MenuPopup {
      id: thinkingMenu
      objectName: "workspaceThinkingMenu"
      visible: root.openMenu === "thinking"
      implicitHeight: visible ? (thinkingCol.implicitHeight + 8) : 0
      Column {
        id: thinkingCol
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.margins: 4
        spacing: 2
        ActionButton {
          objectName: "workspaceThinkingOpt_global"
          mouseAreaObjectName: "workspaceThinkingOptMouse_global"
          width: parent.width
          text: "Use global"
          active: root.draftThinkingOverride === ""
          onClicked: {
            root.draftThinkingOverride = ""
            root.openMenu = ""
          }
        }
        Repeater {
          model: root.openMenu === "thinking" ? root.availableThinkingLevels : []
          ActionButton {
            required property var modelData
            objectName: "workspaceThinkingOpt_" + modelData.id
            mouseAreaObjectName: "workspaceThinkingOptMouse_" + modelData.id
            width: parent.width
            text: modelData.label
            active: root.draftThinkingOverride === modelData.id
            onClicked: {
              root.draftThinkingOverride = modelData.id
              root.openMenu = ""
            }
          }
        }
      }
    }
    Rectangle {
      width: parent.width
      height: 1
      color: Commons.Util.alpha(Commons.Color.foreground, .13)
    }
    ActionButton {
      id: remove
      text: "Remove workspace"
      visible: !root.removing
      onClicked: root.removing = true
    }
    Rectangle {
      visible: root.removing
      width: parent.width
      height: 83
      radius: 6
      color: Commons.Util.alpha(Commons.Color.urgent, .06)
      Column {
        x: 9
        y: 7
        spacing: 4
        Label {
          text: "Remove " + (root.draft?.name || "") + " from Workspaces?"
          width: root.width - 18
          elide: Text.ElideRight
          font.bold: true
        }
        Hint {
          text: "Files and existing sessions will stay in place."
        }
        Row {
          spacing: 6
          ActionButton {
            text: "Cancel"
            onClicked: root.removing = false
          }
          ActionButton {
            text: "Remove"
            variant: "urgent"
            onClicked: registry.request("remove", {
              id: root.draft.id
            })
          }
        }
      }
    }
  }
}
