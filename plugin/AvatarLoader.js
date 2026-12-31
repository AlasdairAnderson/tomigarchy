// Pure JS helpers for avatar manifests, sprite-sheet frame math, animation choreography, and pack sound resolution.
.pragma library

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

function toNumberList(raw) {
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
var IDLE_ACTIVITY_STATES = [
  "idle:fidget",
  "idle:look",
  "idle:read",
  "idle:music",
  "idle:stretch"
];

function availableIdleActivities(manifest) {
  var out = [];
  for (var i = 0; i < IDLE_ACTIVITY_STATES.length; i++) {
    if (hasExplicitAnimation(manifest, IDLE_ACTIVITY_STATES[i])) {
      out.push(IDLE_ACTIVITY_STATES[i]);
    }
  }
  return out;
}

function nextIdleActivityState(manifest, stepIndex) {
  var available = availableIdleActivities(manifest);
  if (available.length === 0) return "";
  var step = typeof stepIndex === "number" && isFinite(stepIndex) && stepIndex >= 0
    ? Math.floor(stepIndex)
    : 0;
  return available[step % available.length];
}

function isAnimationLooping(manifest, stateKey) {
  if (!hasExplicitAnimation(manifest, stateKey)) return false;
  return manifest.animations[stateKey].loop !== false;
}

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
    resolved.frameDurations = toNumberList(def.frameDurations).slice();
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

function resolveAnimationDurationMs(manifest, stateKey, fallbackMs) {
  var fallback = typeof fallbackMs === "number" && fallbackMs > 0 ? fallbackMs : 180;
  if (!manifest || !manifest.animations || !manifest.animations[stateKey]) {
    return fallback;
  }
  var anim = manifest.animations[stateKey];
  var durations = toNumberList(anim.frameDurations);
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
