// Pure JS helpers for session workspace identity, subtitle formatting, and status presentation.
.pragma library
.import "SessionState.js" as SessionState
.import "ProviderHelpers.js" as ProviderHelpers

var SCRATCH_ICON = "\udb83\uddc9"; // nf-md-file_document_edit_outline (scratch / doodle page)

var STATUS_META = {
  approval: { kind: "approval", label: "Approval", glyph: "\uf132", tone: "urgent" },
  question: { kind: "question", label: "Question", glyph: "\uf059", tone: "urgent" },
  attention: { kind: "attention", label: "Attention", glyph: "\uf071", tone: "urgent" },
  failed: { kind: "failed", label: "Failed", glyph: "\uf057", tone: "urgent" },
  unread: { kind: "unread", label: "Unread", glyph: "\uf0e0", tone: "accent" },
  running: { kind: "running", label: "Running", glyph: "\uf04b", tone: "accent" },
  idle: { kind: "idle", label: "Idle", glyph: "\uf10c", tone: "muted" },
  historic: { kind: "historic", label: "Historic", glyph: "\uf187", tone: "muted" }
};

function resolveStatusColor(tone, palette) {
  if (!palette) return "";
  if (tone === "urgent") return palette.urgent;
  if (tone === "accent") return palette.accent;
  return palette.muted;
}

function normalizePath(path) {
  if (typeof path !== "string") return "";
  var trimmed = path.trim();
  if (trimmed === "" || trimmed === "/") return trimmed;
  return trimmed.replace(/\/+$/, "");
}

function isScratchPath(workspaceDir, scratchWorkspaceDir) {
  var dir = normalizePath(workspaceDir);
  var root = normalizePath(scratchWorkspaceDir);
  if (!dir || !root) return false;
  return dir === root || dir.indexOf(root + "/") === 0;
}

function isScratchSession(subject, scratchWorkspaceDir) {
  if (!subject || typeof subject !== "object") return false;
  if (subject.isScratch === true) return true;
  if (subject.isScratch === false) return false;
  if (isScratchPath(subject.workspaceDir, scratchWorkspaceDir)) return true;
  if (!subject.workspaceDir) {
    var rawLabel = typeof subject.workspaceLabel === "string" ? subject.workspaceLabel.trim().toLowerCase() : "";
    if (rawLabel === "no project" || rawLabel === "scratch") return true;
  }
  return false;
}

function findWorkspaceEntry(workspaceEntries, workspaceDir) {
  var target = normalizePath(workspaceDir);
  if (!target) return null;
  var entries = SessionState.toList(workspaceEntries);
  for (var i = 0; i < entries.length; i++) {
    var entry = entries[i];
    if (!entry || typeof entry !== "object") continue;
    if (normalizePath(entry.path) === target) return entry;
  }
  return null;
}

function resolveSessionWorkspace(subject, workspaceContext) {
  var ctx = workspaceContext && typeof workspaceContext === "object" ? workspaceContext : {};
  var workspaceEntries = ctx.entries;
  var scratchWorkspaceDir = ctx.scratchDir;
  if (isScratchSession(subject, scratchWorkspaceDir)) {
    return {
      isScratch: true,
      listName: "",
      detailName: "No project",
      accessibleName: "No project",
      iconEntry: { icon: SCRATCH_ICON, colour: "accent" }
    };
  }
  var entry = findWorkspaceEntry(workspaceEntries, subject && subject.workspaceDir);
  var fallbackLabel = subject && typeof subject.workspaceLabel === "string"
    ? subject.workspaceLabel.trim()
    : "";
  if (entry) {
    var displayName = typeof entry.name === "string" && entry.name.trim() !== ""
      ? entry.name.trim()
      : fallbackLabel;
    return {
      isScratch: false,
      listName: displayName,
      detailName: displayName,
      accessibleName: displayName || "Workspace",
      iconEntry: entry
    };
  }
  return {
    isScratch: false,
    listName: fallbackLabel,
    detailName: fallbackLabel,
    accessibleName: fallbackLabel || "Workspace",
    iconEntry: { icon: "", colour: "foreground" }
  };
}

function formatSessionSubtitle(subject, workspaceInfo, options) {
  var opts = options && typeof options === "object" ? options : {};
  var parts = [];
  var wsName = workspaceInfo
    ? String(opts.detail ? workspaceInfo.detailName : workspaceInfo.listName || "").trim()
    : "";
  if (wsName) parts.push(wsName);
  var providerLabel = subject && subject.key
    ? ProviderHelpers.formatProviderBadge(subject.key.providerId, subject.key.providerInstanceId)
    : "";
  if (providerLabel) parts.push(providerLabel);
  var modelLabel = subject && typeof subject.model === "string" ? subject.model.trim() : "";
  if (modelLabel) parts.push(modelLabel);
  return parts.join(" · ");
}

function isProviderDisabled(subject, providers) {
  var providerList = SessionState.toList(providers);
  return providerList.length > 0 && ProviderHelpers.isSubjectProviderDisabled(providerList, subject);
}

function liveSessionAttention(subject, providers) {
  if (!subject || typeof subject !== "object") return [];
  if (SessionState.isHistoricSession(subject)) return [];
  if (isProviderDisabled(subject, providers)) return [];
  return SessionState.filterLiveAttention(subject.attention);
}

function hasLiveAttentionKind(subject, providers, kind) {
  var target = String(kind || "").toLowerCase();
  if (target === "question") target = "answer";
  if (target !== "approval" && target !== "answer") return false;
  var liveAttn = liveSessionAttention(subject, providers);
  for (var i = 0; i < liveAttn.length; i++) {
    var itemKind = String((liveAttn[i] && liveAttn[i].kind) || "").toLowerCase();
    if (itemKind === target) return true;
  }
  return false;
}

function resolveSessionStatus(subject, providers) {
  if (SessionState.isHistoricSession(subject)) return STATUS_META.historic;
  if (!isProviderDisabled(subject, providers)) {
    var liveAttn = SessionState.filterLiveAttention(subject && subject.attention);
    if (liveAttn.length > 0) {
      var kind = String((liveAttn[0] && liveAttn[0].kind) || "").toLowerCase();
      if (kind === "answer") return STATUS_META.question;
      if (kind === "approval") return STATUS_META.approval;
      return STATUS_META.attention;
    }
    if (subject && subject.unreadOutcome && subject.unreadOutcome.unread === true) {
      return subject.unreadOutcome.result === "failed" ? STATUS_META.failed : STATUS_META.unread;
    }
  }
  if (subject && subject.execution === "running") return STATUS_META.running;
  return STATUS_META.idle;
}
