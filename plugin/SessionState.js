// Pure JS helpers for companion snapshot status, session sorting/filtering, history merging,
// drafts, settings state, pending actions, inline errors, and attention request dispatch.
.pragma library
.import "ProviderHelpers.js" as ProviderHelpers

function safeJsonParse(text, fallback) {
  if (typeof text !== "string" || text.trim() === "") return fallback;
  try {
    return JSON.parse(text);
  } catch (e) {
    return fallback;
  }
}

function cloneObj(src) {
  var out = {};
  if (src && typeof src === "object") {
    var keys = Object.keys(src);
    for (var i = 0; i < keys.length; i++) {
      out[keys[i]] = src[keys[i]];
    }
  }
  return out;
}

// Converts JS arrays and Qt6 QML QVariantList/sequence objects (where Array.isArray returns false) to a plain JS array.
function toList(raw) {
  if (!raw) return [];
  if (Array.isArray(raw)) return raw;
  if (typeof raw === "object" && typeof raw.length === "number" && raw.length >= 0) {
    var out = [];
    for (var i = 0; i < raw.length; i++) {
      out.push(raw[i]);
    }
    return out;
  }
  return [];
}

function isSafeRelativePath(candidate) {
  if (typeof candidate !== "string" || candidate.trim() === "") return false;
  if (candidate.indexOf("/") === 0 || candidate.indexOf("\\") === 0) return false;
  if (/^[a-zA-Z]:/.test(candidate) || candidate.indexOf("://") !== -1) return false;
  var parts = candidate.split(/[\\/]/);
  for (var i = 0; i < parts.length; i++) {
    if (parts[i] === "..") return false;
  }
  return true;
}

function isSnapshotExpired(snapshot, ttlMs) {
  if (!snapshot || !snapshot.generatedAt) return false;
  var generatedMs = Date.parse(snapshot.generatedAt);
  return !isNaN(generatedMs) && (Date.now() - generatedMs) > (ttlMs || 30000);
}

function resolveCompanionState(snapshot) {
  if (!snapshot || typeof snapshot !== "object") {
    return "stale";
  }

  var engine = snapshot.engine || {};
  if (engine.connected === false) {
    return "stale";
  }

  var agg = snapshot.aggregate || {};
  if (agg.freshness === "stale") {
    return "stale";
  }

  // TTL freshness check: if snapshot has not been updated within 30s, treat as stale
  if (isSnapshotExpired(snapshot, 30000)) {
    return "stale";
  }

  var pri = agg.priority;
  if (pri === "attention") return "attention";
  if (pri === "failed") return "failed";
  if (pri === "unread_outcome" || pri === "unread") return "unread_outcome";
  if (pri === "running") return "running";
  if (pri === "idle") return "idle";

  return agg.freshness === "stale" ? "stale" : "idle";
}

function statusSummary(snapshot) {
  if (!snapshot || !snapshot.engine || snapshot.engine.connected === false) {
    return "Offline · Stale";
  }
  if (isSnapshotExpired(snapshot, 30000)) {
    return "Offline · Stale (Snapshot Expired)";
  }
  var agg = snapshot.aggregate || {};
  var counts = agg.counts || {};
  var priorityMap = {
    attention: (counts.attention || 0) + " Needs Attention",
    failed: (counts.failed || 0) + " Failed Turn" + ((counts.failed || 0) > 1 ? "s" : ""),
    unread_outcome: (counts.unreadOutcome || 0) + " Unread Outcome" + ((counts.unreadOutcome || 0) > 1 ? "s" : ""),
    running: (counts.running || 0) + " Running"
  };
  if (priorityMap[agg.priority]) {
    return priorityMap[agg.priority];
  }
  return counts.total > 0 ? counts.total + " Watched (" + counts.idle + " Idle)" : "Idle";
}

function hasLiveAttention(subject) {
  if (!subject) return false;
  var list = toList(subject.attention);
  for (var i = 0; i < list.length; i++) {
    if (list[i] && list[i].live === true) {
      return true;
    }
  }
  return false;
}

function isHistoricSession(subject) {
  return Boolean(
    subject &&
    typeof subject === "object" &&
    (subject.coverage === "historical" || subject.settled === true)
  );
}

function hasCapability(subject, cap) {
  if (!subject || typeof subject !== "object" || !cap) return false;
  var caps = toList(subject.capabilities);
  return caps.indexOf(cap) !== -1;
}

function isActiveChat(subject) {
  if (!subject || typeof subject !== "object") return false;
  return !isHistoricSession(subject);
}

var URGENCY_TIER_RANK = {
  attention: 0,
  failed: 1,
  unread_outcome: 2,
  running: 3,
  idle: 4,
  historic: 5
};

function chatUrgencyTier(subject) {
  if (isHistoricSession(subject)) return "historic";
  if (hasLiveAttention(subject)) return "attention";
  if (subject && subject.unreadOutcome && subject.unreadOutcome.unread === true) {
    return subject.unreadOutcome.result === "failed" ? "failed" : "unread_outcome";
  }
  if (subject && subject.execution === "running") return "running";
  return "idle";
}

function chatPriorityRank(subject) {
  var tier = chatUrgencyTier(subject);
  return Object.prototype.hasOwnProperty.call(URGENCY_TIER_RANK, tier) ? URGENCY_TIER_RANK[tier] : 4;
}

function historicSortTimestamp(subject) {
  if (!subject || typeof subject !== "object") return 0;
  var raw = subject.settledAt || subject.observedAt || "";
  if (!raw) return 0;
  var parsed = Date.parse(raw);
  return isFinite(parsed) ? parsed : 0;
}

function sortHistoricSessions(subjects) {
  if (!Array.isArray(subjects) || subjects.length === 0) return [];
  var copy = subjects.slice();
  copy.sort(function(a, b) {
    var ta = historicSortTimestamp(a);
    var tb = historicSortTimestamp(b);
    if (tb !== ta) return tb - ta;
    var titleA = String((a && a.title) || "");
    var titleB = String((b && b.title) || "");
    var cmp = titleA.localeCompare(titleB);
    if (cmp !== 0) return cmp;
    return String((a && a.id) || "").localeCompare(String((b && b.id) || ""));
  });
  return copy;
}

function restoreActionForSubject(subject) {
  if (hasCapability(subject, "unsettle")) return "unsettle";
  if (hasCapability(subject, "resume")) return "resume";
  return "";
}

function canRestoreSubject(subject) {
  return restoreActionForSubject(subject) !== "";
}

function sortActiveChats(subjects) {
  if (!Array.isArray(subjects)) return [];
  var tagged = [];
  for (var i = 0; i < subjects.length; i++) {
    tagged.push({ item: subjects[i], rank: chatPriorityRank(subjects[i]), index: i });
  }
  tagged.sort(function(a, b) {
    if (a.rank !== b.rank) return a.rank - b.rank;
    return a.index - b.index;
  });
  var out = [];
  for (var j = 0; j < tagged.length; j++) {
    out.push(tagged[j].item);
  }
  return out;
}

function sortSessions(subjects) {
  if (!Array.isArray(subjects)) return [];
  var active = [];
  var historic = [];
  for (var i = 0; i < subjects.length; i++) {
    if (isHistoricSession(subjects[i])) {
      historic.push(subjects[i]);
    } else {
      active.push(subjects[i]);
    }
  }
  return sortActiveChats(active).concat(sortHistoricSessions(historic));
}

function getActiveChats(snapshot) {
  if (!snapshot || !Array.isArray(snapshot.subjects)) return [];
  var active = [];
  for (var i = 0; i < snapshot.subjects.length; i++) {
    if (isActiveChat(snapshot.subjects[i])) {
      active.push(snapshot.subjects[i]);
    }
  }
  return sortActiveChats(active);
}

function getHistoricSessions(snapshot) {
  if (!snapshot || !Array.isArray(snapshot.subjects)) return [];
  var historic = [];
  for (var i = 0; i < snapshot.subjects.length; i++) {
    if (isHistoricSession(snapshot.subjects[i])) {
      historic.push(snapshot.subjects[i]);
    }
  }
  return sortHistoricSessions(historic);
}

function getSessionsByFilter(snapshot, filterMode) {
  if (!snapshot || !Array.isArray(snapshot.subjects)) return [];
  var mode = filterMode === "historic" || filterMode === "all" ? filterMode : "active";
  if (mode === "historic") return getHistoricSessions(snapshot);
  if (mode === "all") return sortSessions(snapshot.subjects);
  return getActiveChats(snapshot);
}

function mergeHistoryEntries(existing, incoming, prependOlder, preserveDisjointOlder) {
  var prev = Array.isArray(existing) ? existing : [];
  var next = Array.isArray(incoming) ? incoming : [];
  if (prev.length === 0) return next.slice();
  if (next.length === 0) return prev.slice();

  var incomingIds = {};
  for (var i = 0; i < next.length; i++) {
    if (next[i] && next[i].id) {
      incomingIds[next[i].id] = true;
    }
  }

  if (prependOlder === true) {
    var outOlder = next.slice();
    for (var j = 0; j < prev.length; j++) {
      var item = prev[j];
      if (!item || !item.id || !incomingIds[item.id]) {
        outOlder.push(item);
      }
    }
    return outOlder;
  }

  // Latest refresh: preserve any previously loaded older prefix before the first overlapping id
  var firstOverlapPrevIdx = -1;
  for (var p = 0; p < prev.length; p++) {
    if (prev[p] && prev[p].id && incomingIds[prev[p].id]) {
      firstOverlapPrevIdx = p;
      break;
    }
  }
  if (firstOverlapPrevIdx > 0) {
    var outLatest = [];
    for (var k = 0; k < firstOverlapPrevIdx; k++) {
      outLatest.push(prev[k]);
    }
    for (var m = 0; m < next.length; m++) {
      outLatest.push(next[m]);
    }
    return outLatest;
  }
  if (firstOverlapPrevIdx === -1 && preserveDisjointOlder === true) {
    var outDisjoint = prev.slice();
    for (var d = 0; d < next.length; d++) {
      outDisjoint.push(next[d]);
    }
    return outDisjoint;
  }
  return next.slice();
}

function nextWrappedChatId(chats, currentId, delta) {
  if (!Array.isArray(chats) || chats.length === 0) return "";
  var step = typeof delta === "number" && delta !== 0 ? (delta > 0 ? 1 : -1) : 1;
  var idx = -1;
  for (var i = 0; i < chats.length; i++) {
    if (chats[i] && chats[i].id === currentId) {
      idx = i;
      break;
    }
  }
  var nextIdx = idx >= 0
    ? ((idx + step) % chats.length + chats.length) % chats.length
    : (step > 0 ? 0 : chats.length - 1);
  return chats[nextIdx] && chats[nextIdx].id ? String(chats[nextIdx].id) : "";
}

function withUpdatedDraft(draftsMap, subjectId, text) {
  var next = {};
  if (draftsMap && typeof draftsMap === "object") {
    var keys = Object.keys(draftsMap);
    for (var i = 0; i < keys.length; i++) {
      next[keys[i]] = draftsMap[keys[i]];
    }
  }
  var str = typeof text === "string" ? text : (text ? String(text) : "");
  if (subjectId) {
    if (str.length > 0) {
      next[subjectId] = str;
    } else {
      delete next[subjectId];
    }
  }
  return next;
}

function isNonEmptyDiffCommand(raw) {
  if (typeof raw === "string") {
    return raw.trim().length > 0;
  }
  if (raw && typeof raw === "object" && (Array.isArray(raw) || typeof raw.length === "number")) {
    var parts = toList(raw);
    var hasNonEmpty = false;
    for (var i = 0; i < parts.length; i++) {
      if (typeof parts[i] !== "string") return false;
      if (parts[i].trim().length > 0) hasNonEmpty = true;
    }
    return hasNonEmpty;
  }
  return false;
}

function hasConfiguredDiffCommand(userSettings) {
  return Boolean(userSettings && typeof userSettings === "object" && isNonEmptyDiffCommand(userSettings.diffCommand));
}

function detailCacheKey(target) {
  if (!target || typeof target !== "object") return "";
  return String(target.subjectId || "") +
    "|item:" + String(target.itemId || "") +
    "|req:" + String(target.requestId || "") +
    "|turn:" + String(target.turnId || "");
}

function withToggledKey(existingMap, key) {
  var next = {};
  if (existingMap && typeof existingMap === "object") {
    var keys = Object.keys(existingMap);
    for (var i = 0; i < keys.length; i++) {
      next[keys[i]] = existingMap[keys[i]];
    }
  }
  if (next[key] === true) {
    delete next[key];
  } else {
    next[key] = true;
  }
  return next;
}

function mergeSettingsPayload(existingSettings, updates, retiredKeys) {
  var out = {};
  if (existingSettings && typeof existingSettings === "object" && !Array.isArray(existingSettings)) {
    var existingKeys = Object.keys(existingSettings);
    for (var i = 0; i < existingKeys.length; i++) {
      out[existingKeys[i]] = existingSettings[existingKeys[i]];
    }
  }
  if (updates && typeof updates === "object" && !Array.isArray(updates)) {
    var updateKeys = Object.keys(updates);
    for (var j = 0; j < updateKeys.length; j++) {
      out[updateKeys[j]] = updates[updateKeys[j]];
    }
  }
  if (Array.isArray(retiredKeys)) {
    for (var r = 0; r < retiredKeys.length; r++) {
      delete out[retiredKeys[r]];
    }
  }
  return out;
}

function findSubjectById(subjects, subjectId) {
  if (!Array.isArray(subjects) || !subjectId) return null;
  for (var i = 0; i < subjects.length; i++) {
    if (subjects[i] && subjects[i].id === subjectId) {
      return subjects[i];
    }
  }
  return null;
}

function resolveEffectiveTab(detached, requestedTab) {
  if (detached) return "chats";
  if (requestedTab === "avatars" || requestedTab === "settings" || requestedTab === "chats") {
    return requestedTab;
  }
  return "chats";
}

function filterLiveAttention(attentionList) {
  var list = toList(attentionList);
  var out = [];
  for (var i = 0; i < list.length; i++) {
    var item = list[i];
    if (item && item.live) {
      out.push(item);
    }
  }
  return out;
}

function normalizeOneLineSummary(text, fallback) {
  var raw = typeof text === "string" ? text : "";
  var cleaned = raw.replace(/\s+/g, " ").trim();
  return cleaned !== "" ? cleaned : String(fallback || "");
}

var ATTENTION_KIND_META = {
  approval: {
    kind: "approval",
    liveTitle: "APPROVAL REQUIRED",
    resolvedTitle: "RESOLVED APPROVAL",
    fallbackSummary: "Approval required",
    notificationPrefix: "Tomigarchy · Approval: "
  },
  answer: {
    kind: "answer",
    liveTitle: "QUESTION",
    resolvedTitle: "RESOLVED QUESTION",
    fallbackSummary: "Question waiting for answer",
    notificationPrefix: "Tomigarchy · Question: "
  },
  remediation: {
    kind: "remediation",
    liveTitle: "RATE LIMIT REMEDIATION",
    resolvedTitle: "RESOLVED REMEDIATION",
    fallbackSummary: "Rate limit reached",
    notificationPrefix: "Tomigarchy · Rate Limit: "
  }
};

function attentionKindMeta(kind) {
  return ATTENTION_KIND_META[kind] || ATTENTION_KIND_META.approval;
}

function parseRemediationChoice(choice, fallbackId) {
  var id = choice && choice.id !== undefined && choice.id !== null
    ? String(choice.id).trim()
    : String(fallbackId || "").trim();
  if (id === "") return null;
  var isFork = (choice && choice.action === "fork") || id.indexOf("fork:") === 0;
  return {
    id: id,
    label: normalizeOneLineSummary(choice && choice.label, id),
    action: isFork ? "fork" : "wait",
    style: choice && typeof choice.style === "string" ? choice.style : (isFork ? "accent" : "neutral"),
    targetProviderId: choice && choice.targetProviderId ? String(choice.targetProviderId) : "",
    targetInstanceId: choice && choice.targetInstanceId
      ? String(choice.targetInstanceId)
      : (isFork ? id.slice(5) : "")
  };
}

function dispatchRemediationChoice(controller, subjectId, requestId, choice, fallbackId) {
  if (!controller || !subjectId) return;
  var parsed = parseRemediationChoice(choice, fallbackId);
  if (!parsed) return;
  if (parsed.action === "fork") {
    if (typeof controller.forkSubject === "function") {
      controller.forkSubject(subjectId, parsed.targetInstanceId, parsed.targetProviderId);
    }
  } else if (typeof controller.dismissRemediation === "function") {
    controller.dismissRemediation(subjectId, requestId || "");
  }
}

function dispatchAttentionChoice(controller, subjectId, attnData, choice, fallbackId, onResult) {
  if (!controller || !subjectId || !attnData) return;
  var choiceId = choice && choice.id !== undefined && choice.id !== null
    ? String(choice.id)
    : String(fallbackId || "");
  if (attnData.kind === "remediation") {
    dispatchRemediationChoice(controller, subjectId, attnData.requestId || "", choice, choiceId);
    return;
  }
  if (attnData.kind === "answer") {
    if (typeof controller.answerSubject === "function") {
      controller.answerSubject(
        subjectId,
        attnData.requestId,
        attnData.turnId || "",
        choiceId,
        attnData.questionId || "",
        onResult
      );
    }
    return;
  }
  if (typeof controller.approveSubject === "function") {
    controller.approveSubject(
      subjectId,
      attnData.requestId,
      attnData.turnId || "",
      choiceId,
      onResult
    );
  }
}

function actionMapKey(subjectId, actionKey) {
  var sid = subjectId !== undefined && subjectId !== null && String(subjectId).trim() !== ""
    ? String(subjectId).trim()
    : "global";
  return sid + "::" + String(actionKey || "");
}

function findPendingAction(pendingMap, subjectId, actionKey) {
  if (!pendingMap || !actionKey) return null;
  var key = actionMapKey(subjectId, actionKey);
  return pendingMap[key] || null;
}

function findPendingAttentionAction(pendingMap, subjectId, requestId) {
  if (!pendingMap || !subjectId || !requestId) return null;
  var reqId = String(requestId);
  return findPendingAction(pendingMap, subjectId, "approve:" + reqId)
    || findPendingAction(pendingMap, subjectId, "answer:" + reqId)
    || findPendingAction(pendingMap, subjectId, "dismiss-remediation:" + reqId)
    || null;
}

function isChoicePending(pendingEntry, choiceId) {
  if (!pendingEntry || !pendingEntry.meta || choiceId === undefined || choiceId === null) return false;
  var id = String(choiceId);
  return pendingEntry.meta.decision === id || pendingEntry.meta.answer === id;
}

function findInlineError(inlineErrorsMap, subjectId, scopeKey) {
  if (!inlineErrorsMap || !scopeKey) return "";
  var entry = inlineErrorsMap[actionMapKey(subjectId, scopeKey)];
  return entry && typeof entry.message === "string" ? entry.message : "";
}

function normalizeLastLaunchConfig(raw) {
  if (!raw || typeof raw !== "object" || Array.isArray(raw)) return null;
  var cwd = typeof raw.cwd === "string" ? raw.cwd.trim() : "";
  var providerId = typeof raw.providerId === "string" ? raw.providerId.trim() : "";
  if (!providerId) return null;
  var projectTitle = typeof raw.projectTitle === "string" ? raw.projectTitle.trim() : "";
  var providerInstanceId = typeof raw.providerInstanceId === "string" ? raw.providerInstanceId.trim() : "";
  var model = typeof raw.model === "string" ? raw.model.trim() : "";
  return {
    cwd: cwd,
    workspaceId: typeof raw.workspaceId === "string" ? raw.workspaceId : "",
    projectTitle: projectTitle,
    providerId: providerId,
    providerInstanceId: providerInstanceId,
    thinking: typeof raw.thinking === "string" ? raw.thinking.trim() : "",
    model: model
  };
}

function formatLaunchSummary(lastLaunch) {
  var cfg = normalizeLastLaunchConfig(lastLaunch);
  if (!cfg) return "";
  var parts = [];
  if (cfg.projectTitle) {
    parts.push(cfg.projectTitle);
  } else {
    var segs = cfg.cwd.replace(/\/+$/, "").split("/");
    parts.push(segs[segs.length - 1] || cfg.cwd);
  }
  var provBadge = ProviderHelpers.formatProviderBadge(cfg.providerId, cfg.providerInstanceId);
  if (provBadge) parts.push(provBadge);
  if (cfg.model) parts.push(cfg.model);
  return parts.join(" · ");
}

function normalizeNewSessionDraft(raw) {
  if (!raw || typeof raw !== "object" || Array.isArray(raw)) return null;
  return {
    prompt: typeof raw.prompt === "string" ? raw.prompt : "",
    workspaceId: typeof raw.workspaceId === "string" ? raw.workspaceId.trim() : "",
    workspacePath: typeof raw.workspacePath === "string" ? raw.workspacePath.trim() : "",
    workspaceName: typeof raw.workspaceName === "string" ? raw.workspaceName.trim() : "",
    providerInstanceId: typeof raw.providerInstanceId === "string" ? raw.providerInstanceId.trim() : "",
    model: typeof raw.model === "string" ? raw.model.trim() : "",
    thinking: typeof raw.thinking === "string" ? raw.thinking.trim() : "",
    explicitModelSelection: raw.explicitModelSelection === true
  };
}

function subjectIdFromStartResult(parsed) {
  if (!parsed || typeof parsed !== "object") return "";
  var res = parsed.result && typeof parsed.result === "object" ? parsed.result : parsed;
  if (typeof res.subjectId === "string" && res.subjectId.trim() !== "") {
    return res.subjectId.trim();
  }
  var k = res.subjectKey && typeof res.subjectKey === "object" ? res.subjectKey : null;
  if (k && k.environmentId && k.kind && k.providerId && k.providerInstanceId && k.nativeId) {
    return k.environmentId + ":" + k.kind + ":" + k.providerId + ":" + k.providerInstanceId + ":" + k.nativeId;
  }
  return "";
}
