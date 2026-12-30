import Quickshell
import QtQuick
import qs.Commons as Commons
import qs.Ui
import "SessionState.js" as SessionState
import "ChatListHelpers.js" as ChatHelpers
import "WorkspaceLauncher.js" as Launcher

ShellRoot {
  id: harness
  Item { id: scene; visible: true; width: 480; height: 640 }
  property bool passed: true

  Component {
    id: testWidgetComponent
    CompanionWidget {
      property var dispatchedCommands: []
      property var spawnedShortcuts: []
      property var workspaceQueries: []
      property bool workspaceUnavailable: false
      function dispatchCli(args) {
        dispatchedCommands = dispatchedCommands.concat([args]);
      }
      function dispatchCliWithResult(tag, args, fallbackError, onResult) {
        dispatchedCommands = dispatchedCommands.concat([args]);
        if (typeof onResult === "function") {
          onResult(true, "");
        }
      }
      function runCliJson(tag, args, onDone) {
        if (tag === "workspace" && args && args.length >= 2) {
          workspaceQueries = workspaceQueries.concat([args[1]]);
          if (workspaceUnavailable) {
            onDone(1, { ok: false, error: "Workspace unavailable" });
            return;
          }
          var resolvedDir = args[1].indexOf("unread-1") !== -1 ? "/tmp/ws-docs" : "/tmp/ws-backend";
          onDone(0, { ok: true, subjectId: args[1], workspaceDir: resolvedDir });
          return;
        }
        if (tag !== "history" && tag !== "detail" && tag !== "new-thread-context" && tag !== "historical") {
          dispatchedCommands = dispatchedCommands.concat([args]);
        }
        onDone(0, { ok: true });
      }
      localShortcutSpawnHook: function(actionId, options) {
        var opts = options && typeof options === "object" ? options : {};
        spawnedShortcuts = spawnedShortcuts.concat([{
          actionId: actionId,
          workspaceDir: opts.workspaceDir || "",
          overrideCmd: opts.overrideCmd !== undefined ? opts.overrideCmd : "",
          chatId: opts.chatId || "",
          argv: Launcher.buildWorkspaceShortcutCommand(actionId, {
            workspaceDir: opts.workspaceDir || "",
            overrideCmd: opts.overrideCmd !== undefined ? opts.overrideCmd : "",
            chatId: opts.chatId || "",
            terminalOverride: terminalCommand
          })
        }]);
      }
    }
  }

  function fail(msg) {
    console.error("SMOKE FAIL: " + msg);
    harness.passed = false;
  }

  function findByObjectName(rootItem, name) {
    if (!rootItem) return null;
    if (rootItem.objectName === name) return rootItem;
    var kids = rootItem.children || [];
    for (var i = 0; i < kids.length; i++) {
      var found = findByObjectName(kids[i], name);
      if (found) return found;
    }
    return null;
  }

  function hasVisibleText(rootItem, textSubstr) {
    if (!rootItem || !rootItem.visible) return false;
    if (typeof rootItem.text === "string" && rootItem.text.indexOf(textSubstr) !== -1) {
      return true;
    }
    var kids = rootItem.children || [];
    for (var i = 0; i < kids.length; i++) {
      if (hasVisibleText(kids[i], textSubstr)) return true;
    }
    return false;
  }

  function makeSubjects(includeFourth) {
    var list = [
      {
        schemaVersion: 1,
        id: "env:agent-thread:codex:main:run-1",
        key: { environmentId: "env", kind: "agent-thread", providerId: "codex", providerInstanceId: "codex:main", nativeId: "run-1" },
        kind: "agent-thread",
        coverage: "managed",
        freshness: "current",
        execution: "running",
        attention: [],
        capabilities: ["prompt", "stop"],
        title: "Refactor auth middleware",
        workspaceLabel: "backend-api"
      },
      {
        schemaVersion: 1,
        id: "env:agent-thread:claudeAgent:claude:work:unread-1",
        key: { environmentId: "env", kind: "agent-thread", providerId: "claudeAgent", providerInstanceId: "claude:work", nativeId: "unread-1" },
        kind: "agent-thread",
        coverage: "managed",
        freshness: "current",
        execution: "idle",
        attention: [],
        unreadOutcome: { unread: true, result: "completed", turnId: "t-u1" },
        capabilities: ["prompt", "acknowledge"],
        title: "Update docs changelog",
        workspaceLabel: "docs-site"
      },
      {
        schemaVersion: 1,
        id: "env:agent-thread:codex:main:fail-1",
        key: { environmentId: "env", kind: "agent-thread", providerId: "codex", providerInstanceId: "codex:main", nativeId: "fail-1" },
        kind: "agent-thread",
        coverage: "managed",
        freshness: "current",
        execution: "idle",
        attention: [],
        unreadOutcome: { unread: true, result: "failed", turnId: "t-f1" },
        capabilities: ["prompt", "acknowledge"],
        title: "Fix broken CI pipeline",
        workspaceLabel: "backend-api"
      }
    ];
    if (includeFourth) {
      list.push({
        schemaVersion: 1,
        id: "env:agent-thread:claudeAgent:claude:personal:attn-1",
        key: { environmentId: "env", kind: "agent-thread", providerId: "claudeAgent", providerInstanceId: "claude:personal", nativeId: "attn-1" },
        kind: "agent-thread",
        coverage: "managed",
        freshness: "current",
        execution: "running",
        currentTurnId: "t-a1",
        attention: [
          {
            kind: "approval",
            requestId: "req-a1",
            turnId: "t-a1",
            operation: "execute_command",
            resource: "npm test",
            prompt: "Run verification tests?",
            live: true,
            choices: [
              { id: "accept", label: "Accept", style: "accent" },
              { id: "decline", label: "Decline", style: "urgent" }
            ]
          }
        ],
        capabilities: ["prompt", "approve", "stop"],
        title: "Approve migration script",
        workspaceLabel: "tomigarchy"
      });
    }
    return list;
  }

  function makeSnapshot(includeFourth) {
    return {
      schemaVersion: 1,
      revision: includeFourth ? 2 : 1,
      generatedAt: new Date().toISOString(),
      engine: {
        mode: "managed-headless",
        connected: true,
        providers: [
          { providerId: "codex", instanceId: "codex:off", enabled: false, status: "ready" },
          { providerId: "codex", instanceId: "codex:main", label: "Codex (Main)", setupMode: "existing", status: "ready" },
          { providerId: "claudeAgent", instanceId: "claude:work", label: "Claude (Work)", setupMode: "managed", status: "ready" },
          { providerId: "claudeAgent", instanceId: "claude:personal", label: "Claude (Personal)", setupMode: "managed", status: "ready" }
        ]
      },
      aggregate: {
        priority: includeFourth ? "attention" : "failed",
        freshness: "current",
        hasStaleSubjects: false,
        hasUnknownSubjects: false,
        counts: { total: includeFourth ? 4 : 3, attention: includeFourth ? 1 : 0, failed: 1, unreadOutcome: 2, running: includeFourth ? 2 : 1, idle: 2, stale: 0, unknown: 0 }
      },
      subjects: makeSubjects(includeFourth)
    };
  }

  Component.onCompleted: {
    var widget = testWidgetComponent.createObject(scene, { moduleName: "tomigarchy.companion" });
    if (!widget) {
      fail("could not instantiate testWidgetComponent");
      Quickshell.execDetached(["kill", "-TERM", String(Quickshell.processId)]);
      return;
    }

    var trayComp = Qt.createComponent(Qt.resolvedUrl("CompanionTrayContent.qml"));
    if (trayComp.status !== Component.Ready) {
      fail("CompanionTrayContent error: " + trayComp.errorString());
      Quickshell.execDetached(["kill", "-TERM", String(Quickshell.processId)]);
      return;
    }

    // 0. STD-H1 & STD-H2 regression: empty state has no "companion" copy; observed/stale running subject has no Stop
    widget.snapshot = { schemaVersion: 1, revision: 0, generatedAt: new Date().toISOString(), engine: { mode: "managed-headless", connected: true, providers: [] }, aggregate: { priority: "idle", freshness: "current", counts: { total: 0, attention: 0, failed: 0, unreadOutcome: 0, running: 0, idle: 0, stale: 0, unknown: 0 } }, subjects: [] };
    var tray = trayComp.createObject(scene, { shell: widget, store: widget.store, notifications: widget.notifications, avatars: widget.avatars, width: 440, height: 560 });
    if (!tray) {
      fail("could not instantiate CompanionTrayContent");
      Quickshell.execDetached(["kill", "-TERM", String(Quickshell.processId)]);
      return;
    }
    var emptyText = findByObjectName(tray, "emptyActiveChatsText");
    if (!emptyText || emptyText.text.toLowerCase().indexOf("companion") !== -1) {
      fail("Empty active chats text must not use retired 'companion' UI vocabulary");
    }

    var observedRunning = { id: "obs-1", coverage: "observed", freshness: "stale", execution: "running", capabilities: ["prompt"], attention: [] };
    var obsActions = ChatHelpers.buildChatMenuActions(observedRunning, { hasDiffCommand: false, providers: [] });
    for (var oa = 0; oa < obsActions.lifecycle.length; oa++) {
      if (obsActions.lifecycle[oa].id === "stop" && obsActions.lifecycle[oa].visible) {
        fail("Observed/stale subject without 'stop' capability must not expose Stop action");
      }
      if (obsActions.lifecycle[oa].id === "fork" && obsActions.lifecycle[oa].visible) {
        fail("Observed/stale subject must not expose Fork Chat to Account action");
      }
    }

    // 1. Seed 3 sessions (<=3): search/filter row stays always visible and filter popover closed by default
    widget.snapshot = makeSnapshot(false);
    var filterBar = findByObjectName(tray, "chatFilterBar");
    var filterPopover = findByObjectName(tray, "sessionFilterPopover");
    var filterPopoverMouse = findByObjectName(tray, "sessionFilterPopoverMouseArea");
    if (!filterBar || !filterBar.visible) {
      fail("Sessions search/filter row must be always visible");
    }
    if (!filterPopover || filterPopover.visible) {
      fail("Filter popover must be closed by default");
    }
    if (!filterPopoverMouse) {
      fail("Missing sessionFilterPopoverMouseArea");
    } else {
      filterPopoverMouse.clicked(null);
      if (!filterPopover.visible) {
        fail("Clicking filter popover trigger must open sessionFilterPopover");
      }
      filterPopoverMouse.clicked(null);
      if (filterPopover.visible) {
        fail("Clicking filter popover trigger again must close sessionFilterPopover");
      }
    }

    // 2. Seed 4 sessions (>3): urgency ordering holds
    widget.snapshot = makeSnapshot(true);

    var activeOrdered = SessionState.getActiveChats(widget.snapshot);
    if (activeOrdered.length !== 4 ||
        activeOrdered[0].id !== "env:agent-thread:claudeAgent:claude:personal:attn-1" ||
        activeOrdered[1].id !== "env:agent-thread:codex:main:fail-1" ||
        activeOrdered[2].id !== "env:agent-thread:claudeAgent:claude:work:unread-1" ||
        activeOrdered[3].id !== "env:agent-thread:codex:main:run-1") {
      fail("Urgency ordering failed: expected attention > failed > unread_outcome > running");
    }

    // 3. Automatic state-driven card density
    var attnCard = findByObjectName(tray, "chatCard_env:agent-thread:claudeAgent:claude:personal:attn-1");
    var failCard = findByObjectName(tray, "chatCard_env:agent-thread:codex:main:fail-1");
    var unreadCard = findByObjectName(tray, "chatCard_env:agent-thread:claudeAgent:claude:work:unread-1");
    var runCard = findByObjectName(tray, "chatCard_env:agent-thread:codex:main:run-1");
    if (!attnCard || !failCard || !unreadCard || !runCard) {
      fail("Missing one or more chat cards by objectName");
    } else {
      if (!attnCard.expanded || !failCard.expanded || !unreadCard.expanded) {
        fail("Attention, failed, and unread_outcome cards must auto-expand");
      }
      if (runCard.expanded) {
        fail("Running chat without attention/unread outcome must render compact (expanded === false)");
      }
      var attnSection = findByObjectName(attnCard, "chatCardAttentionSection_env:agent-thread:claudeAgent:claude:personal:attn-1");
      if (!attnSection || !attnSection.visible) {
        fail("Expanded attention card must render visible inline attention section");
      }
      if (!hasVisibleText(attnCard, "Accept") || !hasVisibleText(attnCard, "Decline")) {
        fail("Expanded attention card must surface inline approval buttons");
      }
      if (hasVisibleText(unreadCard, "Acknowledge")) {
        fail("Unread outcome card must NOT render a manual Acknowledge button (opening the chat acknowledges it)");
      }
    }

    // 4. Filtering by title, workspace, and provider instance + grouping toggle + History link (SPEC-A2)
    var searchInput = findByObjectName(tray, "chatSearchInput");
    if (!searchInput) {
      fail("Missing chatSearchInput");
    } else {
      searchInput.text = "claude:work";
      searchInput.submitted("claude:work");
      if (!hasVisibleText(tray, "Update docs changelog") || hasVisibleText(tray, "Refactor auth middleware")) {
        fail("Filtering by provider instance 'claude:work' did not filter chat cards");
      }

      searchInput.text = "backend-api";
      searchInput.submitted("backend-api");
      if (!hasVisibleText(tray, "Fix broken CI pipeline") || !hasVisibleText(tray, "Refactor auth middleware") || hasVisibleText(tray, "Update docs changelog")) {
        fail("Filtering by workspace 'backend-api' did not match expected chats");
      }

      searchInput.text = "migration";
      searchInput.submitted("migration");
      if (!hasVisibleText(tray, "Approve migration script") || hasVisibleText(tray, "Fix broken CI pipeline")) {
        fail("Filtering by title 'migration' did not match expected chat");
      }

      searchInput.text = "";
      searchInput.submitted("");
    }

    // Open filter popover and verify Historic toggle & By Workspace grouping
    if (filterPopoverMouse && !filterPopover.visible) {
      filterPopoverMouse.clicked(null);
    }
    var groupWsMouse = findByObjectName(tray, "groupModeWorkspaceMouseArea");
    var groupNoneMouse = findByObjectName(tray, "groupModeNoneMouseArea");
    if (!groupWsMouse || !groupNoneMouse) {
      fail("Missing grouping toggle mouse areas");
    } else {
      groupWsMouse.clicked(null);
      var needsYouHeader = findByObjectName(tray, "needsYouSectionHeader");
      var wsHeaderBackend = findByObjectName(tray, "workspaceGroupHeader_backend-api");
      var wsHeaderDocs = findByObjectName(tray, "workspaceGroupHeader_docs-site");
      if (!needsYouHeader || !needsYouHeader.visible || !wsHeaderBackend || !wsHeaderBackend.visible || !wsHeaderDocs || !wsHeaderDocs.visible) {
        fail("By Workspace grouping must render Needs you plus remaining workspace group headers");
      }
      groupNoneMouse.clicked(null);
    }
    if (filterPopoverMouse && filterPopover.visible) {
      filterPopoverMouse.clicked(null);
    }

    // 5. Per-chat (⋯) menu & right-click in Active Chats list: lifecycle + plugin-local shortcuts + overrides
    runCard = findByObjectName(tray, "chatCard_env:agent-thread:codex:main:run-1");
    var runCardOpenMouse = findByObjectName(runCard, "chatCardOpenMouseArea");
    var listMenu = findByObjectName(tray, "chatsListActionMenu");
    if (!runCardOpenMouse || !listMenu) {
      fail("Missing chatCardOpenMouseArea or chatsListActionMenu");
    } else {
      if ((runCardOpenMouse.acceptedButtons & Qt.RightButton) === 0) {
        fail("chatCardOpenMouseArea must accept Qt.RightButton");
      }
      runCard.openContextMenu();
      if (!listMenu.open) {
        fail("Right-clicking a chat card must open chatsListActionMenu");
      }
      listMenu.closeMenu();
    }

    var runMenuMouse = findByObjectName(tray, "chatMenuMouseArea_env:agent-thread:codex:main:run-1");
    if (!runMenuMouse) {
      fail("Missing chatMenuMouseArea for running chat");
    } else {
      runMenuMouse.clicked(null);
      if (!listMenu || !listMenu.open) {
        fail("Clicking ⋯ must open chatsListActionMenu");
      }
      var stopAction = findByObjectName(listMenu, "chatMenuAction_stop");
      var diffAction = findByObjectName(listMenu, "chatMenuAction_open_diff");
      var termAction = findByObjectName(listMenu, "chatMenuAction_open_terminal");
      var copyIdMouse = findByObjectName(listMenu, "chatMenuActionMouse_copy_chat_id");
      if (!stopAction || !stopAction.visible) fail("Running chat menu must expose Stop");
      if (!termAction || !termAction.visible) fail("Chat menu must expose Open in Terminal");
      if (diffAction && diffAction.visible) fail("Open Diff must stay hidden when diffCommand is not configured");

      if (!copyIdMouse) {
        fail("Missing copy_chat_id mouse area");
      } else {
        copyIdMouse.clicked(null);
      }

      // Open menu again and test Fork Chat to Account...
      runMenuMouse.clicked(null);
      var forkMouse = findByObjectName(listMenu, "chatMenuActionMouse_fork");
      if (!forkMouse) {
        fail("Missing fork menu action");
      } else {
        forkMouse.clicked(null);
        if (findByObjectName(listMenu, "chatMenuForkTargetMouse_codex:off")) fail("Disabled Fork target");
        var forkTargetMouse = findByObjectName(listMenu, "chatMenuForkTargetMouse_claude:work");
        if (!forkTargetMouse) {
          fail("Clicking Fork Chat to Account must reveal claude:work target");
        } else {
          forkTargetMouse.clicked(null);
        }
      }

      // Configure custom tool overrides via Settings controller method & verify Open Diff runs plugin-locally
      widget.setToolOverride("terminalCommand", "kitty --single-instance");
      widget.setToolOverride("editorCommand", "/usr/bin/nvim");
      widget.setToolOverride("fileManagerCommand", "yazi");
      widget.setToolOverride("diffCommand", "meld");

      runMenuMouse.clicked(null);
      diffAction = findByObjectName(listMenu, "chatMenuAction_open_diff");
      if (!diffAction || !diffAction.visible) {
        fail("Open Diff must become visible once diffCommand is configured");
      }
      var termMouse = findByObjectName(listMenu, "chatMenuActionMouse_open_terminal");
      if (termMouse) termMouse.clicked(null);

      runMenuMouse.clicked(null);
      var diffMouse = findByObjectName(listMenu, "chatMenuActionMouse_open_diff");
      if (diffMouse) diffMouse.clicked(null);
    }

    // 6. Per-chat (⋯) menu & right-click in Single-Chat Conversation View header (SPEC-A1)
    widget.store.selectSubject("env:agent-thread:claudeAgent:claude:work:unread-1");
    var detailHeaderRightClick = findByObjectName(tray, "detailHeaderRightClickMouseArea");
    var detailMenu = findByObjectName(tray, "detailChatActionMenu");
    if (!detailHeaderRightClick || !detailMenu) {
      fail("Missing detailHeaderRightClickMouseArea or detailChatActionMenu in Single-Chat Conversation View");
    } else {
      if ((detailHeaderRightClick.acceptedButtons & Qt.RightButton) === 0) {
        fail("detailHeaderRightClickMouseArea must accept Qt.RightButton");
      }
      detailHeaderRightClick.clicked(null);
      if (!detailMenu.open) {
        fail("Right-clicking Single-Chat Conversation View header must open detailChatActionMenu");
      }
      detailMenu.closeMenu();
    }

    var detailMenuMouse = findByObjectName(tray, "detailChatMenuMouseArea");
    if (!detailMenuMouse) {
      fail("Missing detailChatMenuMouseArea in Single-Chat Conversation View header");
    } else {
      detailMenuMouse.clicked(null);
      if (!detailMenu || !detailMenu.open) {
        fail("Clicking header ⋯ in Conversation View must open detailChatActionMenu");
      }
      var ackAction = findByObjectName(detailMenu, "chatMenuAction_acknowledge");
      if (ackAction && ackAction.visible) {
        fail("Conversation View menu must NOT expose a manual Acknowledge button");
      }
      var copyWsMouse = findByObjectName(detailMenu, "chatMenuActionMouse_copy_workspace_path");
      if (!copyWsMouse) {
        fail("Missing copy_workspace_path action in detailChatActionMenu");
      } else {
        copyWsMouse.clicked(null);
      }
    }

    // Verify dispatched daemon commands, workspace CLI resolution, and spawned plugin-local shortcuts
    var sawFork = false;
    for (var d = 0; d < widget.dispatchedCommands.length; d++) {
      var cmdStr = widget.dispatchedCommands[d].join(" ");
      if (cmdStr === "fork env:agent-thread:codex:main:run-1 --instance=claude:work --provider=claudeAgent") sawFork = true;
    }
    if (!sawFork) fail("Expected fork CLI dispatch with --instance=claude:work --provider=claudeAgent");
    if (widget.workspaceQueries.length < 2) {
      fail("Expected workspace resolution via daemon workspace query (no synthetic subject.workspaceDir)");
    }

    var sawCopyId = false;
    var sawTerminalOverride = false;
    var sawLocalOpenDiff = false;
    var sawCopyWs = false;
    for (var s = 0; s < widget.spawnedShortcuts.length; s++) {
      var sc = widget.spawnedShortcuts[s];
      if (sc.actionId === "copy_chat_id" && sc.chatId === "env:agent-thread:codex:main:run-1") sawCopyId = true;
      if (sc.actionId === "open_terminal" && sc.workspaceDir === "/tmp/ws-backend" && sc.overrideCmd === "kitty --single-instance") sawTerminalOverride = true;
      if (sc.actionId === "open_diff" && sc.workspaceDir === "/tmp/ws-backend" && sc.overrideCmd === "meld") sawLocalOpenDiff = true;
      if (sc.actionId === "copy_workspace_path" && sc.workspaceDir === "/tmp/ws-docs") sawCopyWs = true;
    }
    if (!sawCopyId) fail("Expected plugin-local copy_chat_id shortcut invocation");
    if (!sawTerminalOverride) fail("Expected plugin-local open_terminal shortcut with custom override");
    if (!sawLocalOpenDiff) fail("Expected plugin-local open_diff shortcut with custom override");
    if (!sawCopyWs) fail("Expected plugin-local copy_workspace_path shortcut invocation");

    var scratch = { id: "scratch-thread", isScratch: true };
    widget.executeWorkspaceShortcut(scratch, "open_terminal");
    var previousSpawns = widget.spawnedShortcuts.length;
    widget.workspaceUnavailable = true;
    widget.executeWorkspaceShortcut(scratch, "open_editor");
    if (widget.spawnedShortcuts.length !== previousSpawns)
      fail("A failed workspace recheck must not reuse the previous folder");
    widget.workspaceUnavailable = false;

    // Verify default Omarchy/XDG fallback script construction & path-qualified TUI editor override (SPEC-C2)
    var defaultTermCmd = Launcher.buildWorkspaceShortcutCommand("open_terminal", { workspaceDir: "/tmp/ws" });
    if (defaultTermCmd.length < 4 || defaultTermCmd[2].indexOf("xdg-terminal-exec") === -1 || defaultTermCmd[2].indexOf("ghostty") === -1) {
      fail("Default open_terminal script must include xdg-terminal-exec and ghostty fallback chain");
    }
    var pathEditorCmd = Launcher.buildWorkspaceShortcutCommand("open_editor", { workspaceDir: "/tmp/ws", overrideCmd: "/usr/bin/nvim", terminalOverride: "foot" });
    if (pathEditorCmd.length < 4 || pathEditorCmd[2].indexOf("launch_app_or_tui") === -1 || pathEditorCmd[2].indexOf("xdg-terminal-exec|foot|kitty") === -1) {
      fail("open_editor script must handle positional-arg terminals (foot/kitty/xdg-terminal-exec) and TUI editors safely");
    }
    var tuiFmCmd = Launcher.buildWorkspaceShortcutCommand("open_file_manager", { workspaceDir: "/tmp/ws", overrideCmd: "yazi", terminalOverride: "foot" });
    if (tuiFmCmd.length < 4 || tuiFmCmd[2].indexOf("launch_app_or_tui") === -1 || tuiFmCmd[2].indexOf("yazi|ranger|lf") === -1) {
      fail("open_file_manager script must wrap TUI file managers like yazi in a terminal");
    }
    var defaultFmCmd = Launcher.buildWorkspaceShortcutCommand("open_file_manager", { workspaceDir: "/tmp/ws" });
    if (defaultFmCmd.length < 4 || defaultFmCmd[2].indexOf("xdg-open") === -1) {
      fail("Default open_file_manager script must include xdg-open");
    }

    // 6. Issue #125: opening an unread chat auto-acknowledges it and keeps it accessible in the list
    widget.store.goBackToMenu();
    var ackSubjectId = "env:agent-thread:codex:main:sole-ack-1";
    var histSubjectId = "env:agent-thread:codex:main:hist-only-1";
    var soleUnreadSubject = {
      schemaVersion: 1,
      id: ackSubjectId,
      key: { environmentId: "env", kind: "agent-thread", providerId: "codex", providerInstanceId: "codex:main", nativeId: "sole-ack-1" },
      kind: "agent-thread",
      coverage: "managed",
      freshness: "current",
      execution: "idle",
      attention: [],
      unreadOutcome: { unread: true, result: "completed", turnId: "t-ack-1" },
      capabilities: ["prompt", "acknowledge"],
      title: "Solo Finished Chat",
      workspaceLabel: "tomigarchy"
    };
    var soleAckedSubject = {
      schemaVersion: 1,
      id: ackSubjectId,
      key: { environmentId: "env", kind: "agent-thread", providerId: "codex", providerInstanceId: "codex:main", nativeId: "sole-ack-1" },
      kind: "agent-thread",
      coverage: "managed",
      freshness: "current",
      execution: "idle",
      attention: [],
      unreadOutcome: { unread: false, result: "completed", turnId: "t-ack-1" },
      capabilities: ["prompt"],
      title: "Solo Finished Chat",
      workspaceLabel: "tomigarchy"
    };
    var histSubject = {
      schemaVersion: 1,
      id: histSubjectId,
      key: { environmentId: "env", kind: "agent-thread", providerId: "codex", providerInstanceId: "codex:main", nativeId: "hist-only-1" },
      kind: "agent-thread",
      coverage: "historical",
      freshness: "unknown",
      execution: "unknown",
      attention: [],
      capabilities: ["resume"],
      title: "Archived Historic Chat",
      workspaceLabel: "tomigarchy"
    };
    function countAckCommands(subjectId) {
      return widget.dispatchedCommands.filter(function(cmd) {
        return cmd.join(" ") === "acknowledge " + subjectId;
      }).length;
    }
    function makeSoleSnapshot(revision, unread) {
      return {
        schemaVersion: 1,
        revision: revision,
        generatedAt: new Date().toISOString(),
        engine: { mode: "managed-headless", connected: true, providers: [] },
        aggregate: {
          priority: unread ? "unread_outcome" : "idle",
          freshness: "current",
          counts: { total: 2, attention: 0, failed: 0, unreadOutcome: unread ? 1 : 0, running: 0, idle: 1, stale: 0, unknown: 1 }
        },
        subjects: [unread ? soleUnreadSubject : soleAckedSubject, histSubject]
      };
    }

    if (!SessionState.isActiveChat(soleUnreadSubject) || SessionState.isHistoricSession(soleUnreadSubject)) {
      fail("Managed unread thread must be active and not historical");
    }
    if (SessionState.isActiveChat(histSubject) || !SessionState.isHistoricSession(histSubject)) {
      fail("Historical thread must be historical and not active");
    }
    widget.snapshot = makeSoleSnapshot(20, true);
    var beforeAckCard = findByObjectName(tray, "chatCard_" + ackSubjectId);
    if (!beforeAckCard || !beforeAckCard.expanded || hasVisibleText(beforeAckCard, "Acknowledge")) {
      fail("Before open, solo unread card must be expanded without a manual Acknowledge button");
    }

    // Clicking into the unread chat must automatically dispatch acknowledge
    var ackCountBefore = countAckCommands(ackSubjectId);
    var beforeAckOpenMouse = findByObjectName(beforeAckCard, "chatCardOpenMouseArea");
    if (!beforeAckOpenMouse) {
      fail("Unread card missing chatCardOpenMouseArea");
    } else {
      beforeAckOpenMouse.clicked(null);
    }
    if (widget.store.selectedChatId !== ackSubjectId) {
      fail("Clicking unread card must open its conversation view");
    }
    if (countAckCommands(ackSubjectId) !== ackCountBefore + 1) {
      fail("Opening an unread chat must automatically dispatch 'acknowledge " + ackSubjectId + "'");
    }

    // Background auto-acknowledge must NOT fire while user is on Settings/Avatars tab,
    // and MUST fire once the user switches back to the Chats tab (with overlay open).
    widget.open();
    widget.store.selectTab("settings");
    widget.snapshot = makeSoleSnapshot(201, false);
    var ackCountOnSettingsBefore = countAckCommands(ackSubjectId);
    widget.snapshot = makeSoleSnapshot(202, true);
    if (countAckCommands(ackSubjectId) !== ackCountOnSettingsBefore) {
      fail("New unread outcome arriving on Settings tab must NOT auto-acknowledge before switching to Chats");
    }
    // Switching back to Chats tab while overlay is open must auto-acknowledge the selected unread chat
    widget.store.selectTab("chats");
    if (countAckCommands(ackSubjectId) !== ackCountOnSettingsBefore + 1) {
      fail("Switching back to Chats tab with an open unread chat must auto-acknowledge it");
    }

    // Re-opening the overlay onto an already-selected unread chat must auto-acknowledge
    widget.close();
    widget.snapshot = makeSoleSnapshot(203, false);
    var ackCountClosedBefore = countAckCommands(ackSubjectId);
    widget.snapshot = makeSoleSnapshot(204, true);
    if (countAckCommands(ackSubjectId) !== ackCountClosedBefore) {
      fail("New unread outcome arriving while overlay is closed must NOT auto-acknowledge");
    }
    widget.open();
    if (countAckCommands(ackSubjectId) !== ackCountClosedBefore + 1) {
      fail("Re-opening overlay onto an already-selected unread chat must auto-acknowledge it");
    }
    widget.close();

    // Going back to the list after daemon settles unread: false keeps the chat accessible
    widget.store.goBackToMenu();
    if (!SessionState.isActiveChat(soleAckedSubject)) {
      fail("Acknowledged managed thread must remain active in isActiveChat()");
    }
    widget.snapshot = makeSoleSnapshot(21, false);
    var afterAckList = SessionState.getActiveChats(widget.snapshot);
    if (afterAckList.length !== 1 || afterAckList[0].id !== ackSubjectId) {
      fail("After acknowledge, getActiveChats must still include the acknowledged chat and exclude historical ones");
    }
    var emptyActiveTxt = findByObjectName(tray, "emptyActiveChatsText");
    if (emptyActiveTxt && emptyActiveTxt.visible) {
      fail("After acknowledge, emptyActiveChatsText ('No active chats.') must NOT be visible");
    }
    var afterAckCard = findByObjectName(tray, "chatCard_" + ackSubjectId);
    if (!afterAckCard) {
      fail("After acknowledge, chat card must remain rendered in the list");
    } else {
      if (afterAckCard.expanded) {
        fail("After acknowledge, chat card must collapse to compact (expanded === false)");
      }
      if (afterAckCard.urgencyTier !== "idle") {
        fail("After acknowledge, chat card urgencyTier must be 'idle', got " + afterAckCard.urgencyTier);
      }
      if (hasVisibleText(afterAckCard, "Acknowledge")) {
        fail("After acknowledge, inline Acknowledge button must be cleared");
      }
      if (afterAckCard.statusKind !== "idle" || afterAckCard.statusLabel !== "Idle") {
        fail("After acknowledge, chat card must expose Idle status icon and label");
      }
      if (hasVisibleText(afterAckCard, "Idle")) {
        fail("Idle status word must remain hidden at rest until hover or focus");
      }
      afterAckCard.forceHovered = true;
      if (!hasVisibleText(afterAckCard, "Idle")) {
        fail("After acknowledge, hovered chat card must reveal Idle status word");
      }
      afterAckCard.forceHovered = false;
      var ackOpenMouse = findByObjectName(afterAckCard, "chatCardOpenMouseArea");
      if (!ackOpenMouse) {
        fail("Acknowledged card missing chatCardOpenMouseArea");
      } else {
        ackOpenMouse.clicked(null);
        if (widget.store.selectedChatId !== ackSubjectId) {
          fail("Clicking acknowledged chat card must re-open its conversation view");
        }
      }
    }

    tray.destroy();
    widget.destroy();

    if (harness.passed) {
      console.log("COMPANION PLUGIN DUAL-SURFACE SMOKE PASS (ISSUE 67 VERIFIED)");
    } else {
      console.error("COMPANION PLUGIN DUAL-SURFACE SMOKE FAILED");
    }
    Quickshell.execDetached(["kill", "-TERM", String(Quickshell.processId)]);
  }
}
