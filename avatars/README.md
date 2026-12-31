# Tomigarchy Avatar Packs

Custom avatar packs let artists and users replace the docked and detached Tomigarchy character with custom sprite-sheet animations (and optional sandboxed sound cues) without modifying application code.

## Directory layout

- **Bundled Starter Tomigarchy:** Shipped with Tomigarchy at `avatars/starter/` (and mirrored inside the Quickshell plugin at `plugin/avatars/starter/`). Regenerate both copies from `scripts/generate_starter_avatar.py`:
  ```bash
  python3 scripts/generate_starter_avatar.py
  ```
- **User custom packs:** Stored under `$XDG_DATA_HOME/tomigarchy/avatars/<pack-id>/` (default `~/.local/share/tomigarchy/avatars/<pack-id>/`).
- **Active selection:** Chosen in the Tomigarchy Avatars gallery or stored in `~/.config/tomigarchy/companion-settings.json` (`avatarPack`).

An avatar pack directory contains:
- `avatar.json` — Manifest declaring metadata, frame geometry, scaling mode, animations, and optional sandboxed sounds.
- Sprite sheet — Relative PNG or WebP image arranged in a grid of `frameWidth x frameHeight` cells.
- Optional audio files — Relative `.ogg` or `.wav` files (each `<= 512 KB`) referenced by `sounds`.

## Manifest specification (`avatar.json`)

Schema: [`avatars/schema.json`](schema.json) (`schemaVersion: 1`).

```json
{
  "$schema": "https://tomigarchy.dev/schemas/avatar-v1.json",
  "schemaVersion": 1,
  "id": "starter-tomigarchy",
  "name": "Starter Tomigarchy",
  "version": "3.0.0",
  "author": "Tomigarchy",
  "license": "CC0-1.0",
  "description": "Original pixel-art Starter Tomigarchy with live sub-state animations",
  "spriteSheet": "sprites.png",
  "frameWidth": 80,
  "frameHeight": 80,
  "fps": 6,
  "scalingMode": "pixel",
  "sounds": {
    "attention": "sfx/ping.ogg",
    "unread_outcome:celebrate": "sfx/chime.wav",
    "pet:land": "sfx/thump.wav"
  },
  "animations": {
    "idle": { "row": 0, "frameCount": 4, "fps": 3, "loop": true, "loopDelayMs": 1800 },
    "running": { "row": 1, "frameCount": 4, "fps": 6, "loop": true },
    "attention": { "row": 2, "frameCount": 4, "fps": 5, "loop": true },
    "unread_outcome": { "row": 3, "frameCount": 4, "fps": 4, "loop": true },
    "unread": { "row": 3, "frameCount": 4, "fps": 4, "loop": true },
    "failed": { "row": 4, "frameCount": 4, "fps": 3, "loop": true },
    "idle:blink": { "row": 5, "frameCount": 4, "frameDurations": [70, 90, 70, 60], "loop": false, "next": "idle" },
    "idle:wake": { "row": 10, "frameCount": 4, "frameDurations": [110, 90, 90, 120], "loop": false, "next": "idle" },
    "unread_outcome:celebrate": { "row": 17, "frameCount": 4, "frameDurations": [100, 110, 110, 140], "loop": false, "next": "unread_outcome" },
    "failed:dizzy": { "row": 18, "frameCount": 4, "frameDurations": [110, 110, 110, 140], "loop": false, "next": "failed" },
    "pet:land": { "row": 21, "frameCount": 4, "frameDurations": [80, 110, 90, 80], "loop": false, "next": "idle" },
    "pet:walk": { "row": 22, "frameCount": 4, "fps": 8, "loop": true, "flipX": false }
  }
}
```

### Top-level manifest properties

| Property | Type | Required | Description |
|---|---|---|---|
| `schemaVersion` | `1` | Yes | Manifest schema version (must be `1`). |
| `id` | `string` | Yes | Unique pack identifier matching `^[a-zA-Z0-9_-]+$`. |
| `name` | `string` | Yes | Human-readable display name. |
| `version` | `string` | Yes | Semver version string. |
| `author` | `string` | Yes | Author or artist name. |
| `license` | `string` | Yes | SPDX license identifier (e.g. `CC0-1.0`, `MIT`). |
| `description` | `string` | No | Brief description of the character or art style. |
| `spriteSheet` | `string` | Yes | Relative path to PNG or WebP sprite sheet inside the pack directory. |
| `frameWidth` / `frameHeight` | `integer` | Yes | Pixel dimensions of each animation cell (`8..512`, positive integers). |
| `fps` | `number` | No | Default pack frame rate (`0.5..60`, default `8`). |
| `scalingMode` | `"pixel" \| "smooth"` | No | Sprite filtering mode: `"pixel"` (default, nearest-neighbor for crisp pixel art) or `"smooth"` (bilinear + mipmap for high-res illustrated packs). |
| `smooth` | `boolean` | No | Legacy shorthand for `scalingMode` (`true` maps to `"smooth"`, default `false`). When both are set, `scalingMode` takes precedence. |
| `sounds` | `Record<string, string>` | No | Optional map of state or `<state>:<substate>` keys to sandboxed relative `.ogg` / `.wav` files. |
| `animations` | `Record<string, AnimationDef>` | Yes | Map of state/sub-state keys to animation definitions (`idle` is mandatory). |

### Animation definition properties (`animations.<key>`)

| Property | Type | Default | Description |
|---|---|---|---|
| `row` | `integer >= 0` | *required* | 0-indexed starting row on the sprite sheet (unbounded). |
| `frameCount` | `integer (1..64)` | *required* | Number of frames in the clip. |
| `rowSpan` | `integer >= 1` | `1` | Number of consecutive rows spanned when wrapping a multi-row animation. |
| `columnsPerRow` | `integer (1..64)` | `frameCount` | Columns per row when wrapping across multiple rows (`frameCount <= rowSpan * columnsPerRow`). |
| `fps` | `number (0.5..60)` | pack `fps` | Per-animation playback speed override. |
| `loop` | `boolean` | `true` (`false` for `completed`) | Whether the clip loops continuously or plays once as a one-shot. |
| `frameDurations` | `number[]` | *omitted* | Optional per-frame durations in milliseconds (each `> 0`). Length **must equal `frameCount`**. Overrides `fps` when present. |
| `loopDelayMs` | `number >= 0` | `0` | Pause in milliseconds after the final frame before a looping animation restarts from frame 0. On `idle`, setting `loopDelayMs > 0` signals that `idle` owns its own breathing/blinking cadence and suppresses the choreographer's separate `idle:blink` timer. |
| `next` | `string` | *omitted* | Target animation key to chain into automatically when a non-looping (`loop: false`) clip finishes (e.g. `"idle"`, `"unread_outcome"`, `"failed"`). |
| `flipX` | `boolean` | `false` | Horizontally mirrors the rendered sprite frame around its center. |

## Canonical `<state>:<substate>` taxonomy

Tomigarchy uses a hierarchical `<state>:<substate>` naming convention so packs can stay minimal (only defining `idle` or the 6 core states) or richly expressive (defining every sub-state and detached physics pose).

### Top-level & Idle sub-states

| Key | Typical playback | Role |
|---|---|---|
| `idle` | `loop: true` (optional `loopDelayMs`) | **Mandatory.** Calm resting state and base fallback for all states. |
| `idle:blink` | `loop: false`, `next: "idle"` | Periodic eye blink triggered by the choreographer while idle. |
| `idle:fidget` | `loop: false`, `next: "idle"` | Short playful idle fidget after extended inactivity. |
| `idle:look` | `loop: false`, `next: "idle"` | Curious look-around animation in the idle activity rotation. |
| `idle:read` | `loop: true` | Extended idle reading/studying pose (choreographer returns to `idle` automatically). |
| `idle:music` | `loop: false`, `next: "idle"` | Rhythmic music/vibing idle animation in the idle activity rotation. |
| `idle:stretch` | `loop: false`, `next: "idle"` | Playful stretch & hop idle animation in the idle activity rotation. |
| `idle:sleep` | `loop: true` | Dozing pose after prolonged idle inactivity. |
| `idle:wake` | `loop: false`, `next: "idle"` | One-shot wake-up transition played when leaving `idle:sleep` for a higher-priority state. |

### Running sub-states

| Key | Typical playback | Role |
|---|---|---|
| `running` | `loop: true` | Base active execution state when no specific activity hint matches. |
| `running:typing` | `loop: true` | Agent editing files or writing code/text. |
| `running:searching` | `loop: true` | Agent searching the codebase, reading files, or running tools. |
| `running:pondering` | `loop: true` | Agent reasoning/thinking between tool calls. |

### Attention sub-states

| Key | Typical playback | Role |
|---|---|---|
| `attention` | `loop: true` | Base state for unresolved user approval, question, or intervention requests. |
| `attention:wave` | `loop: true` | Initial attention entry cue. |
| `attention:bounce` | `loop: true` | Escalated attention cue after waiting for user response. |
| `attention:tap_glass` | `loop: true` | High-urgency attention cue after prolonged wait. |

### Outcome & Failure sub-states

| Key | Typical playback | Role |
|---|---|---|
| `unread_outcome` (alias `unread`) | `loop: true` | Completed turn waiting for user acknowledgement. |
| `unread_outcome:celebrate` | `loop: false`, `next: "unread_outcome"` | One-shot celebratory entrance when an unread outcome arrives. |
| `failed` | `loop: true` | Agent run or turn failed with an error. |
| `failed:dizzy` | `loop: false`, `next: "failed"` | One-shot dizzy/error entrance before settling into `failed` (`failed:sigh` is also supported as an optional alternative). |

### Detached Tomigarchy physics poses (`pet:*`)

Used by the detached floating Tomigarchy window (`CompanionPetWindow`) during drag, gravity drop, edge latching, and autonomous floor strolling:

| Key | Typical playback | Role |
|---|---|---|
| `pet:drag` | `loop: true` | Character held/dragged by the pointer. |
| `pet:fall` | `loop: true` | Character falling under gravity in `perch` mode. |
| `pet:land` | `loop: false`, `next: "idle"` | One-shot landing impact when touching the floor or latching to a screen edge. |
| `pet:walk` | `loop: true`, `flipX: false` | Base walking cycle (drawn facing right). Automatically serves `pet:walk_right` (`flipX: false`) and `pet:walk_left` (`flipX: true` mirrored). |
| `pet:walk_left` / `pet:walk_right` | `loop: true` | Optional explicit directional walk overrides if asymmetric left/right art is desired. |

### Legacy / extended behavioral states

For compatibility with existing community packs, `completed` (defaults to `loop: false`), `dragging`, `dragging-left`, `dragging-right`, `waving`, `jumping`, and `sleeping` remain valid optional keys in `avatars/schema.json`.

## Hierarchical resolution & graceful fallback rules

When Tomigarchy requests an animation `requestedState`, both `@tomigarchy/companion` (`resolveAvatarAnimation`) and the Quickshell plugin (`AvatarLoader.js` `resolveAnimation`) resolve it in strict order:

1. **Exact match:** `animations[requestedState]` (including the top-level `unread_outcome` <-> `unread` alias).
2. **Directional walk mirroring:** If `requestedState` is `pet:walk_left` or `pet:walk_right` and no explicit directional key exists, resolves `animations["pet:walk"]` and automatically inverts `flipX` for `pet:walk_left` (or preserves `flipX` for `pet:walk_right`).
3. **Base-state prefix fallback:** For any `<state>:<substate>` key, strips `:<substate>` and resolves `animations[<state>]` (preserving the `unread_outcome` <-> `unread` alias).
4. **Mandatory `idle` fallback:** Falls back to `animations.idle`.
5. **Safe built-in default:** If the manifest is missing or out of bounds against the loaded sprite sheet dimensions, clamps cleanly to row 0, frame 0 without crashing Quickshell.
6. **Expressive procedural fallback avatar:** If the sprite sheet image fails to load or is absent, Tomigarchy renders a theme-tokenized procedural fallback character with periodic eye blinks during `idle`, closed horizontal slit eyes (`- -`) during `idle:sleep`, and state-transition squash/stretch springs.

## Sandboxed `sounds` specification

Avatar packs may optionally bundle lightweight audio cues mapped by state or `<state>:<substate>` key in `manifest.sounds`.

- **Opt-in & non-blocking:** Pack sounds are **disabled by default** and only play when the user enables `soundsEnabled` in Tomigarchy Settings. Audio playback is dispatched non-blockingly via `pw-play` (with `paplay` fallback) with a 5-second cooldown to prevent audio spam.
- **Allowed formats:** Only `.ogg` and `.wav` files (case-insensitive) are accepted. Other extensions (such as `.mp3`) fail manifest validation.
- **Size limit:** Every sound file must be a regular file **at most 512 KB (`524288` bytes)**.
- **Directory sandboxing:** All sound paths must be **relative paths inside the avatar pack directory**:
  - Absolute paths (`/tmp/a.wav`, `C:\a.wav`) are rejected.
  - Parent traversal (`../escape.ogg`, `sfx/../../etc/passwd.ogg`) is rejected.
  - URI schemes (`file://...`, `https://...`) are rejected.
  - Symlinks that resolve outside the pack directory are rejected.
- **Key lookup:** Top-level priority transitions look up exact `<state>:<substate>` first, then fall back to the base `<state>` key (supporting `unread_outcome` <-> `unread`). Sub-state choreography transitions only trigger exact `<state>:<substate>` sound keys.
