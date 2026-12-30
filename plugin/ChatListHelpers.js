// Pure JS helpers for active chat card density, filtering/grouping, and per-chat action menu projection.
.pragma library
.import "SessionState.js" as SessionState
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

function urgencyTierLabel(tier) {
  return Object.prototype.hasOwnProperty.call(URGENCY_TIER_LABELS, tier)
    ? URGENCY_TIER_LABELS[tier]
    : "Running";
}

var STATUS_FILTER_KEYS = ["any", "approval", "question", "failed", "unread", "running", "idle"];

function statusFilterLabel(statusMode) {
  var mode = normalizeStatusFilter(statusMode);
  if (mode === "any") return "Any";
  var meta = SessionPresentation.STATUS_META[mode];
  return meta ? meta.label : "Any";
}

function capitalizeOptionKey(key) {
  return key.charAt(0).toUpperCase() + key.slice(1);
}

var STATUS_FILTER_OPTIONS = STATUS_FILTER_KEYS.map(function(key) {
  var suffix = capitalizeOptionKey(key);
  return {
    id: key,
    label: key === "any" ? "Any" : SessionPresentation.STATUS_META[key].label,
    btnName: "statusFilter" + suffix + "Btn",
    mouseName: "statusFilter" + suffix + "MouseArea"
  };
});

function normalizeSessionFilter(filterMode) {
  if (filterMode === "historic" || filterMode === "all") return filterMode;
  return "active";
}

function normalizeStatusFilter(statusMode) {
  if (typeof statusMode === "string" && STATUS_FILTER_KEYS.indexOf(statusMode) !== -1) {
    return statusMode;
  }
  return "any";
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

function sessionFilterLabel(filterMode) {
  var mode = normalizeSessionFilter(filterMode);
  if (mode === "historic") return "Historic";
  if (mode === "all") return "All";
  return "Active";
}

function filterTriggerLabel(filterMode, statusMode) {
  var showLabel = sessionFilterLabel(filterMode);
  var status = normalizeStatusFilter(statusMode);
  if (status === "any") return showLabel;
  return showLabel + " · " + statusFilterLabel(status);
}

function emptyFilterMessage(searchQuery, statusFilter) {
  var q = typeof searchQuery === "string" ? searchQuery.trim() : "";
  var status = normalizeStatusFilter(statusFilter);
  if (status !== "any" && q !== "") {
    return "No " + statusFilterLabel(status).toLowerCase() + " sessions match \"" + q + "\".";
  }
  if (status !== "any") {
    return "No " + statusFilterLabel(status).toLowerCase() + " sessions.";
  }
  return "No sessions match \"" + q + "\".";
}

function isChatCardExpanded(subject) {
  if (SessionState.isHistoricSession(subject)) return false;
  var tier = SessionState.chatUrgencyTier(subject);
  return tier === "attention" || tier === "failed" || tier === "unread_outcome";
}

function isNeedsYouSession(subject, providers) {
  return SessionPresentation.hasLiveAttentionKind(subject, providers, "approval")
    || SessionPresentation.hasLiveAttentionKind(subject, providers, "question");
}

function matchesStatusFilter(subject, status, providers) {
  if (status === "any") return true;
  if (status === "approval" || status === "question") {
    return SessionPresentation.hasLiveAttentionKind(subject, providers, status);
  }
  return SessionPresentation.resolveSessionStatus(subject, providers).kind === status;
}

function filterSessions(sessions, options) {
  var opts = options && typeof options === "object" ? options : {};
  var list = SessionState.toList(sessions);
  var q = typeof opts.query === "string" ? opts.query.trim().toLowerCase() : "";
  var status = normalizeStatusFilter(opts.statusFilter);
  var providerList = SessionState.toList(opts.providers);
  var workspaceContext = opts.workspaceContext;
  if (q === "" && status === "any") return list.slice();
  var out = [];
  for (var i = 0; i < list.length; i++) {
    var subj = list[i];
    if (!subj || typeof subj !== "object") continue;
    if (!matchesStatusFilter(subj, status, providerList)) continue;
    if (q !== "") {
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
        title.indexOf(q) === -1 &&
        ws.indexOf(q) === -1 &&
        resolvedWs.indexOf(q) === -1 &&
        model.indexOf(q) === -1 &&
        pid.indexOf(q) === -1 &&
        iid.indexOf(q) === -1 &&
        badge.indexOf(q) === -1
      ) {
        continue;
      }
    }
    out.push(subj);
  }
  return out;
}

function activityTimestamp(subject) {
  if (!subject || typeof subject !== "object") return 0;
  var raw = SessionState.isHistoricSession(subject)
    ? (subject.settledAt || subject.observedAt || subject.updatedAt || "")
    : (subject.observedAt || subject.updatedAt || subject.settledAt || "");
  if (!raw) return 0;
  var parsed = Date.parse(raw);
  return isFinite(parsed) ? parsed : 0;
}

function compareTitles(a, b) {
  var titleA = String((a && (a.title || a.id)) || "").toLowerCase();
  var titleB = String((b && (b.title || b.id)) || "").toLowerCase();
  return titleA.localeCompare(titleB);
}

function compareIds(a, b) {
  return String((a && a.id) || "").localeCompare(String((b && b.id) || ""));
}

function compareTimestamps(ta, tb, descending) {
  if (ta > 0 && tb <= 0) return -1;
  if (tb > 0 && ta <= 0) return 1;
  if (ta !== tb) return descending ? (tb - ta) : (ta - tb);
  return 0;
}

function compareGroupLabels(a, b) {
  return a.label.toLowerCase().localeCompare(b.label.toLowerCase());
}

var SORT_COMPARATORS = {
  recent: {
    item: function(a, b) {
      return compareTimestamps(a.ts, b.ts, true) || compareTitles(a.item, b.item) || compareIds(a.item, b.item);
    },
    group: function(a, b) {
      return compareTimestamps(a.maxTs, b.maxTs, true) || compareGroupLabels(a, b);
    }
  },
  oldest: {
    item: function(a, b) {
      return compareTimestamps(a.ts, b.ts, false) || compareTitles(a.item, b.item) || compareIds(a.item, b.item);
    },
    group: function(a, b) {
      return compareTimestamps(a.minTs, b.minTs, false) || compareGroupLabels(a, b);
    }
  },
  title: {
    item: function(a, b) {
      return compareTitles(a.item, b.item) || compareTimestamps(a.ts, b.ts, true) || compareIds(a.item, b.item);
    },
    group: compareGroupLabels
  },
  priority: {
    item: function(a, b) {
      if (a.rank !== b.rank) return a.rank - b.rank;
      return compareTimestamps(a.ts, b.ts, true) || compareTitles(a.item, b.item) || (a.index - b.index);
    },
    group: function(a, b) {
      if (a.minRank !== b.minRank) return a.minRank - b.minRank;
      return compareGroupLabels(a, b);
    }
  }
};

function sortSessionsByMode(sessions, sortMode) {
  var list = SessionState.toList(sessions);
  var mode = normalizeSortMode(sortMode);
  var tagged = [];
  for (var i = 0; i < list.length; i++) {
    var item = list[i];
    tagged.push({
      item: item,
      ts: activityTimestamp(item),
      rank: SessionState.chatPriorityRank(item),
      index: i
    });
  }
  tagged.sort(SORT_COMPARATORS[mode].item);
  var out = [];
  for (var j = 0; j < tagged.length; j++) {
    out.push(tagged[j].item);
  }
  return out;
}

function groupSessions(sessions, options) {
  var opts = options && typeof options === "object" ? options : {};
  var providerList = SessionState.toList(opts.providers);
  var workspaceContext = opts.workspaceContext;
  var modeGroup = normalizeGroupMode(opts.groupMode);
  var modeSort = normalizeSortMode(opts.sortMode);

  // Mute card warnings for disabled accounts before pinning/sorting. Detail view keeps original thread.
  var cards = SessionState.toList(sessions).map(function(subject) {
    if (!ProviderHelpers.isSubjectProviderDisabled(providerList, subject)) return subject;
    return Object.assign({}, subject, { attention: [], unreadOutcome: null });
  });

  var needsYou = [];
  var remaining = [];
  for (var i = 0; i < cards.length; i++) {
    var card = cards[i];
    if (isNeedsYouSession(card, providerList)) {
      needsYou.push(card);
    } else {
      remaining.push(card);
    }
  }

  var sortedNeedsYou = sortSessionsByMode(needsYou, modeSort);
  var sortedRemaining = sortSessionsByMode(remaining, modeSort);
  var sections = [];

  if (sortedNeedsYou.length > 0) {
    sections.push({
      key: "__needs_you__",
      label: "Needs you",
      showHeader: true,
      headerObjectName: "needsYouSectionHeader",
      headerText: "Needs you",
      accentHeader: true,
      showCount: false,
      subjects: sortedNeedsYou
    });
  }

  if (sortedRemaining.length === 0) {
    return sections;
  }

  if (modeGroup !== "workspace") {
    var hasNeedsYou = sortedNeedsYou.length > 0;
    sections.push({
      key: "__flat__",
      label: hasNeedsYou ? "Other sessions" : "",
      showHeader: hasNeedsYou,
      headerObjectName: "otherSessionsSectionHeader",
      headerText: hasNeedsYou ? "Other sessions" : "",
      accentHeader: true,
      showCount: false,
      subjects: sortedRemaining
    });
    return sections;
  }

  var byKey = {};
  var keys = [];
  for (var j = 0; j < sortedRemaining.length; j++) {
    var subj = sortedRemaining[j];
    var wsInfo = SessionPresentation.resolveSessionWorkspace(subj, workspaceContext);
    var rawLabel = String(wsInfo.detailName || "").trim();
    var label = rawLabel !== "" ? rawLabel : "Other";
    var key = label.toLowerCase();
    var rank = SessionState.chatPriorityRank(subj);
    var ts = activityTimestamp(subj);
    if (!byKey[key]) {
      byKey[key] = {
        key: key,
        label: label,
        showHeader: true,
        headerObjectName: "workspaceGroupHeader_" + key,
        headerText: label.toUpperCase(),
        accentHeader: false,
        showCount: true,
        minRank: rank,
        maxTs: ts,
        minTs: ts,
        subjects: []
      };
      keys.push(key);
    }
    var grp = byKey[key];
    if (rank < grp.minRank) grp.minRank = rank;
    if (ts > 0 && (grp.maxTs === 0 || ts > grp.maxTs)) grp.maxTs = ts;
    if (ts > 0 && (grp.minTs === 0 || ts < grp.minTs)) grp.minTs = ts;
    grp.subjects.push(subj);
  }

  var groups = [];
  for (var k = 0; k < keys.length; k++) {
    groups.push(byKey[keys[k]]);
  }
  groups.sort(SORT_COMPARATORS[modeSort].group);

  for (var g = 0; g < groups.length; g++) {
    sections.push(groups[g]);
  }
  return sections;
}

function buildChatMenuActions(subject, options) {
  var opts = options && typeof options === "object" ? options : {};
  var caps = subject ? SessionState.toList(subject.capabilities) : [];
  var reported = SessionState.toList(opts.providers);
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
  var restoreAction = SessionState.restoreActionForSubject(subject);
  var isScratch = SessionPresentation.isScratchSession(subject, opts.scratchWorkspaceDir);
  var canPromote = Boolean(
    isScratch &&
    subject &&
    subject.coverage === "managed" &&
    subject.freshness !== "stale" &&
    opts.engineConnected !== false
  );
  var hasDiff = opts.hasDiffCommand === true;

  var lifecycle = [
    { id: "promote", label: "Turn into project…", visible: canPromote, destructive: false, hasSubmenu: false },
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
