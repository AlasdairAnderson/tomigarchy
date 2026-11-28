import QtQuick
import qs.Commons as Commons
import "AvatarLoader.js" as Helpers

Item {
  id: root

  property var manifest: null
  property string stateName: "idle"
  property string activityHint: ""
  property bool reducedMotion: false
  property bool choreographerEnabled: true
  property var choreoTimings: ({})
  property int targetSize: Commons.Style.space(28)

  implicitWidth: targetSize
  implicitHeight: targetSize

  property string activeClipState: ""
  property string pendingSubState: ""
  property var _lastAnimation: null
  property int prioritySpringCount: 0
  property int frameBoundarySwitchCount: 0

  signal stateSoundTriggered(string stateKey, bool exactOnly)

  readonly property string effectiveRequestedState: root.activeClipState !== "" ? root.activeClipState : root.stateName

  readonly property int frameWidth: root.manifest && root.manifest.frameWidth > 0 ? root.manifest.frameWidth : 32
  readonly property int frameHeight: root.manifest && root.manifest.frameHeight > 0 ? root.manifest.frameHeight : 32
  readonly property string spriteSource: root.manifest && root.manifest.spriteSheet ? root.manifest.spriteSheet : ""
  readonly property int manifestReloadToken: root.manifest && typeof root.manifest._reloadToken === "number" ? root.manifest._reloadToken : 0
  readonly property string resolvedSpriteUrl: root.spriteSource !== "" ? (root.spriteSource.indexOf(":") === -1 ? "file://" + root.spriteSource : root.spriteSource) : ""
  property bool _reloadingSprite: false
  readonly property var sheetMetrics: ({
    frameWidth: root.frameWidth,
    frameHeight: root.frameHeight,
    sheetWidth: spriteImage.sourceSize.width,
    sheetHeight: spriteImage.sourceSize.height
  })

  readonly property var currentAnimation: Helpers.resolveAnimation(
    root.manifest,
    root.effectiveRequestedState,
    root.sheetMetrics
  )
  readonly property string effectiveState: currentAnimation.effectiveState || "idle"

  readonly property int totalFrames: currentAnimation.frameCount > 0 ? currentAnimation.frameCount : 1
  readonly property int animRow: currentAnimation.row >= 0 ? currentAnimation.row : 0
  readonly property real animFps: currentAnimation.fps > 0 ? currentAnimation.fps : 4
  readonly property bool animLoop: currentAnimation.loop !== false
  readonly property int animLoopDelayMs: currentAnimation.loopDelayMs >= 0 ? currentAnimation.loopDelayMs : 0
  readonly property bool animFlipX: currentAnimation.flipX === true
  readonly property string animNext: typeof currentAnimation.next === "string" ? currentAnimation.next : ""
  readonly property var frameCoords: Helpers.computeFrameCoords(
    root.currentAnimation,
    root.currentFrame,
    root.sheetMetrics
  )

  readonly property bool useSmoothScaling: Helpers.isSmoothScaling(root.manifest)

  readonly property alias spriteSmooth: spriteImage.smooth
  readonly property alias spriteMipmap: spriteImage.mipmap
  readonly property alias viewportFlipScaleX: viewportFlipTransform.xScale
  readonly property alias viewportSpringScaleY: viewportSpringTransform.yScale
  readonly property alias fallbackSpringScaleY: fallbackSpringTransform.yScale
  readonly property alias fallbackVisible: fallbackAvatar.visible
  readonly property alias fallbackLeftEyeWidth: fallbackLeftEye.width
  readonly property alias fallbackLeftEyeHeight: fallbackLeftEye.height
  readonly property alias viewportOpacity: viewport.opacity
  readonly property alias springAnimRunning: prioritySpringAnim.running

  property int currentFrame: 0
  property bool loopSleeping: false
  property bool clipCompleted: false
  property int completedAnimationCount: 0
  property real oneShotOffsetY: 0
  property real oneShotScale: 1.0
  property real springScaleY: 1.0
  property bool fallbackBlinkActive: false
  property int fallbackBlinkCount: 0

  readonly property string fallbackTopState: Helpers.normalizeTopLevelState(root.stateName)
  readonly property bool fallbackIsSleepingOrStale:
    root.effectiveRequestedState === "idle:sleep" ||
    root.effectiveState === "idle:sleep" ||
    root.stateName === "idle:sleep" ||
    root.effectiveRequestedState === "stale" ||
    root.effectiveState === "stale" ||
    root.stateName === "stale"
  readonly property bool fallbackIsIdleAwake:
    root.fallbackTopState === "idle" &&
    !root.fallbackIsSleepingOrStale &&
    root.effectiveRequestedState !== "idle:wake"
  readonly property bool fallbackEyesClosed:
    root.fallbackIsSleepingOrStale ||
    root.fallbackBlinkActive
  readonly property bool shouldFallbackBlink:
    root.visible && fallbackAvatar.visible && root.fallbackIsIdleAwake && !root.reducedMotion

  function replayAnimation() {
    root.clearPendingSubState()
    root.activeClipState = ""
    root.currentFrame = 0
    root.loopSleeping = false
    root.clipCompleted = false
    syncAnimTimer()
  }

  function triggerCompletedTurnAnimation() {
    root.completedAnimationCount += 1
    if (root.manifest && root.manifest.animations) {
      if (root.manifest.animations["unread_outcome:completed"]) {
        root.activeClipState = "unread_outcome:completed"
      } else if (root.manifest.animations["completed"]) {
        root.activeClipState = "completed"
      }
    }
    completedTurnAnim.restart()
  }

  readonly property int currentFrameIntervalMs: {
    var d = root.currentAnimation.frameDurations
    var base = (d && root.currentFrame >= 0 && root.currentFrame < d.length && d[root.currentFrame] > 0)
      ? d[root.currentFrame]
      : Math.round(1000 / root.animFps)
    var extra = root.loopSleeping ? root.animLoopDelayMs : 0
    return Math.max(16, Math.round(base + extra))
  }

  readonly property bool shouldAnimate: root.visible && (root.animLoop
    ? root.totalFrames > 1
    : (!root.clipCompleted && (root.totalFrames > 1 || root.resolveChainTarget() !== "" || choreographer.postWakeTarget !== "")))

  function resolveChainTarget() {
    if (choreographer.postWakeTarget !== "" && root.effectiveRequestedState === "idle:wake") {
      return choreographer.postWakeTarget
    }
    if (root.animNext !== "") {
      return root.animNext
    }
    return Helpers.extractBaseState(root.effectiveRequestedState)
  }

  function syncAnimTimer() {
    if (root.shouldAnimate) {
      animTimer.restart()
    } else {
      animTimer.stop()
    }
  }

  function resetPlaybackState() {
    root._lastAnimation = root.currentAnimation
    root.currentFrame = 0
    root.loopSleeping = false
    root.clipCompleted = false
    syncAnimTimer()
  }

  function clearPendingSubState() {
    subStateDeadlineTimer.stop()
    root.pendingSubState = ""
  }

  function resetPrioritySpring() {
    prioritySpringAnim.stop()
    root.springScaleY = 1.0
  }

  function syncFallbackBlinkTimer() {
    if (!root.shouldFallbackBlink) {
      fallbackBlinkScheduleTimer.stop()
      fallbackBlinkDurationTimer.stop()
      root.fallbackBlinkActive = false
      return
    }
    if (!fallbackBlinkScheduleTimer.running && !fallbackBlinkDurationTimer.running) {
      var customInterval = Helpers.resolveTimingMs(root.choreoTimings, "fallbackBlinkIntervalMs", 0)
      fallbackBlinkScheduleTimer.interval = customInterval > 0
        ? customInterval
        : (3200 + Math.floor(Math.random() * 2401))
      fallbackBlinkScheduleTimer.restart()
    }
  }

  function triggerPrioritySpring() {
    if (root.reducedMotion) {
      resetPrioritySpring()
      return
    }
    root.prioritySpringCount += 1
    prioritySpringAnim.restart()
  }

  function applyClip(nextState) {
    var prevAnim = root._lastAnimation
    root.activeClipState = (nextState === root.stateName) ? "" : nextState
    if (!Helpers.sameAnimation(root.currentAnimation, prevAnim)) {
      resetPlaybackState()
    } else {
      syncAnimTimer()
    }
  }

  function queueFrameBoundarySubState(nextState) {
    if (!nextState) return
    if (nextState === root.effectiveRequestedState) {
      clearPendingSubState()
      return
    }
    if (!animTimer.running || root.loopSleeping || root.totalFrames <= 1 || !root.visible) {
      clearPendingSubState()
      var prev = root.activeClipState
      applyClip(nextState)
      if (nextState !== prev && nextState !== "stale") {
        root.stateSoundTriggered(nextState, true)
      }
      return
    }
    root.pendingSubState = nextState
    subStateDeadlineTimer.interval = Math.max(20, choreographer.subStateMaxWaitMs)
    subStateDeadlineTimer.restart()
  }

  function commitPendingSubState() {
    if (root.pendingSubState === "") return false
    var target = root.pendingSubState
    var prev = root.activeClipState
    clearPendingSubState()
    root.frameBoundarySwitchCount += 1
    applyClip(target)
    if (target !== prev && target !== "stale") {
      root.stateSoundTriggered(target, true)
    }
    return true
  }

  CompanionChoreographer {
    id: choreographer
    manifest: root.manifest
    stateName: root.stateName
    activityHint: root.activityHint
    enabled: root.choreographerEnabled
    timings: root.choreoTimings
    currentRequestedState: root.effectiveRequestedState
    pendingSubState: root.pendingSubState

    onImmediateClipRequested: function(stateKey) {
      root.clearPendingSubState()
      root.applyClip(stateKey)
    }
    onFrameBoundaryClipRequested: function(stateKey) {
      root.queueFrameBoundarySubState(stateKey)
    }
    onPrioritySpringRequested: root.triggerPrioritySpring()
    onStateSoundTriggered: function(stateKey, exactOnly) {
      root.stateSoundTriggered(stateKey, exactOnly)
    }
  }

  onManifestChanged: {
    root._lastAnimation = null
    choreographer.manifest = root.manifest
    choreographer.syncState(root.stateName, true)
  }

  onManifestReloadTokenChanged: {
    if (root.resolvedSpriteUrl !== "") {
      root._reloadingSprite = true
      root._reloadingSprite = false
    }
  }

  onStateNameChanged: {
    choreographer.syncState(root.stateName, false)
  }

  onActivityHintChanged: {
    choreographer.handleActivityHintChanged(root.activityHint)
  }

  onReducedMotionChanged: {
    if (root.reducedMotion) {
      resetPrioritySpring()
    }
  }

  onCurrentAnimationChanged: {
    if (!Helpers.sameAnimation(root.currentAnimation, root._lastAnimation)) {
      resetPlaybackState()
    }
  }

  onVisibleChanged: {
    syncAnimTimer()
  }

  onShouldFallbackBlinkChanged: {
    syncFallbackBlinkTimer()
  }

  Component.onCompleted: {
    choreographer.manifest = root.manifest
    choreographer.syncState(root.stateName, true)
    syncFallbackBlinkTimer()
  }

  // 120ms vertical squash/stretch micro-spring for top-level priority state changes
  SequentialAnimation {
    id: prioritySpringAnim
    NumberAnimation { target: root; property: "springScaleY"; to: 1.08; duration: 50; easing.type: Easing.OutQuad }
    NumberAnimation { target: root; property: "springScaleY"; to: 1.0; duration: 70; easing.type: Easing.OutQuad }
  }

  Timer {
    id: fallbackBlinkScheduleTimer
    repeat: false
    onTriggered: {
      if (!root.shouldFallbackBlink) {
        root.fallbackBlinkActive = false
        return
      }
      root.fallbackBlinkActive = true
      root.fallbackBlinkCount += 1
      fallbackBlinkDurationTimer.interval = Math.max(20, Helpers.resolveTimingMs(root.choreoTimings, "fallbackBlinkDurationMs", 140))
      fallbackBlinkDurationTimer.restart()
    }
  }

  Timer {
    id: fallbackBlinkDurationTimer
    repeat: false
    onTriggered: {
      root.fallbackBlinkActive = false
      root.syncFallbackBlinkTimer()
    }
  }

  Timer {
    id: subStateDeadlineTimer
    interval: choreographer.subStateMaxWaitMs
    repeat: false
    onTriggered: {
      root.commitPendingSubState()
    }
  }

  SequentialAnimation {
    id: completedTurnAnim
    ParallelAnimation {
      NumberAnimation { target: root; property: "oneShotOffsetY"; to: -Math.max(4, Math.round(root.targetSize * 0.14)); duration: 130; easing.type: Easing.OutCubic }
      NumberAnimation { target: root; property: "oneShotScale"; to: 1.08; duration: 130; easing.type: Easing.OutCubic }
    }
    ParallelAnimation {
      NumberAnimation { target: root; property: "oneShotOffsetY"; to: 0; duration: 190; easing.type: Easing.OutBounce }
      NumberAnimation { target: root; property: "oneShotScale"; to: 1.0; duration: 190; easing.type: Easing.OutQuad }
    }
  }

  Timer {
    id: animTimer
    interval: root.currentFrameIntervalMs
    repeat: false
    onTriggered: {
      if (!root.shouldAnimate) return
      if (root.pendingSubState !== "") {
        root.commitPendingSubState()
        return
      }
      if (root.currentFrame + 1 < root.totalFrames) {
        root.loopSleeping = false
        root.currentFrame += 1
        animTimer.restart()
      } else if (root.animLoop) {
        root.loopSleeping = (root.animLoopDelayMs > 0)
        root.currentFrame = 0
        animTimer.restart()
      } else {
        if (choreographer.consumePostWakeTarget()) {
          return
        }
        var target = root.resolveChainTarget()
        if (target !== "" && target !== root.effectiveRequestedState && (root.animNext !== "" || target !== root.effectiveState)) {
          root.applyClip(target)
          choreographer.notifyClipChained(target)
        } else if (root.activeClipState !== "" && root.activeClipState !== root.stateName && root.activeClipState.indexOf(":") === -1) {
          root.applyClip("")
        } else {
          root.clipCompleted = true
        }
      }
    }
  }

  // Clipped viewport for the sprite sheet
  Item {
    id: viewport
    anchors.horizontalCenter: parent.horizontalCenter
    anchors.verticalCenter: parent.verticalCenter
    anchors.verticalCenterOffset: root.oneShotOffsetY
    scale: root.oneShotScale
    width: root.targetSize
    height: root.targetSize
    clip: true
    visible: spriteImage.status === Image.Ready
    opacity: 1.0

    transform: [
      Scale {
        id: viewportFlipTransform
        origin.x: viewport.width / 2
        origin.y: viewport.height / 2
        xScale: root.animFlipX ? -1 : 1
      },
      Scale {
        id: viewportSpringTransform
        origin.x: viewport.width / 2
        origin.y: viewport.height
        xScale: 1.0
        yScale: root.springScaleY
      }
    ]

    readonly property real scaleRatio: Math.min(
      root.targetSize / root.frameWidth,
      root.targetSize / root.frameHeight
    )

    Image {
      id: spriteImage
      source: root._reloadingSprite ? "" : root.resolvedSpriteUrl
      cache: false
      asynchronous: true
      smooth: root.useSmoothScaling
      mipmap: root.useSmoothScaling

      // Position the sprite sheet so the active frame aligns with the viewport
      width: sourceSize.width * viewport.scaleRatio
      height: sourceSize.height * viewport.scaleRatio

      x: -(root.frameCoords.col * root.frameWidth * viewport.scaleRatio)
      y: -(root.frameCoords.row * root.frameHeight * viewport.scaleRatio)
    }
  }

  // Fallback procedural avatar if asset failed to load or is missing
  Rectangle {
    id: fallbackAvatar
    visible: spriteImage.status !== Image.Ready
    anchors.horizontalCenter: parent.horizontalCenter
    anchors.verticalCenter: parent.verticalCenter
    anchors.verticalCenterOffset: root.oneShotOffsetY
    scale: root.oneShotScale
    width: root.targetSize
    height: root.targetSize
    radius: Math.round(root.targetSize * 0.28)
    color: (root.fallbackTopState === "failed" || root.fallbackTopState === "attention")
      ? Commons.Color.urgent
      : (root.fallbackTopState === "unread_outcome"
        ? Commons.Color.accent
        : (root.fallbackTopState === "stale"
          ? Commons.Color.muted
          : Commons.Color.foreground))

    opacity: root.fallbackTopState === "stale" ? 0.6 : (root.fallbackIsSleepingOrStale ? 0.85 : 0.95)

    transform: Scale {
      id: fallbackSpringTransform
      origin.x: fallbackAvatar.width / 2
      origin.y: fallbackAvatar.height
      xScale: 1.0
      yScale: root.springScaleY
    }

    readonly property int baseEyeSize: Math.max(Commons.Style.space(2), Math.round(root.targetSize * 0.15))
    readonly property int slitEyeWidth: Math.max(baseEyeSize + 2, Math.round(root.targetSize * 0.22))
    readonly property int slitEyeHeight: Math.max(2, Math.round(baseEyeSize * 0.35))

    component FallbackEye: Rectangle {
      anchors.verticalCenter: parent ? parent.verticalCenter : undefined
      width: root.fallbackEyesClosed ? fallbackAvatar.slitEyeWidth : fallbackAvatar.baseEyeSize
      height: root.fallbackEyesClosed ? fallbackAvatar.slitEyeHeight : fallbackAvatar.baseEyeSize
      radius: Math.max(1, Math.round(height / 2))
      color: Commons.Color.background
    }

    // Expressive procedural eyes: circular dots when awake, horizontal slits (- -) when blinking or sleeping/stale
    Row {
      anchors.centerIn: parent
      spacing: Math.max(Commons.Style.space(2), Math.round(root.targetSize * 0.15))
      FallbackEye { id: fallbackLeftEye }
      FallbackEye { id: fallbackRightEye }
    }
  }
}
