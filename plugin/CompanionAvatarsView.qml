import QtQuick
import QtQuick.Controls
import qs.Commons as Commons

Item {
  id: root

  property var controller: null
  property var availablePacks: []
  property string selectedAvatarId: ""
  property var activeAvatarManifest: null
  property string companionState: "idle"
  property string uiFont: Commons.Style.font.family

  implicitHeight: avatarsCol.implicitHeight

  Column {
    id: avatarsCol
    width: parent.width
    spacing: Commons.Style.space(12)

    // ---------------------------------- Active Avatar Preview Card
    Rectangle {
      width: parent.width
      implicitHeight: previewRow.implicitHeight + Commons.Style.space(16)
      radius: Commons.Style.cornerRadius > 0 ? Commons.Style.cornerRadius : Commons.Style.space(6)
      color: Commons.Util.alpha(Commons.Color.foreground, 0.04)
      border.width: 1
      border.color: Commons.Util.alpha(Commons.Color.foreground, 0.1)

      Row {
        id: previewRow
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.margins: Commons.Style.space(8)
        spacing: Commons.Style.space(12)

        CompanionAvatar {
          id: previewAvatar
          anchors.verticalCenter: parent.verticalCenter
          manifest: root.activeAvatarManifest
          stateName: root.companionState
          activityHint: root.controller ? root.controller.companionActivityHint : ""
          reducedMotion: root.controller ? root.controller.reducedMotion : false
          targetSize: Commons.Style.space(52)
        }

        Column {
          width: parent.width - previewAvatar.width - Commons.Style.space(12)
          anchors.verticalCenter: parent.verticalCenter
          spacing: Commons.Style.space(2)

          Text {
            text: root.activeAvatarManifest ? root.activeAvatarManifest.name : "Tomigarchy Sentinel"
            color: Commons.Color.foreground
            font.family: root.uiFont
            font.pixelSize: Commons.Style.font.body
            font.bold: true
            elide: Text.ElideRight
            width: parent.width
          }

          Text {
            text: "State: " + root.companionState
            color: Commons.Color.accent
            font.family: root.uiFont
            font.pixelSize: Commons.Style.font.caption
            font.bold: true
          }

          Text {
            visible: !!(root.activeAvatarManifest && root.activeAvatarManifest.description !== "")
            text: root.activeAvatarManifest ? (root.activeAvatarManifest.description || "") : ""
            color: Commons.Color.muted
            font.family: root.uiFont
            font.pixelSize: Commons.Style.font.caption
            wrapMode: Text.WordWrap
            width: parent.width
          }
        }
      }
    }

    // ---------------------------------- Installed & User Avatar Packs
    Column {
      width: parent.width
      spacing: Commons.Style.space(6)

      Text {
        text: "AVATAR PACKS"
        color: Commons.Color.muted
        font.family: root.uiFont
        font.pixelSize: Commons.Style.font.caption
        font.bold: true
      }

      Text {
        visible: !root.availablePacks || root.availablePacks.length === 0
        text: "No avatar packs discovered."
        color: Commons.Color.muted
        font.family: root.uiFont
        font.pixelSize: Commons.Style.font.body
      }

      Flow {
        width: parent.width
        spacing: Commons.Style.space(6)

        Repeater {
          model: root.availablePacks

          Rectangle {
            required property var modelData
            readonly property bool isSelected: root.selectedAvatarId === modelData.manifest.id
            height: Commons.Style.space(28)
            width: packLabel.implicitWidth + Commons.Style.space(16)
            radius: Commons.Style.cornerRadius > 0 ? Commons.Style.cornerRadius : Commons.Style.space(14)
            color: isSelected
              ? Commons.Util.alpha(Commons.Color.accent, 0.25)
              : Commons.Util.alpha(Commons.Color.foreground, 0.08)
            border.width: isSelected ? 1 : 0
            border.color: Commons.Color.accent

            Text {
              id: packLabel
              anchors.centerIn: parent
              text: modelData.manifest.name + (modelData.isBundled ? " (Starter)" : "")
              color: isSelected ? Commons.Color.accent : Commons.Color.foreground
              font.family: root.uiFont
              font.pixelSize: Commons.Style.font.caption
              font.bold: isSelected
            }

            MouseArea {
              anchors.fill: parent
              cursorShape: Qt.PointingHandCursor
              onClicked: {
                if (root.controller && typeof root.controller.selectAvatarPack === "function") {
                  root.controller.selectAvatarPack(modelData.manifest.id)
                }
              }
            }
          }
        }
      }
    }

    // ---------------------------------- Avatar Studio Info
    Rectangle {
      width: parent.width
      implicitHeight: studioCol.implicitHeight + Commons.Style.space(14)
      radius: Commons.Style.cornerRadius > 0 ? Commons.Style.cornerRadius : Commons.Style.space(6)
      color: Commons.Util.alpha(Commons.Color.background, 0.45)
      border.width: 1
      border.color: Commons.Util.alpha(Commons.Color.foreground, 0.08)

      Column {
        id: studioCol
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.margins: Commons.Style.space(8)
        spacing: Commons.Style.space(4)

        Text {
          text: "AVATAR STUDIO"
          color: Commons.Color.muted
          font.family: root.uiFont
          font.pixelSize: Commons.Style.font.caption
          font.bold: true
        }

        Text {
          width: parent.width
          wrapMode: Text.WordWrap
          text: "Custom packs placed in ~/.local/share/tomigarchy/avatars/ appear here automatically."
          color: Commons.Color.muted
          font.family: root.uiFont
          font.pixelSize: Commons.Style.font.caption
        }
      }
    }
  }
}
