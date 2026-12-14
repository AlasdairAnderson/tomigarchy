// Pure JS helpers for multi-account provider status, badges, auth labels, and rate-limit countdowns.
.pragma library

function capitalizeWord(word) {
  var s = String(word || "").trim();
  if (!s) return "";
  return s.charAt(0).toUpperCase() + s.slice(1);
}

function isEnabled(provider) {
  return !!provider && provider.enabled !== false && provider.status !== "disabled";
}

function isInstanceDisabled(providers, instanceId) {
  return !!instanceId && Array.isArray(providers) && providers.some(function(provider) {
    return provider && provider.instanceId === instanceId && !isEnabled(provider);
  });
}

function isSubjectProviderDisabled(providers, subject) {
  return isInstanceDisabled(providers, subject && subject.key && subject.key.providerInstanceId);
}

function providerAlertKind(provider) {
  if (!isEnabled(provider)) return "";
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

function isProviderInstalled(provider) {
  if (!provider || typeof provider !== "object") return false;
  if (typeof provider.installed === "boolean") return provider.installed;
  var status = String(provider.status || "").toLowerCase();
  return status === "ready" || isProviderAlert(provider);
}

function providerAvailabilityTier(provider) {
  if (!provider || typeof provider !== "object") return 2;
  var status = String(provider.status || "").toLowerCase();
  if (status === "ready") return 0;
  if (isProviderAlert(provider)) return 1;
  return 2;
}

function formatIssueCountBadge(count) {
  var n = Number(count) || 0;
  if (n <= 0) return "";
  return n > 9 ? "9+" : String(n);
}

function sortProviders(providers) {
  if (!Array.isArray(providers) || providers.length === 0) return [];
  var indexed = [];
  for (var i = 0; i < providers.length; i++) {
    indexed.push({ item: providers[i], index: i });
  }
  indexed.sort(function(a, b) {
    var tierA = providerAvailabilityTier(a.item);
    var tierB = providerAvailabilityTier(b.item);
    if (tierA !== tierB) return tierA - tierB;
    var instA = isProviderInstalled(a.item) ? 0 : 1;
    var instB = isProviderInstalled(b.item) ? 0 : 1;
    if (instA !== instB) return instA - instB;
    return a.index - b.index;
  });
  var out = [];
  for (var j = 0; j < indexed.length; j++) {
    out.push(indexed[j].item);
  }
  return out;
}

function formatProviderDisplayLabel(provider) {
  if (!provider || typeof provider !== "object") return "Provider";
  var label = provider.label ? String(provider.label).trim() : "";
  if (label) return label;
  var base = formatProviderName(provider.providerId || "Provider");
  if (provider.accountLabel) {
    base += " (" + String(provider.accountLabel) + ")";
  }
  return base;
}

function formatProviderIssueLine(provider, nowMs) {
  if (!provider || typeof provider !== "object") return "";
  var label = formatProviderDisplayLabel(provider);
  var kind = providerAlertKind(provider);
  if (!kind) return "";
  var statusText = "Error";
  if (kind === "rate_limited") {
    statusText = "Rate limited";
  } else if (kind === "unauthenticated") {
    statusText = "Unauthenticated";
  }
  var detail = "";
  if (kind === "rate_limited" && provider.rateLimitResetAt) {
    detail = formatRateLimitCountdown(provider.rateLimitResetAt, nowMs);
  }
  if (!detail && provider.message) {
    detail = String(provider.message).trim();
  }
  return detail ? (label + ": " + statusText + " — " + detail) : (label + ": " + statusText);
}

function providerIssuesTooltip(providers, nowMs) {
  var list = unhealthyProviders(providers);
  if (list.length === 0) return "";
  var header = list.length === 1
    ? "1 provider issue (click to open Settings)"
    : (list.length + " provider issues (click to open Settings)");
  var lines = [header];
  for (var i = 0; i < list.length; i++) {
    var line = formatProviderIssueLine(list[i], nowMs);
    if (line) lines.push("• " + line);
  }
  return lines.join("\n");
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
