// Pure JS helpers for active chat card density, filtering/grouping, and per-chat action menu projection.
.pragma library
.import "AvatarLoader.js" as Helpers
.import "ProviderHelpers.js" as ProviderHelpers
.import "SessionPresentation.js" as SessionPresentation

var URGENCY_TIER_LABELS = {
  attention: "Needs Attention",
  failed: "Failed",
  unread_outcome: "Unread",
  running: "Running",
  idle: "Idle",
  historic: "Historic"
};

var VALID_STATUS_FILTERS = {
  any: true,
  approval: true,
  question: true,
  failed: true,
  unread: true,
  running: true,
  idle: true
};

function urgencyTierLabel(tier) {
  return Object.prototype.hasOwnProperty.call(URGENCY_TIER_LABELS, tier)
    ? URGENCY_TIER_LABELS[tier]
    : "Running";
}

function sessionFilterLabel(filterMode) {
  if (filterMode === "historic") return "Historic";
  if (filterMode === "all") return "All";
  return "Active";
}

function normalizeStatusFilter(statusMode) {
  var key = typeof statusMode === "string" ? statusMode.trim().toLowerCase() : "";
  return Object.prototype.hasOwnProperty.call(VALID_STATUS_FILTERS, key) ? key : "any";
}

function statusFilterLabel(statusMode) {
  var key = normalizeStatusFilter(statusMode);
  if (key === "any") return "Any";
  var meta = SessionPresentation.STATUS_META && SessionPresentation.STATUS_META[key];
  return meta && meta.label ? meta.label : "Any";
}

function normalizeGroupMode(groupMode) {
  return groupMode === "workspace" ? "workspace" : "none";
}

function normalizeSortMode(sortMode) {
  if (sortMode === "oldest" || sortMode === "title" || sortMode === "priority") {
    return sortMode;
  }
  return "recent";
}

function isChatCardExpanded(subject) {
  if (Helpers.isHistoricSession(subject)) return false;
  var tier = Helpers.chatUrgencyTier(subject);
  return tier === "attention" || tier === "failed" || tier === "unread_outcome";
}

function parseTimestampMs(raw) {
  if (typeof raw === "number") return isFinite(raw) ? raw : 0;
  if (typeof raw !== "string" || raw.trim() === "") return 0;
  var parsed = Date.parse(raw);
  return isFinite(parsed) ? parsed : 0;
}

function sessionActivityTimestamp(subject) {
  if (!subject || typeof subject !== "object") return 0;
  var observed = parseTimestampMs(subject.observedAt);
  var settled = parseTimestampMs(subject.settledAt);
  var updated = parseTimestampMs(subject.updatedAt);
  var created = parseTimestampMs(subject.createdAt);
  return Math.max(observed, settled, updated, created);
}

function compareTitleText(a, b) {
  var titleA = String((a && (a.title || a.id)) || "").trim().toLowerCase();
  var titleB = String((b && (b.title || b.id)) || "").trim().toLowerCase();
  return titleA.localeCompare(titleB);
}

function compareIds(a, b) {
  return String((a && a.id) || "").localeCompare(String((b && b.id) || ""));
}

function compareTitlesThenIds(a, b) {
  var titleCmp = compareTitleText(a, b);
  return titleCmp !== 0 ? titleCmp : compareIds(a, b);
}

function muteDisabledSubject(subject, providers) {
  if (!subject || typeof subject !== "object") return subject;
  if (!ProviderHelpers.isSubjectProviderDisabled(providers, subject)) return subject;
  return Object.assign({}, subject, { attention: [], unreadOutcome: null });
}

function hasLiveAttentionKind(subject, expectedKind, providers) {
  if (!subject || typeof subject !== "object") return false;
  if (Helpers.isHistoricSession(subject)) return false;
  if (ProviderHelpers.isSubjectProviderDisabled(providers, subject)) return false;
  var liveAttn = Helpers.filterLiveAttention(subject.attention);
  for (var i = 0; i < liveAttn.length; i++) {
    var kind = String((liveAttn[i] && liveAttn[i].kind) || "").toLowerCase();
    if (kind === expectedKind) return true;
  }
  return false;
}

function isNeedsYouSession(subject, providers) {
  return hasLiveAttentionKind(subject, "approval", providers) ||
    hasLiveAttentionKind(subject, "answer", providers);
}

function filterSessions(sessions, query, workspaceContext) {
  var list = Helpers.toList(sessions);
  var q = typeof query === "string" ? query.trim().toLowerCase() : "";
  if (q === "") return list.slice();
  var out = [];
  for (var i = 0; i < list.length; i++) {
    var subj = list[i];
    if (!subj || typeof subj !== "object") continue;
    var title = String(subj.title || "").toLowerCase();
    var ws = String(subj.workspaceLabel || "").toLowerCase();
    var wsInfo = SessionPresentation.resolveSessionWorkspace(subj, workspaceContext);
    var resolvedWs = String(wsInfo.detailName || "").toLowerCase();
    var model = String(subj.model || "").toLowerCase();
    var pid = subj.key && subj.key.providerId ? String(subj.key.providerId).toLowerCase() : "";
    var iid = subj.key && subj.key.providerInstanceId ? String(subj.key.providerInstanceId).toLowerCase() : "";
    var badge = subj.key
      ? ProviderHelpers.formatProviderBadge(subj.key.providerId, subj.key.providerInstanceId).toLowerCase()
      : "";
    if (
      title.indexOf(q) !== -1 ||
      ws.indexOf(q) !== -1 ||
      resolvedWs.indexOf(q) !== -1 ||
      model.indexOf(q) !== -1 ||
      pid.indexOf(q) !== -1 ||
      iid.indexOf(q) !== -1 ||
      badge.indexOf(q) !== -1
    ) {
      out.push(subj);
    }
  }
  return out;
}

function filterSessionsByStatus(sessions, statusFilter, providers) {
  var list = Helpers.toList(sessions);
  var mode = normalizeStatusFilter(statusFilter);
  if (mode === "any") return list.slice();
  var out = [];
  for (var i = 0; i < list.length; i++) {
    var subj = list[i];
    if (!subj || typeof subj !== "object") continue;
    if (mode === "approval") {
      if (hasLiveAttentionKind(subj, "approval", providers)) out.push(subj);
      continue;
    }
    if (mode === "question") {
      if (hasLiveAttentionKind(subj, "answer", providers)) out.push(subj);
      continue;
    }
    var status = SessionPresentation.resolveSessionStatus(subj, providers);
    if (status.kind === mode) {
      out.push(subj);
    }
  }
  return out;
}

var SESSION_COMPARATORS = {
  recent: function(a, b) {
    var tDesc = sessionActivityTimestamp(b) - sessionActivityTimestamp(a);
    return tDesc !== 0 ? tDesc : compareTitlesThenIds(a, b);
  },
  oldest: function(a, b) {
    var ta = sessionActivityTimestamp(a);
    var tb = sessionActivityTimestamp(b);
    if (ta !== tb) {
      if (ta === 0) return 1;
      if (tb === 0) return -1;
      return ta - tb;
    }
    return compareTitlesThenIds(a, b);
  },
  title: function(a, b) {
    var titleCmp = compareTitleText(a, b);
    if (titleCmp !== 0) return titleCmp;
    var tDesc = sessionActivityTimestamp(b) - sessionActivityTimestamp(a);
    return tDesc !== 0 ? tDesc : compareIds(a, b);
  },
  priority: function(a, b, providers) {
    var rankA = Helpers.chatPriorityRank(muteDisabledSubject(a, providers));
    var rankB = Helpers.chatPriorityRank(muteDisabledSubject(b, providers));
    if (rankA !== rankB) return rankA - rankB;
    var tDesc = sessionActivityTimestamp(b) - sessionActivityTimestamp(a);
    return tDesc !== 0 ? tDesc : compareTitlesThenIds(a, b);
  }
};

var GROUP_COMPARATORS = {
  recent: function(a, b) {
    if (b.maxTs !== a.maxTs) return b.maxTs - a.maxTs;
    return a.label.toLowerCase().localeCompare(b.label.toLowerCase());
  },
  oldest: function(a, b) {
    if (a.minTs !== b.minTs) return a.minTs - b.minTs;
    return a.label.toLowerCase().localeCompare(b.label.toLowerCase());
  },
  title: function(a, b) {
    return a.label.toLowerCase().localeCompare(b.label.toLowerCase());
  },
  priority: function(a, b) {
    if (a.minRank !== b.minRank) return a.minRank - b.minRank;
    if (b.maxTs !== a.maxTs) return b.maxTs - a.maxTs;
    return a.label.toLowerCase().localeCompare(b.label.toLowerCase());
  }
};

function sortSessionsByMode(sessions, sortMode, providers) {
  var mode = normalizeSortMode(sortMode);
  var cmp = SESSION_COMPARATORS[mode];
  var list = Helpers.toList(sessions).slice();
  list.sort(function(a, b) {
    return cmp(a, b, providers);
  });
  return list;
}

function buildSessionSections(sessions, options) {
  var opts = options && typeof options === "object" ? options : {};
  var groupMode = normalizeGroupMode(opts.groupMode);
  var sortMode = normalizeSortMode(opts.sortMode);
  var providers = opts.providers;
  var workspaceContext = opts.workspaceContext;

  // Mute disabled-account card warnings before pinning & sorting. The detail view keeps the original thread.
  var rawList = Helpers.toList(sessions);
  var needsYou = [];
  var remaining = [];
  for (var i = 0; i < rawList.length; i++) {
    var subj = rawList[i];
    if (!subj || typeof subj !== "object") continue;
    var cardSubj = muteDisabledSubject(subj, providers);
    if (isNeedsYouSession(cardSubj, providers)) {
      needsYou.push(cardSubj);
    } else {
      remaining.push(cardSubj);
    }
  }

  var sections = [];
  if (needsYou.length > 0) {
    sections.push({
      key: "__needs_you__",
      label: "Needs you",
      showHeader: true,
      isNeedsYou: true,
      subjects: sortSessionsByMode(needsYou, sortMode, providers)
    });
  }

  if (remaining.length === 0) {
    return sections;
  }

  var sortedRemaining = sortSessionsByMode(remaining, sortMode, providers);
  if (groupMode !== "workspace") {
    sections.push({
      key: "__flat__",
      label: "Other sessions",
      showHeader: needsYou.length > 0,
      isNeedsYou: false,
      subjects: sortedRemaining
    });
    return sections;
  }

  var byKey = {};
  var keys = [];
  for (var r = 0; r < sortedRemaining.length; r++) {
    var item = sortedRemaining[r];
    var wsInfo = SessionPresentation.resolveSessionWorkspace(item, workspaceContext);
    var rawLabel = String(wsInfo.detailName || "").trim();
    var label = rawLabel !== "" ? rawLabel : "Other";
    var key = label.toLowerCase();
    var ts = sessionActivityTimestamp(item);
    var rank = Helpers.chatPriorityRank(item);
    if (!byKey[key]) {
      byKey[key] = {
        key: key,
        label: label,
        showHeader: true,
        isNeedsYou: false,
        minRank: rank,
        maxTs: ts,
        minTs: ts > 0 ? ts : Number.MAX_SAFE_INTEGER,
        subjects: []
      };
      keys.push(key);
    }
    var grp = byKey[key];
    if (rank < grp.minRank) grp.minRank = rank;
    if (ts > grp.maxTs) grp.maxTs = ts;
    if (ts > 0 && ts < grp.minTs) grp.minTs = ts;
    grp.subjects.push(item);
  }

  var groups = [];
  for (var k = 0; k < keys.length; k++) {
    groups.push(byKey[keys[k]]);
  }
  groups.sort(GROUP_COMPARATORS[sortMode]);

  for (var g = 0; g < groups.length; g++) {
    sections.push(groups[g]);
  }
  return sections;
}

function buildChatMenuActions(subject, options) {
  var opts = options && typeof options === "object" ? options : {};
  var caps = subject ? Helpers.toList(subject.capabilities) : [];
  var reported = Helpers.toList(opts.providers);
  var providers = reported.filter(ProviderHelpers.isEnabled);
  var canFork = Boolean(
    (reported.length === 0 || providers.length > 0) &&
    subject &&
    subject.coverage !== "observed" &&
    subject.freshness !== "stale" &&
    opts.engineConnected !== false
  );
  var canStop = Boolean(subject && caps.indexOf("stop") !== -1);
  var canSettle = Boolean(subject && caps.indexOf("settle") !== -1);
  var restoreAction = Helpers.restoreActionForSubject(subject);
  var hasDiff = opts.hasDiffCommand === true;

  var lifecycle = [
    { id: "settle", label: "Archive", visible: canSettle, destructive: false, hasSubmenu: false },
    { id: restoreAction || "resume", label: "Restore", visible: restoreAction !== "", destructive: false, hasSubmenu: false },
    { id: "fork", label: "Fork Session to Account…", visible: canFork, destructive: false, hasSubmenu: true },
    { id: "stop", label: "Stop", visible: canStop, destructive: true, hasSubmenu: false }
  ];

  var shortcuts = [
    { id: "open_terminal", label: "Open in Terminal", visible: true },
    { id: "open_editor", label: "Open in Editor", visible: true },
    { id: "open_file_manager", label: "Open in File Manager", visible: true },
    { id: "open_diff", label: "Open Diff", visible: hasDiff },
    { id: "copy_workspace_path", label: "Copy Workspace Path", visible: true },
    { id: "copy_chat_id", label: "Copy Session ID", visible: true }
  ];

  var currentInstanceId = subject && subject.key && subject.key.providerInstanceId
    ? String(subject.key.providerInstanceId)
    : "";
  var forkTargets = [];
  for (var i = 0; i < providers.length; i++) {
    var p = providers[i];
    var iid = String(p.instanceId || p.providerId || "").trim();
    if (!iid) continue;
    var pid = String(p.providerId || "").trim();
    var display = p.label
      ? String(p.label)
      : ProviderHelpers.formatProviderBadge(pid, iid);
    forkTargets.push({
      instanceId: iid,
      providerId: pid,
      label: display || iid,
      isCurrent: currentInstanceId !== "" && iid === currentInstanceId
    });
  }

  return {
    lifecycle: lifecycle,
    shortcuts: shortcuts,
    forkTargets: forkTargets
  };
}
