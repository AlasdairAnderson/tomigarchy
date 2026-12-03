import QtQuick
import Quickshell
import qs.Commons as Commons

Column {
  id: menuRoot
  objectName: "quickContextMenu"

  property var controller: null
  property bool detached: controller ? !!controller.detached : false
  property int screenCount: Quickshell.screens ? Quickshell.screens.length : 0
  property string uiFont: controller ? controller.uiFont : Commons.Style.font.family
  property bool avatarSubmenuOpen: false

  signal closeRequested()

  readonly property bool petLocked: controller ? !!controller.petLocked : false
  readonly property bool soundEnabled: controller ? !!controller.soundEnabled : false
  readonly property var availablePacks: controller && Array.isArray(controller.availablePacks) ? controller.availablePacks : []
  readonly property string selectedAvatarId: controller && typeof controller.selectedAvatarId === "string" ? controller.selectedAvatarId : ""
  readonly property bool showLockPosition: menuRoot.detached
  readonly property bool showNextMonitor: menuRoot.detached && menuRoot.screenCount > 1
  readonly property int itemRadius: Commons.Style.cornerRadius > 0
    ? Math.max(Commons.Style.space(2), Commons.Style.cornerRadius - Commons.Style.space(2))
    : Commons.Style.space(4)

  spacing: Commons.Style.space(2)

  function closeMenu() {
    menuRoot.avatarSubmenuOpen = false
    menuRoot.closeRequested()
  }

  function closeAndRun(action) {
    menuRoot.closeMenu()
    if (menuRoot.controller && typeof action === "function") {
      action(menuRoot.controller)
    }
  }

  component MenuRow: CompanionInteractiveSurface {
    id: rowItem
    property string label: ""
    property string busyText: ""
    property bool checkable: false
    property bool checked: false
    property bool selected: false
    property string trailingText: ""
    property bool accentTone: false
    property int rowHeight: Commons.Style.space(28)
    property string mouseObjectName: ""
    signal triggered()

    readonly property string displayLabel: (rowItem.busy && rowItem.busyText !== "") ? rowItem.busyText : rowItem.label

    mouseAreaObjectName: rowItem.mouseObjectName
    onClicked: rowItem.triggered()

    width: parent ? parent.width : menuRoot.width
    height: visible ? rowItem.rowHeight : 0
    radius: menuRoot.itemRadius
    color: rowItem.pressed
      ? Commons.Util.alpha((rowItem.accentTone || rowItem.selected) ? Commons.Color.accent : Commons.Color.foreground, 0.22)
      : (rowItem.hovered
        ? Commons.Util.alpha((rowItem.accentTone || rowItem.selected) ? Commons.Color.accent : Commons.Color.foreground, 0.12)
        : (rowItem.selected ? Commons.Util.alpha(Commons.Color.accent, 0.1) : Commons.Util.alpha(Commons.Color.background, 0.0)))
    border.width: rowItem.showFocusRing ? 2 : 0
    border.color: Commons.Color.accent

    Row {
      anchors.fill: parent
      anchors.leftMargin: Commons.Style.space(8)
      anchors.rightMargin: Commons.Style.space(8)
      spacing: Commons.Style.space(6)

      Text {
        visible: rowItem.checkable
        width: Commons.Style.space(14)
        text: rowItem.checked ? "✓" : ""
        color: Commons.Color.accent
        font.family: menuRoot.uiFont
        font.pixelSize: Commons.Style.font.caption
        font.bold: true
        horizontalAlignment: Text.AlignHCenter
        anchors.verticalCenter: parent.verticalCenter
      }

      Text {
        width: Math.max(
          0,
          parent.width
            - (rowItem.checkable ? (Commons.Style.space(14) + parent.spacing) : 0)
            - (trailingLabel.visible ? (trailingLabel.implicitWidth + parent.spacing) : 0)
        )
        text: rowItem.displayLabel
        color: (rowItem.accentTone || rowItem.selected) ? Commons.Color.accent : Commons.Color.foreground
        font.family: menuRoot.uiFont
        font.pixelSize: Commons.Style.font.caption
        font.bold: rowItem.accentTone || rowItem.selected
        elide: Text.ElideRight
        anchors.verticalCenter: parent.verticalCenter
      }

      Text {
        id: trailingLabel
        visible: rowItem.trailingText !== ""
        text: rowItem.trailingText
        color: Commons.Color.muted
        font.family: menuRoot.uiFont
        font.pixelSize: Commons.Style.font.caption
        anchors.verticalCenter: parent.verticalCenter
      }
    }
  }

  component MenuDivider: Rectangle {
    width: menuRoot.width
    height: 1
    color: Commons.Util.alpha(Commons.Color.foreground, 0.1)
  }

  // 1. + New Chat
  MenuRow {
    id: newChatItem
    objectName: "ctxItem_newChat"
    mouseObjectName: "ctxAction_newChat"
    label: "+ New Chat"
    accentTone: true
    onTriggered: menuRoot.closeAndRun(function(c) { c.openNewChat() })
  }

  MenuDivider {}

  // 2. Detach to Desktop / Dock to Bar
  MenuRow {
    id: surfaceToggleItem
    objectName: "ctxItem_surfaceToggle"
    mouseObjectName: "ctxAction_surfaceToggle"
    label: menuRoot.detached ? "Dock to Bar" : "Detach to Desktop"
    onTriggered: menuRoot.closeAndRun(function(c) { c.toggleDetached() })
  }

  // 3. Lock Position (visible when Detached)
  MenuRow {
    id: lockPositionItem
    objectName: "ctxItem_lockPosition"
    mouseObjectName: "ctxAction_lockPosition"
    visible: menuRoot.showLockPosition
    label: "Lock Position"
    checkable: true
    checked: menuRoot.petLocked
    onTriggered: {
      var nextLocked = !menuRoot.petLocked
      menuRoot.closeAndRun(function(c) {
        c.togglePetLocked()
        if (menuRoot.detached && typeof c.showToast === "function") {
          c.showToast(nextLocked ? "Position locked" : "Position unlocked", "info", "pet")
        }
      })
    }
  }

  // 4. Move to Next Monitor (visible when Detached on multi-monitor setups)
  MenuRow {
    id: nextMonitorItem
    objectName: "ctxItem_nextMonitor"
    mouseObjectName: "ctxAction_nextMonitor"
    visible: menuRoot.showNextMonitor
    label: "Move to Next Monitor"
    onTriggered: menuRoot.closeAndRun(function(c) { c.cyclePetScreen() })
  }

  MenuDivider {}

  // 5. Switch Avatar ▸ (inline submenu/selector)
  MenuRow {
    id: switchAvatarItem
    objectName: "ctxItem_switchAvatar"
    mouseObjectName: "ctxAction_switchAvatar"
    label: "Switch Avatar"
    trailingText: menuRoot.avatarSubmenuOpen ? "▾" : "▸"
    onTriggered: menuRoot.avatarSubmenuOpen = !menuRoot.avatarSubmenuOpen
  }

  Rectangle {
    id: avatarSubmenuContainer
    objectName: "ctxAvatarSubmenu"
    visible: menuRoot.avatarSubmenuOpen
    width: menuRoot.width
    implicitHeight: visible ? (avatarSubmenuCol.implicitHeight + Commons.Style.space(8)) : 0
    radius: menuRoot.itemRadius
    color: Commons.Util.alpha(Commons.Color.foreground, 0.04)
    border.width: 1
    border.color: Commons.Util.alpha(Commons.Color.foreground, 0.08)

    Column {
      id: avatarSubmenuCol
      anchors.left: parent.left
      anchors.right: parent.right
      anchors.top: parent.top
      anchors.margins: Commons.Style.space(4)
      spacing: Commons.Style.space(2)

      Text {
        visible: menuRoot.availablePacks.length === 0
        text: "No avatar packs available"
        color: Commons.Color.muted
        font.family: menuRoot.uiFont
        font.pixelSize: Commons.Style.font.caption
        leftPadding: Commons.Style.space(6)
      }

      Repeater {
        model: menuRoot.availablePacks

        MenuRow {
          id: packOption
          required property var modelData
          readonly property string packId: modelData && modelData.manifest ? String(modelData.manifest.id || "") : ""
          readonly property string packName: modelData && modelData.manifest ? String(modelData.manifest.name || packId) : ""
          readonly property bool isSelected: packOption.packId !== "" && packOption.packId === menuRoot.selectedAvatarId

          rowHeight: Commons.Style.space(24)
          label: packOption.packName
          checkable: true
          checked: packOption.isSelected
          selected: packOption.isSelected
          mouseObjectName: "ctxAvatarOption_" + packOption.packId
          onTriggered: {
            if (packOption.packId !== "") {
              var idToSelect = packOption.packId
              var labelName = packOption.packName || idToSelect
              menuRoot.closeAndRun(function(c) {
                c.selectAvatarPack(idToSelect)
                if (menuRoot.detached && typeof c.showToast === "function") {
                  c.showToast("Switched avatar to " + labelName, "success", "pet")
                }
              })
            } else {
              menuRoot.closeMenu()
            }
          }
        }
      }
    }
  }

  // 6. Attention Sound Chime
  MenuRow {
    id: soundChimeItem
    objectName: "ctxItem_soundChime"
    mouseObjectName: "ctxAction_soundChime"
    label: "Attention Sound Chime"
    checkable: true
    checked: menuRoot.soundEnabled
    onTriggered: {
      var nextEnabled = !menuRoot.soundEnabled
      menuRoot.closeAndRun(function(c) {
        c.setSoundEnabled(nextEnabled)
        if (menuRoot.detached && typeof c.showToast === "function") {
          c.showToast(nextEnabled ? "Attention chime enabled" : "Attention chime muted", "info", "pet")
        }
      })
    }
  }

  MenuDivider {}

  // 7. Settings & Accounts…
  MenuRow {
    id: settingsItem
    objectName: "ctxItem_settings"
    mouseObjectName: "ctxAction_settings"
    label: "Settings & Accounts…"
    onTriggered: menuRoot.closeAndRun(function(c) { c.openSettingsTab() })
  }
}
