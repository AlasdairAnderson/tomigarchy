#!/usr/bin/env python3
"""
Generate the bundled Starter Tomigarchy sprite sheet and manifest.
Outputs a 256x1472 RGBA PNG (4 frames x 64px wide, 23 rows x 64px high) and matching
avatar.json manifest to both avatars/starter/ and plugin/avatars/starter/.

Based on the Tomigarchy repository mascot (assets/logo.png): retro sage-green CRT
chassis with diagonal antenna, side vents, stubby arms, and chunky dark feet.

License: CC0-1.0
"""
from dataclasses import dataclass
from pathlib import Path
from typing import Callable
import json
import struct
import sys
import zlib

FRAMES_PER_ROW = 4
FRAME_WIDTH = 64
FRAME_HEIGHT = 64

Color = tuple[int, int, int, int]

# Core mascot palette (matched directly to assets/logo.png)
C_OUTLINE: Color = (5, 7, 6, 255)             # #050706
C_BEZEL: Color = (11, 15, 12, 255)            # #0b0f0c
C_SCREEN_DARK: Color = (18, 24, 20, 255)      # #121814
C_SCREEN: Color = (27, 36, 29, 255)           # #1b241d
C_FOOT: Color = (27, 36, 29, 255)             # #1b241d
C_FOOT_HI: Color = (44, 58, 45, 255)          # #2c3a2d
C_VENT: Color = (45, 59, 36, 255)             # #2d3b24
C_SIDE_DARK: Color = (77, 104, 57, 255)       # #4d6839
C_SIDE_MID: Color = (103, 133, 73, 255)       # #678549
C_GREEN_GLOW: Color = (158, 206, 106, 255)    # #9ece6a
C_BODY_SHADE: Color = (180, 214, 140, 255)    # #b4d68c
C_BODY: Color = (218, 236, 198, 255)          # #daecc6
C_BODY_HI: Color = (238, 247, 228, 255)       # #eef7e4

C_WHITE: Color = (255, 255, 255, 255)
C_SHADOW: Color = (5, 7, 6, 60)
C_DUST: Color = (218, 236, 198, 200)

# State-specific CRT screen, antenna tip, and prop accents
C_IDLE_EYE: Color = C_GREEN_GLOW
C_RUN_EYE: Color = (245, 158, 11, 255)        # Amber 500
C_RUN_PULSE: Color = (251, 191, 36, 255)      # Amber 400
C_ATTN_EYE: Color = (244, 63, 94, 255)        # Rose 500
C_ATTN_EXCL: Color = (239, 68, 68, 255)       # Red 500
C_UNREAD_EYE: Color = (16, 185, 129, 255)     # Emerald 500
C_UNREAD_STAR: Color = (52, 211, 153, 255)    # Emerald 400
C_GOLD: Color = (250, 204, 21, 255)           # Yellow 400
C_VIOLET: Color = (167, 139, 250, 255)        # Violet 400
C_FAIL_EYE: Color = (225, 29, 72, 255)        # Rose 600
C_STALE_EYE: Color = (100, 116, 139, 255)     # Slate 500
C_STALE_ZZZ: Color = (148, 163, 184, 255)     # Slate 400
C_BOOK_COVER: Color = (77, 104, 57, 255)      # Olive cover
C_BOOK_PAGE: Color = (238, 247, 228, 255)     # Cream pages
C_GLASS: Color = (218, 236, 198, 190)         # Soft translucent glass


class SpriteCanvas:
    """RGBA pixel canvas with Starter Tomigarchy drawing primitives (64x64 cells)."""

    def __init__(self, width: int, height: int) -> None:
        self.width = width
        self.height = height
        self.grid: list[list[Color]] = [
            [(0, 0, 0, 0) for _ in range(width)] for _ in range(height)
        ]

    def pixel(self, gx: int, gy: int, color: Color) -> None:
        if 0 <= gx < self.width and 0 <= gy < self.height:
            self.grid[gy][gx] = color

    def rect(self, gx: int, gy: int, w: int, h: int, color: Color) -> None:
        for y in range(gy, gy + h):
            for x in range(gx, gx + w):
                self.pixel(x, y, color)

    def rounded_rect(self, gx: int, gy: int, w: int, h: int, color: Color, corner: int = 2) -> None:
        if w <= 0 or h <= 0:
            return
        self.rect(gx + corner, gy, max(0, w - corner * 2), h, color)
        self.rect(gx, gy + corner, w, max(0, h - corner * 2), color)
        if corner >= 2:
            self.rect(gx + 1, gy + 1, max(0, w - 2), max(0, h - 2), color)

    def z_glyph(self, ox: int, cy: int, zx: int, zy: int, color: Color) -> None:
        # 5x6 crisp pixel Z
        self.rect(ox + zx, cy + zy, 5, 1, color)
        self.rect(ox + zx + 3, cy + zy + 1, 2, 1, color)
        self.rect(ox + zx + 2, cy + zy + 2, 2, 1, color)
        self.rect(ox + zx + 1, cy + zy + 3, 2, 1, color)
        self.rect(ox + zx, cy + zy + 4, 5, 1, color)

    def star(self, ox: int, cy: int, sx: int, sy: int, color: Color) -> None:
        self.rect(ox + sx, cy + sy, 2, 2, C_WHITE)
        self.rect(ox + sx - 2, cy + sy, 2, 2, color)
        self.rect(ox + sx + 2, cy + sy, 2, 2, color)
        self.rect(ox + sx, cy + sy - 2, 2, 2, color)
        self.rect(ox + sx, cy + sy + 2, 2, 2, color)

    def exclamation(self, ox: int, cy: int, ex: int, ey: int, color: Color) -> None:
        self.rect(ox + ex - 1, cy + ey - 1, 6, 10, C_OUTLINE)
        self.rect(ox + ex, cy + ey, 4, 8, color)
        self.rect(ox + ex, cy + ey, 2, 4, C_WHITE)
        self.rect(ox + ex - 1, cy + ey + 10, 6, 5, C_OUTLINE)
        self.rect(ox + ex, cy + ey + 11, 4, 3, color)

    # --- CRT Screen Expressions (screen inner area: x=19..38, y=26..40) ---

    def screen_glint(self, ox: int, cy: int, color: Color = C_GREEN_GLOW) -> None:
        self.pixel(ox + 21, cy + 27, color)
        self.pixel(ox + 20, cy + 28, color)

    def eyes_open(self, ox: int, cy: int, color: Color, dx: int = 0, dy: int = 0) -> None:
        for ex in (22 + dx, 32 + dx):
            self.rect(ox + ex, cy + 30 + dy, 4, 6, color)
            self.pixel(ox + ex, cy + 30 + dy, C_SCREEN)
            self.pixel(ox + ex + 3, cy + 30 + dy, C_SCREEN)
            self.pixel(ox + ex, cy + 35 + dy, C_SCREEN)
            self.pixel(ox + ex + 3, cy + 35 + dy, C_SCREEN)
            self.rect(ox + ex + 1, cy + 30 + dy, 2, 1, color)
            self.rect(ox + ex + 1, cy + 31 + dy, 1, 1, C_BODY_HI)

    def eyes_wide(self, ox: int, cy: int, color: Color, dx: int = 0, dy: int = 0) -> None:
        for ex in (22 + dx, 32 + dx):
            self.rect(ox + ex, cy + 29 + dy, 4, 7, color)
            self.rect(ox + ex + 1, cy + 30 + dy, 2, 2, C_WHITE)

    def eyes_half(self, ox: int, cy: int, color: Color, dx: int = 0, dy: int = 0) -> None:
        for ex in (22 + dx, 32 + dx):
            self.rect(ox + ex, cy + 32 + dy, 4, 3, color)
            self.pixel(ox + ex + 1, cy + 32 + dy, C_BODY_HI)

    def eyes_slit(self, ox: int, cy: int, color: Color, dy: int = 0) -> None:
        self.rect(ox + 22, cy + 33 + dy, 4, 2, color)
        self.rect(ox + 32, cy + 33 + dy, 4, 2, color)

    def eyes_happy(self, ox: int, cy: int, color: Color, dy: int = 0) -> None:
        for ex in (22, 32):
            self.rect(ox + ex, cy + 32 + dy, 1, 2, color)
            self.rect(ox + ex + 1, cy + 30 + dy, 2, 2, color)
            self.rect(ox + ex + 3, cy + 32 + dy, 1, 2, color)

    def eyes_x(self, ox: int, cy: int, color: Color) -> None:
        for ex in (22, 32):
            self.rect(ox + ex, cy + 30, 2, 2, color)
            self.rect(ox + ex + 3, cy + 30, 2, 2, color)
            self.rect(ox + ex + 1, cy + 32, 3, 2, color)
            self.rect(ox + ex, cy + 34, 2, 2, color)
            self.rect(ox + ex + 3, cy + 34, 2, 2, color)

    def mouth_smile(self, ox: int, cy: int, color: Color, dy: int = 0) -> None:
        self.pixel(ox + 26, cy + 37 + dy, color)
        self.rect(ox + 27, cy + 38 + dy, 4, 1, color)
        self.pixel(ox + 31, cy + 37 + dy, color)

    def mouth_big_grin(self, ox: int, cy: int, color: Color, dy: int = 0) -> None:
        self.rect(ox + 25, cy + 36 + dy, 2, 2, color)
        self.rect(ox + 27, cy + 37 + dy, 4, 2, color)
        self.rect(ox + 31, cy + 36 + dy, 2, 2, color)

    def mouth_o(self, ox: int, cy: int, color: Color, dy: int = 0) -> None:
        self.rect(ox + 27, cy + 37 + dy, 4, 3, color)
        self.rect(ox + 28, cy + 38 + dy, 2, 1, C_SCREEN)

    def mouth_flat(self, ox: int, cy: int, color: Color, dy: int = 0) -> None:
        self.rect(ox + 27, cy + 38 + dy, 4, 1, color)

    def mouth_frown(self, ox: int, cy: int, color: Color, dy: int = 0) -> None:
        self.pixel(ox + 26, cy + 39 + dy, color)
        self.rect(ox + 27, cy + 38 + dy, 4, 1, color)
        self.pixel(ox + 31, cy + 39 + dy, color)

    # --- Limbs & Chassis ---

    def draw_feet(
        self,
        ox: int,
        cy: int,
        body_bottom: int,
        mode: str = "stand",
        frame: int = 0,
    ) -> None:
        if mode == "tuck":
            # Slightly tucked resting feet
            for fx in (21, 35):
                self.rounded_rect(ox + fx, cy + body_bottom - 1, 7, 5, C_OUTLINE, corner=2)
                self.rect(ox + fx + 2, cy + body_bottom, 3, 2, C_FOOT)
            return

        if mode == "dangle":
            sway = (-2, 0, 2, 0)[frame]
            for fx in (20 + sway, 35 + sway):
                self.rounded_rect(ox + fx, cy + body_bottom - 1, 7, 8, C_OUTLINE, corner=2)
                self.rect(ox + fx + 2, cy + body_bottom, 3, 5, C_FOOT)
                self.rect(ox + fx + 2, cy + body_bottom + 1, 1, 3, C_FOOT_HI)
            return

        if mode == "walk":
            # 4-frame stride cycle facing right
            l_dx, l_dy, r_dx, r_dy = (
                (-3, 0, 2, -2),
                (-1, -1, 0, 0),
                (2, -2, -3, 0),
                (0, 0, -1, -1),
            )[frame]
            for fx, fy in ((20 + l_dx, body_bottom - 1 + l_dy), (35 + r_dx, body_bottom - 1 + r_dy)):
                self.rounded_rect(ox + fx, cy + fy, 8, 7, C_OUTLINE, corner=2)
                self.rect(ox + fx + 2, cy + fy + 1, 4, 4, C_FOOT)
                self.rect(ox + fx + 2, cy + fy + 1, 2, 2, C_FOOT_HI)
            return

        # Default "stand" or "jump"
        foot_h = 7 if mode == "stand" else 6
        for fx in (20, 35):
            self.rounded_rect(ox + fx, cy + body_bottom - 1, 8, foot_h, C_OUTLINE, corner=2)
            self.rect(ox + fx + 2, cy + body_bottom, 4, foot_h - 3, C_FOOT)
            self.rect(ox + fx + 2, cy + body_bottom, 2, max(1, foot_h - 4), C_FOOT_HI)

    def draw_left_arm(self, ox: int, cy: int, pose: str = "rest", x_pad: int = 0) -> None:
        lx = ox + 9 - x_pad
        if pose == "up":
            self.rounded_rect(lx - 1, cy + 24, 7, 13, C_OUTLINE, corner=2)
            self.rect(lx + 1, cy + 26, 3, 9, C_BODY)
            self.rect(lx + 1, cy + 26, 2, 3, C_BODY_HI)
            self.rect(lx + 1, cy + 29, 3, 2, C_SCREEN)
        elif pose == "swing_fwd":
            self.rounded_rect(lx + 1, cy + 37, 7, 12, C_OUTLINE, corner=2)
            self.rect(lx + 3, cy + 39, 3, 8, C_BODY)
            self.rect(lx + 3, cy + 44, 3, 2, C_SCREEN)
        elif pose == "swing_back":
            self.rounded_rect(lx - 2, cy + 36, 7, 12, C_OUTLINE, corner=2)
            self.rect(lx, cy + 38, 3, 8, C_BODY_SHADE)
            self.rect(lx, cy + 43, 3, 2, C_SCREEN)
        else:  # "rest"
            self.rounded_rect(lx, cy + 36, 7, 12, C_OUTLINE, corner=2)
            self.rect(lx + 2, cy + 38, 3, 8, C_BODY)
            self.rect(lx + 2, cy + 38, 1, 5, C_BODY_HI)
            self.rect(lx + 2, cy + 43, 3, 2, C_SCREEN)

    def draw_right_arm(self, ox: int, cy: int, pose: str = "rest", x_pad: int = 0) -> None:
        rx = ox + 46 + x_pad
        if pose == "up":
            self.rounded_rect(rx, cy + 23, 8, 14, C_OUTLINE, corner=2)
            self.rect(rx + 2, cy + 25, 4, 10, C_BODY)
            self.rect(rx + 2, cy + 25, 2, 4, C_BODY_HI)
            self.rect(rx + 2, cy + 29, 4, 2, C_SCREEN)
        elif pose == "wave_mid":
            self.rounded_rect(rx + 2, cy + 27, 9, 10, C_OUTLINE, corner=2)
            self.rect(rx + 4, cy + 29, 5, 6, C_BODY)
            self.rect(rx + 4, cy + 29, 2, 3, C_BODY_HI)
            self.rect(rx + 6, cy + 29, 2, 6, C_SCREEN)
        elif pose == "wave_high":
            self.rounded_rect(rx + 4, cy + 20, 9, 12, C_OUTLINE, corner=2)
            self.rect(rx + 6, cy + 22, 5, 8, C_BODY)
            self.rect(rx + 6, cy + 22, 2, 4, C_BODY_HI)
            self.rect(rx + 6, cy + 25, 5, 2, C_SCREEN)
        elif pose == "tap":
            self.rounded_rect(rx + 3, cy + 34, 10, 8, C_OUTLINE, corner=2)
            self.rect(rx + 5, cy + 36, 6, 4, C_BODY)
            self.rect(rx + 8, cy + 36, 2, 4, C_SCREEN)
        elif pose == "chin":
            self.rounded_rect(rx - 2, cy + 33, 8, 12, C_OUTLINE, corner=2)
            self.rect(rx, cy + 35, 4, 8, C_BODY)
            self.rect(rx, cy + 37, 4, 2, C_SCREEN)
        elif pose == "swing_fwd":
            self.rounded_rect(rx + 2, cy + 36, 8, 12, C_OUTLINE, corner=2)
            self.rect(rx + 4, cy + 38, 4, 8, C_BODY)
            self.rect(rx + 4, cy + 43, 4, 2, C_SCREEN)
        elif pose == "swing_back":
            self.rounded_rect(rx - 2, cy + 37, 8, 12, C_OUTLINE, corner=2)
            self.rect(rx, cy + 39, 4, 8, C_BODY_SHADE)
            self.rect(rx, cy + 44, 4, 2, C_SCREEN)
        else:  # "rest"
            self.rounded_rect(rx, cy + 35, 8, 13, C_OUTLINE, corner=2)
            self.rect(rx + 2, cy + 37, 4, 9, C_BODY)
            self.rect(rx + 2, cy + 37, 2, 5, C_BODY_HI)
            self.rect(rx + 2, cy + 43, 4, 2, C_SCREEN)

    def body(
        self,
        ox: int,
        oy: int,
        bob: int = 0,
        antenna_color: Color = C_GREEN_GLOW,
        antenna_dx: int = 0,
        squash: int = 0,
        stretch: int = 0,
        show_shadow: bool = True,
        left_arm: str = "rest",
        right_arm: str = "rest",
        feet_mode: str = "stand",
        frame: int = 0,
        glint_color: Color = C_GREEN_GLOW,
    ) -> int:
        cy = oy + bob
        x_pad = squash * 2 - stretch * 2
        y_top = 18 + squash * 2 - stretch * 2
        y_h = 32 - squash * 4 + stretch * 4
        body_bottom = y_top + y_h

        # Ground shadow
        if show_shadow:
            shadow_w = 34 if squash > 0 else (28 if bob >= 0 else 22)
            shadow_x = ox + 32 - shadow_w // 2
            self.rect(shadow_x, oy + 58, shadow_w, 2, C_SHADOW)

        # Left arm (behind left edge of CRT body)
        self.draw_left_arm(ox, cy, pose=left_arm, x_pad=x_pad)

        # Feet (under CRT body)
        self.draw_feet(ox, cy, body_bottom, mode=feet_mode, frame=frame)

        # Diagonal antenna on top-right (signature silhouette from logo.png)
        base_x = ox + 38 + antenna_dx
        base_y = cy + y_top
        # Antenna mount collar
        self.rect(base_x - 2, base_y - 3, 8, 4, C_OUTLINE)
        self.rect(base_x, base_y - 2, 4, 2, C_SIDE_MID)
        self.rect(base_x + 1, base_y - 2, 2, 1, C_BODY_SHADE)
        # Diagonal stalk stepping up-right
        for step in range(1, 7):
            sx = base_x + 1 + step
            sy = base_y - 2 - step
            self.rect(sx - 1, sy - 1, 4, 4, C_OUTLINE)
        for step in range(1, 7):
            sx = base_x + 1 + step
            sy = base_y - 2 - step
            self.rect(sx, sy, 2, 2, C_BODY_SHADE if step % 2 == 0 else C_SIDE_MID)
        # Glowing round antenna bulb
        bx = base_x + 6
        by = base_y - 12
        self.rounded_rect(bx, by, 8, 8, C_OUTLINE, corner=2)
        self.rect(bx + 2, by + 2, 4, 4, antenna_color)
        self.rect(bx + 2, by + 2, 2, 2, C_WHITE)

        # Main CRT chassis (2px chunky outline, 3/4 perspective bevel)
        bx0 = ox + 13 - x_pad
        bw = 38 + x_pad * 2
        self.rounded_rect(bx0, cy + y_top, bw, y_h, C_OUTLINE, corner=3)

        # Inner front + side fill
        ix0 = bx0 + 2
        iw = bw - 4
        iy0 = cy + y_top + 2
        ih = y_h - 4
        side_w = 8
        front_w = max(16, iw - side_w)

        # Front panel base
        self.rounded_rect(ix0, iy0, front_w, ih, C_BODY, corner=2)
        # Top & left specular highlight rim
        self.rect(ix0 + 2, iy0, front_w - 4, 2, C_BODY_HI)
        self.rect(ix0, iy0 + 2, 2, ih - 4, C_BODY_HI)
        # Front lower/right shading
        self.rect(ix0 + 2, iy0 + ih - 2, front_w - 2, 2, C_BODY_SHADE)
        self.rect(ix0 + front_w - 2, iy0 + 2, 2, ih - 2, C_BODY_SHADE)

        # Top olive accent trim
        trim_x = ix0 + 6
        trim_w = max(8, front_w - 12)
        self.rect(trim_x, iy0, trim_w, 2, C_SIDE_MID)
        self.rect(trim_x + 1, iy0 + 2, trim_w - 2, 1, C_SIDE_DARK)

        # Bottom olive accent trim + recessed power button
        self.rect(trim_x, iy0 + ih - 3, trim_w, 3, C_SIDE_MID)
        self.rect(trim_x, iy0 + ih - 1, trim_w, 1, C_SIDE_DARK)
        btn_x = ix0 + front_w - 5
        btn_y = iy0 + ih - 3
        self.rect(btn_x, btn_y, 3, 2, C_SIDE_DARK)
        self.pixel(btn_x, btn_y, C_SIDE_MID)

        # Right 3/4 bevel side panel
        sx0 = ix0 + front_w
        self.rect(sx0, iy0 + 1, side_w, ih - 2, C_SIDE_MID)
        self.rect(sx0, iy0, side_w - 1, 2, C_BODY_SHADE)
        self.rect(sx0 + 2, iy0 + 3, side_w - 2, ih - 4, C_SIDE_DARK)
        # Three horizontal side vents (signature detail from logo.png)
        for vy in (iy0 + 6, iy0 + 9, iy0 + 12):
            if vy + 1 < iy0 + ih - 4:
                self.rect(sx0 + 2, vy, side_w - 3, 2, C_VENT)

        # Dark CRT Screen bezel & screen surface
        scr_x = ox + 17
        scr_y = cy + 24 + squash
        scr_w = 24
        scr_h = max(14, 19 - squash * 2)
        self.rounded_rect(scr_x, scr_y, scr_w, scr_h, C_BEZEL, corner=3)
        self.rounded_rect(scr_x + 2, scr_y + 2, scr_w - 4, scr_h - 4, C_SCREEN, corner=2)
        self.screen_glint(ox, cy + squash, color=glint_color)

        # Right arm (drawn over the right bevel just like logo.png)
        self.draw_right_arm(ox, cy, pose=right_arm, x_pad=x_pad)

        return cy

    def running_body(
        self,
        ox: int,
        oy: int,
        frame: int,
        left_arm: str = "rest",
        right_arm: str = "rest",
    ) -> int:
        return self.body(
            ox,
            oy,
            bob=1 if frame in (1, 3) else 0,
            antenna_color=C_RUN_PULSE if frame % 2 == 1 else C_RUN_EYE,
            left_arm=left_arm,
            right_arm=right_arm,
            glint_color=C_RUN_PULSE,
        )


# --- 23 Canonical Animation State Renderers ---

def render_idle(c: SpriteCanvas, ox: int, oy: int, frame: int) -> None:
    cy = c.body(ox, oy, bob=0 if frame in (0, 2) else 1)
    if frame == 2:
        c.eyes_slit(ox, cy, C_IDLE_EYE)
    else:
        c.eyes_open(ox, cy, C_IDLE_EYE)
    c.mouth_smile(ox, cy, C_IDLE_EYE)


def render_idle_blink(c: SpriteCanvas, ox: int, oy: int, frame: int) -> None:
    cy = c.body(ox, oy)
    if frame == 0:
        c.eyes_open(ox, cy, C_IDLE_EYE)
    elif frame in (1, 3):
        c.eyes_half(ox, cy, C_IDLE_EYE)
    else:
        c.eyes_slit(ox, cy, C_IDLE_EYE)
    c.mouth_smile(ox, cy, C_IDLE_EYE)


def render_idle_fidget(c: SpriteCanvas, ox: int, oy: int, frame: int) -> None:
    dx = (-2, 0, 2, 0)[frame]
    dy = (0, -1, 0, 0)[frame]
    cy = c.body(
        ox,
        oy,
        bob=0 if frame in (0, 2) else -1,
        antenna_dx=(-1, 0, 1, 0)[frame],
    )
    c.eyes_open(ox, cy, C_IDLE_EYE, dx=dx, dy=dy)
    c.mouth_smile(ox, cy, C_IDLE_EYE)


def render_idle_read(c: SpriteCanvas, ox: int, oy: int, frame: int) -> None:
    cy = c.body(ox, oy, bob=1, left_arm="swing_fwd", right_arm="swing_fwd")
    c.eyes_half(ox, cy, C_IDLE_EYE, dx=(-2, 0, 2, 0)[frame], dy=1)
    c.mouth_flat(ox, cy, C_IDLE_EYE)
    # Open pixel book held in front of lower torso
    c.rounded_rect(ox + 16, cy + 41, 26, 12, C_OUTLINE, corner=2)
    c.rect(ox + 18, cy + 43, 10, 8, C_BOOK_PAGE)
    c.rect(ox + 30, cy + 43, 10, 8, C_BOOK_PAGE)
    c.rect(ox + 28, cy + 43, 2, 8, C_BOOK_COVER)
    # Animated text lines on pages
    c.rect(ox + 20, cy + 45 + (frame % 2) * 2, 6, 1, C_SIDE_MID)
    c.rect(ox + 32, cy + 45 + ((frame + 1) % 2) * 2, 6, 1, C_SIDE_MID)


def render_idle_sleep(c: SpriteCanvas, ox: int, oy: int, frame: int) -> None:
    cy = c.body(
        ox,
        oy,
        bob=2 if frame in (0, 1) else 3,
        antenna_color=C_STALE_EYE,
        feet_mode="tuck",
        glint_color=C_SIDE_MID,
    )
    c.eyes_slit(ox, cy, C_IDLE_EYE)
    c.mouth_flat(ox, cy, C_IDLE_EYE)
    zx, zy = ((49, 14), (51, 10), (53, 6), (55, 2))[frame]
    c.z_glyph(ox, cy, zx, zy, C_BODY_HI)


def render_idle_wake(c: SpriteCanvas, ox: int, oy: int, frame: int) -> None:
    cy = c.body(
        ox,
        oy,
        bob=(2, 1, -2, 0)[frame],
        stretch=1 if frame == 2 else 0,
        antenna_color=C_IDLE_EYE if frame >= 2 else C_SIDE_MID,
        left_arm="up" if frame == 2 else "rest",
        right_arm="up" if frame == 2 else "rest",
    )
    if frame == 0:
        c.eyes_slit(ox, cy, C_IDLE_EYE)
        c.mouth_flat(ox, cy, C_IDLE_EYE)
    elif frame == 1:
        c.eyes_half(ox, cy, C_IDLE_EYE)
        c.mouth_o(ox, cy, C_IDLE_EYE)
    else:
        c.eyes_open(ox, cy, C_IDLE_EYE)
        c.mouth_smile(ox, cy, C_IDLE_EYE)
        if frame == 2:
            c.star(ox, cy, 10, 12, C_BODY_HI)


def render_running(c: SpriteCanvas, ox: int, oy: int, frame: int) -> None:
    cy = c.running_body(ox, oy, frame)
    # Amber scanning bar across CRT screen
    c.rect(ox + 21, cy + 31, 16, 4, C_SCREEN_DARK)
    scan_x = ox + 22 + frame * 3
    c.rect(scan_x, cy + 31, 4, 4, C_RUN_EYE)
    c.rect(scan_x + 1, cy + 31, 2, 2, C_RUN_PULSE)
    c.mouth_flat(ox, cy, C_RUN_EYE)
    # Active energy pips under feet
    if frame % 2 == 0:
        c.rect(ox + 27, cy + 54, 4, 2, C_RUN_PULSE)
    else:
        c.rect(ox + 26, cy + 54, 6, 3, C_RUN_EYE)
        c.rect(ox + 28, cy + 54, 2, 2, C_WHITE)


def render_running_typing(c: SpriteCanvas, ox: int, oy: int, frame: int) -> None:
    cy = c.running_body(
        ox,
        oy,
        frame,
        left_arm="swing_fwd" if frame % 2 == 0 else "rest",
        right_arm="rest" if frame % 2 == 0 else "swing_fwd",
    )
    c.eyes_half(ox, cy, C_RUN_EYE, dy=1)
    c.mouth_flat(ox, cy, C_RUN_EYE)
    # Pixel keyboard in front of lower torso
    c.rounded_rect(ox + 14, cy + 44, 30, 8, C_OUTLINE, corner=2)
    c.rect(ox + 16, cy + 46, 26, 4, C_SCREEN)
    kx = ox + 17 + (0, 6, 12, 18)[frame]
    c.rect(kx, cy + 46, 5, 4, C_RUN_PULSE)
    c.rect(kx + 1, cy + 46, 2, 2, C_WHITE)


def render_running_searching(c: SpriteCanvas, ox: int, oy: int, frame: int) -> None:
    cy = c.running_body(ox, oy, frame, right_arm="chin")
    scan_x = (22, 26, 30, 26)[frame]
    c.rect(ox + 21, cy + 31, 16, 4, C_SCREEN_DARK)
    c.rect(ox + scan_x, cy + 31, 5, 4, C_RUN_PULSE)
    c.rect(ox + scan_x + 1, cy + 31, 2, 2, C_WHITE)
    c.mouth_o(ox, cy, C_RUN_EYE)
    # Magnifying glass held on the right
    lx = ox + 48 + (0, 2, 2, 0)[frame]
    ly = cy + 24 + (0, -2, 2, 0)[frame]
    c.rounded_rect(lx, ly, 10, 10, C_OUTLINE, corner=2)
    c.rect(lx + 2, ly + 2, 6, 6, C_RUN_PULSE)
    c.rect(lx + 3, ly + 3, 2, 2, C_WHITE)
    c.rect(lx + 7, ly + 9, 3, 3, C_OUTLINE)
    c.rect(lx + 9, ly + 11, 3, 3, C_OUTLINE)


def render_running_pondering(c: SpriteCanvas, ox: int, oy: int, frame: int) -> None:
    cy = c.running_body(ox, oy, frame, right_arm="chin")
    c.eyes_open(ox, cy, C_RUN_EYE, dx=2, dy=-1)
    c.mouth_flat(ox, cy, C_RUN_EYE)
    # Thought dots rising at top-right
    dot_count = (frame % 3) + 1
    for d in range(dot_count):
        dx = ox + 49 + d * 4
        dy = cy + 12 - (d % 2) * 2
        c.rect(dx - 1, dy - 1, 4, 4, C_OUTLINE)
        c.rect(dx, dy, 2, 2, C_RUN_PULSE if d == dot_count - 1 else C_WHITE)


def render_attention(c: SpriteCanvas, ox: int, oy: int, frame: int) -> None:
    cy = c.body(
        ox,
        oy,
        bob=-2 if frame in (1, 3) else 0,
        antenna_color=C_ATTN_EXCL if frame % 2 == 0 else C_WHITE,
        glint_color=C_ATTN_EYE,
    )
    c.eyes_wide(ox, cy, C_ATTN_EYE)
    c.mouth_o(ox, cy, C_ATTN_EYE)
    if frame in (1, 2, 3):
        c.exclamation(ox, cy, 54, 8, C_ATTN_EXCL)


def render_attention_wave(c: SpriteCanvas, ox: int, oy: int, frame: int) -> None:
    arm_pose = ("wave_mid", "wave_high", "wave_mid", "wave_high")[frame]
    cy = c.body(
        ox,
        oy,
        bob=-2 if frame in (1, 3) else 0,
        antenna_dx=(-1, 1, -1, 1)[frame],
        antenna_color=C_ATTN_EXCL if frame % 2 == 0 else C_WHITE,
        right_arm=arm_pose,
        glint_color=C_ATTN_EYE,
    )
    c.eyes_wide(ox, cy, C_ATTN_EYE)
    c.mouth_o(ox, cy, C_ATTN_EYE)
    c.exclamation(ox, cy, 54, 4, C_ATTN_EXCL)


def render_attention_bounce(c: SpriteCanvas, ox: int, oy: int, frame: int) -> None:
    cy = c.body(
        ox,
        oy,
        bob=(2, -5, -3, 0)[frame],
        squash=1 if frame == 0 else 0,
        stretch=1 if frame == 1 else 0,
        antenna_color=C_ATTN_EXCL if frame % 2 == 0 else C_WHITE,
        left_arm="up" if frame in (1, 2) else "rest",
        right_arm="up" if frame in (1, 2) else "rest",
        feet_mode="jump" if frame in (1, 2) else "stand",
        glint_color=C_ATTN_EYE,
    )
    c.eyes_wide(ox, cy, C_ATTN_EYE)
    c.mouth_o(ox, cy, C_ATTN_EYE)
    c.exclamation(ox, cy, 54, 5, C_ATTN_EXCL)
    if frame == 0:
        c.rect(ox + 10, oy + 55, 5, 2, C_DUST)
        c.rect(ox + 49, oy + 55, 5, 2, C_DUST)


def render_attention_tap_glass(c: SpriteCanvas, ox: int, oy: int, frame: int) -> None:
    cy = c.body(
        ox,
        oy,
        bob=0 if frame in (0, 2) else -1,
        antenna_color=C_ATTN_EXCL if frame in (1, 3) else C_ATTN_EYE,
        right_arm="tap" if frame in (1, 3) else "wave_mid",
        glint_color=C_ATTN_EYE,
    )
    c.eyes_wide(ox, cy, C_ATTN_EYE, dx=2)
    c.mouth_o(ox, cy, C_ATTN_EYE)
    # Translucent glass pane on the right
    c.rect(ox + 58, oy + 12, 2, 40, C_GLASS)
    if frame in (1, 3):
        c.rect(ox + 60, cy + 33, 2, 2, C_ATTN_EXCL)
        c.rect(ox + 61, cy + 37, 2, 2, C_WHITE)
        c.rect(ox + 60, cy + 41, 2, 2, C_ATTN_EXCL)


def render_unread_outcome(c: SpriteCanvas, ox: int, oy: int, frame: int) -> None:
    cy = c.body(
        ox,
        oy,
        bob=0 if frame in (0, 1) else -2,
        antenna_color=C_UNREAD_STAR,
        glint_color=C_UNREAD_STAR,
    )
    c.eyes_happy(ox, cy, C_UNREAD_EYE)
    c.mouth_big_grin(ox, cy, C_UNREAD_EYE)
    sx, sy = ((53, 14), (55, 10), (53, 8), (51, 12))[frame]
    c.star(ox, cy, sx, sy, C_UNREAD_STAR)


def render_unread_outcome_celebrate(c: SpriteCanvas, ox: int, oy: int, frame: int) -> None:
    cy = c.body(
        ox,
        oy,
        bob=(0, -5, -3, 0)[frame],
        stretch=1 if frame == 1 else 0,
        antenna_color=C_GOLD if frame % 2 == 1 else C_UNREAD_STAR,
        left_arm="up",
        right_arm="up",
        feet_mode="jump" if frame in (1, 2) else "stand",
        glint_color=C_GOLD,
    )
    c.eyes_happy(ox, cy, C_UNREAD_EYE)
    c.mouth_big_grin(ox, cy, C_UNREAD_EYE)
    confetti = (
        ((8, 14, C_GOLD), (54, 12, C_UNREAD_STAR)),
        ((6, 12, C_UNREAD_STAR), (56, 12, C_GOLD), (28, 9, C_VIOLET)),
        ((8, 18, C_VIOLET), (55, 18, C_UNREAD_STAR), (18, 9, C_GOLD)),
        ((10, 22, C_GOLD), (52, 22, C_VIOLET)),
    )
    for sx, sy, col in confetti[frame]:
        c.star(ox, cy, sx, sy, col)


def render_failed(c: SpriteCanvas, ox: int, oy: int, frame: int) -> None:
    cy = c.body(
        ox,
        oy,
        antenna_color=C_FAIL_EYE if frame % 2 == 0 else C_SIDE_DARK,
        glint_color=C_FAIL_EYE,
    )
    c.eyes_x(ox, cy, C_FAIL_EYE)
    c.mouth_frown(ox, cy, C_FAIL_EYE)
    if frame in (1, 3):
        c.rect(ox + 8, cy + 24, 3, 3, C_FAIL_EYE)
        c.rect(ox + 6, cy + 22, 2, 2, C_WHITE)


def render_failed_dizzy(c: SpriteCanvas, ox: int, oy: int, frame: int) -> None:
    cy = c.body(
        ox,
        oy,
        bob=(0, 2, 0, -1)[frame],
        antenna_dx=(-2, 0, 2, 0)[frame],
        antenna_color=C_FAIL_EYE if frame % 2 == 0 else C_GOLD,
        glint_color=C_FAIL_EYE,
    )
    if frame % 2 == 0:
        c.eyes_x(ox, cy, C_FAIL_EYE)
    else:
        c.rect(ox + 22, cy + 30, 4, 4, C_FAIL_EYE)
        c.rect(ox + 32, cy + 32, 4, 4, C_FAIL_EYE)
        c.rect(ox + 24, cy + 32, 2, 2, C_WHITE)
        c.rect(ox + 32, cy + 32, 2, 2, C_WHITE)
    c.mouth_frown(ox, cy, C_FAIL_EYE)
    orbit = ((12, 8), (28, 4), (44, 8), (28, 12))
    sx, sy = orbit[frame]
    sx2, sy2 = orbit[(frame + 2) % 4]
    c.rect(ox + sx, cy + sy, 4, 4, C_GOLD)
    c.rect(ox + sx2, cy + sy2, 4, 4, C_FAIL_EYE)


def render_stale(c: SpriteCanvas, ox: int, oy: int, frame: int) -> None:
    cy = c.body(
        ox,
        oy,
        bob=1,
        antenna_color=C_STALE_EYE,
        glint_color=C_STALE_EYE,
    )
    c.eyes_slit(ox, cy, C_STALE_EYE)
    c.mouth_flat(ox, cy, C_STALE_EYE)
    zx, zy = ((49, 14), (51, 10), (53, 6), (55, 2))[frame]
    c.z_glyph(ox, cy, zx, zy, C_STALE_ZZZ)


def render_pet_drag(c: SpriteCanvas, ox: int, oy: int, frame: int) -> None:
    cy = c.body(
        ox,
        oy,
        bob=-3 if frame % 2 == 0 else -2,
        antenna_dx=(-2, 0, 2, 0)[frame],
        show_shadow=False,
        left_arm="swing_back",
        right_arm="wave_mid",
        feet_mode="dangle",
        frame=frame,
    )
    c.eyes_open(ox, cy, C_IDLE_EYE)
    c.mouth_o(ox, cy, C_IDLE_EYE)


def render_pet_fall(c: SpriteCanvas, ox: int, oy: int, frame: int) -> None:
    cy = c.body(
        ox,
        oy,
        bob=-2 if frame % 2 == 0 else 0,
        stretch=1,
        antenna_color=C_IDLE_EYE,
        show_shadow=False,
        left_arm="up",
        right_arm="up",
        feet_mode="dangle",
        frame=frame,
    )
    c.eyes_open(ox, cy, C_IDLE_EYE, dy=2)
    c.mouth_o(ox, cy, C_IDLE_EYE)
    # Crisp vertical wind speed lines
    wind_y = (6, 14, 22, 10)[frame]
    c.rect(ox + 4, oy + wind_y, 2, 10, C_BODY_HI)
    c.rect(ox + 58, oy + ((wind_y + 12) % 32) + 6, 2, 10, C_BODY_HI)
    c.rect(ox + 2, oy + ((wind_y + 20) % 36) + 4, 2, 6, C_WHITE)


def render_pet_land(c: SpriteCanvas, ox: int, oy: int, frame: int) -> None:
    cy = c.body(
        ox,
        oy,
        bob=(3, 3, -2, 0)[frame],
        squash=1 if frame in (0, 1) else 0,
        stretch=1 if frame == 2 else 0,
        feet_mode="tuck" if frame in (0, 1) else "stand",
    )
    if frame in (0, 1):
        c.eyes_slit(ox, cy, C_IDLE_EYE)
        c.mouth_flat(ox, cy, C_IDLE_EYE)
        spread = frame * 4
        c.rect(ox + 8 - spread, oy + 54, 6, 3, C_DUST)
        c.rect(ox + 50 + spread, oy + 54, 6, 3, C_DUST)
    else:
        c.eyes_open(ox, cy, C_IDLE_EYE)
        c.mouth_smile(ox, cy, C_IDLE_EYE)


def render_pet_walk(c: SpriteCanvas, ox: int, oy: int, frame: int) -> None:
    left_pose = ("swing_fwd", "rest", "swing_back", "rest")[frame]
    right_pose = ("swing_back", "rest", "swing_fwd", "rest")[frame]
    cy = c.body(
        ox,
        oy,
        bob=0 if frame in (0, 2) else -2,
        left_arm=left_pose,
        right_arm=right_pose,
        feet_mode="walk",
        frame=frame,
    )
    c.eyes_open(ox, cy, C_IDLE_EYE, dx=2)
    c.mouth_smile(ox, cy, C_IDLE_EYE)


StateRenderer = Callable[[SpriteCanvas, int, int, int], None]


@dataclass(frozen=True)
class StateSpec:
    key: str
    props: dict
    renderer: StateRenderer
    aliases: tuple[str, ...] = ()


# Single source of truth for row order, manifest timing/chaining metadata, aliases, and renderer.
STATE_SPECS: list[StateSpec] = [
    StateSpec("idle", {"fps": 3, "loop": True, "loopDelayMs": 1800}, render_idle),
    StateSpec("running", {"fps": 6, "loop": True}, render_running),
    StateSpec("attention", {"fps": 5, "loop": True}, render_attention),
    StateSpec("unread_outcome", {"fps": 4, "loop": True}, render_unread_outcome, aliases=("unread",)),
    StateSpec("failed", {"fps": 3, "loop": True}, render_failed),
    StateSpec("stale", {"fps": 2, "loop": True}, render_stale),
    StateSpec("idle:blink", {"frameDurations": [70, 90, 70, 60], "loop": False, "next": "idle"}, render_idle_blink),
    StateSpec("idle:fidget", {"fps": 5, "loop": False, "next": "idle"}, render_idle_fidget),
    StateSpec("idle:read", {"fps": 3, "loop": True}, render_idle_read),
    StateSpec("idle:sleep", {"fps": 2, "loop": True, "loopDelayMs": 400}, render_idle_sleep),
    StateSpec("idle:wake", {"frameDurations": [110, 90, 90, 120], "loop": False, "next": "idle"}, render_idle_wake),
    StateSpec("running:typing", {"fps": 8, "loop": True}, render_running_typing),
    StateSpec("running:searching", {"fps": 6, "loop": True}, render_running_searching),
    StateSpec("running:pondering", {"fps": 4, "loop": True}, render_running_pondering),
    StateSpec("attention:wave", {"fps": 6, "loop": True}, render_attention_wave),
    StateSpec("attention:bounce", {"fps": 7, "loop": True}, render_attention_bounce),
    StateSpec("attention:tap_glass", {"frameDurations": [140, 90, 140, 220], "loop": True}, render_attention_tap_glass),
    StateSpec(
        "unread_outcome:celebrate",
        {"frameDurations": [100, 110, 110, 140], "loop": False, "next": "unread_outcome"},
        render_unread_outcome_celebrate,
    ),
    StateSpec("failed:dizzy", {"frameDurations": [110, 110, 110, 140], "loop": False, "next": "failed"}, render_failed_dizzy),
    StateSpec("pet:drag", {"fps": 6, "loop": True}, render_pet_drag),
    StateSpec("pet:fall", {"fps": 8, "loop": True}, render_pet_fall),
    StateSpec("pet:land", {"frameDurations": [80, 110, 90, 80], "loop": False, "next": "idle"}, render_pet_land),
    StateSpec("pet:walk", {"fps": 8, "loop": True, "flipX": False}, render_pet_walk),
]

WIDTH = FRAMES_PER_ROW * FRAME_WIDTH
HEIGHT = len(STATE_SPECS) * FRAME_HEIGHT


def build_starter_manifest(schema_ref: str = "../schema.json") -> dict:
    animations: dict[str, dict] = {}
    for row_idx, spec in enumerate(STATE_SPECS):
        entry = {"row": row_idx, "frameCount": FRAMES_PER_ROW, **spec.props}
        animations[spec.key] = entry
        for alias in spec.aliases:
            animations[alias] = dict(entry)

    return {
        "$schema": schema_ref,
        "schemaVersion": 1,
        "id": "starter-tomigarchy",
        "name": "Starter Tomigarchy",
        "version": "3.0.0",
        "author": "Tomigarchy",
        "license": "CC0-1.0",
        "description": "Original pixel-art Starter Tomigarchy with live sub-state animations and detached poses",
        "spriteSheet": "sprites.png",
        "frameWidth": FRAME_WIDTH,
        "frameHeight": FRAME_HEIGHT,
        "fps": 6,
        "scalingMode": "pixel",
        "animations": animations,
    }


def create_png_chunk(chunk_type: bytes, data: bytes) -> bytes:
    length = len(data)
    crc = zlib.crc32(chunk_type + data) & 0xFFFFFFFF
    return struct.pack(">I", length) + chunk_type + data + struct.pack(">I", crc)


def write_rgba_png(output_path: Path, width: int, height: int, pixels: list[list[Color]]) -> None:
    raw_data = bytearray()
    for row in range(height):
        raw_data.append(0)  # filter type 0 (None)
        for col in range(width):
            r, g, b, a = pixels[row][col]
            raw_data.extend((r, g, b, a))

    compressed = zlib.compress(bytes(raw_data), level=9)

    png = bytearray(b"\x89PNG\r\n\x1a\n")
    ihdr = struct.pack(">IIBBBBB", width, height, 8, 6, 0, 0, 0)
    png.extend(create_png_chunk(b"IHDR", ihdr))
    png.extend(create_png_chunk(b"IDAT", compressed))
    png.extend(create_png_chunk(b"IEND", b""))

    output_path.parent.mkdir(parents=True, exist_ok=True)
    output_path.write_bytes(png)


def generate_starter_spritesheet(output_path: Path) -> None:
    canvas = SpriteCanvas(WIDTH, HEIGHT)
    for row_idx, spec in enumerate(STATE_SPECS):
        for col_idx in range(FRAMES_PER_ROW):
            spec.renderer(canvas, col_idx * FRAME_WIDTH, row_idx * FRAME_HEIGHT, col_idx)

    write_rgba_png(output_path, WIDTH, HEIGHT, canvas.grid)
    print(f"Generated {WIDTH}x{HEIGHT} ({len(STATE_SPECS)} rows) sprite sheet at {output_path}")


def write_starter_pack(pack_dir: Path, schema_ref: str = "../schema.json") -> None:
    pack_dir.mkdir(parents=True, exist_ok=True)
    generate_starter_spritesheet(pack_dir / "sprites.png")
    manifest = build_starter_manifest(schema_ref=schema_ref)
    manifest_path = pack_dir / "avatar.json"
    manifest_path.write_text(json.dumps(manifest, indent=2) + "\n", encoding="utf-8")
    print(f"Generated starter manifest at {manifest_path}")


def main() -> None:
    repo_root = Path(__file__).resolve().parent.parent
    if len(sys.argv) > 1:
        arg = Path(sys.argv[1])
        if arg.suffix.lower() == ".png":
            generate_starter_spritesheet(arg)
        else:
            write_starter_pack(arg)
        return

    write_starter_pack(repo_root / "avatars" / "starter", schema_ref="../schema.json")
    write_starter_pack(repo_root / "plugin" / "avatars" / "starter", schema_ref="../schema.json")


if __name__ == "__main__":
    main()
