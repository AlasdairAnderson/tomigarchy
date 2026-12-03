import QtQuick
import qs.Commons as Commons

// Shared tactile interactive surface: keyboard activation, 80ms press flash,
// hover/press tracking, disabled/busy dimming, and cursor management.
Rectangle {
  id: surface

  property bool clickable: true
  property bool disabled: false
  property bool busy: false
  property bool focused: false
  property string mouseAreaObjectName: ""
  property bool _keyPressed: false

  signal clicked()

  readonly property bool interactive: surface.clickable && surface.enabled && !surface.disabled && !surface.busy
  readonly property bool hovered: surface.interactive && surfaceMouse.containsMouse
  readonly property bool pressed: surface.interactive && (surfaceMouse.pressed || surface._keyPressed)
  readonly property bool showFocusRing: surface.interactive && (surface.focused || surface.activeFocus)
  readonly property real targetOpacity: (surface.clickable && !surface.interactive) ? 0.5 : 1.0
  readonly property alias mouseAreaItem: surfaceMouse

  function flashPressed() {
    surface._keyPressed = true
    surfaceKeyPressTimer.restart()
  }

  function triggerWithFeedback() {
    if (!surface.interactive) return
    surface.flashPressed()
    surface.clicked()
  }

  Timer {
    id: surfaceKeyPressTimer
    interval: 80
    repeat: false
    onTriggered: surface._keyPressed = false
  }

  activeFocusOnTab: surface.interactive
  opacity: surface.targetOpacity

  Behavior on color {
    ColorAnimation { duration: 100 }
  }
  Behavior on border.color {
    ColorAnimation { duration: 100 }
  }
  Behavior on opacity {
    NumberAnimation { duration: 100 }
  }

  Keys.onReturnPressed: function(event) {
    if (surface.interactive) {
      surface.triggerWithFeedback()
      event.accepted = true
    }
  }
  Keys.onEnterPressed: function(event) {
    if (surface.interactive) {
      surface.triggerWithFeedback()
      event.accepted = true
    }
  }
  Keys.onSpacePressed: function(event) {
    if (surface.interactive) {
      surface.triggerWithFeedback()
      event.accepted = true
    }
  }

  MouseArea {
    id: surfaceMouse
    objectName: surface.mouseAreaObjectName
    anchors.fill: parent
    visible: surface.clickable
    enabled: surface.interactive && surface.visible
    hoverEnabled: surface.clickable
    cursorShape: surface.interactive ? Qt.PointingHandCursor : Qt.ArrowCursor
    onClicked: {
      if (surface.interactive) {
        surface.clicked()
      }
    }
  }
}
