import QtQuick
import QtQuick.Controls
import Quickshell
import Quickshell.Wayland
import qs.Ui
import qs.Commons as Commons
import qs.Commons

PanelWindow {
  id: petWindow

  property var controller: null
  property bool overlayOpen: false
  readonly property int petSize: 56
  readonly property string uiFont: controller && controller.bar ? controller.bar.fontFamily : Style.font.family

  visible: controller ? controller.detached : false
  screen: controller && controller.petScreen ? controller.petScreen : (Quickshell.screens.length > 0 ? Quickshell.screens[0] : null)
  color: "transparent"
  exclusionMode: ExclusionMode.Ignore

  WlrLayershell.namespace: "tomigarchy-pet"
  WlrLayershell.layer: WlrLayer.Top
  WlrLayershell.keyboardFocus: overlayOpen ? WlrKeyboardFocus.OnDemand : WlrKeyboardFocus.None

  anchors {
    top: true
    bottom: true
    left: true
    right: true
  }

  mask: Region {
    Region { item: petItem }
    Region { item: petWindow.overlayOpen ? overlayCard : null }
    Region { item: petWindow.overlayOpen ? dismissArea : null }
  }

  // Outside-click dismissal for the detached pet overlay
  MouseArea {
    id: dismissArea
    anchors.fill: parent
    visible: petWindow.overlayOpen
    acceptedButtons: Qt.AllButtons
    hoverEnabled: true
    onClicked: petWindow.overlayOpen = false
  }

  // ---------------------------------------------------- Floating Avatar Pet
  Item {
    id: petItem
    width: petWindow.petSize
    height: petWindow.petSize
    z: 10

    Component.onCompleted: {
      if (controller && typeof controller.petX === "number" && controller.petX >= 0) {
        petItem.x = controller.petX
      } else {
        petItem.x = Math.max(20, petWindow.width > 0 ? (petWindow.width - petWindow.petSize - 48) : 800)
      }
      if (controller && typeof controller.petY === "number" && controller.petY >= 0) {
        petItem.y = controller.petY
      } else {
        petItem.y = Math.max(20, petWindow.height > 0 ? (petWindow.height - petWindow.petSize - 96) : 500)
      }
    }

    // Borderless transparent avatar container (no rectangular chrome or background box)
    CompanionAvatar {
      id: avatarSprite
      anchors.centerIn: parent
      manifest: petWindow.controller ? petWindow.controller.activeAvatarManifest : null
      stateName: petWindow.controller ? petWindow.controller.companionState : "idle"
      targetSize: petWindow.petSize
    }

    // Unread counter badge
    Rectangle {
      id: petBadge
      visible: petWindow.controller && petWindow.controller.unreadCount > 0
      anchors.top: parent.top
      anchors.right: parent.right
      anchors.topMargin: -2
      anchors.rightMargin: -2
      height: Style.space(16)
      width: Math.max(Style.space(16), petBadgeText.implicitWidth + Style.space(8))
      radius: height / 2
      color: petWindow.controller && (petWindow.controller.companionState === "attention" || petWindow.controller.companionState === "failed")
        ? Commons.Color.urgent
        : Commons.Color.accent
      border.width: 1
      border.color: Commons.Color.background

      Text {
        id: petBadgeText
        anchors.centerIn: parent
        text: petWindow.controller && petWindow.controller.unreadCount > 9 ? "9+" : String(petWindow.controller ? petWindow.controller.unreadCount : 0)
        color: Commons.Color.background
        font.family: petWindow.uiFont
        font.pixelSize: Style.font.caption
        font.bold: true
      }
    }

    // Drag and Click Controller
    MouseArea {
      id: petMouse
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: drag.active ? Qt.ClosedHandCursor : Qt.PointingHandCursor
      acceptedButtons: Qt.LeftButton | Qt.RightButton

      drag.target: petItem
      drag.axis: Drag.XAndYAxis
      drag.minimumX: 8
      drag.maximumX: Math.max(8, petWindow.width - petItem.width - 8)
      drag.minimumY: 8
      drag.maximumY: Math.max(8, petWindow.height - petItem.height - 8)

      property real startX: 0
      property real startY: 0
      property bool wasDragged: false

      Timer {
        id: clickDebounceTimer
        interval: 220
        repeat: false
        onTriggered: {
          petWindow.overlayOpen = !petWindow.overlayOpen
        }
      }

      onPressed: function(mouse) {
        startX = petItem.x
        startY = petItem.y
        wasDragged = false
      }

      onPositionChanged: function(mouse) {
        if (Math.abs(petItem.x - startX) > 4 || Math.abs(petItem.y - startY) > 4) {
          wasDragged = true
          clickDebounceTimer.stop()
        }
      }

      onReleased: function(mouse) {
        if (wasDragged) {
          if (Quickshell.screens && Quickshell.screens.length > 1 && petWindow.controller && typeof petWindow.controller.cyclePetScreen === "function") {
            if (petItem.x >= petWindow.width - petItem.width - 12) {
              petWindow.controller.cyclePetScreen()
              petItem.x = 20
            } else if (petItem.x <= 12) {
              petWindow.controller.cyclePetScreen()
              petItem.x = Math.max(20, petWindow.width - petItem.width - 24)
            }
          }
          if (petWindow.controller && typeof petWindow.controller.updatePetPosition === "function") {
            petWindow.controller.updatePetPosition(petItem.x, petItem.y)
          }
        }
      }

      onClicked: function(mouse) {
        if (!wasDragged) {
          clickDebounceTimer.restart()
        }
      }

      onDoubleClicked: function(mouse) {
        clickDebounceTimer.stop()
        petWindow.overlayOpen = false
        if (petWindow.controller && typeof petWindow.controller.dock === "function") {
          petWindow.controller.dock()
        }
      }
    }
  }

  // --------------------------------------------- Detached Companion Overlay
  Rectangle {
    id: overlayCard
    visible: petWindow.overlayOpen
    z: 20

    width: Math.min(petWindow.width - Style.space(32), Style.space(440))
    height: Math.min(petWindow.height - Style.space(64), Style.space(560))

    // Position adjacent to the pet avatar while keeping fully on screen
    x: Math.max(Style.space(16), Math.min(petWindow.width - width - Style.space(16), petItem.x))
    y: (petItem.y + petItem.height + Style.space(12) + height <= petWindow.height - Style.space(16))
      ? (petItem.y + petItem.height + Style.space(12))
      : Math.max(Style.space(16), petItem.y - height - Style.space(12))

    color: Commons.Color.popups ? Commons.Color.popups.background : Commons.Color.background
    radius: Commons.Style.cornerRadius
    border.width: 1
    border.color: Commons.Color.popups ? Commons.Color.popups.border : Qt.rgba(1, 1, 1, 0.12)

    // Absorb clicks inside card so they don't trigger outside dismissArea
    MouseArea {
      anchors.fill: parent
      onClicked: function(mouse) { /* absorb */ }
    }

    Column {
      anchors.fill: parent
      anchors.margins: Style.space(12)
      spacing: Style.space(8)

      // Top control bar
      Row {
        width: parent.width

        Text {
          text: "Tomigarchy Desktop Companion"
          color: Commons.Color.muted
          font.family: petWindow.uiFont
          font.pixelSize: Style.font.caption
          font.bold: true
          anchors.verticalCenter: parent.verticalCenter
        }

        Item {
          width: Math.max(0, parent.width - Style.space(320))
          height: 1
        }

        Row {
          spacing: Style.space(6)
          anchors.verticalCenter: parent.verticalCenter

          // Cycle Screen button (if multi-monitor)
          Rectangle {
            visible: Quickshell.screens && Quickshell.screens.length > 1
            height: Style.space(20)
            width: screenText.implicitWidth + Style.space(12)
            radius: Style.space(4)
            color: Qt.rgba(Commons.Color.foreground.r, Commons.Color.foreground.g, Commons.Color.foreground.b, 0.08)
            border.width: 1
            border.color: Qt.rgba(Commons.Color.foreground.r, Commons.Color.foreground.g, Commons.Color.foreground.b, 0.2)

            Text {
              id: screenText
              anchors.centerIn: parent
              text: "Screen: " + (petWindow.screen && petWindow.screen.name ? petWindow.screen.name : "Display")
              color: Commons.Color.foreground
              font.family: petWindow.uiFont
              font.pixelSize: Style.font.caption
            }

            MouseArea {
              anchors.fill: parent
              cursorShape: Qt.PointingHandCursor
              onClicked: {
                if (petWindow.controller && typeof petWindow.controller.cyclePetScreen === "function") {
                  petWindow.controller.cyclePetScreen()
                }
              }
            }
          }

          // Dock to Bar quick button
          Rectangle {
            height: Style.space(20)
            width: dockText.implicitWidth + Style.space(12)
            radius: Style.space(4)
            color: Qt.rgba(Commons.Color.accent.r, Commons.Color.accent.g, Commons.Color.accent.b, 0.2)
            border.width: 1
            border.color: Commons.Color.accent

            Text {
              id: dockText
              anchors.centerIn: parent
              text: "Dock to Bar"
              color: Commons.Color.accent
              font.family: petWindow.uiFont
              font.pixelSize: Style.font.caption
              font.bold: true
            }

            MouseArea {
              anchors.fill: parent
              cursorShape: Qt.PointingHandCursor
              onClicked: {
                if (petWindow.controller && typeof petWindow.controller.dock === "function") {
                  petWindow.controller.dock()
                }
              }
            }
          }

          // Close overlay button
          Rectangle {
            height: Style.space(20)
            width: Style.space(20)
            radius: Style.space(10)
            color: Qt.rgba(Commons.Color.foreground.r, Commons.Color.foreground.g, Commons.Color.foreground.b, 0.1)

            Text {
              anchors.centerIn: parent
              text: "✕"
              color: Commons.Color.foreground
              font.pixelSize: Style.font.caption
            }

            MouseArea {
              anchors.fill: parent
              cursorShape: Qt.PointingHandCursor
              onClicked: petWindow.overlayOpen = false
            }
          }
        }
      }

      // Shared Unified Tray Content
      CompanionTrayContent {
        id: trayContent
        width: parent.width
        height: parent.height - Style.space(28)
        controller: petWindow.controller
        onCloseRequested: petWindow.overlayOpen = false
      }
    }
  }
}
