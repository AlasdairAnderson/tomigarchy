import QtQuick
import QtQuick.Controls
import qs.Commons as Commons
import "AvatarLoader.js" as Helpers

Item {
  id: root

  property var controller: null
  property var availablePacks: []
  property string selectedAvatarId: ""
  property var activeAvatarManifest: null
  property string companionState: "idle"
  property string uiFont: Commons.Style.font.family

  readonly property bool activeIsSmooth: Helpers.isSmoothScaling(root.activeAvatarManifest)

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
          spacing: Commons.Style.space(3)

          Row {
            width: parent.width
            spacing: Commons.Style.space(6)

            Text {
              width: Math.min(implicitWidth, Math.max(0, parent.width - activeScalingBadge.width - parent.spacing))
              text: root.activeAvatarManifest ? root.activeAvatarManifest.name : Helpers.DEFAULT_FALLBACK_AVATAR_NAME
              color: Commons.Color.foreground
              font.family: root.uiFont
              font.pixelSize: Commons.Style.font.body
              font.bold: true
              elide: Text.ElideRight
              anchors.verticalCenter: parent.verticalCenter
            }

            CompanionAvatarPill {
              id: activeScalingBadge
              anchors.verticalCenter: parent.verticalCenter
              pillHeight: Commons.Style.space(18)
              horizontalPadding: Commons.Style.space(10)
              text: root.activeIsSmooth ? "Smooth" : "Pixel"
              uiFont: root.uiFont
              bold: true
              textColor: root.activeIsSmooth ? Commons.Color.accent : Commons.Color.muted
              color: root.activeIsSmooth
                ? Commons.Util.alpha(Commons.Color.accent, 0.18)
                : Commons.Util.alpha(Commons.Color.foreground, 0.08)
            }
          }

          Text {
            text: "Live State: " + root.companionState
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

    // ---------------------------------- Tomigarchy Builder (+ Generate New Tomigarchy)
    CompanionAvatarBuilder {
      id: avatarBuilder
      width: parent.width
      uiFont: root.uiFont
      onGenerateRequested: function(payload, onResult) {
        if (root.controller && typeof root.controller.generateAvatarPack === "function") {
          root.controller.generateAvatarPack(payload, onResult)
        } else if (typeof onResult === "function") {
          onResult(false, "Avatar builder unavailable")
        }
      }
    }

    // ---------------------------------- Installed & User Avatar Packs Gallery
    Column {
      width: parent.width
      spacing: Commons.Style.space(8)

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

      Column {
        id: galleryList
        width: parent.width
        spacing: Commons.Style.space(8)

        Repeater {
          model: root.availablePacks

          CompanionAvatarPackCard {
            required property var modelData
            width: galleryList.width
            packData: modelData
            isSelected: !!(modelData && modelData.manifest && root.selectedAvatarId === modelData.manifest.id)
            reducedMotion: root.controller ? root.controller.reducedMotion : false
            uiFont: root.uiFont
            onSelectRequested: function(packId) {
              if (root.controller && typeof root.controller.selectAvatarPack === "function") {
                root.controller.selectAvatarPack(packId)
              }
            }
            onDeleteRequested: function(packId) {
              if (root.controller && typeof root.controller.deleteAvatarPack === "function") {
                root.controller.deleteAvatarPack(packId)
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
          text: "Generated and custom packs in ~/.local/share/tomigarchy/avatars/ hot-reload automatically as builder turns settle. Preview states live on any card before selecting."
          color: Commons.Color.muted
          font.family: root.uiFont
          font.pixelSize: Commons.Style.font.caption
        }
      }
    }
  }
}
