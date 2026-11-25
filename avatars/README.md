# Tomigarchy Avatar Packs

Custom avatar packs allow users and artists to replace the desktop/bar companion character with custom animations without modifying application code.

## Directory layout

- **Bundled starter avatar:** Shipped with Tomigarchy at `avatars/starter/` (and inside the Quickshell plugin at `plugin/avatars/starter/`).
- **User custom packs:** Stored under `$XDG_DATA_HOME/tomigarchy/avatars/<pack-id>/` (default `~/.local/share/tomigarchy/avatars/<pack-id>/`).
- **Active selection:** Selected in the companion tray or stored in `~/.config/tomigarchy/settings.json`.

An avatar pack folder contains:
- `avatar.json`: Manifest declaring metadata, frame dimensions, and animation rows.
- Sprite sheet: PNG or WebP image containing the animation frames organized by row.

## Manifest specification (`avatar.json`)

```json
{
  "$schema": "https://tomigarchy.dev/schemas/avatar-v1.json",
  "schemaVersion": 1,
  "id": "starter-sentinel",
  "name": "Tomigarchy Sentinel",
  "version": "1.0.0",
  "author": "Tomigarchy",
  "license": "CC0-1.0",
  "description": "Original pixel-art companion sentinel",
  "spriteSheet": "sprites.png",
  "frameWidth": 32,
  "frameHeight": 32,
  "fps": 8,
  "animations": {
    "idle": { "row": 0, "frameCount": 4, "fps": 4, "loop": true },
    "running": { "row": 1, "frameCount": 4, "fps": 8, "loop": true },
    "attention": { "row": 2, "frameCount": 4, "fps": 6, "loop": true },
    "unread": { "row": 3, "frameCount": 4, "fps": 6, "loop": true },
    "failed": { "row": 4, "frameCount": 4, "fps": 4, "loop": true },
    "stale": { "row": 5, "frameCount": 4, "fps": 2, "loop": true }
  }
}
```

### Supported animation states

| State | Role | Fallback behavior |
|---|---|---|
| `idle` | Base calm state when no priority watched subjects need attention | **Mandatory.** Base fallback for all other states. |
| `running` | A managed or observed thread currently executing a turn | Falls back to `idle`. |
| `attention` | Unresolved user approval, question, or intervention request | Falls back to `idle`. |
| `unread` | A thread turn completed with an unread outcome waiting for user review | Falls back to `idle`. |
| `failed` | Agent run or turn failed or encountered an error | Falls back to `idle`. |
| `stale` | Daemon disconnected, socket lost, or observation stream stale | Falls back to `idle`. |
| `completed` | Optional one-shot celebratory animation (`loop: false` by default) | Falls back to `idle`. |
| `dragging`, `dragging-left`, `dragging-right` | Optional detached drag poses | Falls back to `idle`. |
| `waving`, `jumping`, `sleeping` | Optional extended behavioral animations | Falls back to `idle`. |

Animations support unbounded row indices (`row >= 0`), `frameCount: 1..64`, `fps: 0.5..60`, optional multi-row wrapping (`rowSpan` / `columnsPerRow`), and per-pack `smooth: boolean` scaling (default `false` for crisp pixel art; `true` for smooth high-resolution packs).

### Validation & graceful fallback rules

1. **Missing optional animation row:** If any optional core or extended animation row is not declared or has invalid row/frame numbers, the loader falls back to the pack's `idle` animation. Quickshell will never crash.
2. **Missing or malformed asset:** If the sprite sheet file is missing, unreadable, or invalid image format, the loader falls back to the bundled starter avatar pack (`starter-sentinel`).
3. **Missing or malformed pack:** If a custom pack in `~/.local/share/tomigarchy/avatars/` has invalid JSON or an unreadable manifest, it is safely skipped during discovery and the active avatar falls back to the starter pack.
4. **Boundary safety:** In Quickshell, single-row and multi-row (`rowSpan` / `columnsPerRow`) animations are checked against the loaded sprite sheet dimensions. Out-of-bounds rows fall back cleanly to `idle` (or frame 0 of row 0).
