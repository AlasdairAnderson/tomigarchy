import QtQuick
import qs.Commons as Commons
import "AvatarLoader.js" as Helpers

Item {
  id: root

  property var manifest: null
  property string stateName: "idle"
  property int targetSize: Commons.Style.space(28)

  implicitWidth: targetSize
  implicitHeight: targetSize

  property string activeClipState: ""
  readonly property string effectiveRequestedState: root.activeClipState !== "" ? root.activeClipState : root.stateName

  readonly property var currentAnimation: Helpers.resolveAnimation(root.manifest, root.effectiveRequestedState)
  readonly property string effectiveState: currentAnimation.effectiveState || "idle"
  readonly property int frameWidth: root.manifest && root.manifest.frameWidth > 0 ? root.manifest.frameWidth : 32
  readonly property int frameHeight: root.manifest && root.manifest.frameHeight > 0 ? root.manifest.frameHeight : 32
  readonly property string spriteSource: root.manifest && root.manifest.spriteSheet ? root.manifest.spriteSheet : ""

  readonly property int totalFrames: currentAnimation.frameCount > 0 ? currentAnimation.frameCount : 1
  readonly property int animRow: currentAnimation.row >= 0 ? currentAnimation.row : 0
  readonly property real animFps: currentAnimation.fps > 0 ? currentAnimation.fps : 4
  readonly property bool animLoop: currentAnimation.loop !== false
  readonly property int animLoopDelayMs: currentAnimation.loopDelayMs >= 0 ? currentAnimation.loopDelayMs : 0
  readonly property bool animFlipX: currentAnimation.flipX === true
  readonly property string animNext: typeof currentAnimation.next === "string" ? currentAnimation.next : ""

  readonly property bool useSmoothScaling: Helpers.isSmoothScaling(root.manifest)

  readonly property alias spriteSmooth: spriteImage.smooth
  readonly property alias spriteMipmap: spriteImage.mipmap
  readonly property alias viewportFlipScaleX: viewportFlipTransform.xScale

  property int currentFrame: 0
  property bool loopSleeping: false
  property bool clipCompleted: false
  property int completedAnimationCount: 0
  property real oneShotOffsetY: 0
  property real oneShotScale: 1.0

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
    return Math.max(20, Math.round(base + extra))
  }

  readonly property bool shouldAnimate: root.visible && (root.animLoop
    ? root.totalFrames > 1
    : (!root.clipCompleted && (root.totalFrames > 1 || root.resolveChainTarget() !== "")))

  function resolveChainTarget() {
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
    root.currentFrame = 0
    root.loopSleeping = false
    root.clipCompleted = false
    syncAnimTimer()
  }

  onManifestChanged: {
    root.activeClipState = ""
    resetPlaybackState()
  }

  onStateNameChanged: {
    root.activeClipState = ""
    resetPlaybackState()
    stateTransitionAnim.restart()
  }

  onCurrentAnimationChanged: {
    resetPlaybackState()
  }

  onVisibleChanged: {
    syncAnimTimer()
  }

  Component.onCompleted: {
    syncAnimTimer()
  }

  SequentialAnimation {
    id: stateTransitionAnim
    NumberAnimation { target: viewport; property: "opacity"; to: 0.3; duration: 60; easing.type: Easing.InQuad }
    NumberAnimation { target: viewport; property: "opacity"; to: 1.0; duration: 120; easing.type: Easing.OutQuad }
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
      if (root.currentFrame + 1 < root.totalFrames) {
        root.loopSleeping = false
        root.currentFrame += 1
        animTimer.restart()
      } else if (root.animLoop) {
        root.loopSleeping = (root.animLoopDelayMs > 0)
        root.currentFrame = 0
        animTimer.restart()
      } else {
        var target = root.resolveChainTarget()
        if (target !== "" && target !== root.effectiveRequestedState && (root.animNext !== "" || target !== root.effectiveState)) {
          root.activeClipState = target
        } else if (root.activeClipState !== "" && root.activeClipState !== root.stateName) {
          root.activeClipState = ""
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

    transform: Scale {
      id: viewportFlipTransform
      origin.x: viewport.width / 2
      origin.y: viewport.height / 2
      xScale: root.animFlipX ? -1 : 1
    }

    readonly property real scaleRatio: Math.min(
      root.targetSize / root.frameWidth,
      root.targetSize / root.frameHeight
    )

    Image {
      id: spriteImage
      source: root.spriteSource !== "" ? (root.spriteSource.indexOf(":") === -1 ? "file://" + root.spriteSource : root.spriteSource) : ""
      asynchronous: true
      smooth: root.useSmoothScaling
      mipmap: root.useSmoothScaling

      // Position the sprite sheet so the active frame aligns with the viewport
      width: sourceSize.width * viewport.scaleRatio
      height: sourceSize.height * viewport.scaleRatio

      x: -(root.currentFrame * root.frameWidth * viewport.scaleRatio)
      y: -(root.animRow * root.frameHeight * viewport.scaleRatio)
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
    color: (root.stateName === "failed" || root.stateName === "attention")
      ? Commons.Color.urgent
      : (root.stateName === "unread_outcome" || root.stateName === "unread"
        ? Commons.Color.accent
        : (root.stateName === "stale"
          ? Commons.Color.muted
          : Commons.Color.foreground))

    opacity: root.stateName === "stale" ? 0.6 : 0.95

    // Eye dots
    Row {
      anchors.centerIn: parent
      spacing: Math.max(Commons.Style.space(2), Math.round(root.targetSize * 0.15))
      Rectangle {
        width: Math.max(Commons.Style.space(2), Math.round(root.targetSize * 0.15))
        height: Math.max(Commons.Style.space(2), Math.round(root.targetSize * 0.15))
        radius: width / 2
        color: Commons.Color.background
      }
      Rectangle {
        width: Math.max(Commons.Style.space(2), Math.round(root.targetSize * 0.15))
        height: Math.max(Commons.Style.space(2), Math.round(root.targetSize * 0.15))
        radius: width / 2
        color: Commons.Color.background
      }
    }
  }
}
