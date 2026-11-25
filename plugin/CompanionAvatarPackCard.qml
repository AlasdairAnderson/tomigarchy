import QtQuick
import qs.Commons as Commons
import "AvatarLoader.js" as Helpers

Rectangle {
  id: avatarCard

  property var packData: null
  property bool isSelected: false
  property bool reducedMotion: false
  property string uiFont: Commons.Style.font.family

  signal selectRequested(string packId)
  signal deleteRequested(string packId)

  readonly property var packManifest: packData ? packData.manifest : null
  readonly property string packId: packManifest ? String(packManifest.id || "") : ""
  readonly property bool isBundled: !!(packData && packData.isBundled === true)
  readonly property bool isSmooth: Helpers.isSmoothScaling(packManifest)
  readonly property var previewStates: {
    var base = [
      { state: "idle", label: "Idle" },
      { state: "running", label: "Running" },
      { state: "attention", label: "Attention" },
      { state: "completed", label: "Completed" },
      { state: "failed", label: "Failed" },
      { state: "dragging", label: "Drag" },
      { state: "waving", label: "Wave" },
      { state: "jumping", label: "Jump" },
      { state: "sleeping", label: "Sleep" }
    ]
    if (Helpers.hasExplicitAnimation(packManifest, "dragging-left")) {
      base.push({ state: "dragging-left", label: "Drag L" })
    }
    if (Helpers.hasExplicitAnimation(packManifest, "dragging-right")) {
      base.push({ state: "dragging-right", label: "Drag R" })
    }
    var out = []
    for (var i = 0; i < base.length; i++) {
      out.push({
        state: base[i].state,
        label: base[i].label,
        defined: Helpers.hasExplicitAnimation(packManifest, base[i].state)
      })
    }
    return out
  }
  property string previewState: "idle"

  objectName: "avatarCard_" + packId
  implicitHeight: cardCol.implicitHeight + Commons.Style.space(16)
  radius: Commons.Style.cornerRadius > 0 ? Commons.Style.cornerRadius : Commons.Style.space(6)
  color: isSelected
    ? Commons.Util.alpha(Commons.Color.accent, 0.1)
    : Commons.Util.alpha(Commons.Color.foreground, 0.04)
  border.width: 1
  border.color: isSelected
    ? Commons.Color.accent
    : Commons.Util.alpha(Commons.Color.foreground, 0.1)

  Column {
    id: cardCol
    anchors.left: parent.left
    anchors.right: parent.right
    anchors.top: parent.top
    anchors.margins: Commons.Style.space(8)
    spacing: Commons.Style.space(8)

    // Top Row: Live Preview Sprite + Pack Metadata + Select / Delete Actions
    Row {
      id: cardHeaderRow
      width: parent.width
      spacing: Commons.Style.space(10)

      Rectangle {
        id: spriteStage
        width: Commons.Style.space(52)
        height: Commons.Style.space(52)
        radius: Commons.Style.cornerRadius > 0 ? Commons.Style.cornerRadius : Commons.Style.space(6)
        color: Commons.Util.alpha(Commons.Color.background, 0.55)
        border.width: 1
        border.color: Commons.Util.alpha(Commons.Color.foreground, 0.08)

        CompanionAvatar {
          id: cardAvatar
          objectName: "avatarCardPreview_" + avatarCard.packId
          anchors.centerIn: parent
          manifest: avatarCard.packManifest
          stateName: avatarCard.previewState
          choreographerEnabled: false
          reducedMotion: avatarCard.reducedMotion
          targetSize: Commons.Style.space(44)
        }
      }

      Column {
        id: cardMetaCol
        width: Math.max(0, cardHeaderRow.width - spriteStage.width - cardActionsRow.width - (cardHeaderRow.spacing * 2))
        anchors.verticalCenter: parent.verticalCenter
        spacing: Commons.Style.space(2)

        Text {
          width: parent.width
          text: avatarCard.packManifest ? avatarCard.packManifest.name : avatarCard.packId
          color: avatarCard.isSelected ? Commons.Color.accent : Commons.Color.foreground
          font.family: avatarCard.uiFont
          font.pixelSize: Commons.Style.font.body
          font.bold: true
          elide: Text.ElideRight
        }

        Row {
          spacing: Commons.Style.space(4)

          CompanionAvatarPill {
            pillHeight: Commons.Style.space(16)
            horizontalPadding: Commons.Style.space(8)
            text: avatarCard.isBundled ? "Starter" : "Custom"
            uiFont: avatarCard.uiFont
            bold: true
            textColor: avatarCard.isBundled ? Commons.Color.muted : Commons.Color.accent
            color: avatarCard.isBundled
              ? Commons.Util.alpha(Commons.Color.foreground, 0.08)
              : Commons.Util.alpha(Commons.Color.accent, 0.16)
          }

          CompanionAvatarPill {
            visible: avatarCard.isSmooth
            pillHeight: Commons.Style.space(16)
            horizontalPadding: Commons.Style.space(8)
            text: "Smooth"
            uiFont: avatarCard.uiFont
            textColor: Commons.Color.foreground
            color: Commons.Util.alpha(Commons.Color.foreground, 0.08)
          }
        }

        Text {
          width: parent.width
          text: {
            var m = avatarCard.packManifest
            var meta = m && m.author ? ("by " + m.author) : ""
            if (m && m.version) meta += (meta ? " · v" : "v") + m.version
            return meta
          }
          visible: text !== ""
          color: Commons.Color.muted
          font.family: avatarCard.uiFont
          font.pixelSize: Commons.Style.font.caption
          elide: Text.ElideRight
        }
      }

      Row {
        id: cardActionsRow
        anchors.verticalCenter: parent.verticalCenter
        spacing: Commons.Style.space(4)

        CompanionAvatarPill {
          pillHeight: Commons.Style.space(26)
          horizontalPadding: Commons.Style.space(14)
          text: avatarCard.isSelected ? "Active" : "Select"
          uiFont: avatarCard.uiFont
          bold: true
          clickable: true
          clickAreaObjectName: "selectAvatarMouseArea_" + avatarCard.packId
          textColor: avatarCard.isSelected ? Commons.Color.accent : Commons.Color.foreground
          color: avatarCard.isSelected
            ? Commons.Util.alpha(Commons.Color.accent, 0.25)
            : Commons.Util.alpha(Commons.Color.foreground, 0.09)
          border.width: 1
          border.color: avatarCard.isSelected
            ? Commons.Color.accent
            : Commons.Util.alpha(Commons.Color.foreground, 0.14)
          onClicked: avatarCard.selectRequested(avatarCard.packId)
        }

        CompanionAvatarPill {
          visible: !avatarCard.isBundled
          pillHeight: Commons.Style.space(26)
          horizontalPadding: Commons.Style.space(12)
          width: visible ? implicitWidth : 0
          text: "Delete"
          uiFont: avatarCard.uiFont
          bold: true
          clickable: !avatarCard.isBundled
          clickAreaObjectName: "deleteAvatarMouseArea_" + avatarCard.packId
          textColor: Commons.Color.urgent
          color: Commons.Util.alpha(Commons.Color.urgent, 0.14)
          border.width: 1
          border.color: Commons.Util.alpha(Commons.Color.urgent, 0.5)
          onClicked: {
            if (!avatarCard.isBundled) {
              avatarCard.deleteRequested(avatarCard.packId)
            }
          }
        }
      }
    }

    // Interactive Live State Preview Controls
    Flow {
      id: previewChipsFlow
      width: parent.width
      spacing: Commons.Style.space(4)

      Repeater {
        model: avatarCard.previewStates

        CompanionAvatarPill {
          required property var modelData
          readonly property bool isPreviewActive: avatarCard.previewState === modelData.state
          pillHeight: Commons.Style.space(22)
          horizontalPadding: Commons.Style.space(12)
          text: modelData.label
          uiFont: avatarCard.uiFont
          bold: isPreviewActive
          clickable: true
          clickAreaObjectName: "previewState_" + avatarCard.packId + "_" + modelData.state
          textColor: isPreviewActive
            ? Commons.Color.accent
            : (modelData.defined ? Commons.Color.foreground : Commons.Color.muted)
          color: isPreviewActive
            ? Commons.Util.alpha(Commons.Color.accent, 0.24)
            : Commons.Util.alpha(Commons.Color.foreground, modelData.defined ? 0.08 : 0.04)
          border.width: 1
          border.color: isPreviewActive
            ? Commons.Color.accent
            : Commons.Util.alpha(Commons.Color.foreground, modelData.defined ? 0.14 : 0.07)
          onClicked: {
            avatarCard.previewState = modelData.state
            cardAvatar.replayAnimation()
          }
        }
      }
    }
  }
}
