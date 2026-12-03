import QtQuick
import QtQuick.Controls
import Quickshell
import Quickshell.Wayland
import qs.Ui
import qs.Commons as Commons
import qs.Commons
import "AvatarLoader.js" as Helpers
import "NotificationRouter.js" as Router
import "PetPhysics.js" as Physics

PanelWindow {
  id: petWindow

  property var controller: null
  property bool overlayOpen: false
  property bool contextMenuOpen: false
  readonly property bool petLocked: controller ? (controller.petLocked === true) : false
  readonly property int petSize: Commons.Style.space(56)
  readonly property string uiFont: controller ? controller.uiFont : Commons.Style.font.family
  readonly property var visibleBubbles: controller && controller.visibleSpeechBubbles ? controller.visibleSpeechBubbles : []
  readonly property int overflowBubbleCount: controller && typeof controller.overflowSpeechBubbleCount === "number" ? controller.overflowSpeechBubbleCount : 0
  readonly property bool bubblesVisible: !!(controller && controller.isDetachedOnFocusedMonitor && !petWindow.overlayOpen && !petWindow.contextMenuOpen && petWindow.visibleBubbles.length > 0)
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

  readonly property string focusedBubbleKey: controller ? String(controller.focusedBubbleKey || "") : ""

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

  // Configurable physics & motion state
  readonly property string petPhysicsMode: controller ? Physics.normalizePetPhysicsMode(controller.petPhysicsMode) : "free"
  readonly property string petPerchedEdge: controller ? Physics.normalizePetPerchedEdge(controller.petPerchedEdge) : "bottom"
  readonly property bool petStrollEnabled: controller ? (controller.petStrollEnabled === true) : false
  readonly property bool reducedMotion: controller ? (controller.reducedMotion === true) : false
  readonly property string companionState: controller ? controller.companionState : "idle"

  // Single-output headless test seam (-1 uses Quickshell.screens.length)
  property int screenCountOverride: -1
  readonly property int strollMinIntervalMs: 25000
  readonly property int strollMaxIntervalMs: 45000

  readonly property int effectiveScreenCount: screenCountOverride >= 0
    ? screenCountOverride
    : (Quickshell.screens ? Quickshell.screens.length : 0)

  readonly property string activeScreenName: petWindow.screen && petWindow.screen.name ? petWindow.screen.name : ""
  readonly property int fallbackBarH: Commons.Style.bar ? Commons.Style.bar.sizeHorizontal : 0
  readonly property int fallbackBarV: Commons.Style.bar ? Commons.Style.bar.sizeVertical : 0

  readonly property int bottomBarOffset: Physics.resolveBarThickness(controller ? controller.bar : null, activeScreenName, "bottom", fallbackBarH, fallbackBarV)
  readonly property int topBarOffset: Physics.resolveBarThickness(controller ? controller.bar : null, activeScreenName, "top", fallbackBarH, fallbackBarV)
  readonly property int leftBarOffset: Physics.resolveBarThickness(controller ? controller.bar : null, activeScreenName, "left", fallbackBarH, fallbackBarV)
  readonly property int rightBarOffset: Physics.resolveBarThickness(controller ? controller.bar : null, activeScreenName, "right", fallbackBarH, fallbackBarV)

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
  readonly property real floorY: petBounds.bottom

  // Physics simulation state
  property string petPoseOverride: ""
  property real velocityX: 0
  property real velocityY: 0
  property bool physicsActive: false
  property string physicsModeActive: ""
  property bool strollingActive: false
  property real strollTargetX: 0
  property bool isDraggingPet: false
  property bool _initialPositionApplied: false
  property bool _userMovedPet: false
  property bool _edgeAnchored: true
  property real _appliedLayoutWidth: 0
  property real _appliedLayoutHeight: 0
  property double _lastPhysicsMs: 0
  property double _freeSettleStartMs: 0
  property double _lastStrollStepMs: 0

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

  readonly property bool canAutonomousStroll: Boolean(
    controller &&
    controller.detached === true &&
    !petLocked &&
    petPhysicsMode === "perch" &&
    petPerchedEdge === "bottom" &&
    Math.abs(petItem.y - petWindow.floorY) <= 2 &&
    petStrollEnabled &&
    !reducedMotion &&
    !overlayOpen &&
    !contextMenuOpen &&
    !petMouse.containsMouse &&
    !isDraggingPet &&
    !physicsActive &&
    !landPoseTimer.running &&
    companionState === "idle" &&
    petWindow.width > petWindow.petSize + 40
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
      stopStroll()
      primeKeyboardFocus()
      Qt.callLater(function() {
        if (petWindow.overlayOpen) {
          trayContent.applyPendingFocus()
        }
      })
    } else {
      petWindow.focusPrimed = false
      focusPrimeTimer.stop()
      syncStrollSchedule()
    }
  }

  onContextMenuOpenChanged: {
    if (contextMenuOpen) {
      overlayOpen = false
      stopStroll()
    } else {
      detachedQuickMenu.avatarSubmenuOpen = false
      syncStrollSchedule()
    }
  }

  onPetLockedChanged: {
    if (petLocked) {
      stopStroll()
      stopPhysics()
      isDraggingPet = false
      if (petPoseOverride === "pet:drag") {
        petPoseOverride = ""
      }
    } else {
      syncStrollSchedule()
    }
  }

  onCanAutonomousStrollChanged: {
    if (!canAutonomousStroll) {
      stopStroll()
    } else {
      syncStrollSchedule()
    }
  }

  onWidthChanged: applyInitialPositionIfReady()
  onHeightChanged: applyInitialPositionIfReady()
  onBottomBarOffsetChanged: {
    if (_initialPositionApplied && !isDraggingPet && !physicsActive && petPhysicsMode === "perch" && petPerchedEdge === "bottom" && petWindow.height > 0) {
      petItem.y = petWindow.floorY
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

  function snapToEdge(edge, bounds) {
    if (edge === "bottom") {
      petItem.y = bounds.bottom
    } else if (edge === "top") {
      petItem.y = bounds.top
    } else if (edge === "left") {
      petItem.x = bounds.left
    } else if (edge === "right") {
      petItem.x = bounds.right
    }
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
    var b = computeCurrentBounds()
    var shouldReapplyInitial = !petWindow._initialPositionApplied || (
      !petWindow._userMovedPet &&
      !isDraggingPet &&
      !physicsActive &&
      !strollingActive &&
      (petWindow.width > petWindow._appliedLayoutWidth || petWindow.height > petWindow._appliedLayoutHeight)
    )
    if (shouldReapplyInitial) {
      petWindow._initialPositionApplied = true
      petWindow._appliedLayoutWidth = petWindow.width
      petWindow._appliedLayoutHeight = petWindow.height
      petWindow._edgeAnchored = (petWindow.petPhysicsMode === "perch")
      if (controller && typeof controller.petX === "number" && controller.petX >= 0) {
        petItem.x = controller.petX
      } else {
        petItem.x = petWindow.width - petWindow.petSize - Commons.Style.space(48)
      }
      if (controller && typeof controller.petY === "number" && controller.petY >= 0) {
        petItem.y = controller.petY
      } else {
        petItem.y = petWindow.height - petWindow.petSize - Commons.Style.space(96)
      }
    } else if (isDraggingPet || physicsActive) {
      return
    }
    if (petWindow.petPhysicsMode === "perch" && petWindow._edgeAnchored) {
      snapToEdge(petWindow.petPerchedEdge, b)
    }
    clampToBounds()
    syncStrollSchedule()
  }

  function persistPetState(edge) {
    petWindow._userMovedPet = true
    if (petWindow.controller && typeof petWindow.controller.updatePetPosition === "function") {
      if (edge) {
        petWindow.controller.updatePetPosition(petItem.x, petItem.y, edge)
      } else {
        petWindow.controller.updatePetPosition(petItem.x, petItem.y)
      }
    }
  }

  function triggerLandPose() {
    var manifest = petWindow.controller ? petWindow.controller.activeAvatarManifest : null
    petWindow.petPoseOverride = "pet:land"
    if (petWindow.controller && typeof petWindow.controller.playAvatarStateSound === "function") {
      petWindow.controller.playAvatarStateSound("pet:land")
    }
    landPoseTimer.interval = Helpers.resolveAnimationDurationMs(manifest, "pet:land", 180)
    landPoseTimer.restart()
  }

  function stopLandPose() {
    landPoseTimer.stop()
    if (petWindow.petPoseOverride === "pet:land") {
      petWindow.petPoseOverride = ""
    }
  }

  function stopPhysics() {
    physicsTimer.stop()
    petWindow.physicsActive = false
    petWindow.physicsModeActive = ""
    petWindow.velocityX = 0
    petWindow.velocityY = 0
    if (petWindow.petPoseOverride === "pet:fall") {
      petWindow.petPoseOverride = ""
    }
  }

  function stopStroll() {
    strollScheduleTimer.stop()
    strollStepTimer.stop()
    if (petWindow.strollingActive) {
      petWindow.strollingActive = false
      if (petWindow.petPoseOverride === "pet:walk_left" || petWindow.petPoseOverride === "pet:walk_right") {
        petWindow.petPoseOverride = ""
      }
    }
  }

  function syncStrollSchedule() {
    if (!petWindow.canAutonomousStroll) {
      stopStroll()
      return
    }
    if (petWindow.strollingActive || strollScheduleTimer.running) {
      return
    }
    var minMs = Math.max(50, petWindow.strollMinIntervalMs)
    var maxMs = Math.max(minMs, petWindow.strollMaxIntervalMs)
    strollScheduleTimer.interval = minMs + Math.floor(Math.random() * (maxMs - minMs + 1))
    strollScheduleTimer.restart()
  }

  function startAutonomousStroll(forcedDirection, forcedDistance) {
    if (!petWindow.canAutonomousStroll) {
      stopStroll()
      return false
    }
    var leftRoom = petItem.x - petWindow.leftEdgeX
    var rightRoom = petWindow.rightEdgeX - petItem.x
    var minDist = 40
    var maxDist = 120
    var dist = (typeof forcedDistance === "number" && forcedDistance > 0)
      ? Physics.clampNumber(forcedDistance, minDist, maxDist)
      : (minDist + Math.random() * (maxDist - minDist))

    var dir = (forcedDirection === -1 || forcedDirection === 1)
      ? forcedDirection
      : (Math.random() < 0.5 ? -1 : 1)

    if (dir < 0 && leftRoom < minDist && rightRoom >= minDist) {
      dir = 1
    } else if (dir > 0 && rightRoom < minDist && leftRoom >= minDist) {
      dir = -1
    }

    var targetX = Physics.clampNumber(petItem.x + dir * dist, petWindow.leftEdgeX, petWindow.rightEdgeX)
    if (Math.abs(targetX - petItem.x) < 4) {
      syncStrollSchedule()
      return false
    }

    petWindow.strollTargetX = targetX
    petWindow.strollingActive = true
    petWindow.petPoseOverride = (targetX < petItem.x) ? "pet:walk_left" : "pet:walk_right"
    petWindow._lastStrollStepMs = Date.now()
    strollStepTimer.restart()
    return true
  }

  function beginDrag() {
    if (petWindow.petLocked) return
    petWindow._userMovedPet = true
    stopPhysics()
    stopStroll()
    stopLandPose()
    petWindow.isDraggingPet = true
    petWindow.petPoseOverride = "pet:drag"
  }

  function releasePet(vx, vy) {
    petWindow.isDraggingPet = false
    var throwVx = Physics.clampNumber(typeof vx === "number" && isFinite(vx) ? vx : 0, -1800, 1800)
    var throwVy = Physics.clampNumber(typeof vy === "number" && isFinite(vy) ? vy : 0, -1800, 1800)

    // 1. Multi-monitor horizontal edge handoff first (relative to usable horizontal edges so vertical bars never block handoff)
    var handoffThreshold = 12
    if (petWindow.effectiveScreenCount > 1 && petWindow.controller && typeof petWindow.controller.cyclePetScreen === "function") {
      var handoffDir = ""
      if (petItem.x >= petWindow.rightEdgeX - handoffThreshold) {
        handoffDir = "right"
      } else if (petItem.x <= petWindow.leftEdgeX + handoffThreshold) {
        handoffDir = "left"
      }
      if (handoffDir !== "") {
        petWindow.controller.cyclePetScreen()
        petItem.x = handoffDir === "right"
          ? Math.max(petWindow.leftEdgeX, Commons.Style.space(20))
          : Math.min(petWindow.rightEdgeX, Math.max(Commons.Style.space(20), petWindow.width - petItem.width - Commons.Style.space(24)))
        petWindow.petPoseOverride = ""
        var nextEdge = ""
        if (petWindow.petPhysicsMode === "perch" && (petWindow.petPerchedEdge === "left" || petWindow.petPerchedEdge === "right")) {
          nextEdge = handoffDir === "right" ? "left" : "right"
          petWindow.controller.petPerchedEdge = nextEdge
          petWindow._edgeAnchored = true
        } else {
          // Preserve mid-air vertical position if the target monitor has different dimensions
          petWindow._edgeAnchored = false
        }
        persistPetState(nextEdge)
        syncStrollSchedule()
        return "handoff-" + handoffDir
      }
    }

    // 2. Free-float mode: damped 2D inertia settle within screen bounds without gravity drop
    if (petWindow.petPhysicsMode === "free") {
      petWindow.petPoseOverride = ""
      clampToBounds()
      if (petWindow.reducedMotion || Math.hypot(throwVx, throwVy) < 15) {
        stopPhysics()
        persistPetState()
        return "free-settled"
      }
      petWindow.velocityX = throwVx
      petWindow.velocityY = throwVy
      petWindow.physicsModeActive = "free"
      petWindow.physicsActive = true
      petWindow._lastPhysicsMs = Date.now()
      petWindow._freeSettleStartMs = petWindow._lastPhysicsMs
      physicsTimer.restart()
      return "free-inertia"
    }

    // 3. Perch mode: check top/left/right magnetic edge latching within 24px
    var latchedEdge = Physics.detectPerchEdgeLatch(petItem.x, petItem.y, petWindow.petBounds, 24)
    if (latchedEdge !== "") {
      stopPhysics()
      petWindow._edgeAnchored = true
      snapToEdge(latchedEdge, petWindow.petBounds)
      clampToBounds()
      if (petWindow.controller) {
        petWindow.controller.petPerchedEdge = latchedEdge
      }
      triggerLandPose()
      persistPetState(latchedEdge)
      return "latched-" + latchedEdge
    }

    // 4. Perch mode: gravity drop onto the bar-aware bottom floor
    if (petWindow.controller) {
      petWindow.controller.petPerchedEdge = "bottom"
    }
    petItem.x = Physics.clampNumber(petItem.x, petWindow.leftEdgeX, petWindow.rightEdgeX)
    if (petItem.y >= petWindow.floorY && throwVy >= 0) {
      stopPhysics()
      petWindow._edgeAnchored = true
      petItem.y = petWindow.floorY
      triggerLandPose()
      persistPetState("bottom")
      return "landed-bottom"
    }

    petWindow.velocityX = throwVx
    petWindow.velocityY = throwVy
    petWindow.petPoseOverride = "pet:fall"
    petWindow.physicsModeActive = "perch"
    petWindow.physicsActive = true
    petWindow._lastPhysicsMs = Date.now()
    physicsTimer.restart()
    return "falling"
  }

  Timer {
    id: landPoseTimer
    interval: 180
    repeat: false
    onTriggered: {
      if (petWindow.petPoseOverride === "pet:land") {
        petWindow.petPoseOverride = ""
      }
      petWindow.syncStrollSchedule()
    }
  }

  Timer {
    id: physicsTimer
    interval: 16
    repeat: true
    onTriggered: {
      if (!petWindow.physicsActive) {
        physicsTimer.stop()
        return
      }
      var now = Date.now()
      var dt = Physics.computeStepDt(petWindow._lastPhysicsMs, now)
      petWindow._lastPhysicsMs = now

      if (petWindow.physicsModeActive === "free") {
        var freeStep = Physics.stepFreeInertia(petItem.x, petItem.y, petWindow.velocityX, petWindow.velocityY, dt, petWindow.petBounds)
        petItem.x = freeStep.x
        petItem.y = freeStep.y
        petWindow.velocityX = freeStep.vx
        petWindow.velocityY = freeStep.vy
        if (Math.hypot(petWindow.velocityX, petWindow.velocityY) < 15 || (now - petWindow._freeSettleStartMs) >= 420) {
          petWindow.stopPhysics()
          petWindow.persistPetState()
        }
        return
      }

      var perchStep = Physics.stepPerchGravity(petItem.x, petItem.y, petWindow.velocityX, petWindow.velocityY, dt, petWindow.petBounds)
      petItem.x = perchStep.x
      petItem.y = perchStep.y
      petWindow.velocityX = perchStep.vx
      petWindow.velocityY = perchStep.vy
      if (perchStep.landed) {
        petWindow.stopPhysics()
        petWindow._edgeAnchored = true
        petWindow.triggerLandPose()
        petWindow.persistPetState("bottom")
      }
    }
  }

  Timer {
    id: strollScheduleTimer
    interval: 30000
    repeat: false
    onTriggered: {
      petWindow.startAutonomousStroll(0, 0)
    }
  }

  Timer {
    id: strollStepTimer
    interval: 16
    repeat: true
    onTriggered: {
      if (!petWindow.strollingActive || !petWindow.canAutonomousStroll) {
        petWindow.stopStroll()
        return
      }
      var now = Date.now()
      var dt = Physics.computeStepDt(petWindow._lastStrollStepMs, now)
      petWindow._lastStrollStepMs = now

      var step = 28.0 * dt
      var delta = petWindow.strollTargetX - petItem.x
      if (Math.abs(delta) <= step) {
        petItem.x = Physics.clampNumber(petWindow.strollTargetX, petWindow.leftEdgeX, petWindow.rightEdgeX)
        petWindow.stopStroll()
        petWindow.persistPetState("bottom")
        petWindow.syncStrollSchedule()
        return
      }
      petItem.x = Physics.clampNumber(petItem.x + (delta > 0 ? step : -step), petWindow.leftEdgeX, petWindow.rightEdgeX)
    }
  }

  Connections {
    target: petWindow.controller
    function onCompletedTurnAnimationTriggered(subjectId) {
      avatarSprite.triggerCompletedTurnAnimation()
    }
  }

  visible: controller ? controller.detached : false
  screen: controller && controller.petScreen ? controller.petScreen : (Quickshell.screens.length > 0 ? Quickshell.screens[0] : null)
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
        if (controller && typeof controller.petX === "number" && controller.petX >= 0) {
          petItem.x = controller.petX
        } else {
          petItem.x = Math.max(Commons.Style.space(20), Commons.Style.space(800))
        }
        if (controller && typeof controller.petY === "number" && controller.petY >= 0) {
          petItem.y = controller.petY
        } else {
          petItem.y = Math.max(Commons.Style.space(20), Commons.Style.space(500))
        }
      }
    }

    // Borderless transparent avatar container (no rectangular chrome or background box)
    CompanionAvatar {
      id: avatarSprite
      anchors.centerIn: parent
      manifest: petWindow.controller ? petWindow.controller.activeAvatarManifest : null
      stateName: petWindow.petPoseOverride !== ""
        ? petWindow.petPoseOverride
        : (petWindow.controller ? petWindow.controller.companionState : "idle")
      activityHint: petWindow.controller ? petWindow.controller.companionActivityHint : ""
      reducedMotion: petWindow.reducedMotion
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
      objectName: "detachedPetMouseArea"
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: petWindow.petLocked
        ? Qt.PointingHandCursor
        : ((drag.active || petWindow.isDraggingPet) ? Qt.ClosedHandCursor : Qt.OpenHandCursor)
      acceptedButtons: Qt.LeftButton | Qt.RightButton

      drag.target: petWindow.petLocked ? null : petItem
      drag.axis: Drag.XAndYAxis
      drag.minimumX: petWindow.leftEdgeX
      drag.maximumX: petWindow.rightEdgeX
      drag.minimumY: petWindow.topEdgeY
      drag.maximumY: petWindow.floorY

      property real startX: 0
      property real startY: 0
      property real lastSampleX: 0
      property real lastSampleY: 0
      property double lastSampleMs: 0
      property real sampledVx: 0
      property real sampledVy: 0
      property bool wasDragged: false

      onContainsMouseChanged: {
        if (containsMouse) {
          petWindow.stopStroll()
        } else {
          petWindow.syncStrollSchedule()
        }
      }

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
        petWindow.stopStroll()
        wasDragged = false
        if (mouse && mouse.button === Qt.RightButton) {
          return
        }
        if (petWindow.petLocked) {
          return
        }
        petWindow.stopPhysics()
        petWindow.stopLandPose()
        startX = petItem.x
        startY = petItem.y
        lastSampleX = petItem.x
        lastSampleY = petItem.y
        lastSampleMs = Date.now()
        sampledVx = 0
        sampledVy = 0
      }

      onPositionChanged: function(mouse) {
        if (!pressed || petWindow.petLocked) return
        if (mouse && (mouse.buttons & Qt.LeftButton) === 0) return
        var now = Date.now()
        if (!wasDragged && (Math.abs(petItem.x - startX) > 4 || Math.abs(petItem.y - startY) > 4)) {
          wasDragged = true
          clickDebounceTimer.stop()
          petWindow.beginDrag()
        }
        var dtMs = now - lastSampleMs
        if (dtMs > 0) {
          var instVx = ((petItem.x - lastSampleX) * 1000.0) / dtMs
          var instVy = ((petItem.y - lastSampleY) * 1000.0) / dtMs
          sampledVx = Physics.clampNumber(sampledVx * 0.35 + instVx * 0.65, -1800, 1800)
          sampledVy = Physics.clampNumber(sampledVy * 0.35 + instVy * 0.65, -1800, 1800)
          lastSampleX = petItem.x
          lastSampleY = petItem.y
          lastSampleMs = now
        }
      }

      onReleased: function(mouse) {
        if (mouse && mouse.button === Qt.RightButton) {
          return
        }
        if (wasDragged && !petWindow.petLocked) {
          var staleMs = Date.now() - lastSampleMs
          var releaseVx = staleMs > 120 ? 0 : sampledVx
          var releaseVy = staleMs > 120 ? 0 : sampledVy
          petWindow.releasePet(releaseVx, releaseVy)
        } else if (!petWindow.petLocked && petWindow.petPhysicsMode === "perch" && petWindow.petPerchedEdge === "bottom" && petItem.y < petWindow.floorY - 1) {
          petWindow.releasePet(0, 0)
        } else {
          petWindow.syncStrollSchedule()
        }
      }

      onCanceled: {
        petWindow.isDraggingPet = false
        if (petWindow.petPoseOverride === "pet:drag") {
          petWindow.petPoseOverride = ""
        }
        petWindow.syncStrollSchedule()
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
    petWindow.stopStroll()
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
    petWindow.stopStroll()
    petWindow.stopPhysics()
    petWindow.overlayOpen = false
    petWindow.contextMenuOpen = false
    if (petWindow.controller && typeof petWindow.controller.dock === "function") {
      petWindow.controller.dock()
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
        controller: petWindow.controller
        uiFont: petWindow.uiFont
        onBubbleClicked: function(subjectId, bubbleKey) {
          if (petWindow.controller && typeof petWindow.controller.openChatFromBubble === "function") {
            petWindow.controller.openChatFromBubble(subjectId, bubbleKey)
          }
        }
        onDismissRequested: function(bubbleKey) {
          if (petWindow.controller && typeof petWindow.controller.dismissSpeechBubble === "function") {
            petWindow.controller.dismissSpeechBubble(bubbleKey)
          }
        }
        onFocusReleased: {
          if (petWindow.controller && typeof petWindow.controller.clearBubbleChoicesFocus === "function") {
            petWindow.controller.clearBubbleChoicesFocus()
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
          if (petWindow.controller && typeof petWindow.controller.openChatsMenuFromBubbleOverflow === "function") {
            petWindow.controller.openChatsMenuFromBubbleOverflow()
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
      controller: petWindow.controller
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
      controller: petWindow.controller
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
      if (petWindow.overlayOpen || !petWindow.controller || !petWindow.controller.activeToast) return null
      var t = petWindow.controller.activeToast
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
      if (petWindow.controller && typeof petWindow.controller.dismissToast === "function") {
        petWindow.controller.dismissToast()
      }
    }
  }
}
