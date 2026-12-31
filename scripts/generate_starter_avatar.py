#!/usr/bin/env python3
"""
Generate the bundled Starter Tomigarchy sprite sheet and manifest directly from assets/logo.png.
Outputs a 320x1600 RGBA PNG (4 frames x 80px wide, 20 rows x 80px high) and matching
avatar.json manifest to both avatars/starter/ and plugin/avatars/starter/.

Frame 0 of `idle` is a 1:1 pixel-exact render of assets/logo.png's 54x62 logical pixel art,
centered inside each 80x80 cell so bounce, sparks, and props have clean headroom.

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
FRAME_WIDTH = 80
FRAME_HEIGHT = 80

# Exact logical pixel crop of assets/logo.png (1056x1056 at 12x block scale -> 88x88 grid)
LOGO_BLOCK_SCALE = 12
LOGO_CROP_X = 17
LOGO_CROP_Y = 13
LOGO_W = 54
LOGO_H = 62

# Placement of the 54x62 logo inside each 80x80 frame cell
BASE_X = 13
BASE_Y = 12

# Logo anatomy coordinates (in 54x62 cropped logo space)
SCREEN_RECT = (11, 26, 22, 14)
ANTENNA_MIN_X = 33
ANTENNA_MAX_Y = 14
ANTENNA_BULB_X = (39, 47)
ANTENNA_BULB_Y = (2, 9)
LEFT_ARM_MAX_X = 3
LEFT_ARM_Y = (37, 52)
RIGHT_ARM_MIN_X = 44
RIGHT_ARM_Y = (36, 52)
RIGHT_BEVEL_X = (44, 46)
RIGHT_BEVEL_MAX_Y = 50
FEET_MIN_Y = 55

Color = tuple[int, int, int, int]

# Core palette sampled from assets/logo.png
C_OUTLINE: Color = (5, 7, 6, 255)             # #050706
C_SCREEN_DARK: Color = (18, 24, 20, 255)      # #121814
C_SCREEN: Color = (27, 36, 29, 255)           # #1b241d
C_SIDE_DARK: Color = (77, 104, 57, 255)       # #4d6839
C_SIDE_MID: Color = (103, 133, 73, 255)       # #678549
C_GREEN_GLOW: Color = (158, 206, 106, 255)    # #9ece6a
C_BODY_SHADE: Color = (180, 214, 140, 255)    # #b4d68c
C_BODY: Color = (218, 236, 198, 255)          # #daecc6
C_BODY_HI: Color = (238, 247, 228, 255)       # #eef7e4

C_WHITE: Color = (255, 255, 255, 255)
C_SHADOW: Color = (5, 7, 6, 55)
C_DUST: Color = (218, 236, 198, 200)

# State-specific accents (screen face, antenna bulb, props)
C_IDLE_EYE: Color = C_GREEN_GLOW
C_RUN_EYE: Color = (245, 158, 11, 255)        # Amber 500
C_RUN_PULSE: Color = (251, 191, 36, 255)      # Amber 400
C_ATTN_EYE: Color = (244, 63, 94, 255)        # Rose 500
C_ATTN_EXCL: Color = (239, 68, 68, 255)       # Red 500
C_UNREAD_EYE: Color = (16, 185, 129, 255)     # Emerald 500
C_UNREAD_STAR: Color = (52, 211, 153, 255)    # Emerald 400
C_GOLD: Color = (250, 204, 21, 255)           # Yellow 400
C_FAIL_EYE: Color = (225, 29, 72, 255)        # Rose 600
C_SLEEP_ANTENNA: Color = (100, 116, 139, 255) # Slate 500


def load_logo_logical_grid(logo_path: Path) -> list[list[Color]]:
    """Decode assets/logo.png (RGBA PNG, stdlib only) and extract the 54x62 1:1 logical sprite."""
    data = logo_path.read_bytes()
    if data[:8] != b"\x89PNG\r\n\x1a\n":
        raise ValueError(f"Not a valid PNG: {logo_path}")

    pos = 8
    w = h = 0
    idat = bytearray()
    while pos < len(data):
        length = struct.unpack(">I", data[pos : pos + 4])[0]
        ctype = data[pos + 4 : pos + 8]
        chunk = data[pos + 8 : pos + 8 + length]
        if ctype == b"IHDR":
            w, h = struct.unpack(">II", chunk[:8])
        elif ctype == b"IDAT":
            idat.extend(chunk)
        pos += 12 + length

    raw = zlib.decompress(bytes(idat))
    stride = w * 4
    rows: list[bytearray] = []
    prev = bytearray(stride)
    idx = 0
    for _ in range(h):
        ftype = raw[idx]
        idx += 1
        row = bytearray(raw[idx : idx + stride])
        idx += stride
        if ftype == 1:
            for i in range(4, stride):
                row[i] = (row[i] + row[i - 4]) & 0xFF
        elif ftype == 2:
            for i in range(stride):
                row[i] = (row[i] + prev[i]) & 0xFF
        elif ftype == 3:
            for i in range(stride):
                a = row[i - 4] if i >= 4 else 0
                row[i] = (row[i] + ((a + prev[i]) >> 1)) & 0xFF
        elif ftype == 4:
            for i in range(stride):
                a = row[i - 4] if i >= 4 else 0
                b = prev[i]
                c = prev[i - 4] if i >= 4 else 0
                p = a + b - c
                pa, pb, pc = abs(p - a), abs(p - b), abs(p - c)
                pr = a if pa <= pb and pa <= pc else (b if pb <= pc else c)
                row[i] = (row[i] + pr) & 0xFF
        rows.append(row)
        prev = row

    sprite: list[list[Color]] = []
    for ly in range(LOGO_H):
        sy = (LOGO_CROP_Y + ly) * LOGO_BLOCK_SCALE + LOGO_BLOCK_SCALE // 2
        row_pixels: list[Color] = []
        for lx in range(LOGO_W):
            sx = (LOGO_CROP_X + lx) * LOGO_BLOCK_SCALE + LOGO_BLOCK_SCALE // 2
            off = sx * 4
            row_pixels.append((rows[sy][off], rows[sy][off + 1], rows[sy][off + 2], rows[sy][off + 3]))
        sprite.append(row_pixels)
    return sprite


class SpriteCanvas:
    """RGBA pixel canvas anchored on the exact 54x62 assets/logo.png sprite."""

    def __init__(self, width: int, height: int, logo_grid: list[list[Color]]) -> None:
        self.width = width
        self.height = height
        self.logo = logo_grid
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

    def stamp_logo(
        self,
        ox: int,
        oy: int,
        dx: int = 0,
        dy: int = 0,
        antenna_color: Color | None = None,
        glint_color: Color | None = None,
        clear_face: bool = False,
        feet_dx: int = 0,
        tuck_feet: bool = False,
        show_shadow: bool = False,
        antenna_shift_x: int = 0,
        hide_left_arm: bool = False,
        hide_right_arm: bool = False,
        hide_feet: bool = False,
        forward_lean: bool = False,
    ) -> tuple[int, int]:
        """Stamp the exact 1:1 assets/logo.png sprite into the 80x80 cell and return (lx0, ly0)."""
        lx0 = ox + BASE_X + dx
        ly0 = oy + BASE_Y + dy

        if show_shadow:
            shadow_w = 34 if dy >= 0 else 26
            self.rect(ox + 40 - shadow_w // 2, oy + 75, shadow_w, 2, C_SHADOW)

        for ly in range(LOGO_H):
            if hide_feet and ly >= FEET_MIN_Y:
                continue
            shear_x = (-1 if ly < 24 else (1 if ly >= 44 else 0)) if forward_lean else 0
            for lx in range(LOGO_W):
                px = self.logo[ly][lx]
                if px[3] == 0:
                    continue

                # Optional foot tuck (sleep) or horizontal dangle sway
                if ly >= FEET_MIN_Y:
                    if tuck_feet and ly >= 59:
                        continue
                    self.pixel(lx0 + lx + shear_x + feet_dx, ly0 + ly, px)
                    continue

                if hide_left_arm and lx <= LEFT_ARM_MAX_X and LEFT_ARM_Y[0] <= ly <= LEFT_ARM_Y[1]:
                    continue

                if hide_right_arm and lx >= RIGHT_ARM_MIN_X and RIGHT_ARM_Y[0] <= ly <= RIGHT_ARM_Y[1]:
                    if RIGHT_BEVEL_X[0] <= lx <= RIGHT_BEVEL_X[1] and ly <= RIGHT_BEVEL_MAX_Y:
                        self.pixel(
                            lx0 + lx + shear_x,
                            ly0 + ly,
                            C_SIDE_DARK if lx < RIGHT_BEVEL_X[1] else C_OUTLINE,
                        )
                    continue

                # Optional subtle antenna wiggle & bulb recolor
                if ly < ANTENNA_MAX_Y and lx >= ANTENNA_MIN_X:
                    col = px
                    if (
                        antenna_color is not None
                        and ANTENNA_BULB_X[0] <= lx <= ANTENNA_BULB_X[1]
                        and ANTENNA_BULB_Y[0] <= ly <= ANTENNA_BULB_Y[1]
                    ):
                        if px == C_GREEN_GLOW:
                            col = antenna_color
                        elif px in (C_BODY_SHADE, C_BODY):
                            col = C_WHITE
                    self.pixel(lx0 + lx + shear_x + antenna_shift_x, ly0 + ly, col)
                    continue

                # Optional screen glint tint
                if glint_color is not None and (lx, ly) in ((12, 23), (11, 24)):
                    self.pixel(lx0 + lx + shear_x, ly0 + ly, glint_color)
                    continue

                self.pixel(lx0 + lx + shear_x, ly0 + ly, px)

        if clear_face:
            sx, sy, sw, sh = SCREEN_RECT
            self.rect(lx0 + sx, ly0 + sy, sw, sh, C_SCREEN)

        return lx0, ly0

    def running_body(self, ox: int, oy: int, frame: int) -> tuple[int, int]:
        """Shared chassis stamping for all running:* animations."""
        return self.stamp_logo(
            ox,
            oy,
            dy=1 if frame in (1, 3) else 0,
            antenna_color=C_RUN_PULSE if frame % 2 == 1 else C_RUN_EYE,
            glint_color=C_RUN_PULSE,
            clear_face=True,
        )

    # --- Exact-proportion CRT screen expressions (matching assets/logo.png's 5x7 eyes & smile) ---

    def eyes_open(self, lx0: int, ly0: int, color: Color, dx: int = 0, dy: int = 0) -> None:
        for ex in (12 + dx, 26 + dx):
            self.rect(lx0 + ex + 1, ly0 + 28 + dy, 3, 7, color)
            self.rect(lx0 + ex, ly0 + 29 + dy, 5, 5, color)
            self.pixel(lx0 + ex + 1, ly0 + 29 + dy, C_BODY_HI)

    def eyes_half(self, lx0: int, ly0: int, color: Color, dx: int = 0, dy: int = 0) -> None:
        for ex in (12 + dx, 26 + dx):
            self.rect(lx0 + ex, ly0 + 31 + dy, 5, 3, color)
            self.pixel(lx0 + ex + 1, ly0 + 31 + dy, C_BODY_HI)

    def eyes_slit(self, lx0: int, ly0: int, color: Color, dy: int = 0) -> None:
        self.rect(lx0 + 12, ly0 + 31 + dy, 5, 2, color)
        self.rect(lx0 + 26, ly0 + 31 + dy, 5, 2, color)

    def eyes_happy(self, lx0: int, ly0: int, color: Color, dy: int = 0) -> None:
        for ex in (12, 26):
            self.rect(lx0 + ex, ly0 + 31 + dy, 2, 2, color)
            self.rect(lx0 + ex + 1, ly0 + 29 + dy, 3, 2, color)
            self.rect(lx0 + ex + 3, ly0 + 31 + dy, 2, 2, color)

    def eyes_x(self, lx0: int, ly0: int, color: Color) -> None:
        for ex in (12, 26):
            self.rect(lx0 + ex, ly0 + 28, 2, 2, color)
            self.rect(lx0 + ex + 4, ly0 + 28, 2, 2, color)
            self.rect(lx0 + ex + 1, ly0 + 30, 4, 2, color)
            self.rect(lx0 + ex, ly0 + 32, 2, 2, color)
            self.rect(lx0 + ex + 4, ly0 + 32, 2, 2, color)

    def mouth_smile(self, lx0: int, ly0: int, color: Color, dy: int = 0) -> None:
        self.pixel(lx0 + 18, ly0 + 36 + dy, color)
        self.rect(lx0 + 19, ly0 + 37 + dy, 5, 1, color)
        self.pixel(lx0 + 24, ly0 + 36 + dy, color)

    def mouth_big_grin(self, lx0: int, ly0: int, color: Color, dy: int = 0) -> None:
        self.rect(lx0 + 17, ly0 + 35 + dy, 2, 2, color)
        self.rect(lx0 + 19, ly0 + 36 + dy, 5, 2, color)
        self.rect(lx0 + 24, ly0 + 35 + dy, 2, 2, color)

    def mouth_o(self, lx0: int, ly0: int, color: Color, dy: int = 0) -> None:
        self.rect(lx0 + 19, ly0 + 35 + dy, 5, 3, color)
        self.rect(lx0 + 20, ly0 + 36 + dy, 3, 1, C_SCREEN)

    def mouth_flat(self, lx0: int, ly0: int, color: Color, dy: int = 0) -> None:
        self.rect(lx0 + 19, ly0 + 37 + dy, 5, 1, color)

    def mouth_frown(self, lx0: int, ly0: int, color: Color, dy: int = 0) -> None:
        self.pixel(lx0 + 18, ly0 + 38 + dy, color)
        self.rect(lx0 + 19, ly0 + 37 + dy, 5, 1, color)
        self.pixel(lx0 + 24, ly0 + 38 + dy, color)

    # --- State props ---

    def z_glyph(self, ox: int, oy: int, zx: int, zy: int, color: Color) -> None:
        self.rect(ox + zx, oy + zy, 6, 1, color)
        self.rect(ox + zx + 4, oy + zy + 1, 2, 1, color)
        self.rect(ox + zx + 3, oy + zy + 2, 2, 1, color)
        self.rect(ox + zx + 2, oy + zy + 3, 2, 1, color)
        self.rect(ox + zx + 1, oy + zy + 4, 2, 1, color)
        self.rect(ox + zx, oy + zy + 5, 6, 1, color)

    def note_glyph(self, ox: int, oy: int, nx: int, ny: int, color: Color) -> None:
        """Crisp 6x8 pixel eighth-note (♪) prop."""
        self.rect(ox + nx, oy + ny + 5, 3, 3, color)
        self.rect(ox + nx + 2, oy + ny, 2, 7, color)
        self.rect(ox + nx + 4, oy + ny + 1, 2, 2, color)

    def star(self, ox: int, oy: int, sx: int, sy: int, color: Color) -> None:
        self.rect(ox + sx, oy + sy, 2, 2, C_WHITE)
        self.rect(ox + sx - 2, oy + sy, 2, 2, color)
        self.rect(ox + sx + 2, oy + sy, 2, 2, color)
        self.rect(ox + sx, oy + sy - 2, 2, 2, color)
        self.rect(ox + sx, oy + sy + 2, 2, 2, color)

    def crt_alarm_bell(self, lx0: int, ly0: int, frame: int) -> None:
        """Crisp ringing rose-red pixel alarm bell directly on the CRT screen."""
        tilt = (-1, 0, 1, 0)[frame]
        bx = lx0 + 17 + tilt
        by = ly0 + 27
        # Top bell knob
        self.rect(bx + 4, by, 2, 1, C_ATTN_EXCL)
        # Bell dome
        self.rect(bx + 2, by + 1, 6, 2, C_ATTN_EYE)
        self.rect(bx + 1, by + 3, 8, 4, C_ATTN_EYE)
        self.rect(bx + 2, by + 2, 2, 3, C_WHITE)  # specular glint
        # Flared bottom rim
        self.rect(bx, by + 7, 10, 2, C_ATTN_EXCL)
        # Swinging clapper underneath
        clap_x = bx + 4 - tilt
        self.rect(clap_x, by + 9, 2, 2, C_GOLD if frame % 2 == 1 else C_WHITE)
        # Tiny ring arcs inside CRT on peak frames
        if frame in (0, 2):
            self.pixel(lx0 + 13, ly0 + 29, C_WHITE)
            self.pixel(lx0 + 12, ly0 + 31, C_ATTN_EXCL)
            self.pixel(lx0 + 30, ly0 + 29, C_WHITE)
            self.pixel(lx0 + 31, ly0 + 31, C_ATTN_EXCL)

    def draw_waving_right_arm(self, lx0: int, ly0: int, frame: int, motion_color: Color = C_ATTN_EXCL) -> None:
        """Draw the Starter Tomigarchy's sage-green right arm raised and waving back and forth."""
        # Shoulder attaches on right bevel around (lx0+46, ly0+38); arm extends up-right & waves
        if frame in (0, 2):
            # Mid-wave (angled outward to the right)
            ax, ay = lx0 + 45, ly0 + 27
            self.rounded_rect(ax, ay + 6, 13, 9, C_OUTLINE, corner=2)
            self.rect(ax + 2, ay + 8, 9, 5, C_BODY)
            self.rect(ax + 2, ay + 8, 6, 2, C_BODY_HI)
            self.rect(ax + 8, ay + 8, 2, 5, C_SCREEN)  # dark wrist cuff
            # Hand angled slightly up at tip
            self.rounded_rect(ax + 8, ay + 2, 8, 9, C_OUTLINE, corner=2)
            self.rect(ax + 10, ay + 4, 4, 5, C_BODY)
            self.rect(ax + 10, ay + 4, 2, 2, C_BODY_HI)
            self.rect(ax + 10, ay + 7, 4, 2, C_SCREEN)
        else:
            # High-wave (swung higher upward toward the head)
            ax, ay = lx0 + 45, ly0 + 20
            self.rounded_rect(ax, ay + 12, 11, 9, C_OUTLINE, corner=2)
            self.rect(ax + 2, ay + 14, 7, 5, C_BODY)
            self.rect(ax + 2, ay + 14, 4, 2, C_BODY_HI)
            # Upper forearm + raised waving hand
            self.rounded_rect(ax + 5, ay + 1, 9, 15, C_OUTLINE, corner=2)
            self.rect(ax + 7, ay + 3, 5, 11, C_BODY)
            self.rect(ax + 7, ay + 3, 2, 5, C_BODY_HI)
            self.rect(ax + 7, ay + 7, 5, 2, C_SCREEN)  # dark wrist cuff
            # Motion arc beside waving hand
            self.rect(ax + 16, ay + 3, 2, 2, C_WHITE)
            self.rect(ax + 17, ay + 6, 2, 2, motion_color)


# --- 17 Canonical Animation State Renderers ---

def render_idle(c: SpriteCanvas, ox: int, oy: int, frame: int) -> None:
    if frame == 0:
        # 100% pixel-identical to assets/logo.png
        c.stamp_logo(ox, oy, dy=0)
        return
    if frame == 2:
        lx0, ly0 = c.stamp_logo(ox, oy, dy=0, clear_face=True)
        c.eyes_slit(lx0, ly0, C_IDLE_EYE)
        c.mouth_smile(lx0, ly0, C_IDLE_EYE)
        return
    c.stamp_logo(ox, oy, dy=1)


def render_idle_fidget(c: SpriteCanvas, ox: int, oy: int, frame: int) -> None:
    """Idle fidget: classic retro sage-green Pong rally right on the CRT screen."""
    lx0, ly0 = c.stamp_logo(
        ox,
        oy,
        dy=0 if frame in (0, 2) else -1,
        clear_face=True,
        antenna_shift_x=(-1, 0, 1, 0)[frame],
    )
    # Dotted center net
    for ny in (27, 30, 33, 36):
        c.rect(lx0 + 21, ly0 + ny, 1, 2, C_SIDE_DARK)

    # Left & right paddles tracking the ball across the 4-frame rally
    left_y = (28, 30, 31, 29)[frame]
    right_y = (33, 32, 33, 31)[frame]
    c.rect(lx0 + 12, ly0 + left_y, 2, 4, C_IDLE_EYE)
    c.rect(lx0 + 30, ly0 + right_y, 2, 4, C_IDLE_EYE)

    # Bright 2x2 pixel Pong ball bouncing left -> right -> left
    bx, by = ((15, 29), (22, 32), (27, 34), (20, 30))[frame]
    c.rect(lx0 + bx, ly0 + by, 2, 2, C_WHITE)


def render_idle_read(c: SpriteCanvas, ox: int, oy: int, frame: int) -> None:
    """Idle reading: CRT displays scrolling sage-green text lines with scanning highlight."""
    lx0, ly0 = c.stamp_logo(
        ox,
        oy,
        dy=1 if frame == 2 else 0,
        clear_face=True,
        antenna_shift_x=(0, 0, 1, 0)[frame],
    )
    # Focused half-lidded eyes glancing left-to-right across the text
    scan_dx = (-1, 0, 1, 0)[frame]
    c.rect(lx0 + 13 + scan_dx, ly0 + 27, 4, 2, C_IDLE_EYE)
    c.rect(lx0 + 26 + scan_dx, ly0 + 27, 4, 2, C_IDLE_EYE)
    c.pixel(lx0 + 14 + scan_dx, ly0 + 27, C_BODY_HI)
    c.pixel(lx0 + 27 + scan_dx, ly0 + 27, C_BODY_HI)

    # Three scrolling text lines along the lower CRT with a bright reading cursor
    line_specs = (
        (31, 14, 0),
        (34, 18, 1),
        (37, 12, 2),
    )
    active_line = frame % 3
    for ly, lw, idx in line_specs:
        col = C_IDLE_EYE if idx == active_line else C_SIDE_MID
        c.rect(lx0 + 12, ly0 + ly, lw, 2, col)
        # Subtle word gap
        if lw > 8:
            c.rect(lx0 + 18, ly0 + ly, 1, 2, C_SCREEN)
    cursor_x = lx0 + 13 + (frame * 4)
    cursor_y = ly0 + line_specs[active_line][0]
    c.rect(cursor_x, cursor_y, 3, 2, C_WHITE)


def render_idle_look(c: SpriteCanvas, ox: int, oy: int, frame: int) -> None:
    """Idle look-around: curious glances left, right, up, then back to center."""
    antenna_shift = (-1, 1, 0, 0)[frame]
    lx0, ly0 = c.stamp_logo(
        ox,
        oy,
        dy=-1 if frame == 2 else 0,
        antenna_color=C_BODY_HI if frame == 2 else None,
        antenna_shift_x=antenna_shift,
        clear_face=True,
    )
    if frame == 0:
        c.eyes_open(lx0, ly0, C_IDLE_EYE, dx=-2)
        c.mouth_smile(lx0, ly0, C_IDLE_EYE)
    elif frame == 1:
        c.eyes_open(lx0, ly0, C_IDLE_EYE, dx=2)
        c.mouth_smile(lx0, ly0, C_IDLE_EYE)
    elif frame == 2:
        c.eyes_open(lx0, ly0, C_IDLE_EYE, dy=-1)
        c.mouth_o(lx0, ly0, C_IDLE_EYE)
    else:
        c.eyes_open(lx0, ly0, C_IDLE_EYE)
        c.mouth_smile(lx0, ly0, C_IDLE_EYE)


def render_idle_music(c: SpriteCanvas, ox: int, oy: int, frame: int) -> None:
    """Idle music vibe: happy rhythmic head-bob with floating pixel music notes."""
    bob = (0, -2, 0, -2)[frame]
    lx0, ly0 = c.stamp_logo(
        ox,
        oy,
        dy=bob,
        antenna_color=C_BODY_HI if frame % 2 == 1 else C_IDLE_EYE,
        antenna_shift_x=(-1, 1, -1, 1)[frame],
        clear_face=True,
        show_shadow=(bob < 0),
    )
    c.eyes_happy(lx0, ly0, C_IDLE_EYE)
    if frame % 2 == 1:
        c.mouth_big_grin(lx0, ly0, C_IDLE_EYE)
    else:
        c.mouth_smile(lx0, ly0, C_IDLE_EYE)
    # Floating pixel music note bobbing beside the antenna
    nx, ny = ((62, 16), (65, 11), (63, 14), (66, 8))[frame]
    c.note_glyph(ox, oy, nx, ny, C_BODY_HI if frame % 2 == 1 else C_IDLE_EYE)
    if frame in (1, 3):
        c.star(ox, oy, 10, 16 if frame == 1 else 12, C_IDLE_EYE)


def render_idle_stretch(c: SpriteCanvas, ox: int, oy: int, frame: int) -> None:
    """Idle stretch & hop: cozy crouch, energetic upward stretch with raised arm, soft landing."""
    dy = (2, -3, -2, 0)[frame]
    raised = frame in (1, 2)
    lx0, ly0 = c.stamp_logo(
        ox,
        oy,
        dy=dy,
        antenna_color=C_BODY_HI if raised else None,
        clear_face=True,
        hide_right_arm=raised,
        show_shadow=raised,
    )
    if frame == 0:
        c.eyes_half(lx0, ly0, C_IDLE_EYE)
        c.mouth_flat(lx0, ly0, C_IDLE_EYE)
    elif raised:
        c.draw_waving_right_arm(lx0, ly0, 1 if frame == 1 else 0, motion_color=C_IDLE_EYE)
        c.eyes_happy(lx0, ly0, C_IDLE_EYE)
        c.mouth_big_grin(lx0, ly0, C_IDLE_EYE)
        c.star(ox, oy, 11, 10 if frame == 1 else 13, C_BODY_HI)
    else:
        c.eyes_open(lx0, ly0, C_IDLE_EYE)
        c.mouth_smile(lx0, ly0, C_IDLE_EYE)


def render_idle_sleep(c: SpriteCanvas, ox: int, oy: int, frame: int) -> None:
    lx0, ly0 = c.stamp_logo(
        ox,
        oy,
        dy=2 if frame in (0, 1) else 3,
        antenna_color=C_SLEEP_ANTENNA,
        glint_color=C_SIDE_MID,
        clear_face=True,
        tuck_feet=True,
    )
    c.eyes_slit(lx0, ly0, C_IDLE_EYE)
    c.mouth_flat(lx0, ly0, C_IDLE_EYE)
    zx, zy = ((64, 18), (66, 13), (68, 8), (70, 4))[frame]
    c.z_glyph(ox, oy, zx, zy, C_BODY_HI)


def render_idle_wake(c: SpriteCanvas, ox: int, oy: int, frame: int) -> None:
    lx0, ly0 = c.stamp_logo(
        ox,
        oy,
        dy=(2, 1, -2, 0)[frame],
        antenna_color=C_IDLE_EYE if frame >= 2 else C_SIDE_MID,
        clear_face=True,
    )
    if frame == 0:
        c.eyes_slit(lx0, ly0, C_IDLE_EYE)
        c.mouth_flat(lx0, ly0, C_IDLE_EYE)
    elif frame == 1:
        c.eyes_half(lx0, ly0, C_IDLE_EYE)
        c.mouth_o(lx0, ly0, C_IDLE_EYE)
    else:
        c.eyes_open(lx0, ly0, C_IDLE_EYE)
        c.mouth_smile(lx0, ly0, C_IDLE_EYE)
        if frame == 2:
            c.star(ox, oy, 10, 14, C_BODY_HI)


def render_running(c: SpriteCanvas, ox: int, oy: int, frame: int) -> None:
    """Base running state: retro CRT processing/loading bar + animated spinner on-screen."""
    lx0, ly0 = c.running_body(ox, oy, frame)
    # Rotating 4-segment pixel spinner in upper-center of CRT
    cx, cy = lx0 + 21, ly0 + 29
    seg_coords = (
        (cx, cy - 2),     # top
        (cx + 2, cy),     # right
        (cx, cy + 2),     # bottom
        (cx - 2, cy),     # left
    )
    for idx, (sx, sy) in enumerate(seg_coords):
        if idx == frame:
            c.rect(sx, sy, 2, 2, C_WHITE)
        elif idx == (frame - 1) % 4:
            c.rect(sx, sy, 2, 2, C_RUN_PULSE)
        else:
            c.rect(sx, sy, 2, 2, C_SIDE_DARK)
    # Chunky retro progress bar along lower CRT
    c.rect(lx0 + 12, ly0 + 35, 20, 4, C_SCREEN_DARK)
    fill_blocks = frame + 1
    for b in range(fill_blocks):
        bx = lx0 + 13 + b * 4 + b
        c.rect(bx, ly0 + 36, 3, 2, C_RUN_PULSE if b == fill_blocks - 1 else C_RUN_EYE)


def render_running_typing(c: SpriteCanvas, ox: int, oy: int, frame: int) -> None:
    """CRT terminal outputting text left-to-right, line by line, with a blinking block cursor."""
    lx0, ly0 = c.running_body(ox, oy, frame)
    # 4 terminal lines (y = 27, 30, 33, 36) typing progressively left-to-right
    # Each line has a dim prompt pip + segmented text bars; active line ends with bright cursor
    line_ys = (27, 30, 33, 36)
    line_lengths = (
        (9, 0, 0, 0),    # frame 0: line 1 typing
        (16, 7, 0, 0),   # frame 1: line 1 done, line 2 typing
        (16, 14, 10, 0), # frame 2: lines 1-2 done, line 3 typing
        (16, 14, 15, 8), # frame 3: lines 1-3 done, line 4 typing
    )[frame]
    active_line = frame

    for idx, (ly, length) in enumerate(zip(line_ys, line_lengths)):
        if length <= 0:
            continue
        # Prompt chevron pip on left
        c.rect(lx0 + 12, ly0 + ly, 2, 2, C_RUN_PULSE if idx == active_line else C_SIDE_MID)
        # Word-like pixel segments across the line
        text_col = C_RUN_PULSE if idx == active_line else C_RUN_EYE
        for px_i in range(length):
            # Small 1px word gaps every 5-6px for authentic code/text look
            if px_i in (5, 11):
                continue
            c.rect(lx0 + 15 + px_i, ly0 + ly, 1, 2, text_col)
        # Bright blinking block cursor at tip of active line
        if idx == active_line:
            cur_x = min(lx0 + 30, lx0 + 15 + length + 1)
            c.rect(cur_x, ly0 + ly, 2, 2, C_WHITE)


def render_running_searching(c: SpriteCanvas, ox: int, oy: int, frame: int) -> None:
    """CRT radar / magnifying-reticle sweep directly on the monitor screen (no external props)."""
    lx0, ly0 = c.running_body(ox, oy, frame)
    # Subtle dim file/code lines in background of the CRT being scanned
    for bg_y, bg_w in ((27, 14), (30, 18), (33, 12), (36, 16)):
        c.rect(lx0 + 13, ly0 + bg_y, bg_w, 1, C_SIDE_DARK)

    # Moving on-screen amber magnifying glass / target reticle sweeping 4 positions
    reticle_pos = (
        (13, 26),  # top-left
        (23, 27),  # top-right
        (22, 32),  # bottom-right
        (14, 31),  # bottom-left
    )[frame]
    rx, ry = lx0 + reticle_pos[0], ly0 + reticle_pos[1]
    # 7x7 bright amber lens ring
    c.rect(rx + 1, ry, 5, 1, C_RUN_PULSE)
    c.rect(rx + 1, ry + 6, 5, 1, C_RUN_PULSE)
    c.rect(rx, ry + 1, 1, 5, C_RUN_PULSE)
    c.rect(rx + 6, ry + 1, 1, 5, C_RUN_PULSE)
    # Highlighted matched data + lens glint inside reticle
    c.rect(rx + 2, ry + 2, 2, 1, C_WHITE)
    c.rect(rx + 2, ry + 4, 3, 1, C_RUN_EYE)
    # Short diagonal lens handle (stays inside CRT bounds)
    c.pixel(rx + 6, ry + 6, C_RUN_EYE)
    c.pixel(rx + 7, ry + 7, C_RUN_EYE)


def render_running_pondering(c: SpriteCanvas, ox: int, oy: int, frame: int) -> None:
    """Expressive CRT thinking face: asymmetric squinting 'hmm' eyes + on-screen pulsing ellipsis."""
    lx0, ly0 = c.running_body(ox, oy, frame)
    # Asymmetric "hmm..." pondering eyes:
    # Left eye squinted/thoughtful, right eye wide looking up-right (shifts gently on frame 2)
    look_dx = 1 if frame in (1, 2) else 0
    # Left squinted eye (narrower, slightly lower brow)
    c.rect(lx0 + 12 + look_dx, ly0 + 29, 5, 3, C_RUN_EYE)
    c.rect(lx0 + 12 + look_dx, ly0 + 28, 5, 1, C_SCREEN)  # flat thoughtful brow
    c.pixel(lx0 + 13 + look_dx, ly0 + 29, C_WHITE)
    # Right wide raised eye looking upward
    c.rect(lx0 + 26 + look_dx, ly0 + 26, 3, 1, C_RUN_EYE)
    c.rect(lx0 + 25 + look_dx, ly0 + 27, 5, 5, C_RUN_EYE)
    c.rect(lx0 + 26 + look_dx, ly0 + 27, 2, 2, C_WHITE)

    # Thoughtful slightly off-center crooked/wavy "hmm" mouth
    c.rect(lx0 + 18, ly0 + 34, 3, 1, C_RUN_EYE)
    c.rect(lx0 + 21, ly0 + 33, 3, 1, C_RUN_EYE)

    # Pulsing 3-dot thinking ellipsis along bottom of CRT screen
    for d in range(3):
        dot_x = lx0 + 16 + d * 4
        dot_y = ly0 + 37
        active = (frame == d) or (frame == 3 and d == 1)
        c.rect(dot_x, dot_y, 2, 2, C_WHITE if active else C_RUN_PULSE if d <= frame else C_SIDE_DARK)


def render_attention(c: SpriteCanvas, ox: int, oy: int, frame: int) -> None:
    """Base attention state: ringing alarm bell directly on the CRT screen."""
    lx0, ly0 = c.stamp_logo(
        ox,
        oy,
        dy=-2 if frame in (1, 3) else 0,
        antenna_color=C_ATTN_EXCL if frame % 2 == 0 else C_WHITE,
        glint_color=C_ATTN_EYE,
        clear_face=True,
    )
    c.crt_alarm_bell(lx0, ly0, frame)


def render_attention_wave(c: SpriteCanvas, ox: int, oy: int, frame: int) -> None:
    """Attention wave: right arm raised high waving back and forth with ringing CRT alarm bell."""
    lx0, ly0 = c.stamp_logo(
        ox,
        oy,
        dy=-2 if frame in (1, 3) else 0,
        antenna_color=C_ATTN_EXCL if frame % 2 == 0 else C_WHITE,
        antenna_shift_x=(-1, 1, -1, 1)[frame],
        glint_color=C_ATTN_EYE,
        clear_face=True,
        hide_right_arm=True,
    )
    c.crt_alarm_bell(lx0, ly0, frame)
    c.draw_waving_right_arm(lx0, ly0, frame)


def render_attention_bounce(c: SpriteCanvas, ox: int, oy: int, frame: int) -> None:
    """Escalated attention bounce: energetic hop with ringing CRT alarm bell."""
    lx0, ly0 = c.stamp_logo(
        ox,
        oy,
        dy=(2, -6, -4, 0)[frame],
        antenna_color=C_ATTN_EXCL if frame % 2 == 0 else C_WHITE,
        glint_color=C_ATTN_EYE,
        clear_face=True,
        show_shadow=True,
    )
    c.crt_alarm_bell(lx0, ly0, frame)
    if frame == 0:
        c.rect(ox + 14, oy + 72, 6, 2, C_DUST)
        c.rect(ox + 60, oy + 72, 6, 2, C_DUST)


def render_unread_outcome(c: SpriteCanvas, ox: int, oy: int, frame: int) -> None:
    lx0, ly0 = c.stamp_logo(
        ox,
        oy,
        dy=0 if frame in (0, 1) else -2,
        antenna_color=C_UNREAD_STAR,
        glint_color=C_UNREAD_STAR,
        clear_face=True,
    )
    c.eyes_happy(lx0, ly0, C_UNREAD_EYE)
    c.mouth_big_grin(lx0, ly0, C_UNREAD_EYE)
    sx, sy = ((69, 18), (71, 14), (69, 11), (67, 15))[frame]
    c.star(ox, oy, sx, sy, C_UNREAD_STAR)


def render_unread_outcome_celebrate(c: SpriteCanvas, ox: int, oy: int, frame: int) -> None:
    """One-shot celebration: crisp emerald pixel thumbs-up directly on the CRT screen."""
    lx0, ly0 = c.stamp_logo(
        ox,
        oy,
        dy=(0, -4, -3, 0)[frame],
        antenna_color=C_GOLD if frame % 2 == 1 else C_UNREAD_STAR,
        glint_color=C_UNREAD_STAR,
        clear_face=True,
    )
    # Pixel thumbs-up centered on CRT (lx=11..32, ly=26..39), gently bobbing up on frames 1-2
    ty = ly0 + (27 if frame in (1, 2) else 28)
    tx = lx0 + 16
    # Wrist cuff (left side)
    c.rect(tx, ty + 5, 3, 5, C_UNREAD_EYE)
    c.rect(tx + 1, ty + 6, 1, 3, C_SIDE_DARK)
    # Raised thumb
    c.rect(tx + 5, ty, 2, 4, C_UNREAD_STAR)
    c.rect(tx + 6, ty + 1, 1, 2, C_WHITE)
    c.rect(tx + 4, ty + 3, 2, 2, C_UNREAD_STAR)
    # Fist / fingers (right side)
    c.rect(tx + 4, ty + 4, 6, 6, C_UNREAD_STAR)
    c.rect(tx + 9, ty + 5, 1, 4, C_UNREAD_EYE)
    # Finger ridges for crisp silhouette
    c.pixel(tx + 8, ty + 6, C_SCREEN)
    c.pixel(tx + 8, ty + 8, C_SCREEN)
    # Subtle on-screen sparkle pip on peak frames
    if frame in (1, 2):
        c.pixel(lx0 + 29, ly0 + 27, C_GOLD)
        c.pixel(lx0 + 28, ly0 + 28, C_WHITE)
        c.pixel(lx0 + 13, ly0 + 29, C_UNREAD_STAR)


def render_failed(c: SpriteCanvas, ox: int, oy: int, frame: int) -> None:
    lx0, ly0 = c.stamp_logo(
        ox,
        oy,
        dy=0,
        antenna_color=C_FAIL_EYE if frame % 2 == 0 else C_SIDE_DARK,
        glint_color=C_FAIL_EYE,
        clear_face=True,
    )
    c.eyes_x(lx0, ly0, C_FAIL_EYE)
    c.mouth_frown(lx0, ly0, C_FAIL_EYE)
    if frame in (1, 3):
        c.rect(ox + 9, oy + 32, 3, 3, C_FAIL_EYE)
        c.rect(ox + 7, oy + 30, 2, 2, C_WHITE)


def render_failed_dizzy(c: SpriteCanvas, ox: int, oy: int, frame: int) -> None:
    lx0, ly0 = c.stamp_logo(
        ox,
        oy,
        dy=(0, 2, 0, -1)[frame],
        antenna_color=C_FAIL_EYE if frame % 2 == 0 else C_GOLD,
        antenna_shift_x=(-2, 0, 2, 0)[frame],
        glint_color=C_FAIL_EYE,
        clear_face=True,
    )
    if frame % 2 == 0:
        c.eyes_x(lx0, ly0, C_FAIL_EYE)
    else:
        c.rect(lx0 + 12, ly0 + 29, 5, 5, C_FAIL_EYE)
        c.rect(lx0 + 26, ly0 + 31, 5, 5, C_FAIL_EYE)
        c.rect(lx0 + 14, ly0 + 31, 2, 2, C_WHITE)
        c.rect(lx0 + 27, ly0 + 32, 2, 2, C_WHITE)
    c.mouth_frown(lx0, ly0, C_FAIL_EYE)
    orbit = ((16, 10), (36, 5), (56, 10), (36, 14))
    sx, sy = orbit[frame]
    sx2, sy2 = orbit[(frame + 2) % 4]
    c.rect(ox + sx, oy + sy, 4, 4, C_GOLD)
    c.rect(ox + sx2, oy + sy2, 4, 4, C_FAIL_EYE)


def render_pet_drag(c: SpriteCanvas, ox: int, oy: int, frame: int) -> None:
    """Picked up from behind: subtle forward lean with weightless drooping arms and dangling legs."""
    sway = (-2, -1, 1, 0)[frame]
    bob = -5 if frame % 2 == 0 else -4
    lx0, ly0 = c.stamp_logo(
        ox,
        oy,
        dy=bob,
        antenna_shift_x=sway // 2,
        clear_face=True,
        hide_left_arm=True,
        hide_right_arm=True,
        hide_feet=True,
        forward_lean=True,
    )

    # Drooping weightless left arm (shifted down +4px, hanging loosely forward)
    arm_sway = (-1, 0, 1, 0)[frame]
    for ly in range(LEFT_ARM_Y[0], LEFT_ARM_Y[1] + 1):
        for lx in range(0, LEFT_ARM_MAX_X + 2):
            px = c.logo[ly][lx]
            if px[3] != 0:
                c.pixel(lx0 + lx + arm_sway, ly0 + ly + 4, px)

    # Drooping weightless right arm (shifted down +4px, hanging loosely)
    for ly in range(RIGHT_ARM_Y[0], RIGHT_ARM_Y[1] + 1):
        for lx in range(RIGHT_ARM_MIN_X, LOGO_W):
            px = c.logo[ly][lx]
            if px[3] != 0:
                c.pixel(lx0 + lx + 1 + arm_sway, ly0 + ly + 4, px)

    # Elongated weightless dangling feet (stretched 3px longer + gentle pendulum sway)
    for ly in range(FEET_MIN_Y, LOGO_H):
        extra_y = 0 if ly < 57 else 2
        for lx in range(10, RIGHT_ARM_MIN_X):
            px = c.logo[ly][lx]
            if px[3] != 0:
                c.pixel(lx0 + lx + 1 + sway, ly0 + ly + extra_y, px)
                if ly in (56, 57):
                    c.pixel(lx0 + lx + 1 + sway, ly0 + ly + 1, px)
                    c.pixel(lx0 + lx + 1 + sway, ly0 + ly + 2, px)

    # Wide downward-looking eyes + surprised 'o' mouth
    c.eyes_open(lx0, ly0, C_IDLE_EYE, dy=1)
    c.mouth_o(lx0, ly0, C_IDLE_EYE, dy=1)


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
    StateSpec("idle:fidget", {"fps": 5, "loop": False, "next": "idle"}, render_idle_fidget),
    StateSpec("idle:sleep", {"fps": 2, "loop": True, "loopDelayMs": 400}, render_idle_sleep),
    StateSpec("idle:wake", {"frameDurations": [110, 90, 90, 120], "loop": False, "next": "idle"}, render_idle_wake),
    StateSpec("running:typing", {"fps": 8, "loop": True}, render_running_typing),
    StateSpec("running:searching", {"fps": 6, "loop": True}, render_running_searching),
    StateSpec("running:pondering", {"fps": 4, "loop": True}, render_running_pondering),
    StateSpec("attention:wave", {"fps": 6, "loop": True}, render_attention_wave),
    StateSpec("attention:bounce", {"fps": 7, "loop": True}, render_attention_bounce),
    StateSpec(
        "unread_outcome:celebrate",
        {"frameDurations": [100, 110, 110, 140], "loop": False, "next": "unread_outcome"},
        render_unread_outcome_celebrate,
    ),
    StateSpec("failed:dizzy", {"frameDurations": [110, 110, 110, 140], "loop": False, "next": "failed"}, render_failed_dizzy),
    StateSpec("pet:drag", {"fps": 6, "loop": True}, render_pet_drag),
    StateSpec("idle:read", {"fps": 4, "loop": True}, render_idle_read),
    StateSpec("idle:look", {"fps": 3, "loop": False, "next": "idle"}, render_idle_look),
    StateSpec("idle:music", {"fps": 5, "loop": False, "next": "idle"}, render_idle_music),
    StateSpec("idle:stretch", {"fps": 4, "loop": False, "next": "idle"}, render_idle_stretch),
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
        "description": "Original pixel-art Starter Tomigarchy with live sub-state animations",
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


def generate_starter_spritesheet(output_path: Path, logo_path: Path) -> None:
    logo_grid = load_logo_logical_grid(logo_path)
    canvas = SpriteCanvas(WIDTH, HEIGHT, logo_grid)
    for row_idx, spec in enumerate(STATE_SPECS):
        for col_idx in range(FRAMES_PER_ROW):
            spec.renderer(canvas, col_idx * FRAME_WIDTH, row_idx * FRAME_HEIGHT, col_idx)

    write_rgba_png(output_path, WIDTH, HEIGHT, canvas.grid)
    print(f"Generated {WIDTH}x{HEIGHT} ({len(STATE_SPECS)} rows) sprite sheet at {output_path}")


def write_starter_pack(pack_dir: Path, logo_path: Path, schema_ref: str = "../schema.json") -> None:
    pack_dir.mkdir(parents=True, exist_ok=True)
    generate_starter_spritesheet(pack_dir / "sprites.png", logo_path=logo_path)
    manifest = build_starter_manifest(schema_ref=schema_ref)
    manifest_path = pack_dir / "avatar.json"
    manifest_path.write_text(json.dumps(manifest, indent=2) + "\n", encoding="utf-8")
    print(f"Generated starter manifest at {manifest_path}")


def main() -> None:
    repo_root = Path(__file__).resolve().parent.parent
    logo_path = repo_root / "assets" / "logo.png"
    if len(sys.argv) > 1:
        arg = Path(sys.argv[1])
        if arg.suffix.lower() == ".png":
            generate_starter_spritesheet(arg, logo_path=logo_path)
        else:
            write_starter_pack(arg, logo_path=logo_path)
        return

    write_starter_pack(repo_root / "avatars" / "starter", logo_path=logo_path, schema_ref="../schema.json")
    write_starter_pack(repo_root / "plugin" / "avatars" / "starter", logo_path=logo_path, schema_ref="../schema.json")


if __name__ == "__main__":
    main()
