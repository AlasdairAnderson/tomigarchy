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
  readonly property int petSize: Commons.Style.space(56)
  readonly property string uiFont: controller ? controller.uiFont : Commons.Style.font.family

  onOverlayOpenChanged: {
    if (overlayOpen) {
      Qt.callLater(function() {
        if (petWindow.overlayOpen) {
          trayContent.forceActiveFocus()
        }
      })
    }
  }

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
        petItem.x = Math.max(Commons.Style.space(20), petWindow.width > 0 ? (petWindow.width - petWindow.petSize - Commons.Style.space(48)) : Commons.Style.space(800))
      }
      if (controller && typeof controller.petY === "number" && controller.petY >= 0) {
        petItem.y = controller.petY
      } else {
        petItem.y = Math.max(Commons.Style.space(20), petWindow.height > 0 ? (petWindow.height - petWindow.petSize - Commons.Style.space(96)) : Commons.Style.space(500))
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
    CompanionBadge {
      anchors.top: parent.top
      anchors.right: parent.right
      anchors.topMargin: -Commons.Style.space(2)
      anchors.rightMargin: -Commons.Style.space(2)
      count: petWindow.controller ? petWindow.controller.unreadCount : 0
      stateName: petWindow.controller ? petWindow.controller.companionState : "idle"
      fontFamily: petWindow.uiFont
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
      drag.minimumX: Commons.Style.space(8)
      drag.maximumX: Math.max(Commons.Style.space(8), petWindow.width - petItem.width - Commons.Style.space(8))
      drag.minimumY: Commons.Style.space(8)
      drag.maximumY: Math.max(Commons.Style.space(8), petWindow.height - petItem.height - Commons.Style.space(8))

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
            if (petItem.x >= petWindow.width - petItem.width - Commons.Style.space(12)) {
              petWindow.controller.cyclePetScreen()
              petItem.x = Commons.Style.space(20)
            } else if (petItem.x <= Commons.Style.space(12)) {
              petWindow.controller.cyclePetScreen()
              petItem.x = Math.max(Commons.Style.space(20), petWindow.width - petItem.width - Commons.Style.space(24))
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

    width: Math.min(petWindow.width - Commons.Style.space(32), Commons.Style.space(440))
    height: Math.min(petWindow.height - Commons.Style.space(64), Commons.Style.space(560))

    // Position adjacent to the pet avatar while keeping fully on screen
    x: Math.max(Commons.Style.space(16), Math.min(petWindow.width - width - Commons.Style.space(16), petItem.x))
    y: (petItem.y + petItem.height + Commons.Style.space(12) + height <= petWindow.height - Commons.Style.space(16))
      ? (petItem.y + petItem.height + Commons.Style.space(12))
      : Math.max(Commons.Style.space(16), petItem.y - height - Commons.Style.space(12))

    color: Commons.Color.popups ? Commons.Color.popups.background : Commons.Color.background
    radius: Commons.Style.cornerRadius
    border.width: 1
    border.color: Commons.Color.popups ? Commons.Color.popups.border : Commons.Util.alpha(Commons.Color.foreground, 0.12)

    // Absorb clicks inside card so they don't trigger outside dismissArea
    MouseArea {
      anchors.fill: parent
      onClicked: function(mouse) { /* absorb */ }
    }

    CompanionTrayContent {
      id: trayContent
      anchors.fill: parent
      anchors.margins: Commons.Style.space(12)
      controller: petWindow.controller
      onCloseRequested: petWindow.overlayOpen = false
    }
  }
}
