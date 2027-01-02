// Pure JS helpers for Speech Bubble lifecycle, urgency routing, DND chimes, and global hotkey resolution.
.pragma library
.import "ListHelpers.js" as ListHelpers
.import "SessionState.js" as SessionState
.import "ProviderHelpers.js" as ProviderHelpers

function notificationSubjects(snapshot) {
  var subjects = snapshot ? ListHelpers.toList(snapshot.subjects) : [];
  if (subjects.length === 0) return [];
  var providers = snapshot.engine && snapshot.engine.providers;
  return subjects.filter(function(subject) {
    return subject && !SessionState.isHistoricSession(subject) && !ProviderHelpers.isSubjectProviderDisabled(providers, subject);
  });
}

function collectLiveAttentionIds(snapshot) {
  var ids = [];
  var subjects = notificationSubjects(snapshot);
  for (var i = 0; i < subjects.length; i++) {
    var subj = subjects[i];
    if (!ListHelpers.isList(subj.attention)) continue;
    var live = SessionState.filterLiveAttention(subj.attention);
    for (var j = 0; j < live.length; j++) {
      if (live[j].requestId) {
        ids.push(String(live[j].requestId));
      }
    }
  }
  return ids;
}

function findAddedKeys(prevKeys, nextKeys) {
  var next = ListHelpers.toList(nextKeys);
  if (next.length === 0) return [];
  var prevSet = {};
  var prev = ListHelpers.toList(prevKeys);
  for (var i = 0; i < prev.length; i++) {
    prevSet[String(prev[i])] = true;
  }
  var added = [];
  for (var j = 0; j < next.length; j++) {
    var key = String(next[j]);
    if (!prevSet[key]) {
      added.push(key);
    }
  }
  return added;
}

var MAX_VISIBLE_SPEECH_BUBBLES = 3;

function buildBubbleChoices(attention) {
  if (!attention || typeof attention !== "object") return [];
  if (attention.kind === "approval") {
    return [
      { id: "accept", label: "Approve", action: "approve", style: "accent" },
      { id: "decline", label: "Decline", action: "approve", style: "urgent" },
      { id: "open_chat", label: "Open session", action: "open_chat", style: "neutral" }
    ];
  }
  if (attention.kind === "answer") {
    var rawChoices = SessionState.toList(attention.choices);
    var validChoices = [];
    for (var i = 0; i < rawChoices.length; i++) {
      var c = rawChoices[i];
      if (!c || typeof c !== "object") continue;
      var cid = c.id !== undefined && c.id !== null ? String(c.id).trim() : "";
      if (cid === "") continue;
      validChoices.push({
        id: cid,
        label: SessionState.normalizeOneLineSummary(c.label, cid),
        action: "answer",
        style: typeof c.style === "string" ? c.style : "neutral"
      });
    }
    if (validChoices.length >= 2 && validChoices.length <= 3) {
      validChoices.push({ id: "open_chat", label: "Open session", action: "open_chat", style: "neutral" });
      return validChoices;
    }
    return [
      { id: "open_chat", label: "Open session", action: "open_chat", style: "neutral" }
    ];
  }
  if (attention.kind === "remediation") {
    var remChoices = SessionState.toList(attention.choices);
    var bubbleChoices = [];
    for (var r = 0; r < remChoices.length && bubbleChoices.length < 3; r++) {
      var parsed = SessionState.parseRemediationChoice(remChoices[r], "");
      if (parsed) bubbleChoices.push(parsed);
    }
    bubbleChoices.push({ id: "open_chat", label: "Open session", action: "open_chat", style: "neutral" });
    return bubbleChoices;
  }
  return [
    { id: "open_chat", label: "Open session", action: "open_chat", style: "neutral" }
  ];
}

function countDiscreteBubbleChoices(bubble) {
  if (!bubble || typeof bubble !== "object" || bubble.tier !== "attention") return 0;
  var choices = SessionState.toList(bubble.choices);
  var count = 0;
  for (var i = 0; i < choices.length; i++) {
    var c = choices[i];
    if (c && (c.action === "approve" || c.action === "answer" || c.action === "fork" || c.action === "wait")) {
      count += 1;
    }
  }
  return count;
}

function hasDiscreteBubbleChoices(bubble) {
  var discreteCount = countDiscreteBubbleChoices(bubble);
  return discreteCount >= 2 && discreteCount <= 3;
}

function parseTimestampMs(raw) {
  if (typeof raw === "number" && isFinite(raw)) return raw;
  if (typeof raw === "string" && raw.trim() !== "") {
    var parsed = Date.parse(raw);
    if (!isNaN(parsed)) return parsed;
  }
  return 0;
}

function attentionEventKey(subjectId, requestId) {
  return "attention:" + String(subjectId || "") + ":" + String(requestId || "");
}

function outcomeEventKey(subjectId, turnId, result) {
  return "outcome:" + String(subjectId || "") + ":" + String(turnId || "") + ":" + String(result || "completed");
}

function snoozeEventKey(subjectId, snoozeId) {
  return "snooze:" + String(subjectId || "") + ":" + String(snoozeId || "");
}

function collectSnapshotUnresolvedEntries(snapshot) {
  var entries = [];
  var seenKeys = {};
  var subjects = notificationSubjects(snapshot);
  var orderIdx = 0;
  for (var i = 0; i < subjects.length; i++) {
    var subj = subjects[i];
    if (!subj.id) continue;
    var subjId = String(subj.id);
    var obsMs = parseTimestampMs(subj.observedAt);

    if (ListHelpers.isList(subj.attention)) {
      var liveAttn = SessionState.filterLiveAttention(subj.attention);
      for (var j = 0; j < liveAttn.length; j++) {
        var attn = liveAttn[j];
        if (!attn || !attn.requestId) continue;
        var attnKey = attentionEventKey(subjId, attn.requestId);
        if (seenKeys[attnKey]) continue;
        seenKeys[attnKey] = true;
        entries.push({
          key: attnKey,
          tier: "attention",
          subjectId: subjId,
          requestId: String(attn.requestId),
          observedAtMs: obsMs,
          index: orderIdx++
        });
      }
    }

    if (subj.unreadOutcome && subj.unreadOutcome.unread === true) {
      var result = String(subj.unreadOutcome.result || "completed");
      var turnId = subj.unreadOutcome.turnId ? String(subj.unreadOutcome.turnId) : "";
      var outKey = outcomeEventKey(subjId, turnId, result);
      if (!seenKeys[outKey]) {
        seenKeys[outKey] = true;
        entries.push({
          key: outKey,
          tier: result === "failed" ? "failed" : "completed",
          subjectId: subjId,
          requestId: "",
          observedAtMs: obsMs,
          index: orderIdx++
        });
      }
    }
  }
  return entries;
}

function updateUnresolvedArrivalSeq(prevSeqByKey, currentBatchSeq, snapshot, speechBubbles) {
  var prevSeq = prevSeqByKey && typeof prevSeqByKey === "object" ? prevSeqByKey : {};
  var nextSeq = {};
  var currentKeys = [];
  var seen = {};
  var entries = collectSnapshotUnresolvedEntries(snapshot);
  for (var i = 0; i < entries.length; i++) {
    if (!seen[entries[i].key]) {
      seen[entries[i].key] = true;
      currentKeys.push(entries[i].key);
    }
  }
  var bubblesList = SessionState.toList(speechBubbles);
  for (var b = 0; b < bubblesList.length; b++) {
    var bub = bubblesList[b];
    if (bub && bub.key && !seen[bub.key]) {
      seen[bub.key] = true;
      currentKeys.push(String(bub.key));
    }
  }
  var hasNew = false;
  for (var k = 0; k < currentKeys.length; k++) {
    if (typeof prevSeq[currentKeys[k]] !== "number") {
      hasNew = true;
      break;
    }
  }
  var baseSeq = typeof currentBatchSeq === "number" ? currentBatchSeq : 0;
  var batch = hasNew ? (baseSeq + 1) : baseSeq;
  for (var m = 0; m < currentKeys.length; m++) {
    var key = currentKeys[m];
    nextSeq[key] = typeof prevSeq[key] === "number" ? prevSeq[key] : batch;
  }
  return { seqByKey: nextSeq, batchSeq: batch };
}

function collectUnresolvedItems(snapshot, arrivalSeqByKey, speechBubbles) {
  var seqMap = arrivalSeqByKey && typeof arrivalSeqByKey === "object" ? arrivalSeqByKey : {};
  var entries = collectSnapshotUnresolvedEntries(snapshot);
  var items = [];
  var seenKeys = {};
  var orderIdx = 0;

  for (var i = 0; i < entries.length; i++) {
    var e = entries[i];
    seenKeys[e.key] = true;
    items.push({
      key: e.key,
      tier: e.tier,
      subjectId: e.subjectId,
      requestId: e.requestId,
      seq: typeof seqMap[e.key] === "number" ? seqMap[e.key] : 0,
      observedAtMs: e.observedAtMs,
      index: orderIdx++
    });
  }

  var bubblesList = SessionState.toList(speechBubbles);
  for (var k = 0; k < bubblesList.length; k++) {
    var extra = bubblesList[k];
    if (!extra || !extra.key || !extra.subjectId || seenKeys[extra.key]) continue;
    var extraKey = String(extra.key);
    seenKeys[extraKey] = true;
    items.push({
      key: extraKey,
      tier: extra.tier ? String(extra.tier) : "completed",
      subjectId: String(extra.subjectId),
      requestId: extra.requestId ? String(extra.requestId) : "",
      seq: typeof seqMap[extraKey] === "number" ? seqMap[extraKey] : 0,
      observedAtMs: typeof extra.createdAtMs === "number" ? extra.createdAtMs : 0,
      index: orderIdx++
    });
  }

  items.sort(function(a, b) {
    if (a.seq !== b.seq) return b.seq - a.seq;
    if (a.observedAtMs !== b.observedAtMs) return b.observedAtMs - a.observedAtMs;
    var ra = bubbleUrgencyRank(a.tier);
    var rb = bubbleUrgencyRank(b.tier);
    if (ra !== rb) return ra - rb;
    return a.index - b.index;
  });

  return items;
}

function resolveGlobalHotkeyAction(ctx) {
  var c = ctx && typeof ctx === "object" ? ctx : {};
  var detachedOnFocused = c.detachedOnFocusedMonitor === true;
  var overlayOpen = c.overlayOpen === true;
  var visibleBubbles = SessionState.toList(c.visibleBubbles);
  var focusedBubble = c.focusedBubble && typeof c.focusedBubble === "object" ? c.focusedBubble : null;
  var unresolvedItems = SessionState.toList(c.unresolvedItems);
  var inNewChatMenu = c.inNewChatMenu === true;

  // Rule 1: If Detached Tomigarchy is displaying an unresolved Speech Bubble with 2-3 discrete options
  // and the bubble's option list does not yet have focus, focus the bubble's inline options.
  if (detachedOnFocused && !overlayOpen && visibleBubbles.length > 0) {
    if (focusedBubble && focusedBubble.subjectId) {
      // Pressing the global hotkey a second time while a bubble is focused opens the card directly to that chat.
      return {
        action: "open_unresolved",
        subjectId: String(focusedBubble.subjectId),
        requestId: focusedBubble.requestId ? String(focusedBubble.requestId) : "",
        bubbleKey: focusedBubble.key ? String(focusedBubble.key) : ""
      };
    }
    var topBubble = visibleBubbles[0];
    if (topBubble && hasDiscreteBubbleChoices(topBubble)) {
      return {
        action: "focus_bubble",
        bubbleKey: String(topBubble.key || ""),
        subjectId: String(topBubble.subjectId || ""),
        requestId: topBubble.requestId ? String(topBubble.requestId) : ""
      };
    }
  }

  // Rule 2: Otherwise, if any unresolved attention request or unacknowledged notification/Speech Bubble exists,
  // open the card directly into the chat of the most recent unresolved item.
  if (unresolvedItems.length > 0) {
    var target = unresolvedItems[0];
    return {
      action: "open_unresolved",
      subjectId: String(target.subjectId || ""),
      requestId: target.requestId ? String(target.requestId) : "",
      bubbleKey: target.key ? String(target.key) : ""
    };
  }

  // Rule 3: No unresolved items — open (or toggle closed if already open on active-chat menu with New chat focused).
  if (overlayOpen && inNewChatMenu) {
    return { action: "close_card" };
  }
  return { action: "open_new_chat" };
}

function collectLiveAttentionEvents(snapshot) {
  var events = [];
  var subjects = notificationSubjects(snapshot);
  for (var i = 0; i < subjects.length; i++) {
    var subj = subjects[i];
    if (!subj.id || !ListHelpers.isList(subj.attention)) continue;
    var live = SessionState.filterLiveAttention(subj.attention);
    for (var j = 0; j < live.length; j++) {
      var attn = live[j];
      if (!attn.requestId) continue;
      var opSummary = attn.operation
        ? (String(attn.operation) + (attn.resource ? (" on " + String(attn.resource)) : ""))
        : "";
      var kindMeta = SessionState.attentionKindMeta(attn.kind);
      var summary = SessionState.normalizeOneLineSummary(
        attn.prompt || attn.summary || attn.questionHeader || opSummary,
        kindMeta.fallbackSummary
      );
      events.push({
        key: attentionEventKey(subj.id, attn.requestId),
        tier: "attention",
        subjectId: String(subj.id),
        title: SessionState.normalizeOneLineSummary(subj.title, "Untitled Session"),
        summary: summary,
        requestId: String(attn.requestId),
        turnId: attn.turnId ? String(attn.turnId) : "",
        questionId: attn.questionId ? String(attn.questionId) : "",
        attentionKind: kindMeta.kind,
        choices: buildBubbleChoices(attn)
      });
    }
  }
  return events;
}

function collectUnreadOutcomeEvents(snapshot) {
  var events = [];
  var subjects = notificationSubjects(snapshot);
  for (var i = 0; i < subjects.length; i++) {
    var subj = subjects[i];
    if (!subj.id || !subj.unreadOutcome || subj.unreadOutcome.unread !== true) continue;
    var result = String(subj.unreadOutcome.result || "");
    if (result !== "failed" && result !== "completed") continue;
    var turnId = subj.unreadOutcome.turnId ? String(subj.unreadOutcome.turnId) : "";
    var fallback = result === "failed" ? "Turn failed" : "Turn completed";
    var summary = SessionState.normalizeOneLineSummary(
      subj.unreadOutcome.diagnostic || subj.unreadOutcome.summary || "",
      fallback
    );
    events.push({
      key: outcomeEventKey(subj.id, turnId, result),
      tier: result,
      subjectId: String(subj.id),
      title: SessionState.normalizeOneLineSummary(subj.title, "Untitled Session"),
      summary: summary,
      turnId: turnId,
      result: result,
      choices: []
    });
  }
  return events;
}

function collectNotifiedSnoozeEvents(snapshot) {
  var events = [];
  var subjects = notificationSubjects(snapshot);
  var providers = snapshot && snapshot.engine
    ? ListHelpers.toList(snapshot.engine.providers)
    : [];
  for (var i = 0; i < subjects.length; i++) {
    var subj = subjects[i];
    if (!subj.id || !subj.snooze || typeof subj.snooze !== "object") continue;
    if (subj.snooze.status !== "notified" || subj.snooze.mode !== "remind" || !subj.snooze.id) continue;
    if (subj.snooze.reminderDelivered === true) continue;
    var snoozeId = String(subj.snooze.id);
    var instanceId = subj.snooze.providerInstanceId ? String(subj.snooze.providerInstanceId) : "";
    var providerLabel = instanceId || "Your account";
    for (var p = 0; p < providers.length; p++) {
      if (providers[p] && providers[p].instanceId === instanceId) {
        providerLabel = ProviderHelpers.formatProviderDisplayLabel(providers[p]);
        break;
      }
    }
    var summary = subj.snooze.hasDraft === true
      ? (providerLabel + " is ready again. Your draft is waiting.")
      : (providerLabel + " is ready again.");
    events.push({
      key: snoozeEventKey(subj.id, snoozeId),
      tier: "reminder",
      snoozeId: snoozeId,
      subjectId: String(subj.id),
      title: SessionState.normalizeOneLineSummary(subj.title, "Untitled Session"),
      summary: SessionState.normalizeOneLineSummary(summary, "Account is ready again"),
      choices: [
        { id: "open_chat", label: "Open session", action: "open_chat", style: "neutral" }
      ]
    });
  }
  return events;
}

function bubbleUrgencyRank(tier) {
  if (tier === "attention") return 0;
  if (tier === "failed") return 1;
  if (tier === "reminder") return 2;
  if (tier === "completed") return 3;
  return 4;
}

function sortSpeechBubbles(bubbles) {
  var list = SessionState.toList(bubbles).slice();
  list.sort(function(a, b) {
    var ra = bubbleUrgencyRank(a && a.tier);
    var rb = bubbleUrgencyRank(b && b.tier);
    if (ra !== rb) return ra - rb;
    var sa = a && typeof a.seq === "number" ? a.seq : 0;
    var sb = b && typeof b.seq === "number" ? b.seq : 0;
    if (sa !== sb) return sb - sa;
    var ta = a && typeof a.createdAtMs === "number" ? a.createdAtMs : 0;
    var tb = b && typeof b.createdAtMs === "number" ? b.createdAtMs : 0;
    return tb - ta;
  });
  return list;
}

function partitionSpeechBubbles(bubbles, maxVisible) {
  var limit = typeof maxVisible === "number" && maxVisible > 0 ? Math.floor(maxVisible) : MAX_VISIBLE_SPEECH_BUBBLES;
  var sorted = sortSpeechBubbles(bubbles);
  return {
    visible: sorted.slice(0, limit),
    overflowCount: Math.max(0, sorted.length - limit),
    totalCount: sorted.length
  };
}

function resolveNotificationRoute(tier, isDetachedOnFocusedMonitor, doNotDisturb) {
  var focusedDetached = isDetachedOnFocusedMonitor === true;
  var dnd = doNotDisturb === true;
  if (tier === "attention" || tier === "failed" || tier === "reminder") {
    if (focusedDetached) {
      return { showBubble: true, sendDesktopNotification: false, triggerCompletedAnimation: false };
    }
    return { showBubble: false, sendDesktopNotification: !dnd, triggerCompletedAnimation: false };
  }
  if (tier === "completed") {
    if (focusedDetached) {
      return { showBubble: true, sendDesktopNotification: false, triggerCompletedAnimation: true };
    }
    return { showBubble: false, sendDesktopNotification: false, triggerCompletedAnimation: false };
  }
  return { showBubble: false, sendDesktopNotification: false, triggerCompletedAnimation: false };
}

function shouldPlayAttentionChime(soundEnabled, doNotDisturb, newAttentionCount) {
  return Boolean(soundEnabled === true && doNotDisturb !== true && newAttentionCount > 0);
}

function formatDesktopNotification(tier, event) {
  var titleText = event && event.title ? String(event.title) : "Session";
  var summaryText = event && event.summary ? String(event.summary) : "";
  if (tier === "attention") {
    var prefix = SessionState.attentionKindMeta(event && event.attentionKind).notificationPrefix;
    return {
      urgency: "normal",
      title: prefix + titleText,
      body: summaryText !== "" ? summaryText : "Needs your attention"
    };
  }
  if (tier === "reminder") {
    return {
      urgency: "normal",
      title: "Tomigarchy · Account ready: " + titleText,
      body: summaryText !== "" ? summaryText : "Account is ready again"
    };
  }
  return {
    urgency: "normal",
    title: "Tomigarchy · Failed: " + titleText,
    body: summaryText !== "" ? summaryText : "Turn failed"
  };
}
