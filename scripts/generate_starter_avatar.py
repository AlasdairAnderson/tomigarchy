#!/usr/bin/env python3
"""
Generate the bundled starter avatar sprite sheet and manifest for Tomigarchy Sentinel.
Outputs a 128x736 RGBA PNG (4 frames x 32px wide, 23 rows x 32px high) and matching
avatar.json manifest to both avatars/starter/ and plugin/avatars/starter/.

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
FRAME_WIDTH = 32
FRAME_HEIGHT = 32

Color = tuple[int, int, int, int]

# Color palette
C_OUTLINE: Color = (15, 23, 42, 255)           # Slate 900
C_BODY: Color = (14, 165, 233, 255)            # Sky 500
C_BODY_SHADOW: Color = (2, 132, 199, 255)      # Sky 600
C_BODY_HIGHLIGHT: Color = (186, 230, 253, 255) # Sky 200
C_FACE: Color = (15, 23, 42, 240)              # Dark faceplate
C_VISOR_BG: Color = (30, 41, 59, 255)          # Slate 800
C_WHITE: Color = (255, 255, 255, 255)
C_SHADOW: Color = (15, 23, 42, 70)
C_DUST: Color = (203, 213, 225, 200)           # Slate 300

# State-specific accents
C_IDLE_EYE: Color = (56, 189, 248, 255)        # Sky 400
C_RUN_EYE: Color = (245, 158, 11, 255)         # Amber 500
C_RUN_PULSE: Color = (251, 191, 36, 255)       # Amber 400
C_ATTN_EYE: Color = (244, 63, 94, 255)         # Rose 500
C_ATTN_EXCL: Color = (239, 68, 68, 255)        # Red 500
C_UNREAD_EYE: Color = (16, 185, 129, 255)      # Emerald 500
C_UNREAD_STAR: Color = (52, 211, 153, 255)     # Emerald 400
C_GOLD: Color = (250, 204, 21, 255)            # Yellow 400
C_VIOLET: Color = (167, 139, 250, 255)         # Violet 400
C_FAIL_EYE: Color = (225, 29, 72, 255)         # Rose 600
C_STALE_EYE: Color = (100, 116, 139, 255)      # Slate 500
C_STALE_ZZZ: Color = (148, 163, 184, 255)      # Slate 400
C_BOOK_COVER: Color = (99, 102, 241, 255)      # Indigo 500
C_BOOK_PAGE: Color = (241, 245, 249, 255)      # Slate 100
C_GLASS: Color = (224, 242, 254, 180)          # Sky 100 translucent


class SpriteCanvas:
    """RGBA pixel canvas with sentinel drawing primitives."""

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

    def z_glyph(self, ox: int, cy: int, zx: int, zy: int, color: Color) -> None:
        self.pixel(ox + zx, cy + zy, color)
        self.pixel(ox + zx + 1, cy + zy, color)
        self.pixel(ox + zx + 1, cy + zy + 1, color)
        self.pixel(ox + zx, cy + zy + 2, color)
        self.pixel(ox + zx + 1, cy + zy + 2, color)

    def star(self, ox: int, cy: int, sx: int, sy: int, color: Color) -> None:
        self.pixel(ox + sx, cy + sy, C_WHITE)
        self.pixel(ox + sx - 1, cy + sy, color)
        self.pixel(ox + sx + 1, cy + sy, color)
        self.pixel(ox + sx, cy + sy - 1, color)
        self.pixel(ox + sx, cy + sy + 1, color)

    def eyes_open(self, ox: int, cy: int, color: Color, dx: int = 0, dy: int = 0) -> None:
        self.rect(ox + 13 + dx, cy + 13 + dy, 2, 3, color)
        self.rect(ox + 17 + dx, cy + 13 + dy, 2, 3, color)
        self.pixel(ox + 13 + dx, cy + 13 + dy, C_WHITE)
        self.pixel(ox + 17 + dx, cy + 13 + dy, C_WHITE)

    def eyes_half(self, ox: int, cy: int, color: Color, dx: int = 0) -> None:
        self.rect(ox + 13 + dx, cy + 14, 2, 2, color)
        self.rect(ox + 17 + dx, cy + 14, 2, 2, color)

    def eyes_slit(self, ox: int, cy: int, color: Color, dy: int = 0) -> None:
        self.rect(ox + 13, cy + 14 + dy, 2, 1, color)
        self.rect(ox + 17, cy + 14 + dy, 2, 1, color)

    def eyes_happy(self, ox: int, cy: int, color: Color) -> None:
        self.pixel(ox + 13, cy + 14, color)
        self.pixel(ox + 14, cy + 13, color)
        self.pixel(ox + 17, cy + 13, color)
        self.pixel(ox + 18, cy + 14, color)

    def eyes_x(self, ox: int, cy: int, color: Color) -> None:
        self.pixel(ox + 13, cy + 13, color)
        self.pixel(ox + 14, cy + 14, color)
        self.pixel(ox + 13, cy + 15, color)
        self.pixel(ox + 17, cy + 13, color)
        self.pixel(ox + 18, cy + 14, color)
        self.pixel(ox + 17, cy + 15, color)

    def body(
        self,
        ox: int,
        oy: int,
        bob: int = 0,
        antenna_color: Color = C_BODY,
        antenna_dx: int = 0,
        squash: int = 0,
        stretch: int = 0,
        show_shadow: bool = True,
    ) -> int:
        cy = oy + bob
        x_pad = squash - stretch
        y_top = 7 + squash - stretch
        y_h = 16 - squash * 2 + stretch * 2
        mid_top = 9 + squash - stretch
        mid_h = 12 - squash * 2 + stretch * 2

        ant_x = ox + 15 + antenna_dx
        ant_y = cy + y_top - 3
        self.rect(ant_x, ant_y, 2, 4, C_OUTLINE)
        self.rect(ant_x - 1, ant_y - 2, 4, 3, antenna_color)
        self.rect(ant_x, ant_y - 1, 2, 1, C_WHITE)

        self.rect(ox + 9 - x_pad, cy + y_top, 14 + x_pad * 2, y_h, C_OUTLINE)
        self.rect(ox + 8 - x_pad, cy + mid_top, 16 + x_pad * 2, mid_h, C_OUTLINE)
        self.rect(ox + 10 - x_pad, cy + y_top + 1, 12 + x_pad * 2, y_h - 2, C_BODY)
        self.rect(ox + 9 - x_pad, cy + mid_top + 1, 14 + x_pad * 2, mid_h - 2, C_BODY)
        self.rect(ox + 10 - x_pad, cy + y_top + 1, 12 + x_pad * 2, 1, C_BODY_HIGHLIGHT)
        self.rect(ox + 9 - x_pad, cy + y_top + 2, 2, max(2, mid_h - 2), C_BODY_HIGHLIGHT)
        self.rect(ox + 21 + x_pad, cy + y_top + 2, 2, max(2, mid_h - 2), C_BODY_SHADOW)
        self.rect(ox + 10 - x_pad, cy + y_top + y_h - 2, 12 + x_pad * 2, 1, C_BODY_SHADOW)

        visor_y = cy + 11 + squash // 2
        visor_h = max(5, 7 - squash)
        self.rect(ox + 11, visor_y, 10, visor_h, C_OUTLINE)
        self.rect(ox + 12, visor_y + 1, 8, visor_h - 2, C_FACE)

        if show_shadow:
            hover_shadow_w = 10 if squash > 0 else (8 if bob >= 0 else 6)
            hover_shadow_x = ox + 16 - hover_shadow_w // 2
            self.rect(hover_shadow_x, oy + 28, hover_shadow_w, 1, C_SHADOW)

        return cy

    def running_body(self, ox: int, oy: int, frame: int) -> int:
        return self.body(
            ox,
            oy,
            bob=1 if frame in (1, 3) else 0,
            antenna_color=C_RUN_PULSE if frame % 2 == 1 else C_RUN_EYE,
        )


def render_idle(c: SpriteCanvas, ox: int, oy: int, frame: int) -> None:
    cy = c.body(ox, oy, bob=0 if frame in (0, 2) else 1)
    if frame == 2:
        c.eyes_slit(ox, cy, C_IDLE_EYE)
    else:
        c.eyes_open(ox, cy, C_IDLE_EYE)


def render_idle_blink(c: SpriteCanvas, ox: int, oy: int, frame: int) -> None:
    cy = c.body(ox, oy)
    if frame == 0:
        c.eyes_open(ox, cy, C_IDLE_EYE)
    elif frame in (1, 3):
        c.eyes_half(ox, cy, C_IDLE_EYE)
    else:
        c.eyes_slit(ox, cy, C_IDLE_EYE)


def render_idle_fidget(c: SpriteCanvas, ox: int, oy: int, frame: int) -> None:
    cy = c.body(ox, oy, bob=0 if frame in (0, 2) else -1, antenna_dx=(-1, 0, 1, 0)[frame])
    c.eyes_open(ox, cy, C_IDLE_EYE, dx=(-1, 0, 1, 0)[frame], dy=(0, -1, 0, 0)[frame])


def render_idle_read(c: SpriteCanvas, ox: int, oy: int, frame: int) -> None:
    cy = c.body(ox, oy, bob=1)
    c.eyes_half(ox, cy, C_IDLE_EYE, dx=(-1, 0, 1, 0)[frame])
    c.rect(ox + 9, cy + 20, 14, 6, C_OUTLINE)
    c.rect(ox + 10, cy + 21, 5, 4, C_BOOK_PAGE)
    c.rect(ox + 17, cy + 21, 5, 4, C_BOOK_PAGE)
    c.rect(ox + 15, cy + 21, 2, 4, C_BOOK_COVER)
    c.rect(ox + 11, cy + 22 + (frame % 2), 3, 1, C_BODY_SHADOW)
    c.rect(ox + 18, cy + 22 + ((frame + 1) % 2), 3, 1, C_BODY_SHADOW)


def render_idle_sleep(c: SpriteCanvas, ox: int, oy: int, frame: int) -> None:
    cy = c.body(ox, oy, bob=2 if frame in (0, 1) else 3, antenna_color=C_STALE_EYE)
    c.eyes_slit(ox, cy, C_IDLE_EYE)
    zx, zy = ((24, 9), (25, 7), (26, 5), (27, 3))[frame]
    c.z_glyph(ox, cy, zx, zy, C_BODY_HIGHLIGHT)


def render_idle_wake(c: SpriteCanvas, ox: int, oy: int, frame: int) -> None:
    cy = c.body(
        ox,
        oy,
        bob=(2, 1, -1, 0)[frame],
        stretch=1 if frame == 2 else 0,
        antenna_color=C_IDLE_EYE if frame >= 2 else C_BODY,
    )
    if frame == 0:
        c.eyes_slit(ox, cy, C_IDLE_EYE)
    elif frame == 1:
        c.eyes_half(ox, cy, C_IDLE_EYE)
    else:
        c.eyes_open(ox, cy, C_IDLE_EYE)
        if frame == 2:
            c.star(ox, cy, 25, 5, C_BODY_HIGHLIGHT)


def render_running(c: SpriteCanvas, ox: int, oy: int, frame: int) -> None:
    cy = c.running_body(ox, oy, frame)
    scan_col = 13 + frame
    c.rect(ox + 13, cy + 13, 6, 3, C_VISOR_BG)
    c.pixel(ox + scan_col, cy + 14, C_RUN_EYE)
    c.pixel(ox + scan_col, cy + 13, C_RUN_PULSE)
    jet_y = cy + 24
    c.rect(ox + 14, jet_y, 4, 2 + (frame % 2) * 2, C_RUN_PULSE)
    c.rect(ox + 15, jet_y, 2, 1 + (frame % 2) * 2, C_WHITE)


def render_running_typing(c: SpriteCanvas, ox: int, oy: int, frame: int) -> None:
    cy = c.running_body(ox, oy, frame)
    c.rect(ox + 13, cy + 13, 2, 2, C_RUN_EYE)
    c.rect(ox + 17, cy + 13, 2, 2, C_RUN_EYE)
    c.pixel(ox + 13, cy + 13, C_WHITE)
    c.pixel(ox + 17, cy + 13, C_WHITE)
    c.rect(ox + 8, cy + 22, 16, 4, C_OUTLINE)
    c.rect(ox + 9, cy + 23, 14, 2, C_VISOR_BG)
    kx = ox + 10 + (0, 3, 6, 9)[frame]
    c.rect(kx, cy + 23, 3, 2, C_RUN_PULSE)
    c.pixel(kx + 1, cy + 23, C_WHITE)


def render_running_searching(c: SpriteCanvas, ox: int, oy: int, frame: int) -> None:
    cy = c.running_body(ox, oy, frame)
    scan_col = (13, 15, 17, 15)[frame]
    c.rect(ox + 13, cy + 13, 6, 3, C_VISOR_BG)
    c.rect(ox + scan_col, cy + 13, 2, 3, C_RUN_PULSE)
    c.pixel(ox + scan_col, cy + 13, C_WHITE)
    lx = ox + 23 + (0, 1, 1, 0)[frame]
    ly = cy + 11 + (0, -1, 1, 0)[frame]
    c.rect(lx, ly, 4, 4, C_OUTLINE)
    c.rect(lx + 1, ly + 1, 2, 2, C_RUN_PULSE)
    c.pixel(lx + 1, ly + 1, C_WHITE)
    c.pixel(lx + 3, ly + 4, C_OUTLINE)
    c.pixel(lx + 4, ly + 5, C_OUTLINE)


def render_running_pondering(c: SpriteCanvas, ox: int, oy: int, frame: int) -> None:
    cy = c.running_body(ox, oy, frame)
    c.eyes_open(ox, cy, C_RUN_EYE, dx=1, dy=-1)
    dot_count = (frame % 3) + 1
    for d in range(dot_count):
        c.rect(
            ox + 23 + d * 2,
            cy + 4 - (d % 2),
            2,
            2,
            C_RUN_PULSE if d == dot_count - 1 else C_WHITE,
        )


def render_attention(c: SpriteCanvas, ox: int, oy: int, frame: int) -> None:
    cy = c.body(
        ox,
        oy,
        bob=-1 if frame in (1, 3) else 0,
        antenna_color=C_ATTN_EXCL if frame % 2 == 0 else C_WHITE,
    )
    c.eyes_open(ox, cy, C_ATTN_EYE)
    if frame in (1, 2, 3):
        c.rect(ox + 24, cy + 2, 2, 4, C_ATTN_EXCL)
        c.rect(ox + 24, cy + 7, 2, 1, C_ATTN_EXCL)


def render_attention_wave(c: SpriteCanvas, ox: int, oy: int, frame: int) -> None:
    cy = c.body(
        ox,
        oy,
        bob=-1 if frame in (1, 3) else 0,
        antenna_dx=(-1, 1, -1, 1)[frame],
        antenna_color=C_ATTN_EXCL if frame % 2 == 0 else C_WHITE,
    )
    c.eyes_open(ox, cy, C_ATTN_EYE)
    arm_x = ox + 24 + (0, 1, 2, 1)[frame]
    arm_y = cy + 10 - (0, 2, 3, 2)[frame]
    c.rect(arm_x, arm_y, 3, 5, C_OUTLINE)
    c.rect(arm_x + 1, arm_y + 1, 1, 3, C_BODY_HIGHLIGHT)
    c.rect(ox + 24, cy + 2, 2, 3, C_ATTN_EXCL)
    c.pixel(ox + 24, cy + 6, C_ATTN_EXCL)


def render_attention_bounce(c: SpriteCanvas, ox: int, oy: int, frame: int) -> None:
    cy = c.body(
        ox,
        oy,
        bob=(1, -3, -2, 0)[frame],
        squash=1 if frame == 0 else 0,
        stretch=1 if frame == 1 else 0,
        antenna_color=C_ATTN_EXCL if frame % 2 == 0 else C_WHITE,
    )
    c.eyes_open(ox, cy, C_ATTN_EYE)
    c.rect(ox + 24, cy + 1, 2, 4, C_ATTN_EXCL)
    c.rect(ox + 24, cy + 6, 2, 1, C_ATTN_EXCL)
    if frame == 0:
        c.rect(ox + 6, oy + 25, 2, 1, C_DUST)
        c.rect(ox + 24, oy + 25, 2, 1, C_DUST)


def render_attention_tap_glass(c: SpriteCanvas, ox: int, oy: int, frame: int) -> None:
    cy = c.body(
        ox,
        oy,
        bob=0 if frame in (0, 2) else -1,
        antenna_color=C_ATTN_EXCL if frame in (1, 3) else C_ATTN_EYE,
    )
    c.eyes_open(ox, cy, C_ATTN_EYE, dx=1)
    c.rect(ox + 27, oy + 5, 1, 20, C_GLASS)
    tap_x = ox + (24, 26, 24, 26)[frame]
    c.rect(tap_x, cy + 14, 3, 3, C_OUTLINE)
    c.pixel(tap_x + 1, cy + 15, C_BODY_HIGHLIGHT)
    if frame in (1, 3):
        c.pixel(ox + 28, cy + 13, C_ATTN_EXCL)
        c.pixel(ox + 29, cy + 15, C_WHITE)
        c.pixel(ox + 28, cy + 17, C_ATTN_EXCL)


def render_unread_outcome(c: SpriteCanvas, ox: int, oy: int, frame: int) -> None:
    cy = c.body(ox, oy, bob=0 if frame in (0, 1) else -1, antenna_color=C_UNREAD_STAR)
    c.eyes_happy(ox, cy, C_UNREAD_EYE)
    sx, sy = ((24, 6), (25, 4), (24, 3), (23, 5))[frame]
    c.star(ox, cy, sx, sy, C_UNREAD_STAR)


def render_unread_outcome_celebrate(c: SpriteCanvas, ox: int, oy: int, frame: int) -> None:
    cy = c.body(
        ox,
        oy,
        bob=(0, -3, -2, 0)[frame],
        stretch=1 if frame == 1 else 0,
        antenna_color=C_GOLD if frame % 2 == 1 else C_UNREAD_STAR,
    )
    c.eyes_happy(ox, cy, C_UNREAD_EYE)
    confetti = (
        ((6, 6, C_GOLD), (25, 5, C_UNREAD_STAR)),
        ((4, 4, C_UNREAD_STAR), (27, 4, C_GOLD), (16, 1, C_VIOLET)),
        ((5, 8, C_VIOLET), (26, 8, C_UNREAD_STAR), (10, 3, C_GOLD)),
        ((7, 10, C_GOLD), (24, 10, C_VIOLET)),
    )
    for sx, sy, col in confetti[frame]:
        c.star(ox, cy, sx, sy, col)


def render_failed(c: SpriteCanvas, ox: int, oy: int, frame: int) -> None:
    cy = c.body(ox, oy, antenna_color=C_FAIL_EYE if frame % 2 == 0 else C_BODY_SHADOW)
    c.eyes_x(ox, cy, C_FAIL_EYE)
    if frame in (1, 3):
        c.pixel(ox + 7, cy + 12, C_FAIL_EYE)
        c.pixel(ox + 6, cy + 11, C_WHITE)


def render_failed_dizzy(c: SpriteCanvas, ox: int, oy: int, frame: int) -> None:
    cy = c.body(
        ox,
        oy,
        bob=(0, 1, 0, -1)[frame],
        antenna_dx=(-1, 0, 1, 0)[frame],
        antenna_color=C_FAIL_EYE if frame % 2 == 0 else C_GOLD,
    )
    if frame % 2 == 0:
        c.eyes_x(ox, cy, C_FAIL_EYE)
    else:
        c.rect(ox + 13, cy + 13, 2, 2, C_FAIL_EYE)
        c.rect(ox + 17, cy + 14, 2, 2, C_FAIL_EYE)
        c.pixel(ox + 14, cy + 15, C_WHITE)
        c.pixel(ox + 17, cy + 13, C_WHITE)
    orbit = ((8, 4), (16, 2), (24, 4), (16, 6))
    sx, sy = orbit[frame]
    sx2, sy2 = orbit[(frame + 2) % 4]
    c.rect(ox + sx, cy + sy, 2, 2, C_GOLD)
    c.rect(ox + sx2, cy + sy2, 2, 2, C_FAIL_EYE)


def render_stale(c: SpriteCanvas, ox: int, oy: int, frame: int) -> None:
    cy = c.body(ox, oy, bob=1, antenna_color=C_STALE_EYE)
    c.eyes_slit(ox, cy, C_STALE_EYE)
    zx, zy = ((24, 8), (25, 6), (26, 4), (27, 2))[frame]
    c.z_glyph(ox, cy, zx, zy, C_STALE_ZZZ)


def render_pet_drag(c: SpriteCanvas, ox: int, oy: int, frame: int) -> None:
    cy = c.body(
        ox,
        oy,
        bob=-2 if frame % 2 == 0 else -1,
        antenna_dx=(-1, 0, 1, 0)[frame],
        show_shadow=False,
    )
    c.eyes_open(ox, cy, C_IDLE_EYE)
    sway = (-1, 0, 1, 0)[frame]
    c.rect(ox + 11 + sway, cy + 23, 3, 4, C_OUTLINE)
    c.rect(ox + 12 + sway, cy + 24, 1, 2, C_BODY_SHADOW)
    c.rect(ox + 18 + sway, cy + 23, 3, 4, C_OUTLINE)
    c.rect(ox + 19 + sway, cy + 24, 1, 2, C_BODY_SHADOW)


def render_pet_fall(c: SpriteCanvas, ox: int, oy: int, frame: int) -> None:
    cy = c.body(
        ox,
        oy,
        bob=-1 if frame % 2 == 0 else 0,
        stretch=1,
        antenna_color=C_IDLE_EYE,
        show_shadow=False,
    )
    c.eyes_open(ox, cy, C_IDLE_EYE, dy=1)
    wind_y = (4, 8, 12, 6)[frame]
    c.rect(ox + 5, oy + wind_y, 1, 5, C_BODY_HIGHLIGHT)
    c.rect(ox + 26, oy + ((wind_y + 6) % 16) + 3, 1, 5, C_BODY_HIGHLIGHT)
    c.rect(ox + 3, oy + ((wind_y + 10) % 18) + 2, 1, 3, C_WHITE)


def render_pet_land(c: SpriteCanvas, ox: int, oy: int, frame: int) -> None:
    cy = c.body(
        ox,
        oy,
        bob=(2, 2, -1, 0)[frame],
        squash=1 if frame in (0, 1) else 0,
        stretch=1 if frame == 2 else 0,
    )
    if frame in (0, 1):
        c.eyes_slit(ox, cy, C_IDLE_EYE)
        spread = frame * 2
        c.rect(ox + 5 - spread, oy + 25, 3, 2, C_DUST)
        c.rect(ox + 24 + spread, oy + 25, 3, 2, C_DUST)
    else:
        c.eyes_open(ox, cy, C_IDLE_EYE)


def render_pet_walk(c: SpriteCanvas, ox: int, oy: int, frame: int) -> None:
    cy = c.body(ox, oy, bob=0 if frame in (0, 2) else -1)
    c.eyes_open(ox, cy, C_IDLE_EYE, dx=1)
    l_x, l_y, r_x, r_y = (
        (10, 23, 18, 22),
        (12, 22, 17, 23),
        (17, 23, 11, 22),
        (15, 22, 13, 23),
    )[frame]
    c.rect(ox + l_x, cy + l_y, 4, 3, C_OUTLINE)
    c.rect(ox + l_x + 1, cy + l_y + 1, 2, 1, C_BODY_SHADOW)
    c.rect(ox + r_x, cy + r_y, 4, 3, C_OUTLINE)
    c.rect(ox + r_x + 1, cy + r_y + 1, 2, 1, C_BODY_HIGHLIGHT)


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
        "id": "starter-sentinel",
        "name": "Tomigarchy Sentinel",
        "version": "2.0.0",
        "author": "Tomigarchy",
        "license": "CC0-1.0",
        "description": "Original pixel-art Tomigarchy sentinel with live sub-state animations and detached poses",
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


def generate_sentinel_spritesheet(output_path: Path) -> None:
    canvas = SpriteCanvas(WIDTH, HEIGHT)
    for row_idx, spec in enumerate(STATE_SPECS):
        for col_idx in range(FRAMES_PER_ROW):
            spec.renderer(canvas, col_idx * FRAME_WIDTH, row_idx * FRAME_HEIGHT, col_idx)

    write_rgba_png(output_path, WIDTH, HEIGHT, canvas.grid)
    print(f"Generated {WIDTH}x{HEIGHT} ({len(STATE_SPECS)} rows) sprite sheet at {output_path}")


def write_starter_pack(pack_dir: Path, schema_ref: str = "../schema.json") -> None:
    pack_dir.mkdir(parents=True, exist_ok=True)
    generate_sentinel_spritesheet(pack_dir / "sprites.png")
    manifest = build_starter_manifest(schema_ref=schema_ref)
    manifest_path = pack_dir / "avatar.json"
    manifest_path.write_text(json.dumps(manifest, indent=2) + "\n", encoding="utf-8")
    print(f"Generated starter manifest at {manifest_path}")


def main() -> None:
    repo_root = Path(__file__).resolve().parent.parent
    if len(sys.argv) > 1:
        arg = Path(sys.argv[1])
        if arg.suffix.lower() == ".png":
            generate_sentinel_spritesheet(arg)
        else:
            write_starter_pack(arg)
        return

    write_starter_pack(repo_root / "avatars" / "starter", schema_ref="../schema.json")
    write_starter_pack(repo_root / "plugin" / "avatars" / "starter", schema_ref="../schema.json")


if __name__ == "__main__":
    main()
