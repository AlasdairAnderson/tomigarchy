// Pure JS helpers for avatar manifest validation, animation resolution, and companion status logic.
.pragma library

var DEFAULT_ANIMATION = {
  row: 0,
  frameCount: 1,
  fps: 2,
  loop: true,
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

function isValidAnimationDef(def) {
  if (!def || typeof def !== "object") return false;
  if (typeof def.row !== "number" || !isFinite(def.row) || def.row < 0 || Math.floor(def.row) !== def.row) {
    return false;
  }
  if (typeof def.frameCount !== "number" || !isFinite(def.frameCount) || def.frameCount < 1 || Math.floor(def.frameCount) !== def.frameCount) {
    return false;
  }
  if (def.fps !== undefined && (typeof def.fps !== "number" || !isFinite(def.fps) || def.fps <= 0)) {
    return false;
  }
  if (def.loop !== undefined && typeof def.loop !== "boolean") {
    return false;
  }
  return true;
}

function validateManifest(raw, sourceDir) {
  if (!raw || typeof raw !== "object") return null;

  if (raw.schemaVersion !== 1) return null;
  if (typeof raw.id !== "string" || !/^[a-zA-Z0-9_-]+$/.test(raw.id)) return null;
  if (typeof raw.name !== "string" || raw.name.trim() === "") return null;
  if (typeof raw.spriteSheet !== "string" || raw.spriteSheet.trim() === "") return null;
  if (typeof raw.frameWidth !== "number" || raw.frameWidth <= 0) return null;
  if (typeof raw.frameHeight !== "number" || raw.frameHeight <= 0) return null;

  var anims = raw.animations;
  if (!anims || typeof anims !== "object") return null;
  if (!isValidAnimationDef(anims.idle)) return null;

  var validAnims = {};
  for (var key in anims) {
    if (isValidAnimationDef(anims[key])) {
      validAnims[key] = {
        row: anims[key].row,
        frameCount: anims[key].frameCount,
        fps: anims[key].fps !== undefined ? anims[key].fps : (raw.fps || 8),
        loop: anims[key].loop !== undefined ? anims[key].loop : true
      };
    }
  }

  var base = String(sourceDir || "").replace(/\/$/, "");
  var spritePath = raw.spriteSheet;
  if (base !== "" && spritePath.indexOf("/") !== 0 && spritePath.indexOf("file://") !== 0) {
    spritePath = base + "/" + spritePath;
  }

  return {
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
    fps: raw.fps && raw.fps > 0 ? raw.fps : 8,
    animations: validAnims
  };
}

function resolveAnimation(manifest, requestedState) {
  if (!manifest || !manifest.animations) {
    return DEFAULT_ANIMATION;
  }

  var packFps = manifest.fps || 8;
  var target = manifest.animations[requestedState];

  // If requestedState is unread_outcome but manifest defines unread, or vice versa, fallback smoothly
  if (!target && requestedState === "unread_outcome" && manifest.animations.unread) {
    target = manifest.animations.unread;
  } else if (!target && requestedState === "unread" && manifest.animations.unread_outcome) {
    target = manifest.animations.unread_outcome;
  }

  if (isValidAnimationDef(target)) {
    return {
      row: target.row,
      frameCount: target.frameCount,
      fps: target.fps || packFps,
      loop: target.loop !== undefined ? target.loop : true,
      effectiveState: requestedState
    };
  }

  // Fallback to idle
  var idle = manifest.animations.idle;
  if (isValidAnimationDef(idle)) {
    return {
      row: idle.row,
      frameCount: idle.frameCount,
      fps: idle.fps || packFps,
      loop: idle.loop !== undefined ? idle.loop : true,
      effectiveState: "idle"
    };
  }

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
  if (!Array.isArray(attentionList)) return [];
  var out = [];
  for (var i = 0; i < attentionList.length; i++) {
    var item = attentionList[i];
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

function findNewLiveAttentionIds(prevIds, nextIds) {
  if (!Array.isArray(nextIds) || nextIds.length === 0) return [];
  var prevSet = {};
  if (Array.isArray(prevIds)) {
    for (var i = 0; i < prevIds.length; i++) {
      prevSet[String(prevIds[i])] = true;
    }
  }
  var added = [];
  for (var j = 0; j < nextIds.length; j++) {
    var id = String(nextIds[j]);
    if (!prevSet[id]) {
      added.push(id);
    }
  }
  return added;
}

