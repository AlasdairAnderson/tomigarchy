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

function isChatCardExpanded(subject) {
  if (Helpers.isHistoricSession(subject)) return false;
  var tier = Helpers.chatUrgencyTier(subject);
  return tier === "attention" || tier === "failed" || tier === "unread_outcome";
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

function groupSessions(sessions, groupMode, providers, workspaceContext) {
  // Mute card warnings before sorting. The detail view keeps the original thread.
  var cards = Helpers.toList(sessions).map(function(subject) {
    if (!ProviderHelpers.isSubjectProviderDisabled(providers, subject)) return subject;
    return Object.assign({}, subject, { attention: [], unreadOutcome: null });
  });
  var list = Helpers.sortSessions(cards);
  if (groupMode !== "workspace") {
    return list.length > 0
      ? [{ key: "__flat__", label: "", showHeader: false, subjects: list }]
      : [];
  }
  var byKey = {};
  var keys = [];
  for (var i = 0; i < list.length; i++) {
    var subj = list[i];
    var wsInfo = SessionPresentation.resolveSessionWorkspace(subj, workspaceContext);
    var rawLabel = String(wsInfo.detailName || "").trim();
    var label = rawLabel !== "" ? rawLabel : "Other";
    var key = label.toLowerCase();
    if (!byKey[key]) {
      byKey[key] = {
        key: key,
        label: label,
        showHeader: true,
        minRank: Helpers.chatPriorityRank(subj),
        subjects: []
      };
      keys.push(key);
    }
    var grp = byKey[key];
    var rank = Helpers.chatPriorityRank(subj);
    if (rank < grp.minRank) grp.minRank = rank;
    grp.subjects.push(subj);
  }
  var groups = [];
  for (var k = 0; k < keys.length; k++) {
    groups.push(byKey[keys[k]]);
  }
  groups.sort(function(a, b) {
    if (a.minRank !== b.minRank) return a.minRank - b.minRank;
    return a.label.toLowerCase().localeCompare(b.label.toLowerCase());
  });
  return groups;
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
