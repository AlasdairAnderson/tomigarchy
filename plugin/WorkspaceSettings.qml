import QtQuick
import QtQuick.Dialogs
import Quickshell
import qs.Commons as Commons

Column {
  id: root
  property var controller: null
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
    colour: colours[colourIndex] || draft?.colour || "accent"
  })

  function displayPath(path) {
    var home = Quickshell.env("HOME")
    return home && path.startsWith(home + "/") ? "~" + path.slice(home.length) : path
  }

  function edit(entry) {
    draft = entry;
    nameField.text = entry.name;
    iconFile = entry.iconFile || ""
    iconMode = iconFile ? WorkspaceSettings.File : entry.icon ? WorkspaceSettings.Custom : WorkspaceSettings.Auto
    iconIndex = entry.icon ? icons.indexOf(entry.icon) : 0;
    colourIndex = colours.indexOf(entry.colour);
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
    onSaved: root.draft = null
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
