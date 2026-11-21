# Issue #65 — manual desktop evidence

Run from the repository root:

```bash
python3 .scratch/resolve-findings/issue-65/round-9/run-manual-ui.py
```

The launcher refuses a changed candidate, opens the actual candidate components in a clearly labeled fixture window, uses temporary HOME/XDG directories, records agent CLI intentions without sending them, and suppresses audio. It does not install a plugin or change desktop configuration. Use dummy text because command intentions are logged.

The upper row contains **fixture controls**, outside the product: Healthy, Provider error, Rate limited, Theme tokens, Reload widget, Quit fixture. The actual companion UI is below it. This host exercises the card and detached pet; it does not establish behavior of the installed Omarchy bar or a live account-authentication flow.

Record PASS/FAIL and notes for each journey. Do not treat a fixture load, screenshot, or programmatic smoke result as human completion.

| ID | Native actions | Expected result / read-back |
| --- | --- | --- |
| UI-1 | Click Chats, Avatars, Settings, then Chats using the pointer | All three docked tabs are reachable. Avatar packs appear only under Avatars; provider administration and tool fields appear under Settings. Healthy Chats has no provider cards/banner. |
| UI-2 | In Settings, enter `manual-terminal-check` into Terminal; press Return or leave focus. Enable Attention Sound Chime. Click the fixture's Reload widget, return to Settings | Typed value and toggle survive reload; text remains readable, focus/input works, no clipping prevents interaction. Sound is deliberately suppressed; this tests the toggle/persistence only. |
| UI-3 | Click an active chat, then Back to Chats | One conversation replaces the list and Back returns to the list. |
| UI-4 | Click the product detach control, click the floating avatar to open its HUD, repeat chat/back and + New Chat drawer actions, then Dock to Bar | Detached HUD has operational controls/Chats without Avatars/Settings tabs; pointer and keyboard actions work. Dock restores tabs. The fixture window is a test host, not an installed bar integration. |
| UI-5 | Click fixture Provider error or Rate limited, then the product provider banner. Repeat once while detached | Alert is visible and opens Settings; detached selection docks as required. Fixture Healthy hides the alert again. This is a controlled snapshot input, not a real provider fault. |
| UI-6 | Click fixture Theme tokens while viewing the card and its fields | Existing controls visibly update accent/spacing, retain readable labels and usable hit targets. This does not exercise global theme-file watching. |
| MON-1 | With at least two real/exposed outputs, detach, open HUD and click its Screen button | Screen button is present, target screen label changes and pet moves to the selected display. Record output count and observed before/after selection. With one output, leave this BLOCKED. |

Finish while docked so the fixture host remains accessible, then click **Quit fixture**. The launcher saves `manual.log` and `manual-session.json` next to itself before deleting its temporary directories. These are raw evidence and deliberately say `acceptance_status: NOT ASSESSED`. Enter human observations in `manual-results.json` or provide them with those files for a renewed verification pass. Do not enter secrets or real account credentials.

To refresh the existing automatic monitor-branch check once two outputs are exposed:

```bash
python3 .scratch/verification/issue-65/renewed-2026-11-20/run-presentation-probe.py
```

Expected extra line: `VERIFY MULTIMONITOR CLICK PASS`. It supports the native journey; it does not replace it.
