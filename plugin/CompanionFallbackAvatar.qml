import QtQuick
import qs.Commons as Commons
import "AvatarLoader.js" as Helpers

// Procedural fallback avatar rendered when no sprite sheet texture is active.
// Owns idle eye-blink scheduling, sleeping/stale slit eyes (- -), and priority squash/stretch.
Rectangle {
  id: fallbackRoot

  property string stateName: "idle"
  property string effectiveRequestedState: "idle"
  property string effectiveState: "idle"
  property real springScaleY: 1.0
  property bool reducedMotion: false
  property var choreoTimings: ({})
  property int targetSize: Commons.Style.space(28)
  property bool hostVisible: true

  property bool blinkActive: false
  property int blinkCount: 0

  readonly property string topState: Helpers.normalizeTopLevelState(fallbackRoot.stateName)
  readonly property bool isSleepingOrStale:
    fallbackRoot.effectiveRequestedState === "idle:sleep" ||
    fallbackRoot.effectiveState === "idle:sleep" ||
    fallbackRoot.stateName === "idle:sleep" ||
    fallbackRoot.effectiveRequestedState === "stale" ||
    fallbackRoot.effectiveState === "stale" ||
    fallbackRoot.stateName === "stale"
  readonly property bool isIdleAwake:
    fallbackRoot.topState === "idle" &&
    !fallbackRoot.isSleepingOrStale &&
    fallbackRoot.effectiveRequestedState !== "idle:wake"
  readonly property bool eyesClosed:
    fallbackRoot.isSleepingOrStale ||
    fallbackRoot.blinkActive
  readonly property bool shouldBlink:
    fallbackRoot.hostVisible && fallbackRoot.visible && fallbackRoot.isIdleAwake && !fallbackRoot.reducedMotion

  readonly property alias springTransformYScale: springTransform.yScale
  readonly property alias leftEyeWidth: leftEye.width
  readonly property alias leftEyeHeight: leftEye.height

  width: targetSize
  height: targetSize
  radius: Math.round(targetSize * 0.28)
  color: (topState === "failed" || topState === "attention")
    ? Commons.Color.urgent
    : (topState === "unread_outcome"
      ? Commons.Color.accent
      : (topState === "stale"
        ? Commons.Color.muted
        : Commons.Color.foreground))
  opacity: topState === "stale" ? 0.6 : (isSleepingOrStale ? 0.85 : 0.95)

  function syncBlinkTimer() {
    if (!fallbackRoot.shouldBlink) {
      blinkScheduleTimer.stop()
      blinkDurationTimer.stop()
      fallbackRoot.blinkActive = false
      return
    }
    if (!blinkScheduleTimer.running && !blinkDurationTimer.running) {
      var customInterval = Helpers.resolveTimingMs(fallbackRoot.choreoTimings, "fallbackBlinkIntervalMs", 0)
      blinkScheduleTimer.interval = customInterval > 0
        ? customInterval
        : (3200 + Math.floor(Math.random() * 2401))
      blinkScheduleTimer.restart()
    }
  }

  onShouldBlinkChanged: syncBlinkTimer()
  Component.onCompleted: syncBlinkTimer()

  Timer {
    id: blinkScheduleTimer
    repeat: false
    onTriggered: {
      if (!fallbackRoot.shouldBlink) {
        fallbackRoot.blinkActive = false
        return
      }
      fallbackRoot.blinkActive = true
      fallbackRoot.blinkCount += 1
      blinkDurationTimer.interval = Math.max(20, Helpers.resolveTimingMs(fallbackRoot.choreoTimings, "fallbackBlinkDurationMs", 140))
      blinkDurationTimer.restart()
    }
  }

  Timer {
    id: blinkDurationTimer
    repeat: false
    onTriggered: {
      fallbackRoot.blinkActive = false
      fallbackRoot.syncBlinkTimer()
    }
  }

  transform: Scale {
    id: springTransform
    origin.x: fallbackRoot.width / 2
    origin.y: fallbackRoot.height
    xScale: 1.0
    yScale: fallbackRoot.springScaleY
  }

  readonly property int baseEyeSize: Math.max(Commons.Style.space(2), Math.round(targetSize * 0.15))
  readonly property int slitEyeWidth: Math.max(baseEyeSize + 2, Math.round(targetSize * 0.22))
  readonly property int slitEyeHeight: Math.max(2, Math.round(baseEyeSize * 0.35))

  component FallbackEye: Rectangle {
    anchors.verticalCenter: parent ? parent.verticalCenter : undefined
    width: fallbackRoot.eyesClosed ? fallbackRoot.slitEyeWidth : fallbackRoot.baseEyeSize
    height: fallbackRoot.eyesClosed ? fallbackRoot.slitEyeHeight : fallbackRoot.baseEyeSize
    radius: Math.max(1, Math.round(height / 2))
    color: Commons.Color.background
  }

  // Expressive procedural eyes: circular dots when awake, horizontal slits (- -) when blinking or sleeping/stale
  Row {
    anchors.centerIn: parent
    spacing: Math.max(Commons.Style.space(2), Math.round(fallbackRoot.targetSize * 0.15))
    FallbackEye { id: leftEye }
    FallbackEye { id: rightEye }
  }
}
