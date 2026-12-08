// Pure JS helpers for multi-account provider status, badges, auth labels, and rate-limit countdowns.
.pragma library

function capitalizeWord(word) {
  var s = String(word || "").trim();
  if (!s) return "";
  return s.charAt(0).toUpperCase() + s.slice(1);
}

function providerAlertKind(provider) {
  if (!provider || typeof provider !== "object") return "";
  var status = String(provider.status || "").toLowerCase();
  if (status === "rate_limited") return "rate_limited";
  if (status === "unauthenticated") return "unauthenticated";
  if (status === "error") return "error";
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

function formatProviderName(providerId) {
  var raw = String(providerId || "").trim();
  var lower = raw.toLowerCase();
  if (lower === "claudeagent" || lower === "claude") return "Claude";
  if (lower === "codex") return "Codex";
  if (lower === "antigravity") return "Antigravity";
  return capitalizeWord(raw);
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

function formatAuthMethodLabel(authMethod) {
  var raw = String(authMethod || "").trim();
  if (!raw) return "";
  var lower = raw.toLowerCase();
  if (lower === "cli") return "CLI";
  if (lower === "oauth") return "OAuth";
  if (lower === "api_key" || lower === "apikey") return "API Key";
  if (lower === "chatgpt") return "ChatGPT";
  return capitalizeWord(raw);
}

function formatRateLimitCountdown(resetAtIso, nowMs) {
  if (typeof resetAtIso !== "string" || resetAtIso.trim() === "") return "";
  var targetMs = Date.parse(resetAtIso.trim());
  if (isNaN(targetMs)) return "";
  var currentMs = typeof nowMs === "number" && isFinite(nowMs) ? nowMs : Date.now();
  var remainingMs = targetMs - currentMs;
  if (remainingMs <= 0) {
    return "Resetting now";
  }
  var totalSeconds = Math.ceil(remainingMs / 1000);
  var hours = Math.floor(totalSeconds / 3600);
  var minutes = Math.floor((totalSeconds % 3600) / 60);
  var seconds = totalSeconds % 60;
  if (hours > 0) {
    return minutes > 0
      ? ("Resets in " + hours + "h " + minutes + "m")
      : ("Resets in " + hours + "h");
  }
  if (minutes > 0) {
    return seconds > 0
      ? ("Resets in " + minutes + "m " + seconds + "s")
      : ("Resets in " + minutes + "m");
  }
  return "Resets in " + seconds + "s";
}
