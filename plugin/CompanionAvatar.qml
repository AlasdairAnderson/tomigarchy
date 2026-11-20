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

  readonly property var currentAnimation: Helpers.resolveAnimation(root.manifest, root.stateName)
  readonly property int frameWidth: root.manifest && root.manifest.frameWidth > 0 ? root.manifest.frameWidth : 32
  readonly property int frameHeight: root.manifest && root.manifest.frameHeight > 0 ? root.manifest.frameHeight : 32
  readonly property string spriteSource: root.manifest && root.manifest.spriteSheet ? root.manifest.spriteSheet : ""

  readonly property int totalFrames: currentAnimation.frameCount > 0 ? currentAnimation.frameCount : 1
  readonly property int animRow: currentAnimation.row >= 0 ? currentAnimation.row : 0
  readonly property real animFps: currentAnimation.fps > 0 ? currentAnimation.fps : 4
  readonly property bool animLoop: currentAnimation.loop !== false

  property int currentFrame: 0

  onStateNameChanged: {
    stateTransitionAnim.restart()
  }

  onCurrentAnimationChanged: {
    stateTransitionAnim.restart()
  }

  SequentialAnimation {
    id: stateTransitionAnim
    NumberAnimation { target: viewport; property: "opacity"; to: 0.3; duration: 60; easing.type: Easing.InQuad }
    ScriptAction { script: root.currentFrame = 0 }
    NumberAnimation { target: viewport; property: "opacity"; to: 1.0; duration: 120; easing.type: Easing.OutQuad }
  }

  Timer {
    id: animTimer
    interval: Math.max(20, Math.round(1000 / root.animFps))
    running: root.visible && root.totalFrames > 1 && (root.animLoop || root.currentFrame < root.totalFrames - 1)
    repeat: true
    onTriggered: {
      if (root.totalFrames <= 1) return
      if (root.currentFrame + 1 < root.totalFrames) {
        root.currentFrame += 1
      } else if (root.animLoop) {
        root.currentFrame = 0
      }
    }
  }

  // Clipped viewport for the sprite sheet
  Item {
    id: viewport
    anchors.centerIn: parent
    width: root.targetSize
    height: root.targetSize
    clip: true
    visible: spriteImage.status === Image.Ready
    opacity: 1.0

    readonly property real scaleRatio: Math.min(
      root.targetSize / root.frameWidth,
      root.targetSize / root.frameHeight
    )

    Image {
      id: spriteImage
      source: root.spriteSource !== "" ? (root.spriteSource.indexOf(":") === -1 ? "file://" + root.spriteSource : root.spriteSource) : ""
      asynchronous: true
      smooth: false // pixel art crispness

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
    anchors.centerIn: parent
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
