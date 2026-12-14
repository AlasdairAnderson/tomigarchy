# New Session — issue #128

Design decisions for New Session. Implementation is pending.

## Navigation and workspace identity

- **New Session** — Open the session detail page in draft mode from every entry point. Configure the workspace, provider, model and thinking level there. Launch starts the conversation on that same page. Remove the inline drawer from the list.
- **Draft** — Persist one unfinished New Session draft locally across restarts. Preserve the prompt and selections on Back. Show a separate Resume draft entry until successful launch or explicit discard. New Session reopens the same draft.
- **Reset** — Keep the typed prompt, select No project and restore the configured default provider, model and supported thinking level. Do not change saved launch settings until a successful launch.
- **Unavailable selection** — Identify the saved selection and explain why launch is blocked. Keep the draft. Require an explicit replacement or Reset. Never silently reroute. Keep disabled accounts out of the picker as in #153. If the default is unavailable, Reset must still leave launch blocked.
- **Preferences** — Remember grouping and sorting across restarts. Clear search and status filters on restart.
- **Prompt** — Require non-whitespace text. Grow from one to three lines, then scroll. Enter launches and Shift+Enter inserts a newline.
- **Selector layout** — Place Workspace on the left and Model on the right in a single row above the prompt, including at 360 px. Open the workspace list below its control and the model picker across the full width below both controls. Keep only one menu open at a time.
- **Model picker** — Reuse the handover Provider, Model and Thinking layout. Grow to six rows, then scroll columns independently. Show search for more than six models.
- **Workspace selector** — Show the workspace icon and name in both the control and its expanded list. Omit directory paths. Offer No project for Scratch.
- **Add Workspace** — Put Add Workspace first in the New Session selector, including when the list is empty. Open the native folder picker, save the chosen folder and select it immediately. Use its directory name and automatically detect the repository’s local favicon. Fall back to a folder icon. No setup form is required. Preserve the prompt. Cancelling leaves the draft and saved list untouched.
- **Icon precedence** — A manual icon and colour override automatic detection. Switching back to Auto restores the repository favicon or folder fallback.
- **Settings → Workspaces** — Let users change the display name without renaming the directory, choose an icon and colour or use the repository’s local favicon, and override model preferences. Fall back to the folder icon when the favicon is unavailable.
- **Change folder** — Use the approved workspace editor with Back and Save in the header. Place Change folder beside the current path. Open the native folder picker and preview the new path before Save. Preserve custom appearance and preferences. Recheck the favicon in Auto mode. Only new sessions use the saved replacement directory. Active and Historic sessions retain their original directories, including when restored.
- **Missing folder** — Keep the workspace listed and mark it unavailable. Preserve the draft and block both Launch and Enter while that workspace is selected. Offer Change folder. Never silently switch to Scratch or another workspace.
- **Remove Workspace** — Remove the entry from the selector without deleting files, archiving sessions or changing their working directories.
- **Workspace ownership** — Tomigarchy keeps its own workspace list in Settings. New Session reads that same list. A separate T3 installation is never required. The bundled engine resolves or creates its internal project for the selected directory at launch.
- **Model preferences** — Share favourite models and default thinking levels across workspaces through Tomigarchy settings. A workspace can override either preference independently. Inherit global values for anything left unset. No project uses global preferences.
- **Session list** — Show the workspace name in the subtitle and its icon when available. Use a distinctive icon for Scratch in place of a text badge. Keep Show, Group and Sort in the same filter dropdown. Grouping and sorting only affect the list.
- **Sort** — Default to Recent activity. Also offer Priority, Oldest activity and Title A–Z. Group by workspace or leave ungrouped. Apply the selected order within each group.
- **Scratch icon** — Use the doodle page in the workspace icon position.
- **Status** — Show a static icon on the right. Reveal its label on row hover or keyboard focus. Use an archive box for Historic. Keep labels available to screen readers.
- **Attention** — Pin matching approvals and questions in an always-expanded Needs you section above other results regardless of sort or workspace grouping. Show each session once.
- **Status styling** — Use compact Nerd Font icons, with individual glyphs still open to refinement. Apply urgent, accent and muted status colours only to the icon. All cards share the same neutral background, border and interaction styling.
- **Status filter** — Add Status to the existing dropdown. Offer Any, Approval, Question, Failed, Unread, Running and Idle. Historic remains under Show.
- **Open session** — Keep workspace identity in the header regardless of grouping. Indicate No project for Scratch without exposing the generated folder name. After the first send, pin the composer to the bottom and let the conversation scroll above it.

- **Native layout** — Centre workspace and Scratch icons in a fixed-width leading column. Reveal the ⋯ actions button on row hover or keyboard focus. Keep it visible while the button has focus or its menu is open. Collapse the hidden button’s space. At rest, match the visible outer edges of the workspace and status icons to the same inset (12 px in the native preview), accounting for glyph padding. Reveal the button to its right on hover or focus. Preserve right-click access.

## Scratch lifecycle

- **Storage** — Use T3's managed folder per session under the Tomigarchy data directory, normally `~/.local/share/tomigarchy/scratch/`. Existing shared Scratch folders need no migration.
- **Archive** — Default automatic Scratch cleanup to Never in Settings. Offer 7, 30, 60 or 90 days after archiving. Only archived Scratch sessions qualify.
- **Files** — When cleanup is enabled, remove only empty folders unless the user explicitly enables deletion of folders containing files. Keep this separate option off by default.
- **Restore after cleanup** — Keep the conversation in Historic. Recreate an empty working folder when resumed. Previously deleted files cannot be restored.
- **Turn into project** — Show this action only for Scratch sessions in the session overflow menu (⋯). Default to promoting the folder in place. Allow an optional project name and destination change. Keep files and conversation together and exclude promoted folders from Scratch cleanup.
- **Next launch** — Remember the provider account, model and supported thinking level from the last successful launch. Remember the last real project separately so a Scratch launch cannot replace it.

T3 shares retention settings between Scratch and Git working folders. A Scratch-only control must avoid changing cleanup for Git projects.
