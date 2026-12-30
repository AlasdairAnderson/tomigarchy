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

function isConfigured(provider) {
  if (!provider || typeof provider !== "object") return false;
  return String(provider.status || "").toLowerCase() !== "unconfigured";
}

function isPickerVisibleProvider(provider) {
  return isEnabled(provider) && isConfigured(provider);
}

function isProviderErrorStatus(provider) {
  if (!isPickerVisibleProvider(provider)) return false;
  if (provider.installed === false) return true;
  var st = String(provider.status || "").toLowerCase();
  return st === "error" || st === "unauthenticated" || st === "rate_limited" || st === "unavailable";
}

function providerErrorSummary(provider) {
  if (!provider || typeof provider !== "object") return "";
  var st = String(provider.status || "").toLowerCase();
  if (provider.installed === false || st === "unavailable") {
    return provider.message ? String(provider.message).trim() : "Unavailable";
  }
  if (st === "unauthenticated") return "Sign in required";
  if (st === "rate_limited") return "Usage limit reached";
  if (st === "error") return provider.message ? String(provider.message).trim() : "Account error";
  return "";
}

function modelPreferenceKey(instanceId, modelSlug) {
  var inst = String(instanceId || "").trim();
  var slug = String(modelSlug || "").trim();
  if (!inst || !slug) return "";
  return inst + "::" + slug;
}

function isFavouriteModel(favourites, instanceId, modelSlug) {
  if (!isList(favourites)) return false;
  var inst = String(instanceId || "").trim();
  var slug = String(modelSlug || "").trim();
  if (!inst || !slug) return false;
  for (var i = 0; i < favourites.length; i++) {
    var f = favourites[i];
    if (f && f.instanceId === inst && f.model === slug) return true;
  }
  return false;
}

function savedDefaultThinking(defaultThinkingByModel, instanceId, modelSlug) {
  if (!defaultThinkingByModel || typeof defaultThinkingByModel !== "object") return "";
  var key = modelPreferenceKey(instanceId, modelSlug);
  if (!key) return "";
  var val = defaultThinkingByModel[key];
  return typeof val === "string" ? val.trim() : "";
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

function hasWorkspaceFavouriteOverride(workspaceEntry) {
  return Boolean(workspaceEntry && isList(workspaceEntry.favouriteModelsOverride));
}

function workspaceThinkingOverride(workspaceEntry) {
  if (!workspaceEntry || typeof workspaceEntry.thinkingLevelOverride !== "string") return "";
  return workspaceEntry.thinkingLevelOverride.trim();
}

function effectiveFavouriteModels(workspaceEntry, globalFavourites) {
  if (hasWorkspaceFavouriteOverride(workspaceEntry)) {
    var list = workspaceEntry.favouriteModelsOverride;
    var out = [];
    for (var i = 0; i < list.length; i++) {
      if (list[i]) out.push(list[i]);
    }
    return out;
  }
  return isList(globalFavourites) ? globalFavourites : [];
}

function isThinkingLevelSupported(modelEntry, thinkingId) {
  var clean = String(thinkingId || "").trim();
  if (!clean || !modelEntry || !isList(modelEntry.thinkingLevels)) return false;
  for (var i = 0; i < modelEntry.thinkingLevels.length; i++) {
    if (modelEntry.thinkingLevels[i] && modelEntry.thinkingLevels[i].id === clean) return true;
  }
  return false;
}

function availableThinkingLevelsAcrossProviders(providers, extraLevelId) {
  var seen = {};
  var out = [];
  var list = isList(providers) ? providers : [];
  for (var i = 0; i < list.length; i++) {
    var prov = list[i];
    if (!isPickerVisibleProvider(prov)) continue;
    var models = modelsForProvider(prov);
    for (var m = 0; m < models.length; m++) {
      var levels = models[m] && isList(models[m].thinkingLevels) ? models[m].thinkingLevels : [];
      for (var t = 0; t < levels.length; t++) {
        var lvl = levels[t];
        if (!lvl || !lvl.id || seen[lvl.id]) continue;
        seen[lvl.id] = true;
        out.push({ id: lvl.id, label: lvl.label || capitalizeWord(lvl.id) });
      }
    }
  }
  var extra = String(extraLevelId || "").trim();
  if (extra && !seen[extra]) {
    seen[extra] = true;
    out.push({ id: extra, label: formatThinkingLabel(extra, out) });
  }
  return out;
}

function availableModelOptionsAcrossProviders(providers) {
  var out = [];
  var list = isList(providers) ? providers : [];
  for (var i = 0; i < list.length; i++) {
    var prov = list[i];
    if (!isPickerVisibleProvider(prov)) continue;
    var models = modelsForProvider(prov);
    var provLabel = formatProviderDisplayLabel(prov);
    for (var m = 0; m < models.length; m++) {
      var item = models[m];
      if (!item || !item.slug) continue;
      out.push({
        instanceId: String(prov.instanceId || ""),
        providerId: String(prov.providerId || ""),
        providerLabel: provLabel,
        slug: item.slug,
        label: item.label,
        name: item.name
      });
    }
  }
  return out;
}

function resolveThinkingForModelEntry(entry, instanceId, requestedThinking, defaultThinkingByModel, wsThinkingOverride) {
  if (!entry) return "";
  var levels = isList(entry.thinkingLevels) ? entry.thinkingLevels : [];
  if (levels.length === 0) return "";
  var reqThinking = typeof requestedThinking === "string" ? requestedThinking.trim() : "";
  if (reqThinking !== "" && isThinkingLevelSupported(entry, reqThinking)) {
    return reqThinking;
  }
  var wsOverride = typeof wsThinkingOverride === "string" ? wsThinkingOverride.trim() : "";
  if (wsOverride !== "") {
    if (isThinkingLevelSupported(entry, wsOverride)) {
      return wsOverride;
    }
    return entry.defaultThinking || "";
  }
  var saved = savedDefaultThinking(defaultThinkingByModel, instanceId, entry.slug);
  if (saved !== "" && isThinkingLevelSupported(entry, saved)) {
    return saved;
  }
  return entry.defaultThinking || "";
}

function resolveEffectiveThinkingForModel(provider, modelSlug, defaultThinkingByModel, wsThinkingOverride) {
  if (!provider || typeof provider !== "object") return "";
  return resolveThinkingForModelEntry(
    findModelEntry(provider, modelSlug),
    provider.instanceId,
    "",
    defaultThinkingByModel,
    wsThinkingOverride
  );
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

function providerIconGlyph(providerId) {
  var name = formatProviderName(providerId || "");
  return name ? name.charAt(0).toUpperCase() : "•";
}

function providerIconSvgDataUri(providerId, tintColor) {
  var name = formatProviderName(providerId || "");
  var color = String(tintColor || "currentColor");
  var viewBox = "0 0 24 24";
  var body = "";

  if (name === "Claude") {
    // Claude starburst mark
    body = '<path fill="' + color + '" d="M12 1.75c.55 0 1 .45 1 1v5.62l3.98-3.98a1 1 0 1 1 1.41 1.41L14.41 9.78l5.42-1.45a1 1 0 1 1 .52 1.93L14.93 11.7l5.42 1.45a1 1 0 1 1-.52 1.93l-5.42-1.45 3.98 3.98a1 1 0 1 1-1.41 1.41L13 15.04v5.62a1 1 0 1 1-2 0v-5.62l-3.98 3.98a1 1 0 1 1-1.41-1.41l3.98-3.98-5.42 1.45a1 1 0 1 1-.52-1.93L9.07 11.7 3.65 10.26a1 1 0 1 1 .52-1.93l5.42 1.45-3.98-3.98a1 1 0 1 1 1.41-1.41L11 8.37V2.75c0-.55.45-1 1-1Z"/>';
  } else if (name === "Codex") {
    // OpenAI / Codex hexagonal knot mark
    body = '<path fill="' + color + '" d="M22.28 9.82a5.98 5.98 0 0 0-.52-4.91 6.05 6.05 0 0 0-6.51-2.9A6.07 6.07 0 0 0 4.98 4.18a5.98 5.98 0 0 0-4 2.9 6.05 6.05 0 0 0 .74 7.1 5.98 5.98 0 0 0 .51 4.91 6.05 6.05 0 0 0 6.51 2.9A5.98 5.98 0 0 0 13.26 24a6.06 6.06 0 0 0 5.77-4.21 5.99 5.99 0 0 0 4-2.9 6.06 6.06 0 0 0-.75-7.07Zm-9.02 12.61a4.48 4.48 0 0 1-2.88-1.04l.14-.08 4.78-2.76a.8.8 0 0 0 .39-.68v-6.74l2.02 1.17a.07.07 0 0 1 .04.05v5.58a4.5 4.5 0 0 1-4.49 4.5Zm-9.66-4.13a4.47 4.47 0 0 1-.53-3.01l.14.09 4.78 2.76a.77.77 0 0 0 .78 0l5.84-3.37v2.33a.08.08 0 0 1-.03.06l-4.84 2.79a4.5 4.5 0 0 1-6.14-1.65ZM2.34 7.9a4.49 4.49 0 0 1 2.37-1.97V11.6a.77.77 0 0 0 .39.68l5.81 3.35-2.02 1.17a.08.08 0 0 1-.07 0L3.99 14a4.5 4.5 0 0 1-1.65-6.1Zm16.6 3.86-5.83-3.39L15.12 7.2a.08.08 0 0 1 .07 0l4.83 2.79a4.49 4.49 0 0 1-.68 8.1v-5.68a.79.79 0 0 0-.4-.65Zm2.01-3.02-.14-.09-4.77-2.78a.78.78 0 0 0-.79 0L9.41 9.23V6.9a.07.07 0 0 1 .03-.06l4.83-2.79a4.5 4.5 0 0 1 6.68 4.66ZM8.31 12.86 6.29 11.7a.08.08 0 0 1-.04-.06V6.07a4.5 4.5 0 0 1 7.38-3.45l-.14.08L8.7 5.46a.8.8 0 0 0-.39.68v6.72Zm1.1-2.36 2.6-1.5 2.6 1.5v3l-2.6 1.5-2.6-1.5v-3Z"/>';
  } else if (name === "Antigravity") {
    // 4-point Antigravity / Gemini sparkle mark
    body = '<path fill="' + color + '" d="M12 1.5c.6 5.4 5.1 9.9 10.5 10.5-5.4.6-9.9 5.1-10.5 10.5-.6-5.4-5.1-9.9-10.5-10.5C6.9 11.4 11.4 6.9 12 1.5Z"/>';
  } else if (name === "Cursor") {
    viewBox = "0 0 466.73 532.09";
    body = '<path fill="' + color + '" d="M457.43,125.94L244.42,2.96c-6.84-3.95-15.28-3.95-22.12,0L9.3,125.94c-5.75,3.32-9.3,9.46-9.3,16.11v247.99c0,6.65,3.55,12.79,9.3,16.11l213.01,122.98c6.84,3.95,15.28,3.95,22.12,0l213.01-122.98c5.75-3.32,9.3-9.46,9.3-16.11v-247.99c0-6.65-3.55-12.79-9.3-16.11h-.01ZM444.05,151.99l-205.63,356.16c-1.39,2.4-5.06,1.42-5.06-1.36v-233.21c0-4.66-2.49-8.97-6.53-11.31L24.87,145.67c-2.4-1.39-1.42-5.06,1.36-5.06h411.26c5.84,0,9.49,6.33,6.57,11.39h-.01Z"/>';
  } else if (name === "Opencode") {
    viewBox = "0 0 32 40";
    body = '<path fill="' + color + '" d="M24 8H8V32H24V8ZM32 40H0V0H32V40Z"/>';
  } else {
    return "";
  }

  var svg = '<svg xmlns="http://www.w3.org/2000/svg" viewBox="' + viewBox + '">' + body + '</svg>';
  return "data:image/svg+xml;utf8," + encodeURIComponent(svg);
}

function formatShortModelName(modelSlug, providerId) {
  var raw = String(modelSlug || "").trim();
  if (!raw) {
    return formatProviderName(providerId || "Model") || "Model";
  }
  var slashIdx = raw.lastIndexOf("/");
  if (slashIdx >= 0 && slashIdx < raw.length - 1) {
    raw = raw.slice(slashIdx + 1);
  }
  // Strip YYYYMMDD date stamps (e.g. claude-sonnet-4-5-20250929 -> claude-sonnet-4-5)
  raw = raw.replace(/-\d{8}(?=-|$)/g, "");
  // Strip redundant provider prefix when the provider icon already denotes the provider
  var provName = formatProviderName(providerId || "");
  if (provName === "Claude" && /^claude[- ]/i.test(raw)) {
    raw = raw.slice(7);
    var m = raw.match(/^([a-z]+)-(\d+)-(\d+)(?:-(.+))?$/i);
    if (m) {
      raw = capitalizeWord(m[1]) + " " + m[2] + "." + m[3] + (m[4] ? (" " + m[4]) : "");
    }
  } else if (provName === "Codex" && /^gpt-/i.test(raw)) {
    raw = "GPT-" + raw.slice(4);
  }
  return raw;
}

function isList(val) {
  return !!val && typeof val === "object" && typeof val.length === "number";
}

function defaultModelForProvider(provider) {
  if (!provider || typeof provider !== "object") return "";
  if (typeof provider.defaultModel === "string" && provider.defaultModel.trim() !== "") {
    return provider.defaultModel.trim();
  }
  if (isList(provider.models) && provider.models.length > 0) {
    for (var i = 0; i < provider.models.length; i++) {
      var m = provider.models[i];
      if (m && m.isDefault === true && typeof m.slug === "string" && m.slug.trim() !== "") {
        return m.slug.trim();
      }
    }
    if (provider.models[0] && typeof provider.models[0].slug === "string" && provider.models[0].slug.trim() !== "") {
      return provider.models[0].slug.trim();
    }
  }
  return "";
}

function normalizeThinkingLevels(rawLevels) {
  if (!isList(rawLevels) || rawLevels.length === 0) return [];
  var out = [];
  for (var i = 0; i < rawLevels.length; i++) {
    var lvl = rawLevels[i];
    if (!lvl || typeof lvl !== "object") continue;
    var id = typeof lvl.id === "string" ? lvl.id.trim() : "";
    if (!id) continue;
    var label = typeof lvl.label === "string" && lvl.label.trim() !== ""
      ? lvl.label.trim()
      : capitalizeWord(id);
    out.push({
      id: id,
      label: label,
      isDefault: lvl.isDefault === true
    });
  }
  return out;
}

function modelsForProvider(provider) {
  if (!provider || typeof provider !== "object") return [];
  var providerId = String(provider.providerId || "");
  var rawModels = isList(provider.models) ? provider.models : [];
  var out = [];
  for (var i = 0; i < rawModels.length; i++) {
    var m = rawModels[i];
    if (!m || typeof m !== "object") continue;
    var slug = typeof m.slug === "string" ? m.slug.trim() : "";
    if (!slug) continue;
    var levels = normalizeThinkingLevels(m.thinkingLevels);
    var defaultThinking = "";
    if (typeof m.defaultThinking === "string" && m.defaultThinking.trim() !== "") {
      for (var t = 0; t < levels.length; t++) {
        if (levels[t].id === m.defaultThinking.trim()) {
          defaultThinking = levels[t].id;
          break;
        }
      }
    }
    if (!defaultThinking) {
      for (var d = 0; d < levels.length; d++) {
        if (levels[d].isDefault === true) {
          defaultThinking = levels[d].id;
          break;
        }
      }
    }
    var shortLabel = typeof m.shortName === "string" && m.shortName.trim() !== ""
      ? m.shortName.trim()
      : formatShortModelName(slug, providerId);
    out.push({
      slug: slug,
      label: shortLabel,
      name: typeof m.name === "string" && m.name.trim() !== "" ? m.name.trim() : shortLabel,
      isDefault: m.isDefault === true,
      thinkingLevels: levels,
      defaultThinking: defaultThinking
    });
  }
  if (out.length === 0) {
    var fallbackSlug = defaultModelForProvider(provider);
    if (fallbackSlug !== "") {
      out.push({
        slug: fallbackSlug,
        label: formatShortModelName(fallbackSlug, providerId),
        name: formatShortModelName(fallbackSlug, providerId),
        isDefault: true,
        thinkingLevels: [],
        defaultThinking: ""
      });
    }
  }
  return out;
}

function findModelEntry(provider, modelSlug) {
  var models = modelsForProvider(provider);
  var target = String(modelSlug || "").trim();
  if (target !== "") {
    for (var i = 0; i < models.length; i++) {
      if (models[i].slug === target) return models[i];
    }
  }
  return null;
}

function formatThinkingLabel(levelId, thinkingLevels) {
  var clean = String(levelId || "").trim();
  if (!clean) return "";
  if (isList(thinkingLevels)) {
    for (var i = 0; i < thinkingLevels.length; i++) {
      if (thinkingLevels[i] && thinkingLevels[i].id === clean) {
        return thinkingLevels[i].label || capitalizeWord(clean);
      }
    }
  }
  return capitalizeWord(clean);
}

function formatDestinationModelLabel(modelEntry, fallbackModelSlug, providerId, thinkingId) {
  var base = modelEntry && modelEntry.label
    ? String(modelEntry.label)
    : formatShortModelName(fallbackModelSlug, providerId);
  var levels = modelEntry && isList(modelEntry.thinkingLevels) ? modelEntry.thinkingLevels : [];
  var cleanThinking = String(thinkingId || "").trim();
  if (cleanThinking !== "") {
    return base + " · " + formatThinkingLabel(cleanThinking, levels);
  }
  return base;
}

function buildHandoffTarget(provider, requestedModel, requestedThinking, defaultThinkingByModel, wsThinkingOverride) {
  if (!provider || typeof provider !== "object") return null;
  var providerId = String(provider.providerId || "");
  var models = modelsForProvider(provider);
  var chosenModelEntry = null;
  var reqModel = typeof requestedModel === "string" ? requestedModel.trim() : "";
  if (reqModel !== "") {
    for (var i = 0; i < models.length; i++) {
      if (models[i].slug === reqModel) {
        chosenModelEntry = models[i];
        break;
      }
    }
  }
  if (!chosenModelEntry && models.length > 0) {
    var defSlug = defaultModelForProvider(provider);
    for (var j = 0; j < models.length; j++) {
      if (models[j].slug === defSlug) {
        chosenModelEntry = models[j];
        break;
      }
    }
    if (!chosenModelEntry) chosenModelEntry = models[0];
  }

  var resolvedModel = chosenModelEntry ? chosenModelEntry.slug : (reqModel || defaultModelForProvider(provider));
  var levels = chosenModelEntry ? chosenModelEntry.thinkingLevels : [];
  var resolvedThinking = resolveThinkingForModelEntry(
    chosenModelEntry,
    provider.instanceId,
    requestedThinking,
    defaultThinkingByModel,
    wsThinkingOverride
  );

  return {
    instanceId: String(provider.instanceId || ""),
    providerId: providerId,
    label: formatProviderDisplayLabel(provider),
    model: resolvedModel,
    thinking: resolvedThinking,
    thinkingLabel: formatThinkingLabel(resolvedThinking, levels),
    modelLabel: formatDestinationModelLabel(chosenModelEntry, resolvedModel, providerId, resolvedThinking)
  };
}

function resolveHandoffState(subject, providers, defaultProviderInstanceId) {
  var empty = {
    active: false,
    reason: "",
    reasonText: "",
    rateLimitResetAt: "",
    sourceProviderId: "",
    sourceModelLabel: "",
    eligibleProviders: [],
    suggestedTarget: null,
    blocked: false,
    blockedReason: "",
    offerOpenSettings: false
  };
  if (!subject || !subject.key || !providers || typeof providers.length !== "number" || providers.length === 0) {
    return empty;
  }

  var boundInstanceId = String(subject.key.providerInstanceId || "").trim();
  if (!boundInstanceId) return empty;

  var boundProvider = null;
  var enabledCount = 0;
  var readyCandidates = [];
  for (var i = 0; i < providers.length; i++) {
    var p = providers[i];
    if (!p || typeof p !== "object") continue;
    if (p.instanceId === boundInstanceId) {
      boundProvider = p;
    }
    if (isEnabled(p)) {
      enabledCount += 1;
      if (
        String(p.status || "").toLowerCase() === "ready" &&
        p.instanceId !== boundInstanceId
      ) {
        readyCandidates.push(p);
      }
    }
  }

  if (!boundProvider) return empty;

  var reason = "";
  if (!isEnabled(boundProvider)) {
    reason = "disabled";
  } else if (String(boundProvider.status || "").toLowerCase() === "rate_limited") {
    reason = "rate_limited";
  } else {
    return empty;
  }

  var sourceProviderId = String(subject.key.providerId || boundProvider.providerId || "").trim();
  var sourceModel = subject.model ? String(subject.model).trim() : defaultModelForProvider(boundProvider);
  var sourceModelLabel = formatShortModelName(sourceModel, sourceProviderId);
  var defaultId = typeof defaultProviderInstanceId === "string" ? defaultProviderInstanceId.trim() : "";

  readyCandidates.sort(function(a, b) {
    var aDef = defaultId !== "" && a.instanceId === defaultId ? 0 : 1;
    var bDef = defaultId !== "" && b.instanceId === defaultId ? 0 : 1;
    if (aDef !== bDef) return aDef - bDef;
    var aSame = a.providerId === sourceProviderId ? 0 : 1;
    var bSame = b.providerId === sourceProviderId ? 0 : 1;
    if (aSame !== bSame) return aSame - bSame;
    return formatProviderDisplayLabel(a).localeCompare(formatProviderDisplayLabel(b));
  });

  var chosen = readyCandidates.length > 0 ? readyCandidates[0] : null;
  var suggestedTarget = chosen ? buildHandoffTarget(chosen) : null;

  var blocked = suggestedTarget === null;
  var blockedReason = "";
  if (blocked) {
    if (enabledCount === 0) {
      blockedReason = "No enabled accounts. Enable an account in Settings to continue.";
    } else if (reason === "rate_limited") {
      blockedReason = "No ready account available while waiting on this usage limit.";
    } else {
      blockedReason = "No ready account available. Check Settings to continue.";
    }
  }

  return {
    active: true,
    reason: reason,
    reasonText: reason === "disabled" ? "Account disabled" : "Usage limit reached",
    rateLimitResetAt: reason === "rate_limited" && boundProvider.rateLimitResetAt
      ? String(boundProvider.rateLimitResetAt)
      : "",
    sourceProviderId: sourceProviderId,
    sourceModelLabel: sourceModelLabel,
    eligibleProviders: readyCandidates,
    suggestedTarget: suggestedTarget,
    blocked: blocked,
    blockedReason: blockedReason,
    offerOpenSettings: blocked
  };
}

function resolveEffectiveHandoffTarget(handoffState, customTarget) {
  if (!handoffState || handoffState.active !== true) {
    return { target: null, isInvalidated: false };
  }
  if (!customTarget || !customTarget.instanceId) {
    return {
      target: handoffState.suggestedTarget || null,
      isInvalidated: false
    };
  }

  var targetId = String(customTarget.instanceId || "").trim();
  var eligible = isList(handoffState.eligibleProviders) ? handoffState.eligibleProviders : [];
  var liveEligible = null;
  for (var i = 0; i < eligible.length; i++) {
    if (eligible[i] && eligible[i].instanceId === targetId) {
      liveEligible = eligible[i];
      break;
    }
  }

  if (!liveEligible) {
    return { target: customTarget, isInvalidated: true };
  }

  var reqModel = String(customTarget.model || "").trim();
  var reqThinking = String(customTarget.thinking || "").trim();
  var rawModels = isList(liveEligible.models) ? liveEligible.models : [];
  var modelEntry = findModelEntry(liveEligible, reqModel);
  if (rawModels.length > 0 && reqModel !== "" && !modelEntry) {
    return { target: customTarget, isInvalidated: true };
  }
  if (reqThinking !== "" && modelEntry) {
    var supported = false;
    for (var t = 0; t < modelEntry.thinkingLevels.length; t++) {
      if (modelEntry.thinkingLevels[t].id === reqThinking) {
        supported = true;
        break;
      }
    }
    if (!supported) {
      return { target: customTarget, isInvalidated: true };
    }
  }

  var effectiveModel = reqModel || defaultModelForProvider(liveEligible);
  return {
    target: {
      instanceId: String(liveEligible.instanceId || ""),
      providerId: String(liveEligible.providerId || ""),
      label: formatProviderDisplayLabel(liveEligible),
      model: effectiveModel,
      thinking: reqThinking,
      thinkingLabel: formatThinkingLabel(reqThinking, modelEntry ? modelEntry.thinkingLevels : []),
      modelLabel: formatDestinationModelLabel(modelEntry, effectiveModel, liveEligible.providerId, reqThinking)
    },
    isInvalidated: false
  };
}

function isActiveRemindSnooze(snoozeState, handoffState) {
  if (!snoozeState || typeof snoozeState !== "object") return false;
  if (snoozeState.status !== "active" || snoozeState.mode !== "remind") return false;
  if (handoffState && handoffState.reason === "disabled") return false;
  return true;
}

function isActiveAutoSendSnooze(snoozeState, handoffState) {
  if (!snoozeState || typeof snoozeState !== "object") return false;
  if (snoozeState.mode !== "auto_send") return false;
  if (snoozeState.status !== "active" && snoozeState.status !== "sending") return false;
  if (handoffState && handoffState.reason === "disabled") return false;
  return true;
}
