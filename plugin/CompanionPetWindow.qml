import QtQuick
import QtQuick.Controls
import Quickshell
import Quickshell.Wayland
import qs.Ui
import qs.Commons as Commons
import qs.Commons
import "NotificationRouter.js" as Router
import "PetPhysics.js" as Physics

PanelWindow {
  id: petWindow

  property var shell: null
  property var store: null
  property var notifications: null
  property var avatars: null
  property bool overlayOpen: false
  property bool contextMenuOpen: false
  readonly property int petSize: Commons.Style.space(56)
  readonly property string uiFont: shell ? shell.uiFont : Commons.Style.font.family
  readonly property var visibleBubbles: notifications && notifications.visibleSpeechBubbles ? notifications.visibleSpeechBubbles : []
  readonly property int overflowBubbleCount: notifications && typeof notifications.overflowSpeechBubbleCount === "number" ? notifications.overflowSpeechBubbleCount : 0
  readonly property bool bubblesVisible: !!(shell && shell.isDetachedOnFocusedMonitor && !petWindow.overlayOpen && !petWindow.contextMenuOpen && petWindow.visibleBubbles.length > 0)
  readonly property bool hasFocusableBubbleChoices: {
    if (!petWindow.bubblesVisible) return false
    for (var i = 0; i < petWindow.visibleBubbles.length; i++) {
      var b = petWindow.visibleBubbles[i]
      if (Router.hasDiscreteBubbleChoices(b)) return true
    }
    return false
  }
  readonly property int avatarCompletedAnimationCount: avatarSprite.completedAnimationCount
  readonly property string avatarActiveClipState: avatarSprite.activeClipState
  readonly property alias trayContentRef: trayContent
  property bool focusPrimed: false
  property bool releasingKeyboardFocus: false

  Timer {
    id: focusPrimeTimer
    interval: 80
    repeat: false
    onTriggered: petWindow.focusPrimed = false
  }

  Timer {
    id: focusReleaseTimer
    interval: 50
    repeat: false
    onTriggered: petWindow.releasingKeyboardFocus = false
  }

  function primeKeyboardFocus() {
    focusReleaseTimer.stop()
    petWindow.releasingKeyboardFocus = false
    petWindow.focusPrimed = true
    focusPrimeTimer.restart()
  }

  function releaseKeyboardFocus() {
    focusPrimeTimer.stop()
    petWindow.focusPrimed = false
    petWindow.releasingKeyboardFocus = true
    focusReleaseTimer.restart()
  }

  readonly property string focusedBubbleKey: notifications ? String(notifications.focusedBubbleKey || "") : ""

  function syncFocusedBubbleFromRouter() {
    var key = petWindow.focusedBubbleKey
    if (!petWindow.bubblesVisible || key === "") {
      petWindow.clearAllBubbleFocus()
      return
    }
    for (var i = 0; i < bubbleRepeater.count; i++) {
      var item = bubbleRepeater.itemAt(i)
      if (!item) continue
      if (item.bubbleKey === key && item.hasDiscreteChoices) {
        if (item.focusChoices()) {
          petWindow.primeKeyboardFocus()
        }
      } else if (typeof item.clearChoiceFocus === "function") {
        item.clearChoiceFocus()
      }
    }
  }

  onFocusedBubbleKeyChanged: petWindow.syncFocusedBubbleFromRouter()

  function clearAllBubbleFocus() {
    for (var i = 0; i < bubbleRepeater.count; i++) {
      var item = bubbleRepeater.itemAt(i)
      if (item && typeof item.clearChoiceFocus === "function") {
        item.clearChoiceFocus()
      }
    }
  }

  // Configurable motion & display state
  readonly property bool reducedMotion: shell ? (shell.reducedMotion === true) : false
  readonly property string companionState: shell ? shell.companionState : "idle"

  // Single-output headless test seam (-1 uses Quickshell.screens.length)
  property int screenCountOverride: -1

  readonly property int effectiveScreenCount: screenCountOverride >= 0
    ? screenCountOverride
    : (Quickshell.screens ? Quickshell.screens.length : 0)

  readonly property string activeScreenName: petWindow.screen && petWindow.screen.name ? petWindow.screen.name : ""
  readonly property int fallbackBarH: Commons.Style.bar ? Commons.Style.bar.sizeHorizontal : 0
  readonly property int fallbackBarV: Commons.Style.bar ? Commons.Style.bar.sizeVertical : 0

  readonly property int bottomBarOffset: Physics.resolveBarThickness(shell ? shell.bar : null, activeScreenName, "bottom", fallbackBarH, fallbackBarV)
  readonly property int topBarOffset: Physics.resolveBarThickness(shell ? shell.bar : null, activeScreenName, "top", fallbackBarH, fallbackBarV)
  readonly property int leftBarOffset: Physics.resolveBarThickness(shell ? shell.bar : null, activeScreenName, "left", fallbackBarH, fallbackBarV)
  readonly property int rightBarOffset: Physics.resolveBarThickness(shell ? shell.bar : null, activeScreenName, "right", fallbackBarH, fallbackBarV)

  readonly property var barOffsets: ({
    left: leftBarOffset,
    right: rightBarOffset,
    top: topBarOffset,
    bottom: bottomBarOffset
  })
  readonly property var petBounds: Physics.computePetBounds(
    petWindow.width,
    petWindow.height,
    petWindow.petSize,
    barOffsets
  )
  readonly property real leftEdgeX: petBounds.left
  readonly property real rightEdgeX: petBounds.right
  readonly property real topEdgeY: petBounds.top
  readonly property real bottomEdgeY: petBounds.bottom

  // Drag & placement state
  property string petPoseOverride: ""
  property bool isDraggingPet: false
  property bool _initialPositionApplied: false
  property bool _userMovedPet: false
  property real _appliedLayoutWidth: 0
  property real _appliedLayoutHeight: 0

  readonly property alias petItemRef: petItem
  readonly property alias avatarSpriteRef: avatarSprite
  readonly property alias petMouseRef: petMouse
  readonly property alias overlayCardRef: overlayCard
  readonly property alias contextMenuCardRef: contextMenuCard
  readonly property alias detachedQuickMenuRef: detachedQuickMenu

  readonly property var smartViewportRect: {
    var margin = Commons.Style.space(12)
    var left = Math.max(0, petWindow.leftBarOffset) + margin
    var top = Math.max(0, petWindow.topBarOffset) + margin
    return {
      left: left,
      top: top,
      right: Math.max(left + 1, petWindow.width - Math.max(0, petWindow.rightBarOffset) - margin),
      bottom: Math.max(top + 1, petWindow.height - Math.max(0, petWindow.bottomBarOffset) - margin)
    }
  }
  readonly property var avatarGeometryRect: ({
    x: petItem.x,
    y: petItem.y,
    width: petItem.width,
    height: petItem.height
  })
  readonly property var overlayAnchor: Physics.computeSmartAnchorRect(
    petWindow.avatarGeometryRect,
    overlayCard.width,
    overlayCard.height,
    petWindow.smartViewportRect,
    Commons.Style.space(12)
  )
  readonly property var contextMenuAnchor: Physics.computeSmartAnchorRect(
    petWindow.avatarGeometryRect,
    contextMenuCard.width,
    contextMenuCard.height,
    petWindow.smartViewportRect,
    Commons.Style.space(10)
  )

  onBubblesVisibleChanged: {
    petWindow.syncFocusedBubbleFromRouter()
  }

  function focusOverlay() {
    var wasOpen = petWindow.overlayOpen
    petWindow.contextMenuOpen = false
    petWindow.overlayOpen = true
    if (wasOpen) {
      primeKeyboardFocus()
      Qt.callLater(function() {
        if (petWindow.overlayOpen) {
          trayContent.applyPendingFocus()
        }
      })
    }
  }

  onOverlayOpenChanged: {
    if (overlayOpen) {
      clearAllBubbleFocus()
      contextMenuOpen = false
      primeKeyboardFocus()
      Qt.callLater(function() {
        if (petWindow.overlayOpen) {
          trayContent.applyPendingFocus()
        }
      })
    } else {
      petWindow.focusPrimed = false
      focusPrimeTimer.stop()
    }
  }

  onContextMenuOpenChanged: {
    if (contextMenuOpen) {
      overlayOpen = false
    } else {
      detachedQuickMenu.avatarSubmenuOpen = false
    }
  }

  onWidthChanged: applyInitialPositionIfReady()
  onHeightChanged: applyInitialPositionIfReady()
  onBottomBarOffsetChanged: {
    if (_initialPositionApplied && !isDraggingPet && petWindow.height > 0) {
      clampToBounds()
    }
  }

  // Compute directly from live dimensions so onWidthChanged/onHeightChanged never read stale QML bindings
  function computeCurrentBounds() {
    return Physics.computePetBounds(
      petWindow.width,
      petWindow.height,
      petWindow.petSize,
      petWindow.barOffsets
    )
  }

  function clampToBounds() {
    var b = computeCurrentBounds()
    petItem.x = Physics.clampNumber(petItem.x, b.left, b.right)
    petItem.y = Physics.clampNumber(petItem.y, b.top, b.bottom)
  }

  function applyInitialPositionIfReady() {
    if (petWindow.width <= 0 || petWindow.height <= 0) return
    // Wait for Wayland layer-shell full-screen configure before locking initial placement
    var scr = petWindow.screen
    var preConfigureSize = Boolean(
      scr &&
      typeof scr.width === "number" && scr.width > 0 &&
      typeof scr.height === "number" && scr.height > 0 &&
      (petWindow.width < scr.width * 0.5 || petWindow.height < scr.height * 0.5)
    )
    if (preConfigureSize && !petWindow._userMovedPet) {
      return
    }
    var shouldReapplyInitial = !petWindow._initialPositionApplied || (
      !petWindow._userMovedPet &&
      !isDraggingPet &&
      (petWindow.width > petWindow._appliedLayoutWidth || petWindow.height > petWindow._appliedLayoutHeight)
    )
    if (shouldReapplyInitial) {
      petWindow._initialPositionApplied = true
      petWindow._appliedLayoutWidth = petWindow.width
      petWindow._appliedLayoutHeight = petWindow.height
      if (shell && typeof shell.petX === "number" && shell.petX >= 0) {
        petItem.x = shell.petX
      } else {
        petItem.x = petWindow.width - petWindow.petSize - Commons.Style.space(48)
      }
      if (shell && typeof shell.petY === "number" && shell.petY >= 0) {
        petItem.y = shell.petY
      } else {
        petItem.y = petWindow.height - petWindow.petSize - Commons.Style.space(96)
      }
    } else if (isDraggingPet) {
      return
    }
    clampToBounds()
  }

  function persistPetState() {
    petWindow._userMovedPet = true
    if (petWindow.shell && typeof petWindow.shell.updatePetPosition === "function") {
      petWindow.shell.updatePetPosition(petItem.x, petItem.y)
    }
  }

  function beginDrag() {
    petWindow._userMovedPet = true
    petWindow.isDraggingPet = true
    petWindow.petPoseOverride = "pet:drag"
  }

  function releasePet() {
    petWindow.isDraggingPet = false

    // 1. Multi-monitor horizontal edge handoff first (relative to usable horizontal edges so vertical bars never block handoff)
    var handoffThreshold = 12
    if (petWindow.effectiveScreenCount > 1 && petWindow.shell && typeof petWindow.shell.cyclePetScreen === "function") {
      var handoffDir = ""
      if (petItem.x >= petWindow.rightEdgeX - handoffThreshold) {
        handoffDir = "right"
      } else if (petItem.x <= petWindow.leftEdgeX + handoffThreshold) {
        handoffDir = "left"
      }
      if (handoffDir !== "") {
        petWindow.shell.cyclePetScreen()
        petItem.x = handoffDir === "right"
          ? Math.max(petWindow.leftEdgeX, Commons.Style.space(20))
          : Math.min(petWindow.rightEdgeX, Math.max(Commons.Style.space(20), petWindow.width - petItem.width - Commons.Style.space(24)))
        petWindow.petPoseOverride = ""
        persistPetState()
        return "handoff-" + handoffDir
      }
    }

    // 2. Free placement: stay strictly where dropped within screen bounds (no gravity or slide)
    petWindow.petPoseOverride = ""
    clampToBounds()
    persistPetState()
    return "settled"
  }

  Connections {
    target: petWindow.notifications
    function onCompletedTurnAnimationTriggered(subjectId) {
      avatarSprite.triggerCompletedTurnAnimation()
    }
  }

  visible: shell ? shell.detached : false
  screen: shell && shell.petScreen ? shell.petScreen : (Quickshell.screens.length > 0 ? Quickshell.screens[0] : null)
  color: "transparent"
  exclusionMode: ExclusionMode.Ignore

  WlrLayershell.namespace: "tomigarchy-pet"
  WlrLayershell.layer: WlrLayer.Top
  WlrLayershell.keyboardFocus: petWindow.releasingKeyboardFocus
    ? WlrKeyboardFocus.None
    : (petWindow.focusPrimed
      ? WlrKeyboardFocus.Exclusive
      : ((overlayOpen || contextMenuOpen || hasFocusableBubbleChoices) ? WlrKeyboardFocus.OnDemand : WlrKeyboardFocus.None))

  anchors {
    top: true
    bottom: true
    left: true
    right: true
  }

  mask: Region {
    Region { item: petItem }
    Region { item: petWindow.bubblesVisible ? speechBubbleStack : null }
    Region { item: petAnchoredToast.visible ? petAnchoredToast : null }
    Region { item: petWindow.overlayOpen ? overlayCard : null }
    Region { item: petWindow.contextMenuOpen ? contextMenuCard : null }
    Region { item: (petWindow.overlayOpen || petWindow.contextMenuOpen) ? dismissArea : null }
  }

  // Outside-click dismissal for the detached pet overlay & quick context menu
  MouseArea {
    id: dismissArea
    anchors.fill: parent
    visible: petWindow.overlayOpen || petWindow.contextMenuOpen
    acceptedButtons: Qt.AllButtons
    hoverEnabled: true
    onClicked: {
      petWindow.overlayOpen = false
      petWindow.contextMenuOpen = false
    }
  }

  // ---------------------------------------------------- Floating Avatar Pet
  Item {
    id: petItem
    width: petWindow.petSize
    height: petWindow.petSize
    z: 10

    Component.onCompleted: {
      if (petWindow.width > 0 && petWindow.height > 0) {
        petWindow.applyInitialPositionIfReady()
      } else {
        if (shell && typeof shell.petX === "number" && shell.petX >= 0) {
          petItem.x = shell.petX
        } else {
          petItem.x = Math.max(Commons.Style.space(20), Commons.Style.space(800))
        }
        if (shell && typeof shell.petY === "number" && shell.petY >= 0) {
          petItem.y = shell.petY
        } else {
          petItem.y = Math.max(Commons.Style.space(20), Commons.Style.space(500))
        }
      }
    }

    // Borderless transparent avatar container (no rectangular chrome or background box)
    CompanionAvatar {
      id: avatarSprite
      anchors.centerIn: parent
      manifest: petWindow.avatars ? petWindow.avatars.activeAvatarManifest : null
      stateName: petWindow.petPoseOverride !== ""
        ? petWindow.petPoseOverride
        : petWindow.companionState
      activityHint: petWindow.shell ? petWindow.shell.companionActivityHint : ""
      reducedMotion: petWindow.reducedMotion
      targetSize: petWindow.petSize
    }

    // Unread counter badge
    CompanionBadge {
      anchors.top: parent.top
      anchors.right: parent.right
      anchors.topMargin: -Commons.Style.space(2)
      anchors.rightMargin: -Commons.Style.space(2)
      count: petWindow.shell ? petWindow.shell.unreadCount : 0
      stateName: petWindow.companionState
      fontFamily: petWindow.uiFont
    }

    // Drag and Click Controller
    MouseArea {
      id: petMouse
      objectName: "detachedPetMouseArea"
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: (drag.active || petWindow.isDraggingPet) ? Qt.ClosedHandCursor : Qt.OpenHandCursor
      acceptedButtons: Qt.LeftButton | Qt.RightButton

      drag.target: petItem
      drag.axis: Drag.XAndYAxis
      drag.minimumX: petWindow.leftEdgeX
      drag.maximumX: petWindow.rightEdgeX
      drag.minimumY: petWindow.topEdgeY
      drag.maximumY: petWindow.bottomEdgeY

      property real startX: 0
      property real startY: 0
      property bool wasDragged: false

      Timer {
        id: clickDebounceTimer
        interval: 220
        repeat: false
        onTriggered: {
          petWindow.contextMenuOpen = false
          petWindow.overlayOpen = !petWindow.overlayOpen
        }
      }

      onPressed: function(mouse) {
        wasDragged = false
        if (mouse && mouse.button === Qt.RightButton) {
          return
        }
        startX = petItem.x
        startY = petItem.y
      }

      onPositionChanged: function(mouse) {
        if (!pressed) return
        if (mouse && (mouse.buttons & Qt.LeftButton) === 0) return
        if (!wasDragged && (Math.abs(petItem.x - startX) > 4 || Math.abs(petItem.y - startY) > 4)) {
          wasDragged = true
          clickDebounceTimer.stop()
          petWindow.beginDrag()
        }
      }

      onReleased: function(mouse) {
        if (mouse && mouse.button === Qt.RightButton) {
          return
        }
        if (wasDragged) {
          petWindow.releasePet()
        }
      }

      onCanceled: {
        petWindow.isDraggingPet = false
        if (petWindow.petPoseOverride === "pet:drag") {
          petWindow.petPoseOverride = ""
        }
      }

      onClicked: function(mouse) {
        petWindow.handlePetClick(mouse ? mouse.button : Qt.LeftButton)
      }

      onDoubleClicked: function(mouse) {
        petWindow.handlePetDoubleClick(mouse ? mouse.button : Qt.LeftButton)
      }
    }
  }

  function handlePetClick(button) {
    if (button === Qt.RightButton) {
      clickDebounceTimer.stop()
      petWindow.overlayOpen = false
      petWindow.contextMenuOpen = !petWindow.contextMenuOpen
      return
    }
    if (button === Qt.LeftButton && !petMouse.wasDragged) {
      petWindow.contextMenuOpen = false
      clickDebounceTimer.restart()
    }
  }

  function handlePetDoubleClick(button) {
    if (button !== Qt.LeftButton) return
    clickDebounceTimer.stop()
    petWindow.overlayOpen = false
    petWindow.contextMenuOpen = false
    if (petWindow.shell && typeof petWindow.shell.dock === "function") {
      petWindow.shell.dock()
    }
  }

  // --------------------------------------------- Detached Speech Bubbles
  Column {
    id: speechBubbleStack
    objectName: "speechBubbleStack"
    visible: petWindow.bubblesVisible
    z: 15
    spacing: Commons.Style.space(6)
    width: Math.min(Math.max(Commons.Style.space(220), petWindow.width - Commons.Style.space(32)), Commons.Style.space(310))

    x: Math.max(
      Commons.Style.space(16),
      Math.min(
        Math.max(Commons.Style.space(16), petWindow.width - width - Commons.Style.space(16)),
        petItem.x + petItem.width / 2 - width / 2
      )
    )
    y: (petItem.y - implicitHeight - Commons.Style.space(10) >= Commons.Style.space(12))
      ? (petItem.y - implicitHeight - Commons.Style.space(10))
      : Math.min(
          Math.max(Commons.Style.space(12), petWindow.height - implicitHeight - Commons.Style.space(12)),
          petItem.y + petItem.height + Commons.Style.space(10)
        )

    Repeater {
      id: bubbleRepeater
      model: petWindow.visibleBubbles
      onItemAdded: function(index, item) {
        if (petWindow.bubblesVisible && item && petWindow.focusedBubbleKey !== "" && item.bubbleKey === petWindow.focusedBubbleKey) {
          Qt.callLater(function() {
            if (!petWindow || !bubbleRepeater) return
            petWindow.syncFocusedBubbleFromRouter()
          })
        }
      }

      CompanionSpeechBubble {
        required property var modelData
        width: speechBubbleStack.width
        bubble: modelData
        store: petWindow.store
        notifications: petWindow.notifications
        uiFont: petWindow.uiFont
        onBubbleClicked: function(subjectId, bubbleKey) {
          if (petWindow.notifications && typeof petWindow.notifications.openChatFromBubble === "function") {
            petWindow.notifications.openChatFromBubble(subjectId, bubbleKey)
          }
        }
        onDismissRequested: function(bubbleKey) {
          if (petWindow.notifications && typeof petWindow.notifications.dismissSpeechBubble === "function") {
            petWindow.notifications.dismissSpeechBubble(bubbleKey)
          }
        }
        onFocusReleased: {
          if (petWindow.notifications && typeof petWindow.notifications.clearBubbleChoicesFocus === "function") {
            petWindow.notifications.clearBubbleChoicesFocus()
          }
          petWindow.releaseKeyboardFocus()
        }
      }
    }

    Rectangle {
      id: overflowBadge
      objectName: "speechBubbleOverflowBadge"
      visible: petWindow.overflowBubbleCount > 0
      anchors.right: parent.right
      height: Commons.Style.space(22)
      width: overflowText.implicitWidth + Commons.Style.space(14)
      radius: Commons.Style.space(11)
      color: Commons.Color.popups ? Commons.Color.popups.background : Commons.Color.background
      border.width: 1
      border.color: Commons.Color.accent

      Text {
        id: overflowText
        anchors.centerIn: parent
        text: "+" + petWindow.overflowBubbleCount + " more"
        color: Commons.Color.accent
        font.family: petWindow.uiFont
        font.pixelSize: Commons.Style.font.caption
        font.bold: true
      }

      MouseArea {
        objectName: "speechBubbleOverflowMouse"
        anchors.fill: parent
        cursorShape: Qt.PointingHandCursor
        onClicked: {
          if (petWindow.shell && typeof petWindow.shell.openChatsMenuFromBubbleOverflow === "function") {
            petWindow.shell.openChatsMenuFromBubbleOverflow()
          }
        }
      }
    }
  }

  component DetachedPopupSurface: Rectangle {
    color: Commons.Color.popups ? Commons.Color.popups.background : Commons.Color.background
    radius: Commons.Style.cornerRadius
    border.width: 1
    border.color: Commons.Color.popups ? Commons.Color.popups.border : Commons.Util.alpha(Commons.Color.foreground, 0.12)

    // Absorb clicks inside surface so they don't trigger outside dismissArea
    MouseArea {
      anchors.fill: parent
      onClicked: function(mouse) { /* absorb */ }
    }
  }

  // --------------------------------------------- Detached Companion Overlay
  DetachedPopupSurface {
    id: overlayCard
    objectName: "detachedOverlayCard"
    visible: petWindow.overlayOpen
    z: 20

    width: Math.min(Math.max(Commons.Style.space(220), petWindow.smartViewportRect.right - petWindow.smartViewportRect.left), Commons.Style.space(440))
    height: Math.min(Math.max(Commons.Style.space(240), petWindow.smartViewportRect.bottom - petWindow.smartViewportRect.top), Commons.Style.space(560))

    // 4-quadrant smart anchoring around the floating avatar
    x: petWindow.overlayAnchor.x
    y: petWindow.overlayAnchor.y

    CompanionTrayContent {
      id: trayContent
      anchors.fill: parent
      anchors.margins: Commons.Style.space(12)
      shell: petWindow.shell
      store: petWindow.store
      notifications: petWindow.notifications
      avatars: petWindow.avatars
      onCloseRequested: petWindow.overlayOpen = false
    }
  }

  // ----------------------------------------- Detached Quick Context Menu
  DetachedPopupSurface {
    id: contextMenuCard
    objectName: "detachedContextMenuCard"
    visible: petWindow.contextMenuOpen
    z: 25

    width: Math.min(Math.max(Commons.Style.space(180), petWindow.smartViewportRect.right - petWindow.smartViewportRect.left), Commons.Style.space(248))
    height: Math.min(
      Math.max(Commons.Style.space(80), petWindow.smartViewportRect.bottom - petWindow.smartViewportRect.top),
      detachedQuickMenu.implicitHeight + Commons.Style.space(12)
    )

    // 4-quadrant smart anchoring around the floating avatar
    x: petWindow.contextMenuAnchor.x
    y: petWindow.contextMenuAnchor.y

    CompanionQuickContextMenu {
      id: detachedQuickMenu
      anchors.left: parent.left
      anchors.right: parent.right
      anchors.top: parent.top
      anchors.margins: Commons.Style.space(6)
      shell: petWindow.shell
      store: petWindow.store
      avatars: petWindow.avatars
      detached: true
      screenCount: petWindow.effectiveScreenCount
      uiFont: petWindow.uiFont
      onCloseRequested: petWindow.contextMenuOpen = false
    }
  }

  // -------------------------------------- Closed-Card Pet-Anchored Toast Pill
  CompanionToast {
    id: petAnchoredToast
    objectName: "petAnchoredToast"
    mouseAreaObjectName: "petAnchoredToastMouseArea"
    z: 30
    uiFont: petWindow.uiFont
    maxWidth: Math.min(Commons.Style.space(280), Math.max(Commons.Style.space(180), petWindow.smartViewportRect.right - petWindow.smartViewportRect.left))
    toastData: {
      if (petWindow.overlayOpen || !petWindow.store || !petWindow.store.activeToast) return null
      var t = petWindow.store.activeToast
      return t
    }
    x: Math.max(
      petWindow.smartViewportRect.left,
      Math.min(
        Math.max(petWindow.smartViewportRect.left, petWindow.smartViewportRect.right - width),
        petItem.x + petItem.width / 2 - width / 2
      )
    )
    y: {
      var topAnchorY = petWindow.bubblesVisible ? speechBubbleStack.y : petItem.y
      var aboveY = topAnchorY - height - Commons.Style.space(8)
      if (aboveY >= petWindow.smartViewportRect.top) {
        return aboveY
      }
      return Math.min(
        Math.max(petWindow.smartViewportRect.top, petWindow.smartViewportRect.bottom - height),
        petItem.y + petItem.height + Commons.Style.space(8)
      )
    }
    onDismissRequested: {
      if (petWindow.store && typeof petWindow.store.dismissToast === "function") {
        petWindow.store.dismissToast()
      }
    }
  }
}
