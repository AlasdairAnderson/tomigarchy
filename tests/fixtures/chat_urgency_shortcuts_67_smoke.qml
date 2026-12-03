import Quickshell
import QtQuick
import qs.Commons as Commons
import qs.Ui
import "AvatarLoader.js" as Helpers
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
    var tray = trayComp.createObject(scene, { controller: widget, width: 440, height: 560 });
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

    // 1. Seed 3 chats (<=3): filter bar hidden by default, toggleable via search toggle
    widget.snapshot = makeSnapshot(false);
    var filterBar = findByObjectName(tray, "chatFilterBar");
    if (!filterBar || filterBar.visible) {
      fail("Filter bar must be hidden by default when <= 3 active chats exist");
    }

    var searchToggleMouse = findByObjectName(tray, "chatSearchToggleMouseArea");
    if (!searchToggleMouse) {
      fail("Missing chatSearchToggleMouseArea");
    } else {
      searchToggleMouse.clicked(null);
      if (!filterBar.visible) {
        fail("Clicking search toggle must show chatFilterBar");
      }
      searchToggleMouse.clicked(null);
      if (filterBar.visible) {
        fail("Clicking search toggle again with empty query must hide chatFilterBar when <= 3 chats");
      }
    }

    // 2. Seed 4 chats (>3): filter bar auto-shows & urgency ordering holds
    widget.snapshot = makeSnapshot(true);
    if (!filterBar.visible) {
      fail("Filter bar must show automatically when > 3 active chats are present");
    }

    var activeOrdered = Helpers.getActiveChats(widget.snapshot);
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
      if (!(attnCard.implicitHeight > runCard.implicitHeight)) {
        fail("Expanded attention card height (" + attnCard.implicitHeight + ") must exceed compact running card height (" + runCard.implicitHeight + ")");
      }
      if (!hasVisibleText(attnCard, "Accept") || !hasVisibleText(attnCard, "Decline")) {
        fail("Expanded attention card must surface inline approval buttons");
      }
      if (!hasVisibleText(unreadCard, "Acknowledge")) {
        fail("Expanded unread outcome card must surface inline Acknowledge button");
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

    var historyLinkMouse = findByObjectName(tray, "filterHistoryLinkMouseArea");
    if (!historyLinkMouse) {
      fail("Missing filterHistoryLinkMouseArea in chatFilterBar");
    } else {
      historyLinkMouse.clicked(null);
      if (!tray.newThreadDrawerOpen) {
        fail("Clicking History link in filter bar must open the historical search/resume drawer");
      }
      var newChatToggle = findByObjectName(tray, "newChatMouseArea");
      if (newChatToggle) newChatToggle.clicked(null);
    }

    var groupWsMouse = findByObjectName(tray, "groupModeWorkspaceMouseArea");
    var groupPriMouse = findByObjectName(tray, "groupModePriorityMouseArea");
    if (!groupWsMouse || !groupPriMouse) {
      fail("Missing grouping toggle mouse areas");
    } else {
      groupWsMouse.clicked(null);
      var wsHeaderTom = findByObjectName(tray, "workspaceGroupHeader_tomigarchy");
      var wsHeaderBackend = findByObjectName(tray, "workspaceGroupHeader_backend-api");
      var wsHeaderDocs = findByObjectName(tray, "workspaceGroupHeader_docs-site");
      if (!wsHeaderTom || !wsHeaderTom.visible || !wsHeaderBackend || !wsHeaderBackend.visible || !wsHeaderDocs || !wsHeaderDocs.visible) {
        fail("By Workspace grouping must render workspace group headers");
      }
      groupPriMouse.clicked(null);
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
    widget.selectSubject("env:agent-thread:claudeAgent:claude:work:unread-1");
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
      if (!ackAction || !ackAction.visible) {
        fail("Unread chat in Conversation View menu must expose Acknowledge");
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
