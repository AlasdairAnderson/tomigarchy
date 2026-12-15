import QtQuick
import qs.Commons as Commons

Column {
  id: root
  spacing: Commons.Style.space(8)
  property var draft: null
  property bool confirming: false

  function edit(entry) {
    draft = Object.assign({}, entry)
    nameInput.text = entry.name
    confirming = false
    registry.error = ""
    if (!entry.available) registry.choose(true)
  }

  component Label: Text {
    color: Commons.Color.foreground
    font.family: Commons.Style.font.family
    font.pixelSize: Commons.Style.font.caption
    textFormat: Text.PlainText
    elide: Text.ElideRight
  }

  WorkspaceRegistry {
    id: registry
    onSaved: root.draft = null
    onPreviewed: entry => root.draft = Object.assign({}, root.draft, entry)
  }

  Row {
    width: parent.width
    spacing: Commons.Style.space(6)
    CompanionButton {
      id: back
      visible: !!root.draft
      text: "Back"
      enabled: !registry.busy
      onClicked: {
        root.draft = null
        registry.error = ""
      }
    }
    Label {
      width: parent.width - action.width - parent.spacing - (back.visible ? back.width + parent.spacing : 0)
      height: action.height
      verticalAlignment: Text.AlignVCenter
      text: root.draft ? "Edit workspace" : "Workspaces"
      font.bold: true
    }
    CompanionButton {
      id: action
      variant: "accent"
      text: root.draft ? "Save" : "Add Workspace"
      enabled: !registry.busy && (!root.draft || (nameInput.text.trim() !== "" && root.draft.available))
      onClicked: {
        if (root.draft)
          registry.request("save", Object.assign({}, root.draft, {name: nameInput.text}))
        else registry.choose(false)
      }
    }
  }

  Label {
    visible: registry.error !== ""
    width: parent.width
    text: registry.error
    color: Commons.Color.urgent
    wrapMode: Text.Wrap
  }

  Repeater {
    model: root.draft ? [] : registry.entries
    delegate: Row {
      required property var modelData
      width: root.width
      spacing: Commons.Style.space(8)
      WorkspaceIcon { id: badge; entry: modelData; anchors.verticalCenter: parent.verticalCenter }
      Column {
        width: parent.width - badge.width - editButton.width - parent.spacing * 2
        Label { width: parent.width; text: modelData.name; font.bold: true }
        Label {
          width: parent.width
          text: (modelData.available ? "" : "Unavailable · ") + modelData.path
          color: modelData.available ? Commons.Util.alpha(Commons.Color.foreground, 0.8) : Commons.Color.urgent
          elide: Text.ElideMiddle
        }
      }
      CompanionButton {
        id: editButton
        text: modelData.available ? "Edit" : "Change folder"
        onClicked: root.edit(modelData)
      }
    }
  }

  Column {
    visible: !!root.draft
    width: parent.width
    spacing: root.spacing
    Label { text: "Display name" }
    Row {
      width: parent.width
      spacing: root.spacing
      WorkspaceIcon { id: preview; entry: root.draft || ({}) }
      CompanionTextInput {
        id: nameInput
        width: parent.width - preview.width - parent.spacing
        placeholder: "Display name"
      }
    }
    Row {
      width: parent.width
      spacing: root.spacing
      Label {
        width: parent.width - change.width - parent.spacing
        text: root.draft ? root.draft.path : ""
        wrapMode: Text.WrapAnywhere
        color: root.draft && !root.draft.available ? Commons.Color.urgent : Commons.Util.alpha(Commons.Color.foreground, 0.8)
      }
      CompanionButton {
        id: change
        text: "Change folder"
        enabled: !registry.busy
        onClicked: registry.choose(true)
      }
    }
    Label { text: "Folder changes apply to new sessions only."; width: parent.width; wrapMode: Text.Wrap }
    Label { text: "Icon" }
    Flow {
      width: parent.width
      spacing: root.spacing
      Repeater {
        model: ["", "", "★", "◆", "⚡", "♥"]
        CompanionButton {
          required property string modelData
          text: modelData || "Auto"
          active: !!root.draft && root.draft.icon === modelData
          onClicked: root.draft = Object.assign({}, root.draft, {icon: modelData})
        }
      }
    }
    Label { text: "Colour"; visible: !!(root.draft && root.draft.icon) }
    Flow {
      visible: !!(root.draft && root.draft.icon)
      width: parent.width
      spacing: root.spacing
      Repeater {
        model: ["accent", "gold", "coral", "skyblue", "plum", "mediumseagreen"]
        CompanionButton {
          required property string modelData
          active: !!root.draft && root.draft.colour === modelData
          width: Commons.Style.space(30)
          Rectangle {
            anchors.centerIn: parent
            width: Commons.Style.space(14)
            height: width
            radius: width / 2
            color: modelData === "accent" ? Commons.Color.accent : modelData
          }
          onClicked: root.draft = Object.assign({}, root.draft, {colour: modelData})
        }
      }
    }
    Label {
      visible: root.confirming
      width: parent.width
      wrapMode: Text.Wrap
      text: "Remove this workspace? Files and session history will be kept."
    }
    Row {
      spacing: root.spacing
      CompanionButton {
        text: root.confirming ? "Confirm removal" : "Remove workspace"
        variant: "urgent"
        enabled: !registry.busy
        onClicked: {
          if (root.confirming) registry.request("remove", {id: root.draft.id})
          else root.confirming = true
        }
      }
      CompanionButton { visible: root.confirming; text: "Cancel"; onClicked: root.confirming = false }
    }
  }
}
