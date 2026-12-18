// Pure JS helpers for avatar sprite playback, animation resolution, and companion status logic.
.pragma library
.import "ProviderHelpers.js" as ProviderHelpers

var DEFAULT_FALLBACK_AVATAR_ID = "starter-tomigarchy";
var DEFAULT_FALLBACK_AVATAR_NAME = "Starter Tomigarchy";
var LEGACY_DEFAULT_AVATAR_IDS = ["starter-sentinel"];

function isLegacyDefaultAvatarId(packId) {
  if (typeof packId !== "string") return false;
  return LEGACY_DEFAULT_AVATAR_IDS.indexOf(packId.trim()) !== -1;
}

function normalizeAvatarPackId(packId) {
  if (typeof packId !== "string") return "";
  var trimmed = packId.trim();
  if (trimmed === "") return "";
  if (isLegacyDefaultAvatarId(trimmed)) {
    return DEFAULT_FALLBACK_AVATAR_ID;
  }
  return trimmed;
}

function isBundledDefaultAvatarId(packId) {
  return normalizeAvatarPackId(packId) === DEFAULT_FALLBACK_AVATAR_ID;
}

var DEFAULT_ANIMATION = {
  row: 0,
  frameCount: 1,
  rowSpan: 1,
  columnsPerRow: 1,
  fps: 2,
  loop: true,
  loopDelayMs: 0,
  flipX: false,
  effectiveState: "idle"
};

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

function resolveTimingMs(timings, key, fallback) {
  if (timings && typeof timings === "object") {
    var val = timings[key];
    if (typeof val === "number" && isFinite(val) && val > 0) {
      return Math.round(val);
    }
  }
  return fallback;
}

function extractBaseState(stateKey) {
  if (typeof stateKey !== "string") return "";
  var colonIdx = stateKey.indexOf(":");
  return colonIdx > 0 ? stateKey.slice(0, colonIdx) : "";
}

function normalizeTopLevelState(stateKey) {
  if (typeof stateKey !== "string" || stateKey.trim() === "") return "idle";
  var base = extractBaseState(stateKey);
  var top = base !== "" ? base : stateKey;
  if (top === "unread") return "unread_outcome";
  return top;
}

function hasPlayableAnimationDef(def) {
  return Boolean(
    def &&
    typeof def === "object" &&
    !Array.isArray(def) &&
    typeof def.row === "number" &&
    isFinite(def.row) &&
    def.row >= 0 &&
    typeof def.frameCount === "number" &&
    isFinite(def.frameCount) &&
    def.frameCount >= 1
  );
}

function hasExplicitAnimation(manifest, stateKey) {
  if (!manifest || !manifest.animations || typeof stateKey !== "string" || stateKey === "") {
    return false;
  }
  return Object.prototype.hasOwnProperty.call(manifest.animations, stateKey) &&
    hasPlayableAnimationDef(manifest.animations[stateKey]);
}

var ACTIVITY_HINTS = ["typing", "searching", "pondering"];

function resolveActivityHint(snapshot) {
  if (!snapshot || typeof snapshot !== "object") return "";
  var agg = snapshot.aggregate || {};
  var hint = agg.activityHint;
  return ACTIVITY_HINTS.indexOf(hint) !== -1 ? hint : "";
}

function resolveRunningSubState(activityHint) {
  return ACTIVITY_HINTS.indexOf(activityHint) !== -1 ? ("running:" + activityHint) : "running";
}

function nextRunningMicroCycleState(currentState, primaryHint, cycleStep) {
  var cycle = [];
  for (var c = 0; c < ACTIVITY_HINTS.length; c++) {
    cycle.push("running:" + ACTIVITY_HINTS[c]);
  }
  var primary = resolveRunningSubState(primaryHint);
  if (primary !== "running") {
    if (currentState !== primary) {
      return primary;
    }
    var others = [];
    for (var i = 0; i < cycle.length; i++) {
      if (cycle[i] !== primary) others.push(cycle[i]);
    }
    var step = typeof cycleStep === "number" && isFinite(cycleStep) && cycleStep >= 0 ? Math.floor(cycleStep) : 0;
    return others[step % others.length];
  }
  var idx = cycle.indexOf(currentState);
  if (idx === -1) {
    return cycle[0];
  }
  return cycle[(idx + 1) % cycle.length];
}

function sameAnimation(a, b) {
  if (!a || !b) return false;
  if (a.effectiveState !== b.effectiveState ||
      a.row !== b.row ||
      a.frameCount !== b.frameCount ||
      a.rowSpan !== b.rowSpan ||
      a.columnsPerRow !== b.columnsPerRow ||
      a.fps !== b.fps ||
      a.loop !== b.loop ||
      a.loopDelayMs !== b.loopDelayMs ||
      a.flipX !== b.flipX) {
    return false;
  }
  var da = a.frameDurations;
  var db = b.frameDurations;
  if (!da && !db) return true;
  if (!da || !db || da.length !== db.length) return false;
  for (var i = 0; i < da.length; i++) {
    if (da[i] !== db[i]) return false;
  }
  return true;
}

function resolveStateSoundPath(manifest, stateKey, exactOnly) {
  if (!manifest || !manifest.sounds || typeof manifest.sounds !== "object") return "";
  if (typeof stateKey !== "string" || stateKey.trim() === "") return "";
  var sounds = manifest.sounds;
  function lookupSound(key) {
    if (Object.prototype.hasOwnProperty.call(sounds, key) && typeof sounds[key] === "string") {
      return sounds[key];
    }
    if (key === "unread_outcome" && Object.prototype.hasOwnProperty.call(sounds, "unread") && typeof sounds.unread === "string") {
      return sounds.unread;
    }
    return "";
  }
  var direct = lookupSound(stateKey);
  if (direct) return direct;
  if (exactOnly === true) return "";
  var base = extractBaseState(stateKey);
  return base !== "" ? lookupSound(base) : "";
}

function shouldPlayPackSound(soundsEnabled, manifest, stateKey, cooldownActive, exactOnly) {
  if (soundsEnabled !== true || cooldownActive === true) {
    return { play: false, path: "" };
  }
  var path = resolveStateSoundPath(manifest, stateKey, exactOnly === true);
  if (!path) {
    return { play: false, path: "" };
  }
  return { play: true, path: path };
}

function isSmoothScaling(manifest) {
  if (!manifest) return false;
  if (manifest.scalingMode === "smooth") return true;
  if (manifest.scalingMode === "pixel") return false;
  return manifest.smooth === true;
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

function defaultLoopForState(stateKey) {
  return stateKey === "completed" ? false : true;
}

function resolveColumnsPerRow(def) {
  var fc = def && def.frameCount > 0 ? Math.floor(def.frameCount) : 1;
  if (def && typeof def.columnsPerRow === "number" && def.columnsPerRow > 0) {
    return Math.floor(def.columnsPerRow);
  }
  if (def && typeof def.rowSpan === "number" && def.rowSpan > 1) {
    return Math.max(1, Math.ceil(fc / def.rowSpan));
  }
  return fc;
}

function formatResolvedAnimation(def, effectiveState, packFps, overrideFlipX) {
  var colsPerRow = resolveColumnsPerRow(def);
  var rowSpan = (typeof def.rowSpan === "number" && def.rowSpan > 0)
    ? Math.floor(def.rowSpan)
    : ((typeof def.columnsPerRow === "number" && def.columnsPerRow > 0)
      ? Math.max(1, Math.ceil(def.frameCount / colsPerRow))
      : 1);
  var resolved = {
    row: def.row,
    frameCount: def.frameCount,
    rowSpan: rowSpan,
    columnsPerRow: colsPerRow,
    fps: def.fps || packFps,
    loop: def.loop !== undefined ? def.loop : defaultLoopForState(effectiveState),
    loopDelayMs: def.loopDelayMs !== undefined ? def.loopDelayMs : 0,
    flipX: overrideFlipX !== undefined ? overrideFlipX : (def.flipX === true),
    effectiveState: effectiveState
  };
  if (def.frameDurations !== undefined) {
    resolved.frameDurations = toList(def.frameDurations).slice();
  }
  if (def.next !== undefined) {
    resolved.next = def.next;
  }
  return resolved;
}

function hasSheetMetrics(metrics) {
  return !!(metrics && metrics.sheetWidth > 0 && metrics.sheetHeight > 0);
}

function isAnimationInSheetBounds(anim, metrics) {
  if (!hasSheetMetrics(metrics)) return true;
  var fw = metrics.frameWidth > 0 ? metrics.frameWidth : 32;
  var fh = metrics.frameHeight > 0 ? metrics.frameHeight : 32;
  var sheetCols = Math.floor(metrics.sheetWidth / fw);
  var sheetRows = Math.floor(metrics.sheetHeight / fh);
  if (!anim || sheetCols <= 0 || sheetRows <= 0) return false;
  var startRow = anim.row >= 0 ? Math.floor(anim.row) : -1;
  if (startRow < 0) return false;
  var fc = anim.frameCount > 0 ? Math.floor(anim.frameCount) : 1;
  var cols = resolveColumnsPerRow(anim);
  var rowsNeeded = Math.max(1, Math.ceil(fc / Math.max(1, cols)));
  var usedCols = rowsNeeded > 1 ? cols : Math.min(fc, cols);
  return (startRow + rowsNeeded) <= sheetRows && usedCols <= sheetCols;
}

function computeFrameCoords(anim, frameIndex, metrics) {
  var active = anim || DEFAULT_ANIMATION;

  if (hasSheetMetrics(metrics) && !isAnimationInSheetBounds(active, metrics)) {
    return {
      col: 0,
      row: 0,
      outOfBounds: true
    };
  }

  var fc = active.frameCount > 0 ? Math.floor(active.frameCount) : 1;
  var colsPerRow = Math.max(1, resolveColumnsPerRow(active));
  var rawIdx = typeof frameIndex === "number" && isFinite(frameIndex) ? Math.floor(frameIndex) : 0;
  var idx = Math.max(0, Math.min(rawIdx, fc - 1));
  var col = idx % colsPerRow;
  var row = (active.row >= 0 ? Math.floor(active.row) : 0) + Math.floor(idx / colsPerRow);

  return {
    col: col,
    row: row,
    outOfBounds: false
  };
}

function findAnimationWithUnreadAlias(anims, stateKey) {
  if (Object.prototype.hasOwnProperty.call(anims, stateKey) && hasPlayableAnimationDef(anims[stateKey])) {
    return { key: stateKey, def: anims[stateKey] };
  }
  if (stateKey === "unread_outcome" && Object.prototype.hasOwnProperty.call(anims, "unread") && hasPlayableAnimationDef(anims.unread)) {
    return { key: "unread", def: anims.unread };
  }
  if (stateKey === "unread" && Object.prototype.hasOwnProperty.call(anims, "unread_outcome") && hasPlayableAnimationDef(anims.unread_outcome)) {
    return { key: "unread_outcome", def: anims.unread_outcome };
  }
  return null;
}

function resolveAnimation(manifest, requestedState, sheetMetrics) {
  if (!manifest || !manifest.animations) {
    return DEFAULT_ANIMATION;
  }

  var packFps = manifest.fps || 8;
  var anims = manifest.animations;
  var req = typeof requestedState === "string" ? requestedState : "idle";
  var checkBounds = hasSheetMetrics(sheetMetrics);

  function pickIfInBounds(resolved) {
    if (!checkBounds || isAnimationInSheetBounds(resolved, sheetMetrics)) {
      return resolved;
    }
    return null;
  }

  // 1. Exact match (with top-level unread_outcome <-> unread alias)
  var exact = findAnimationWithUnreadAlias(anims, req);
  if (exact) {
    var exactRes = pickIfInBounds(formatResolvedAnimation(exact.def, exact.key, packFps));
    if (exactRes) return exactRes;
  }

  // 2. Directional walk fallback from pet:walk
  if ((req === "pet:walk_left" || req === "pet:walk_right") &&
      Object.prototype.hasOwnProperty.call(anims, "pet:walk") &&
      hasPlayableAnimationDef(anims["pet:walk"])) {
    var petWalk = anims["pet:walk"];
    var flipX = req === "pet:walk_left" ? !(petWalk.flipX === true) : (petWalk.flipX === true);
    var walkRes = pickIfInBounds(formatResolvedAnimation(petWalk, "pet:walk", packFps, flipX));
    if (walkRes) return walkRes;
  }

  // 3. Hierarchical <state>:<substate> fallback to base state
  var baseState = extractBaseState(req);
  if (baseState !== "") {
    var baseMatch = findAnimationWithUnreadAlias(anims, baseState);
    if (baseMatch) {
      var baseRes = pickIfInBounds(formatResolvedAnimation(baseMatch.def, baseMatch.key, packFps));
      if (baseRes) return baseRes;
    }
  }

  // 4. Fallback to idle
  if (Object.prototype.hasOwnProperty.call(anims, "idle") && hasPlayableAnimationDef(anims.idle)) {
    var idleRes = pickIfInBounds(formatResolvedAnimation(anims.idle, "idle", packFps));
    if (idleRes) return idleRes;
  }

  // 5. Safe default
  return DEFAULT_ANIMATION;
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

function resolveAnimationDurationMs(manifest, stateKey, fallbackMs) {
  var fallback = typeof fallbackMs === "number" && fallbackMs > 0 ? fallbackMs : 180;
  if (!manifest || !manifest.animations || !manifest.animations[stateKey]) {
    return fallback;
  }
  var anim = manifest.animations[stateKey];
  var durations = toList(anim.frameDurations);
  if (durations.length > 0) {
    var total = 0;
    for (var i = 0; i < durations.length; i++) {
      total += durations[i];
    }
    return Math.max(120, Math.min(1200, Math.round(total)));
  }
  var fps = anim.fps > 0 ? anim.fps : (manifest.fps > 0 ? manifest.fps : 8);
  var frames = anim.frameCount > 0 ? anim.frameCount : 1;
  return Math.max(120, Math.min(1200, Math.round((frames * 1000) / fps)));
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

function modelPreferenceKey(instanceId, modelSlug) {
  return ProviderHelpers.modelPreferenceKey(instanceId, modelSlug);
}

function normalizeFavouriteModels(raw) {
  if (!Array.isArray(raw)) return [];
  var seen = {};
  var out = [];
  for (var i = 0; i < raw.length; i++) {
    var entry = raw[i];
    if (!entry || typeof entry !== "object") continue;
    var inst = typeof entry.instanceId === "string" ? entry.instanceId.trim() : "";
    var model = typeof entry.model === "string" ? entry.model.trim() : "";
    if (!inst || !model) continue;
    var key = inst + "::" + model;
    if (seen[key]) continue;
    seen[key] = true;
    out.push({ instanceId: inst, model: model });
  }
  return out;
}

function normalizeDefaultThinkingByModel(raw) {
  if (!raw || typeof raw !== "object" || Array.isArray(raw)) return {};
  var out = {};
  for (var k in raw) {
    if (!Object.prototype.hasOwnProperty.call(raw, k)) continue;
    var key = String(k || "").trim();
    var val = typeof raw[k] === "string" ? raw[k].trim() : "";
    if (key.indexOf("::") > 0 && val !== "") {
      out[key] = val;
    }
  }
  return out;
}

function withToggledFavouriteModel(list, instanceId, modelSlug) {
  var inst = typeof instanceId === "string" ? instanceId.trim() : "";
  var model = typeof modelSlug === "string" ? modelSlug.trim() : "";
  var cur = normalizeFavouriteModels(list);
  if (!inst || !model) return cur;
  var found = false;
  var out = [];
  for (var i = 0; i < cur.length; i++) {
    if (cur[i].instanceId === inst && cur[i].model === model) {
      found = true;
    } else {
      out.push(cur[i]);
    }
  }
  if (!found) {
    out.push({ instanceId: inst, model: model });
  }
  return out;
}

function withUpdatedDefaultThinking(map, instanceId, modelSlug, thinkingId) {
  var out = normalizeDefaultThinkingByModel(map);
  var key = modelPreferenceKey(instanceId, modelSlug);
  if (!key) return out;
  var clean = typeof thinkingId === "string" ? thinkingId.trim() : "";
  if (clean === "") {
    delete out[key];
  } else {
    out[key] = clean;
  }
  return out;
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
