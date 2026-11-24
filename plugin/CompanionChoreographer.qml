import QtQuick
import "AvatarLoader.js" as Helpers

// Local QML sub-state choreographer for CompanionAvatar (Issue #72).
// Owns idle/running/attention progression timers and emits clip/spring/sound intents.
Item {
  id: choreo
  visible: false

  property var manifest: null
  property string stateName: "idle"
  property string activityHint: ""
  property bool enabled: true
  property var timings: ({})

  // Observed playback state from CompanionAvatar
  property string currentRequestedState: ""
  property string pendingSubState: ""

  property string _currentTopLevelState: ""
  property string _lastPriorityState: ""
  property bool _isSleeping: false
  property string _postWakeState: ""
  property int _idleActivityToggle: 0
  property int _runningCycleStep: 0

  readonly property string postWakeTarget: _postWakeState
  readonly property int subStateMaxWaitMs: timing("subStateMaxWaitMs", 250)

  signal immediateClipRequested(string stateKey)
  signal frameBoundaryClipRequested(string stateKey)
  signal prioritySpringRequested()
  signal stateSoundTriggered(string stateKey, bool exactOnly)

  function timing(key, fallback) {
    if (choreo.timings && typeof choreo.timings === "object") {
      var val = choreo.timings[key]
      if (typeof val === "number" && isFinite(val) && val > 0) {
        return Math.round(val)
      }
    }
    return fallback
  }

  function isExplicitSubState(name) {
    return typeof name === "string" && name.indexOf(":") !== -1
  }

  function randomBetween(minMs, maxMs) {
    var lo = Math.max(10, minMs)
    var hi = Math.max(lo, maxMs)
    return lo + Math.floor(Math.random() * (hi - lo + 1))
  }

  function stopTimers() {
    idleBlinkTimer.stop()
    idleFidgetTimer.stop()
    idleReadEndTimer.stop()
    idleSleepTimer.stop()
    runningMicroCycleTimer.stop()
    attentionBounceTimer.stop()
    attentionTapGlassTimer.stop()
  }

  function canRun(expectedTopState, requireAwake) {
    if (!choreo.enabled || choreo._currentTopLevelState !== expectedTopState || isExplicitSubState(choreo.stateName)) {
      return false
    }
    if (requireAwake === true && choreo._isSleeping) {
      return false
    }
    return true
  }

  function scheduleIdleBlink() {
    if (!canRun("idle", true)) return
    var idleDef = choreo.manifest && choreo.manifest.animations ? choreo.manifest.animations.idle : null
    if (idleDef && idleDef.loopDelayMs > 0) return
    idleBlinkTimer.interval = randomBetween(timing("idleBlinkMinMs", 4000), timing("idleBlinkMaxMs", 7000))
    idleBlinkTimer.restart()
  }

  function emitEntryState(stateKey, emitSound, exactOnly) {
    var prev = choreo.currentRequestedState
    choreo.immediateClipRequested(stateKey)
    if (emitSound && stateKey && stateKey !== prev && stateKey !== "stale") {
      choreo.stateSoundTriggered(stateKey, exactOnly === true)
    }
  }

  function enterTopLevelState(topState, opts) {
    var skipWake = opts && opts.skipWake === true
    var emitSound = opts && opts.emitSound === true
    stopTimers()
    choreo._postWakeState = ""

    if (!choreo.enabled) {
      emitEntryState(topState, emitSound, false)
      return
    }

    if (!skipWake && choreo._isSleeping && topState !== "idle" && topState !== "stale") {
      choreo._isSleeping = false
      if (Helpers.hasExplicitAnimation(choreo.manifest, "idle:wake")) {
        choreo._postWakeState = topState
        emitEntryState("idle:wake", emitSound, true)
        return
      }
    }

    choreo._isSleeping = false

    if (topState === "idle") {
      emitEntryState("idle", emitSound, false)
      scheduleIdleBlink()
      idleFidgetTimer.interval = Math.max(10, timing("idleFidgetDelayMs", 15000))
      idleFidgetTimer.restart()
      idleSleepTimer.interval = Math.max(10, timing("idleSleepDelayMs", 120000))
      idleSleepTimer.restart()
      return
    }

    if (topState === "running") {
      choreo._runningCycleStep = 0
      var runSub = Helpers.resolveRunningSubState(choreo.activityHint)
      emitEntryState(runSub, emitSound, false)
      runningMicroCycleTimer.interval = randomBetween(timing("runningMicroCycleMinMs", 8000), timing("runningMicroCycleMaxMs", 12000))
      runningMicroCycleTimer.restart()
      return
    }

    if (topState === "attention") {
      var attnEntry = Helpers.hasExplicitAnimation(choreo.manifest, "attention:wave")
        ? "attention:wave"
        : "attention"
      emitEntryState(attnEntry, emitSound, false)
      attentionBounceTimer.interval = Math.max(10, timing("attentionBounceDelayMs", 15000))
      attentionBounceTimer.restart()
      attentionTapGlassTimer.interval = Math.max(10, timing("attentionTapGlassDelayMs", 45000))
      attentionTapGlassTimer.restart()
      return
    }

    if (topState === "unread_outcome") {
      var unreadEntry = Helpers.hasExplicitAnimation(choreo.manifest, "unread_outcome:celebrate")
        ? "unread_outcome:celebrate"
        : "unread_outcome"
      emitEntryState(unreadEntry, emitSound, false)
      return
    }

    if (topState === "failed") {
      var failEntry = Helpers.hasExplicitAnimation(choreo.manifest, "failed:dizzy")
        ? "failed:dizzy"
        : (Helpers.hasExplicitAnimation(choreo.manifest, "failed:sigh") ? "failed:sigh" : "failed")
      emitEntryState(failEntry, emitSound, false)
      return
    }

    emitEntryState(topState, emitSound, false)
  }

  function syncState(nextStateName, isInitial) {
    var nextName = (typeof nextStateName === "string" && nextStateName !== "") ? nextStateName : (choreo.stateName || "idle")
    choreo.stateName = nextName
    var nextTop = Helpers.normalizeTopLevelState(nextName)
    var prevTop = choreo._currentTopLevelState
    var isPriorityChange = !isInitial && nextTop !== "pet" && choreo._lastPriorityState !== "" && nextTop !== choreo._lastPriorityState
    var isExitingPetPose = prevTop === "pet" && nextTop !== "pet"
    choreo._currentTopLevelState = nextTop
    if (nextTop !== "pet") {
      choreo._lastPriorityState = nextTop
    }

    if (isExplicitSubState(nextName)) {
      stopTimers()
      choreo._postWakeState = ""
      if (nextTop === "pet") {
        choreo.immediateClipRequested(nextName)
      } else if (isPriorityChange || isExitingPetPose) {
        emitEntryState(nextName, isPriorityChange, false)
        if (isPriorityChange) {
          choreo.prioritySpringRequested()
        }
      } else {
        choreo.frameBoundaryClipRequested(nextName)
      }
      return
    }

    if (isPriorityChange) {
      choreo.prioritySpringRequested()
    }
    enterTopLevelState(nextTop, { skipWake: false, emitSound: isPriorityChange })
  }

  function handleActivityHintChanged(nextHint) {
    if (typeof nextHint === "string") {
      choreo.activityHint = nextHint
    }
    if (!canRun("running", false) || choreo._postWakeState !== "") return
    var nextRunSub = Helpers.resolveRunningSubState(choreo.activityHint)
    choreo.frameBoundaryClipRequested(nextRunSub)
    runningMicroCycleTimer.interval = randomBetween(timing("runningMicroCycleMinMs", 8000), timing("runningMicroCycleMaxMs", 12000))
    runningMicroCycleTimer.restart()
  }

  function consumePostWakeTarget() {
    if (choreo._postWakeState === "" || choreo.currentRequestedState !== "idle:wake") {
      return false
    }
    var wakeTarget = choreo._postWakeState
    choreo._postWakeState = ""
    enterTopLevelState(wakeTarget, { skipWake: true, emitSound: true })
    return true
  }

  function notifyClipChained(targetState) {
    if (targetState === "idle" && canRun("idle", true)) {
      scheduleIdleBlink()
    }
  }

  Timer {
    id: idleBlinkTimer
    repeat: false
    onTriggered: {
      if (!choreo.canRun("idle", true)) return
      if (choreo.currentRequestedState === "idle" && choreo.pendingSubState === "") {
        choreo.frameBoundaryClipRequested("idle:blink")
        if (!Helpers.hasExplicitAnimation(choreo.manifest, "idle:blink")) {
          choreo.scheduleIdleBlink()
        }
      } else {
        choreo.scheduleIdleBlink()
      }
    }
  }

  Timer {
    id: idleFidgetTimer
    repeat: false
    onTriggered: {
      if (!choreo.canRun("idle", true)) return
      var hasFidget = Helpers.hasExplicitAnimation(choreo.manifest, "idle:fidget")
      var hasRead = Helpers.hasExplicitAnimation(choreo.manifest, "idle:read")
      if (!hasFidget && !hasRead) return
      var chosen = ""
      if (hasFidget && hasRead) {
        chosen = (choreo._idleActivityToggle % 2 === 0) ? "idle:fidget" : "idle:read"
        choreo._idleActivityToggle += 1
      } else {
        chosen = hasFidget ? "idle:fidget" : "idle:read"
      }
      choreo.frameBoundaryClipRequested(chosen)
      if (chosen === "idle:read") {
        idleReadEndTimer.interval = Math.max(20, choreo.timing("idleReadDurationMs", 7000))
        idleReadEndTimer.restart()
      }
      idleFidgetTimer.interval = choreo.randomBetween(choreo.timing("idleFidgetMinIntervalMs", 10000), choreo.timing("idleFidgetMaxIntervalMs", 18000))
      idleFidgetTimer.restart()
    }
  }

  Timer {
    id: idleReadEndTimer
    repeat: false
    onTriggered: {
      if (!choreo.canRun("idle", true)) return
      if (choreo.currentRequestedState === "idle:read") {
        choreo.frameBoundaryClipRequested("idle")
        choreo.scheduleIdleBlink()
      }
    }
  }

  Timer {
    id: idleSleepTimer
    repeat: false
    onTriggered: {
      if (!choreo.canRun("idle", false)) return
      idleBlinkTimer.stop()
      idleFidgetTimer.stop()
      idleReadEndTimer.stop()
      choreo._isSleeping = true
      choreo.frameBoundaryClipRequested("idle:sleep")
    }
  }

  Timer {
    id: runningMicroCycleTimer
    repeat: false
    onTriggered: {
      if (!choreo.canRun("running", false) || choreo._postWakeState !== "") return
      var primary = Helpers.resolveRunningSubState(choreo.activityHint)
      var nextMicro = Helpers.nextRunningMicroCycleState(choreo.currentRequestedState, choreo.activityHint, choreo._runningCycleStep)
      if (primary !== "running" && choreo.currentRequestedState === primary) {
        choreo._runningCycleStep += 1
      }
      choreo.frameBoundaryClipRequested(nextMicro)
      runningMicroCycleTimer.interval = choreo.randomBetween(choreo.timing("runningMicroCycleMinMs", 8000), choreo.timing("runningMicroCycleMaxMs", 12000))
      runningMicroCycleTimer.restart()
    }
  }

  Timer {
    id: attentionBounceTimer
    repeat: false
    onTriggered: {
      if (!choreo.canRun("attention", false)) return
      choreo.frameBoundaryClipRequested("attention:bounce")
    }
  }

  Timer {
    id: attentionTapGlassTimer
    repeat: false
    onTriggered: {
      if (!choreo.canRun("attention", false)) return
      choreo.frameBoundaryClipRequested("attention:tap_glass")
    }
  }
}
