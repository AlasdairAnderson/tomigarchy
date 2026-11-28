// Pure JS helpers for avatar manifest validation, animation resolution, and companion status logic.
.pragma library

var MAX_AVATAR_SOUND_BYTES = 524288;
var MAX_AVATAR_FRAME_COUNT = 64;
var MIN_AVATAR_FPS = 0.5;
var MAX_AVATAR_FPS = 60;
var DEFAULT_FALLBACK_AVATAR_ID = "starter-sentinel";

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

function hasExplicitAnimation(manifest, stateKey) {
  if (!manifest || !manifest.animations || typeof stateKey !== "string" || stateKey === "") {
    return false;
  }
  return Object.prototype.hasOwnProperty.call(manifest.animations, stateKey) &&
    isValidAnimationDef(manifest.animations[stateKey]);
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

function isIntInRange(val, min, max) {
  return typeof val === "number" && isFinite(val) && Math.floor(val) === val && val >= min && (max === undefined || val <= max);
}

function isValidFps(val) {
  return typeof val === "number" && isFinite(val) && val >= MIN_AVATAR_FPS && val <= MAX_AVATAR_FPS;
}

function isValidAnimationDef(def) {
  if (!def || typeof def !== "object" || Array.isArray(def)) return false;
  if (!isIntInRange(def.row, 0)) {
    return false;
  }
  if (!isIntInRange(def.frameCount, 1, MAX_AVATAR_FRAME_COUNT)) {
    return false;
  }
  if (def.rowSpan !== undefined && !isIntInRange(def.rowSpan, 1)) {
    return false;
  }
  if (def.columnsPerRow !== undefined && !isIntInRange(def.columnsPerRow, 1, MAX_AVATAR_FRAME_COUNT)) {
    return false;
  }
  if (typeof def.rowSpan === "number" && typeof def.columnsPerRow === "number" && def.frameCount > def.rowSpan * def.columnsPerRow) {
    return false;
  }
  if (def.fps !== undefined && !isValidFps(def.fps)) {
    return false;
  }
  if (def.loop !== undefined && typeof def.loop !== "boolean") {
    return false;
  }
  if (def.frameDurations !== undefined) {
    if (!def.frameDurations || typeof def.frameDurations !== "object" || (!Array.isArray(def.frameDurations) && typeof def.frameDurations.length !== "number")) {
      return false;
    }
    var durations = toList(def.frameDurations);
    if (durations.length !== def.frameCount) {
      return false;
    }
    for (var i = 0; i < durations.length; i++) {
      var dur = durations[i];
      if (typeof dur !== "number" || !isFinite(dur) || dur <= 0) {
        return false;
      }
    }
  }
  if (def.loopDelayMs !== undefined && (typeof def.loopDelayMs !== "number" || !isFinite(def.loopDelayMs) || def.loopDelayMs < 0)) {
    return false;
  }
  if (def.next !== undefined && (typeof def.next !== "string" || def.next.trim() === "")) {
    return false;
  }
  if (def.flipX !== undefined && typeof def.flipX !== "boolean") {
    return false;
  }
  return true;
}

function validateManifest(raw, sourceDir) {
  if (!raw || typeof raw !== "object" || Array.isArray(raw)) return null;

  if (raw.schemaVersion !== 1) return null;
  if (typeof raw.id !== "string" || !/^[a-zA-Z0-9_-]+$/.test(raw.id)) return null;
  if (typeof raw.name !== "string" || raw.name.trim() === "") return null;
  if (typeof raw.spriteSheet !== "string" || raw.spriteSheet.trim() === "") return null;
  if (typeof raw.frameWidth !== "number" || !isFinite(raw.frameWidth) || raw.frameWidth <= 0) return null;
  if (typeof raw.frameHeight !== "number" || !isFinite(raw.frameHeight) || raw.frameHeight <= 0) return null;

  if (raw.fps !== undefined && !isValidFps(raw.fps)) {
    return null;
  }
  if (raw.scalingMode !== undefined && raw.scalingMode !== "pixel" && raw.scalingMode !== "smooth") {
    return null;
  }
  if (raw.smooth !== undefined && typeof raw.smooth !== "boolean") {
    return null;
  }

  var anims = raw.animations;
  if (!anims || typeof anims !== "object" || Array.isArray(anims)) return null;
  if (!isValidAnimationDef(anims.idle)) return null;

  var validAnims = {};
  for (var key in anims) {
    if (!Object.prototype.hasOwnProperty.call(anims, key)) continue;
    if (!isValidAnimationDef(anims[key])) {
      return null;
    }
    var src = anims[key];
    var entry = {
      row: src.row,
      frameCount: src.frameCount,
      fps: src.fps !== undefined ? src.fps : (raw.fps || 8),
      loop: src.loop !== undefined ? src.loop : defaultLoopForState(key),
      loopDelayMs: src.loopDelayMs !== undefined ? src.loopDelayMs : 0,
      flipX: src.flipX !== undefined ? src.flipX : false
    };
    if (src.rowSpan !== undefined) {
      entry.rowSpan = src.rowSpan;
    }
    if (src.columnsPerRow !== undefined) {
      entry.columnsPerRow = src.columnsPerRow;
    }
    if (src.frameDurations !== undefined) {
      entry.frameDurations = toList(src.frameDurations).slice();
    }
    if (src.next !== undefined) {
      entry.next = src.next;
    }
    validAnims[key] = entry;
  }

  var base = String(sourceDir || "").replace(/\/$/, "");
  var validSounds;
  if (raw.sounds !== undefined) {
    if (!raw.sounds || typeof raw.sounds !== "object" || Array.isArray(raw.sounds)) {
      return null;
    }
    validSounds = {};
    for (var sKey in raw.sounds) {
      if (!Object.prototype.hasOwnProperty.call(raw.sounds, sKey)) continue;
      if (String(sKey).trim() === "") return null;
      var sPath = raw.sounds[sKey];
      if (!isSafeRelativePath(sPath) || !/\.(ogg|wav)$/i.test(sPath)) {
        return null;
      }
      validSounds[sKey] = base !== "" ? (base + "/" + sPath) : sPath;
    }
  }

  var spritePath = raw.spriteSheet;
  if (base !== "" && spritePath.indexOf("/") !== 0 && spritePath.indexOf("file://") !== 0) {
    if (!isSafeRelativePath(spritePath)) return null;
    spritePath = base + "/" + spritePath;
  }

  var resolvedScalingMode = (raw.scalingMode === "smooth" || raw.scalingMode === "pixel")
    ? raw.scalingMode
    : (raw.smooth === true ? "smooth" : "pixel");

  var manifest = {
    schemaVersion: 1,
    id: raw.id,
    name: raw.name,
    version: raw.version || "1.0.0",
    author: raw.author || "Unknown",
    license: raw.license || "CC0-1.0",
    description: raw.description || "",
    spriteSheet: spritePath,
    frameWidth: Math.floor(raw.frameWidth),
    frameHeight: Math.floor(raw.frameHeight),
    fps: raw.fps && raw.fps >= MIN_AVATAR_FPS ? raw.fps : 8,
    scalingMode: resolvedScalingMode,
    smooth: resolvedScalingMode === "smooth",
    animations: validAnims
  };

  if (validSounds !== undefined) {
    manifest.sounds = validSounds;
  }

  return manifest;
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
  if (Object.prototype.hasOwnProperty.call(anims, stateKey) && isValidAnimationDef(anims[stateKey])) {
    return { key: stateKey, def: anims[stateKey] };
  }
  if (stateKey === "unread_outcome" && Object.prototype.hasOwnProperty.call(anims, "unread") && isValidAnimationDef(anims.unread)) {
    return { key: "unread", def: anims.unread };
  }
  if (stateKey === "unread" && Object.prototype.hasOwnProperty.call(anims, "unread_outcome") && isValidAnimationDef(anims.unread_outcome)) {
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
      isValidAnimationDef(anims["pet:walk"])) {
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
  if (Object.prototype.hasOwnProperty.call(anims, "idle") && isValidAnimationDef(anims.idle)) {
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

function isActiveChat(subject) {
  if (!subject || typeof subject !== "object") return false;
  if (subject.coverage === "historical") return false;
  if (subject.execution === "running") return true;
  if (hasLiveAttention(subject)) return true;
  if (subject.unreadOutcome && subject.unreadOutcome.unread === true) return true;
  return false;
}

var URGENCY_TIER_RANK = {
  attention: 0,
  failed: 1,
  unread_outcome: 2,
  running: 3,
  idle: 4
};

function chatUrgencyTier(subject) {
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

function mergeSettingsPayload(existingSettings, updates) {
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
  return out;
}

function providerAlertKind(provider) {
  if (!provider || typeof provider !== "object") return "";
  var status = String(provider.status || "").toLowerCase();
  if (status === "rate_limited") {
    return "rate_limited";
  }
  if (status === "unauthenticated") {
    return "unauthenticated";
  }
  if (status === "error") {
    return "error";
  }
  return "";
}

function isProviderAlert(provider) {
  return providerAlertKind(provider) !== "";
}

function unhealthyProviders(providers) {
  if (!Array.isArray(providers)) return [];
  var out = [];
  for (var i = 0; i < providers.length; i++) {
    if (isProviderAlert(providers[i])) {
      out.push(providers[i]);
    }
  }
  return out;
}

function providerAlertSummary(providers) {
  var list = unhealthyProviders(providers);
  if (list.length === 0) return "";
  if (list.length === 1) {
    var p = list[0];
    var label = p.label ? String(p.label) : formatProviderName(p.providerId || "Provider");
    if (!p.label && p.accountLabel) label += " (" + p.accountLabel + ")";
    var kind = providerAlertKind(p);
    var suffixByKind = {
      rate_limited: " rate-limited — Open Settings",
      unauthenticated: " unauthenticated — Open Settings",
      error: " error — Open Settings"
    };
    return label + (suffixByKind[kind] || " error — Open Settings");
  }
  return list.length + " providers need attention — Open Settings";
}

function capitalizeWord(word) {
  var s = String(word || "").trim();
  if (!s) return "";
  return s.charAt(0).toUpperCase() + s.slice(1);
}

function formatProviderName(providerId) {
  var raw = String(providerId || "").trim();
  var lower = raw.toLowerCase();
  if (lower === "claudeagent" || lower === "claude") return "Claude";
  if (lower === "codex") return "Codex";
  return capitalizeWord(raw);
}

function formatProviderBadge(providerId, providerInstanceId) {
  var pName = formatProviderName(providerId);
  var iid = String(providerInstanceId || "").trim();
  if (!pName && !iid) return "";
  if (!iid) return pName;
  var profile = iid;
  var colonIdx = iid.indexOf(":");
  if (colonIdx !== -1) {
    var prefix = iid.slice(0, colonIdx).trim();
    if (!pName && prefix) {
      pName = formatProviderName(prefix);
    }
    profile = iid.slice(colonIdx + 1).trim();
  }
  if (!profile || profile.toLowerCase() === String(providerId || "").trim().toLowerCase() || profile.toLowerCase() === pName.toLowerCase()) {
    return pName;
  }
  var parts = profile.split(/[-_]+/);
  var formattedParts = [];
  for (var i = 0; i < parts.length; i++) {
    var part = capitalizeWord(parts[i]);
    if (part) formattedParts.push(part);
  }
  var profileLabel = formattedParts.join(" ") || capitalizeWord(profile);
  return pName ? (pName + " (" + profileLabel + ")") : profileLabel;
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

function collectLiveAttentionIds(snapshot) {
  var ids = [];
  if (!snapshot || !Array.isArray(snapshot.subjects)) return ids;
  for (var i = 0; i < snapshot.subjects.length; i++) {
    var subj = snapshot.subjects[i];
    if (!subj || !Array.isArray(subj.attention)) continue;
    var live = filterLiveAttention(subj.attention);
    for (var j = 0; j < live.length; j++) {
      if (live[j].requestId) {
        ids.push(String(live[j].requestId));
      }
    }
  }
  return ids;
}

function findAddedKeys(prevKeys, nextKeys) {
  if (!Array.isArray(nextKeys) || nextKeys.length === 0) return [];
  var prevSet = {};
  if (Array.isArray(prevKeys)) {
    for (var i = 0; i < prevKeys.length; i++) {
      prevSet[String(prevKeys[i])] = true;
    }
  }
  var added = [];
  for (var j = 0; j < nextKeys.length; j++) {
    var key = String(nextKeys[j]);
    if (!prevSet[key]) {
      added.push(key);
    }
  }
  return added;
}

var MAX_VISIBLE_SPEECH_BUBBLES = 3;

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

function buildBubbleChoices(attention) {
  if (!attention || typeof attention !== "object") return [];
  if (attention.kind === "approval") {
    return [
      { id: "accept", label: "Approve", action: "approve", style: "accent" },
      { id: "decline", label: "Decline", action: "approve", style: "urgent" },
      { id: "open_chat", label: "Open chat", action: "open_chat", style: "neutral" }
    ];
  }
  if (attention.kind === "answer") {
    var rawChoices = toList(attention.choices);
    var validChoices = [];
    for (var i = 0; i < rawChoices.length; i++) {
      var c = rawChoices[i];
      if (!c || typeof c !== "object") continue;
      var cid = c.id !== undefined && c.id !== null ? String(c.id).trim() : "";
      if (cid === "") continue;
      validChoices.push({
        id: cid,
        label: normalizeOneLineSummary(c.label, cid),
        action: "answer",
        style: typeof c.style === "string" ? c.style : "neutral"
      });
    }
    if (validChoices.length >= 2 && validChoices.length <= 3) {
      validChoices.push({ id: "open_chat", label: "Open chat", action: "open_chat", style: "neutral" });
      return validChoices;
    }
    return [
      { id: "open_chat", label: "Open chat", action: "open_chat", style: "neutral" }
    ];
  }
  if (attention.kind === "remediation") {
    var remChoices = toList(attention.choices);
    var bubbleChoices = [];
    for (var r = 0; r < remChoices.length && bubbleChoices.length < 3; r++) {
      var parsed = parseRemediationChoice(remChoices[r], "");
      if (parsed) bubbleChoices.push(parsed);
    }
    bubbleChoices.push({ id: "open_chat", label: "Open chat", action: "open_chat", style: "neutral" });
    return bubbleChoices;
  }
  return [
    { id: "open_chat", label: "Open chat", action: "open_chat", style: "neutral" }
  ];
}

function countDiscreteBubbleChoices(bubble) {
  if (!bubble || typeof bubble !== "object" || bubble.tier !== "attention") return 0;
  var choices = toList(bubble.choices);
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

function collectSnapshotUnresolvedEntries(snapshot) {
  var entries = [];
  var seenKeys = {};
  var subjects = snapshot && Array.isArray(snapshot.subjects) ? snapshot.subjects : [];
  var orderIdx = 0;
  for (var i = 0; i < subjects.length; i++) {
    var subj = subjects[i];
    if (!subj || !subj.id || subj.coverage === "historical") continue;
    var subjId = String(subj.id);
    var obsMs = parseTimestampMs(subj.observedAt);

    if (Array.isArray(subj.attention)) {
      var liveAttn = filterLiveAttention(subj.attention);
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
  var bubblesList = toList(speechBubbles);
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

  var bubblesList = toList(speechBubbles);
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
  var visibleBubbles = toList(c.visibleBubbles);
  var focusedBubble = c.focusedBubble && typeof c.focusedBubble === "object" ? c.focusedBubble : null;
  var unresolvedItems = toList(c.unresolvedItems);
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
  if (!snapshot || !Array.isArray(snapshot.subjects)) return events;
  for (var i = 0; i < snapshot.subjects.length; i++) {
    var subj = snapshot.subjects[i];
    if (!subj || !subj.id || !Array.isArray(subj.attention)) continue;
    var live = filterLiveAttention(subj.attention);
    for (var j = 0; j < live.length; j++) {
      var attn = live[j];
      if (!attn.requestId) continue;
      var opSummary = attn.operation
        ? (String(attn.operation) + (attn.resource ? (" on " + String(attn.resource)) : ""))
        : "";
      var kindMeta = attentionKindMeta(attn.kind);
      var summary = normalizeOneLineSummary(
        attn.prompt || attn.summary || attn.questionHeader || opSummary,
        kindMeta.fallbackSummary
      );
      events.push({
        key: attentionEventKey(subj.id, attn.requestId),
        tier: "attention",
        subjectId: String(subj.id),
        title: normalizeOneLineSummary(subj.title, "Untitled Chat"),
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
  if (!snapshot || !Array.isArray(snapshot.subjects)) return events;
  for (var i = 0; i < snapshot.subjects.length; i++) {
    var subj = snapshot.subjects[i];
    if (!subj || !subj.id || !subj.unreadOutcome || subj.unreadOutcome.unread !== true) continue;
    var result = String(subj.unreadOutcome.result || "");
    if (result !== "failed" && result !== "completed") continue;
    var turnId = subj.unreadOutcome.turnId ? String(subj.unreadOutcome.turnId) : "";
    var fallback = result === "failed" ? "Turn failed" : "Turn completed";
    var summary = normalizeOneLineSummary(
      subj.unreadOutcome.diagnostic || subj.unreadOutcome.summary || "",
      fallback
    );
    events.push({
      key: outcomeEventKey(subj.id, turnId, result),
      tier: result,
      subjectId: String(subj.id),
      title: normalizeOneLineSummary(subj.title, "Untitled Chat"),
      summary: summary,
      turnId: turnId,
      result: result,
      choices: []
    });
  }
  return events;
}

function bubbleUrgencyRank(tier) {
  if (tier === "attention") return 0;
  if (tier === "failed") return 1;
  if (tier === "completed") return 2;
  return 3;
}

function sortSpeechBubbles(bubbles) {
  var list = toList(bubbles).slice();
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
  if (tier === "attention" || tier === "failed") {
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
  var titleText = event && event.title ? String(event.title) : "Chat";
  var summaryText = event && event.summary ? String(event.summary) : "";
  if (tier === "attention") {
    var prefix = attentionKindMeta(event && event.attentionKind).notificationPrefix;
    return {
      urgency: "normal",
      title: prefix + titleText,
      body: summaryText !== "" ? summaryText : "Needs your attention"
    };
  }
  return {
    urgency: "normal",
    title: "Tomigarchy · Failed: " + titleText,
    body: summaryText !== "" ? summaryText : "Turn failed"
  };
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
  if (!cwd || !providerId) return null;
  var projectTitle = typeof raw.projectTitle === "string" ? raw.projectTitle.trim() : "";
  var providerInstanceId = typeof raw.providerInstanceId === "string" ? raw.providerInstanceId.trim() : "";
  var model = typeof raw.model === "string" ? raw.model.trim() : "";
  return {
    cwd: cwd,
    projectTitle: projectTitle,
    providerId: providerId,
    providerInstanceId: providerInstanceId,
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
  var provBadge = formatProviderBadge(cfg.providerId, cfg.providerInstanceId);
  if (provBadge) parts.push(provBadge);
  if (cfg.model) parts.push(cfg.model);
  return parts.join(" · ");
}
