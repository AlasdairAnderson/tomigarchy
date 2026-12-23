import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons as Commons
import "AvatarLoader.js" as Helpers
import "NotificationRouter.js" as Router

// Deep notification, Speech Bubble, DND, audio chime/pack-sound, and global hotkey router module.
QtObject {
  id: router

  // Inputs wired from CompanionWidget
  property var snapshot: null
  property bool detached: false
  property bool isPrimaryNotificationOwner: true
  property bool isDetachedOnFocusedMonitor: false
  property bool soundEnabled: false
  property bool soundsEnabled: false
  property var activeAvatarManifest: null
  property string xdgStateHome: ""
  property var isOverlayOpenFn: null
  property var isInNewChatMenuFn: null

  // Optional injected adapters for external OS/process seams (defaults to real Process runners)
  property var audioProcessAdapter: null
  property var dndProbeAdapter: null
  property var desktopNotificationAdapter: null

  // Observable state (aliased by CompanionWidget for views & tests)
  property var speechBubbles: []
  readonly property var speechBubblePartition: Router.partitionSpeechBubbles(
    router.speechBubbles,
    Router.MAX_VISIBLE_SPEECH_BUBBLES
  )
  readonly property var visibleSpeechBubbles: router.speechBubblePartition.visible
  readonly property int overflowSpeechBubbleCount: router.speechBubblePartition.overflowCount
  property string focusedBubbleKey: ""
  property int focusedChoiceIndex: -1
  property int failedBubbleDurationMs: 8000
  property int completedBubbleDurationMs: 4000
  property var desktopNotificationsSent: []
  property int desktopNotificationCount: 0
  property int chimeTriggerCount: 0
  property int completedAnimationTriggerCount: 0
  property string lastCompletedAnimationSubjectId: ""
  property var dndOverride: null
  property bool desktopDoNotDisturb: false
  property int packSoundCooldownMs: 5000
  readonly property bool packSoundCooldownActive: packSoundCooldownTimer.running
  property int packSoundTriggerCount: 0
  property string lastPackSoundPath: ""
  property string lastPackSoundState: ""
  property string pendingFocusIntent: ""
  property string pendingFocusRequestId: ""
  property int focusRequestSeq: 0

  // Internal state
  property var _knownLiveAttentionIds: []
  property var _knownUnreadOutcomeKeys: []
  property var _knownNotifiedSnoozeIds: []
  property bool _hasSeenConnectedSnapshot: false
  property int _bubbleSeq: 0
  property var _dismissedBubbleKeys: ({})
  property int _unresolvedBatchSeq: 0
  property var _unresolvedArrivalSeqByKey: ({})
  property bool _polledDesktopDnd: false

  readonly property bool hasExpiringBubbles: {
    for (var i = 0; i < router.speechBubbles.length; i++) {
      if (router.speechBubbles[i] && router.speechBubbles[i].expiresAtMs > 0) return true
    }
    return false
  }

  // Outbound signals (keeps router decoupled from surface layout)
  signal completedTurnAnimationTriggered(string subjectId)
  signal openChatRequested(string subjectId, string requestId)
  signal openNewChatRequested()
  signal closeOverlayRequested()
  signal outcomesArrived()
  signal snoozeReminderDelivered(string subjectId, string snoozeId)

  property Timer _bubbleExpiryTimer: Timer {
    interval: 250
    running: router.hasExpiringBubbles
    repeat: true
    onTriggered: router.pruneExpiredBubbles()
  }

  property Timer packSoundCooldownTimer: Timer {
    interval: Math.max(0, router.packSoundCooldownMs)
    repeat: false
  }

  onSnapshotChanged: router.evaluateSnapshotNotifications(router.snapshot)

  onIsDetachedOnFocusedMonitorChanged: {
    if (router.isDetachedOnFocusedMonitor) {
      router.syncLiveAttentionBubbles(router.snapshot)
    } else if (!router.detached) {
      router.setSpeechBubbles([])
    }
  }

  function setSpeechBubbles(nextList) {
    var sorted = Router.sortSpeechBubbles(nextList)
    router.speechBubbles = sorted
    if (router.focusedBubbleKey !== "") {
      var focusedMatch = null
      var vis = router.visibleSpeechBubbles || []
      for (var i = 0; i < vis.length; i++) {
        if (vis[i] && vis[i].key === router.focusedBubbleKey) {
          focusedMatch = vis[i]
          break
        }
      }
      if (!focusedMatch) {
        router.focusedBubbleKey = ""
        router.focusedChoiceIndex = -1
      } else {
        var choices = Helpers.toList(focusedMatch.choices)
        if (choices.length === 0) {
          router.focusedBubbleKey = ""
          router.focusedChoiceIndex = -1
        } else if (router.focusedChoiceIndex >= choices.length) {
          router.focusedChoiceIndex = choices.length - 1
        }
      }
    }
  }

  function runAudioProcess(script, tag, args) {
    if (typeof router.audioProcessAdapter === "function") {
      router.audioProcessAdapter(script, tag, args)
      return
    }
    if (Quickshell.env("TOMIGARCHY_DISABLE_AUDIO") === "1") {
      return
    }
    var proc = Qt.createQmlObject('import Quickshell.Io; Process {}', router)
    var cmd = ["bash", "-c", script]
    if (tag) cmd.push(tag)
    if (args && args.length > 0) cmd = cmd.concat(args)
    proc.command = cmd
    proc.onExited.connect(function() {
      proc.destroy()
    })
    proc.running = true
  }

  function playAvatarStateSound(stateKey, exactOnly) {
    var decision = Helpers.shouldPlayPackSound(
      router.soundsEnabled,
      router.activeAvatarManifest,
      stateKey,
      packSoundCooldownTimer.running,
      exactOnly === true
    )
    if (!decision.play) {
      return false
    }
    if (router.packSoundCooldownMs > 0) {
      packSoundCooldownTimer.interval = router.packSoundCooldownMs
      packSoundCooldownTimer.restart()
    }
    router.packSoundTriggerCount += 1
    router.lastPackSoundPath = decision.path
    router.lastPackSoundState = stateKey
    var script = 'SOUND="$1"; ' +
      'if [[ -r "$SOUND" ]] && command -v pw-play >/dev/null 2>&1; then pw-play "$SOUND" >/dev/null 2>&1; ' +
      'elif [[ -r "$SOUND" ]] && command -v paplay >/dev/null 2>&1; then paplay "$SOUND" >/dev/null 2>&1; fi; true'
    router.runAudioProcess(script, "play-avatar-sound", [decision.path])
    return true
  }

  function playAttentionChime() {
    router.chimeTriggerCount += 1
    var script = 'SOUND="/usr/share/sounds/freedesktop/stereo/bell.oga"; ' +
      'if command -v canberra-gtk-play >/dev/null 2>&1; then canberra-gtk-play -i bell >/dev/null 2>&1; ' +
      'elif [[ -r "$SOUND" ]] && command -v pw-play >/dev/null 2>&1; then pw-play "$SOUND" >/dev/null 2>&1; ' +
      'elif [[ -r "$SOUND" ]] && command -v paplay >/dev/null 2>&1; then paplay "$SOUND" >/dev/null 2>&1; fi; true'
    router.runAudioProcess(script, "", [])
  }

  function readDirectDndState() {
    if (typeof router.dndOverride === "boolean") {
      return router.dndOverride
    }
    if (Commons.IpcRegistry && typeof Commons.IpcRegistry.call === "function") {
      var res = Commons.IpcRegistry.call("notifications", "isDnd", [])
      if (res && res.ran) {
        return String(res.output || "").trim().toLowerCase() === "on"
      }
    }
    return null
  }

  function isDoNotDisturbActive() {
    var direct = router.readDirectDndState()
    return direct !== null ? direct : router._polledDesktopDnd
  }

  function probeDesktopDnd() {
    var direct = router.readDirectDndState()
    if (direct !== null) {
      router.desktopDoNotDisturb = direct
      return
    }
    var quietPath = router.xdgStateHome + "/omarchy/notifications/quiet.json"
    if (typeof router.dndProbeAdapter === "function") {
      router.dndProbeAdapter(quietPath, function(isOn) {
        var on = Boolean(isOn)
        router._polledDesktopDnd = on
        router.desktopDoNotDisturb = on
      })
      return
    }
    if (Quickshell.env("TOMIGARCHY_PLUGIN_SMOKE_FIXTURE") === "1") {
      return
    }
    var proc = Qt.createQmlObject('import Quickshell.Io; Process {}', router)
    var collector = Qt.createQmlObject('import Quickshell.Io; StdioCollector { waitForEnd: true }', proc)
    proc.stdout = collector
    var script = 'QUIET="$1"; ' +
      'if [[ -r "$QUIET" ]] && grep -q \'"dnd"[[:space:]]*:[[:space:]]*true\' "$QUIET" 2>/dev/null; then echo "on"; exit 0; fi; ' +
      'if command -v makoctl >/dev/null 2>&1 && makoctl mode 2>/dev/null | grep -qE "^(do-not-disturb|dnd)$"; then echo "on"; exit 0; fi; ' +
      'if command -v swaync-client >/dev/null 2>&1 && [[ "$(swaync-client -D 2>/dev/null || true)" == "true" ]]; then echo "on"; exit 0; fi; ' +
      'if command -v dunstctl >/dev/null 2>&1 && [[ "$(dunstctl is-paused 2>/dev/null || true)" == "true" ]]; then echo "on"; exit 0; fi; ' +
      'echo "off"'
    proc.command = ["bash", "-c", script, "dnd-probe", quietPath]
    proc.onExited.connect(function(code) {
      if (code === 0 && collector.text) {
        var on = String(collector.text).trim().toLowerCase() === "on"
        router._polledDesktopDnd = on
        router.desktopDoNotDisturb = on
      }
      proc.destroy()
    })
    proc.running = true
  }

  function makeBubbleRecord(event, expiresAtMs, existing) {
    var seq = existing ? existing.seq : (router._bubbleSeq += 1)
    var createdAtMs = existing ? existing.createdAtMs : Date.now()
    return {
      key: event.key,
      tier: event.tier,
      subjectId: event.subjectId,
      title: event.title,
      summary: event.summary,
      requestId: event.requestId || "",
      turnId: event.turnId || "",
      questionId: event.questionId || "",
      attentionKind: event.attentionKind || "",
      choices: event.choices || [],
      seq: seq,
      createdAtMs: createdAtMs,
      expiresAtMs: expiresAtMs || 0
    }
  }

  function isBubbleDismissed(key) {
    return !!(key && router._dismissedBubbleKeys && router._dismissedBubbleKeys[key] === true)
  }

  function findSpeechBubble(bubbleKey) {
    if (!bubbleKey) return null
    for (var i = 0; i < router.speechBubbles.length; i++) {
      var b = router.speechBubbles[i]
      if (b && b.key === bubbleKey) return b
    }
    return null
  }

  function bubbleRequestId(bubbleKey) {
    var b = router.findSpeechBubble(bubbleKey)
    return b && b.requestId ? String(b.requestId) : ""
  }

  function clearPendingFocus() {
    router.pendingFocusIntent = ""
    router.pendingFocusRequestId = ""
  }

  function requestCardFocus(intent, requestId) {
    router.pendingFocusIntent = intent ? String(intent) : ""
    router.pendingFocusRequestId = requestId ? String(requestId) : ""
    router.focusRequestSeq += 1
  }

  function clearBubbleChoicesFocus() {
    router.focusedBubbleKey = ""
    router.focusedChoiceIndex = -1
  }

  function setFocusedBubble(bubbleKey, choiceIndex) {
    if (!bubbleKey) {
      router.clearBubbleChoicesFocus()
      return false
    }
    var b = router.findSpeechBubble(bubbleKey)
    if (!b || !Router.hasDiscreteBubbleChoices(b)) return false
    var choices = Helpers.toList(b.choices)
    if (choices.length === 0) return false
    var idx = typeof choiceIndex === "number" ? Math.floor(choiceIndex) : 0
    if (idx < 0) idx = 0
    if (idx >= choices.length) idx = choices.length - 1
    router.focusedBubbleKey = b.key
    router.focusedChoiceIndex = idx
    return true
  }

  function stepFocusedBubbleChoice(delta, bubbleKey) {
    var targetKey = bubbleKey ? String(bubbleKey) : router.focusedBubbleKey
    if (!targetKey) return -1
    var b = router.findSpeechBubble(targetKey)
    if (!b || !Router.hasDiscreteBubbleChoices(b)) return -1
    var choices = Helpers.toList(b.choices)
    if (choices.length === 0) return -1
    var cur = (router.focusedBubbleKey === b.key && router.focusedChoiceIndex >= 0) ? router.focusedChoiceIndex : 0
    var nextIdx = (cur + delta + choices.length) % choices.length
    router.focusedBubbleKey = b.key
    router.focusedChoiceIndex = nextIdx
    return nextIdx
  }

  function focusBubbleChoices(bubbleKey) {
    if (!router.detached || !router.isDetachedOnFocusedMonitor) return false
    var vis = router.visibleSpeechBubbles || []
    for (var i = 0; i < vis.length; i++) {
      var b = vis[i]
      if (b && Router.hasDiscreteBubbleChoices(b) && (!bubbleKey || b.key === bubbleKey)) {
        router.focusedBubbleKey = b.key
        router.focusedChoiceIndex = 0
        return true
      }
    }
    return false
  }

  function getFocusedBubbleInfo() {
    if (router.focusedBubbleKey === "") return null
    var b = router.findSpeechBubble(router.focusedBubbleKey)
    if (!b) return null
    return {
      key: b.key,
      subjectId: b.subjectId,
      requestId: b.requestId ? String(b.requestId) : ""
    }
  }

  function trackUnresolvedArrivalSeq(data) {
    var updated = Router.updateUnresolvedArrivalSeq(
      router._unresolvedArrivalSeqByKey,
      router._unresolvedBatchSeq,
      data,
      router.speechBubbles
    )
    router._unresolvedArrivalSeqByKey = updated.seqByKey
    router._unresolvedBatchSeq = updated.batchSeq
  }

  function pruneExpiredBubbles() {
    var now = Date.now()
    var kept = []
    var changed = false
    for (var i = 0; i < router.speechBubbles.length; i++) {
      var b = router.speechBubbles[i]
      if (!b) {
        changed = true
        continue
      }
      if (b.expiresAtMs > 0 && now >= b.expiresAtMs) {
        changed = true
      } else {
        kept.push(b)
      }
    }
    if (changed) {
      router.setSpeechBubbles(kept)
    }
  }

  function dismissSpeechBubble(bubbleKey) {
    if (!bubbleKey) return
    var nextDismissed = Helpers.cloneObj(router._dismissedBubbleKeys)
    nextDismissed[String(bubbleKey)] = true
    router._dismissedBubbleKeys = nextDismissed
    var kept = []
    for (var i = 0; i < router.speechBubbles.length; i++) {
      if (router.speechBubbles[i] && router.speechBubbles[i].key !== bubbleKey) {
        kept.push(router.speechBubbles[i])
      }
    }
    if (router.focusedBubbleKey === bubbleKey) {
      router.clearBubbleChoicesFocus()
    }
    router.setSpeechBubbles(kept)
  }

  function dismissNonAttentionBubble(bubbleKey) {
    var b = router.findSpeechBubble(bubbleKey)
    if (b && b.tier !== "attention") {
      router.dismissSpeechBubble(bubbleKey)
    }
  }

  function openUnresolvedChat(subjectId, requestId, bubbleKey) {
    router.dismissNonAttentionBubble(bubbleKey)
    router.clearBubbleChoicesFocus()
    if (subjectId) {
      router.requestCardFocus("chat_response", requestId || "")
    }
    router.openChatRequested(subjectId || "", requestId || "")
  }

  function openChatFromBubble(subjectId, bubbleKey) {
    router.openUnresolvedChat(subjectId, router.bubbleRequestId(bubbleKey), bubbleKey)
  }

  function triggerCompletedTurnAnimation(subjectId) {
    router.completedAnimationTriggerCount += 1
    router.lastCompletedAnimationSubjectId = subjectId ? String(subjectId) : ""
    router.completedTurnAnimationTriggered(router.lastCompletedAnimationSubjectId)
  }

  function sendDesktopNotification(tier, event) {
    var payload = Router.formatDesktopNotification(tier, event)
    router.desktopNotificationCount += 1
    var nextLog = router.desktopNotificationsSent.slice()
    nextLog.push({
      tier: tier,
      subjectId: event && event.subjectId ? String(event.subjectId) : "",
      title: payload.title,
      body: payload.body,
      urgency: payload.urgency
    })
    router.desktopNotificationsSent = nextLog
    if (typeof router.desktopNotificationAdapter === "function") {
      router.desktopNotificationAdapter(payload, tier, event)
      return
    }
    if (Quickshell.env("TOMIGARCHY_DISABLE_NOTIFICATIONS") === "1" || Quickshell.env("TOMIGARCHY_PLUGIN_SMOKE_FIXTURE") === "1") {
      return
    }
    var proc = Qt.createQmlObject('import Quickshell.Io; Process {}', router)
    proc.command = [
      "notify-send",
      "-a", "Tomigarchy",
      "-u", payload.urgency,
      "--",
      payload.title,
      payload.body
    ]
    proc.onExited.connect(function() {
      proc.destroy()
    })
    proc.running = true
  }

  // Single shared bubble reconciliation and commit helper used by both initial focus sync and live snapshot diffing.
  function reconcileAndCommitBubbles(liveEvents, unreadOutcomeByKey, extraBubblesByKey, includeMissingLive, now) {
    var liveAttentionByKey = {}
    var events = liveEvents || []
    for (var i = 0; i < events.length; i++) {
      liveAttentionByKey[events[i].key] = events[i]
    }
    var nextBubblesByKey = {}
    var existingList = router.speechBubbles || []
    for (var bIdx = 0; bIdx < existingList.length; bIdx++) {
      var existing = existingList[bIdx]
      if (!existing || !existing.key) continue
      if (router.isBubbleDismissed(existing.key)) continue
      if (existing.expiresAtMs > 0 && now >= existing.expiresAtMs) continue

      if (existing.tier === "attention") {
        var liveEv = liveAttentionByKey[existing.key]
        if (!liveEv) continue
        nextBubblesByKey[existing.key] = router.makeBubbleRecord(liveEv, 0, existing)
      } else if (existing.tier === "reminder") {
        nextBubblesByKey[existing.key] = existing
      } else if (!unreadOutcomeByKey || unreadOutcomeByKey[existing.key]) {
        nextBubblesByKey[existing.key] = existing
      }
    }
    if (includeMissingLive) {
      for (var j = 0; j < events.length; j++) {
        var ev = events[j]
        if (router.isBubbleDismissed(ev.key) || nextBubblesByKey[ev.key] || (extraBubblesByKey && extraBubblesByKey[ev.key])) continue
        nextBubblesByKey[ev.key] = router.makeBubbleRecord(ev, 0)
      }
    }
    if (extraBubblesByKey) {
      var extraKeys = Object.keys(extraBubblesByKey)
      for (var e = 0; e < extraKeys.length; e++) {
        nextBubblesByKey[extraKeys[e]] = extraBubblesByKey[extraKeys[e]]
      }
    }
    var finalBubbles = []
    var keys = Object.keys(nextBubblesByKey)
    for (var k = 0; k < keys.length; k++) {
      finalBubbles.push(nextBubblesByKey[keys[k]])
    }
    router.setSpeechBubbles(finalBubbles)
  }

  function syncLiveAttentionBubbles(data) {
    if (!router.isPrimaryNotificationOwner || !data || !data.engine || data.engine.connected === false || !router.isDetachedOnFocusedMonitor) {
      return
    }
    router.reconcileAndCommitBubbles(Router.collectLiveAttentionEvents(data), null, null, true, Date.now())
  }

  function evaluateSnapshotNotifications(data) {
    if (!router.isPrimaryNotificationOwner || !data || !data.engine || data.engine.connected === false) {
      return
    }
    router.trackUnresolvedArrivalSeq(data)
    var liveAttentionEvents = Router.collectLiveAttentionEvents(data)
    var unreadOutcomeEvents = Router.collectUnreadOutcomeEvents(data)
    var notifiedSnoozeEvents = Router.collectNotifiedSnoozeEvents(data)

    var nextAttentionIds = []
    for (var i = 0; i < liveAttentionEvents.length; i++) {
      nextAttentionIds.push(liveAttentionEvents[i].requestId)
    }
    var nextOutcomeKeys = []
    var unreadOutcomeByKey = {}
    for (var j = 0; j < unreadOutcomeEvents.length; j++) {
      nextOutcomeKeys.push(unreadOutcomeEvents[j].key)
      unreadOutcomeByKey[unreadOutcomeEvents[j].key] = unreadOutcomeEvents[j]
    }
    var nextNotifiedSnoozeIds = []
    for (var s = 0; s < notifiedSnoozeEvents.length; s++) {
      nextNotifiedSnoozeIds.push(notifiedSnoozeEvents[s].snoozeId)
    }

    var dnd = router.isDoNotDisturbActive()
    router.desktopDoNotDisturb = dnd
    var onFocusedDetached = router.isDetachedOnFocusedMonitor

    if (!router._hasSeenConnectedSnapshot) {
      router._hasSeenConnectedSnapshot = true
      router._knownLiveAttentionIds = nextAttentionIds
      router._knownUnreadOutcomeKeys = nextOutcomeKeys
      router._knownNotifiedSnoozeIds = nextNotifiedSnoozeIds
      var initialNow = Date.now()
      var initialExtraBubbles = {}
      for (var is = 0; is < notifiedSnoozeEvents.length; is++) {
        var initSnoozeEv = notifiedSnoozeEvents[is]
        var initRoute = Router.resolveNotificationRoute("reminder", onFocusedDetached, dnd)
        if (initRoute.showBubble && !router.isBubbleDismissed(initSnoozeEv.key)) {
          initialExtraBubbles[initSnoozeEv.key] = router.makeBubbleRecord(initSnoozeEv, initialNow + router.failedBubbleDurationMs)
        }
        if (initRoute.sendDesktopNotification) {
          router.sendDesktopNotification("reminder", initSnoozeEv)
        }
        router.snoozeReminderDelivered(initSnoozeEv.subjectId, initSnoozeEv.snoozeId)
      }
      if (onFocusedDetached || Object.keys(initialExtraBubbles).length > 0) {
        router.reconcileAndCommitBubbles(liveAttentionEvents, unreadOutcomeByKey, initialExtraBubbles, onFocusedDetached, initialNow)
      }
      return
    }

    var newAttentionIds = Router.findAddedKeys(router._knownLiveAttentionIds, nextAttentionIds)
    var newOutcomeKeys = Router.findAddedKeys(router._knownUnreadOutcomeKeys, nextOutcomeKeys)
    var newNotifiedSnoozeIds = Router.findAddedKeys(router._knownNotifiedSnoozeIds, nextNotifiedSnoozeIds)
    router._knownLiveAttentionIds = nextAttentionIds
    router._knownUnreadOutcomeKeys = nextOutcomeKeys
    router._knownNotifiedSnoozeIds = nextNotifiedSnoozeIds

    var newAttentionSet = {}
    for (var a = 0; a < newAttentionIds.length; a++) newAttentionSet[newAttentionIds[a]] = true
    var newOutcomeSet = {}
    for (var o = 0; o < newOutcomeKeys.length; o++) newOutcomeSet[newOutcomeKeys[o]] = true
    var newSnoozeSet = {}
    for (var sn = 0; sn < newNotifiedSnoozeIds.length; sn++) newSnoozeSet[newNotifiedSnoozeIds[sn]] = true

    if (Router.shouldPlayAttentionChime(router.soundEnabled, dnd, newAttentionIds.length)) {
      router.playAttentionChime()
    }

    var now = Date.now()
    var extraBubblesByKey = {}

    for (var na = 0; na < liveAttentionEvents.length; na++) {
      var attnEv = liveAttentionEvents[na]
      if (newAttentionSet[attnEv.requestId] !== true) continue
      var attnRoute = Router.resolveNotificationRoute("attention", onFocusedDetached, dnd)
      if (attnRoute.showBubble && !router.isBubbleDismissed(attnEv.key)) {
        extraBubblesByKey[attnEv.key] = router.makeBubbleRecord(attnEv, 0)
      }
      if (attnRoute.sendDesktopNotification) {
        router.sendDesktopNotification("attention", attnEv)
      }
    }

    if (newOutcomeKeys.length > 0) {
      router.outcomesArrived()
    }
    for (var no = 0; no < unreadOutcomeEvents.length; no++) {
      var outEv = unreadOutcomeEvents[no]
      if (newOutcomeSet[outEv.key] !== true) continue
      var outRoute = Router.resolveNotificationRoute(outEv.tier, onFocusedDetached, dnd)
      if (outRoute.triggerCompletedAnimation) {
        router.triggerCompletedTurnAnimation(outEv.subjectId)
      }
      if (outRoute.showBubble && !router.isBubbleDismissed(outEv.key)) {
        var ttl = outEv.tier === "failed" ? router.failedBubbleDurationMs : router.completedBubbleDurationMs
        extraBubblesByKey[outEv.key] = router.makeBubbleRecord(outEv, now + ttl)
      }
      if (outRoute.sendDesktopNotification) {
        router.sendDesktopNotification(outEv.tier, outEv)
      }
    }

    for (var ns = 0; ns < notifiedSnoozeEvents.length; ns++) {
      var snoozeEv = notifiedSnoozeEvents[ns]
      if (newSnoozeSet[snoozeEv.snoozeId] !== true) continue
      var snoozeRoute = Router.resolveNotificationRoute("reminder", onFocusedDetached, dnd)
      if (snoozeRoute.showBubble && !router.isBubbleDismissed(snoozeEv.key)) {
        extraBubblesByKey[snoozeEv.key] = router.makeBubbleRecord(snoozeEv, now + router.failedBubbleDurationMs)
      }
      if (snoozeRoute.sendDesktopNotification) {
        router.sendDesktopNotification("reminder", snoozeEv)
      }
      router.snoozeReminderDelivered(snoozeEv.subjectId, snoozeEv.snoozeId)
    }

    router.reconcileAndCommitBubbles(liveAttentionEvents, unreadOutcomeByKey, extraBubblesByKey, onFocusedDetached, now)
  }

  function handleGlobalHotkey() {
    var focusedBubble = router.getFocusedBubbleInfo()
    var unresolvedItems = Router.collectUnresolvedItems(
      router.snapshot,
      router._unresolvedArrivalSeqByKey,
      router.speechBubbles
    )
    var decision = Router.resolveGlobalHotkeyAction({
      detachedOnFocusedMonitor: router.isDetachedOnFocusedMonitor,
      overlayOpen: typeof router.isOverlayOpenFn === "function" ? Boolean(router.isOverlayOpenFn()) : false,
      visibleBubbles: router.visibleSpeechBubbles,
      focusedBubble: focusedBubble,
      unresolvedItems: unresolvedItems,
      inNewChatMenu: typeof router.isInNewChatMenuFn === "function" ? Boolean(router.isInNewChatMenuFn()) : false
    })

    if (decision.action === "focus_bubble") {
      if (router.focusBubbleChoices(decision.bubbleKey)) {
        return "focus_bubble"
      }
      decision = {
        action: "open_unresolved",
        subjectId: decision.subjectId,
        requestId: decision.requestId,
        bubbleKey: decision.bubbleKey
      }
    }

    if (decision.action === "open_unresolved" && decision.subjectId) {
      router.openUnresolvedChat(decision.subjectId, decision.requestId || "", decision.bubbleKey)
      return "open_unresolved"
    }

    if (decision.action === "close_card") {
      router.closeOverlayRequested()
      return "close_card"
    }

    router.clearBubbleChoicesFocus()
    router.requestCardFocus("new_chat", "")
    router.openNewChatRequested()
    return "open_new_chat"
  }
}
