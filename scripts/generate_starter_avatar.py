#!/usr/bin/env python3
"""
Generate the bundled starter avatar sprite sheet for Tomigarchy Sentinel.
Outputs a 128x192 RGBA PNG (4 frames x 32px wide, 6 rows x 32px high).
Rows:
  0: idle (4 frames)
  1: running (4 frames)
  2: attention (4 frames)
  3: unread (4 frames)
  4: failed (4 frames)
  5: stale (4 frames)
License: CC0-1.0
"""
from pathlib import Path
import struct
import sys
import zlib

WIDTH = 128
HEIGHT = 192
FRAME_WIDTH = 32
FRAME_HEIGHT = 32

def create_png_chunk(chunk_type: bytes, data: bytes) -> bytes:
    length = len(data)
    crc = zlib.crc32(chunk_type + data) & 0xffffffff
    return struct.pack('>I', length) + chunk_type + data + struct.pack('>I', crc)

def write_rgba_png(output_path: Path, width: int, height: int, pixels: list[list[tuple[int, int, int, int]]]):
    raw_data = bytearray()
    for row in range(height):
        raw_data.append(0)  # filter type 0 (None)
        for col in range(width):
            r, g, b, a = pixels[row][col]
            raw_data.extend((r, g, b, a))

    compressed = zlib.compress(bytes(raw_data), level=9)

    png = bytearray(b'\x89PNG\r\n\x1a\n')
    ihdr = struct.pack('>IIBBBBB', width, height, 8, 6, 0, 0, 0)
    png.extend(create_png_chunk(b'IHDR', ihdr))
    png.extend(create_png_chunk(b'IDAT', compressed))
    png.extend(create_png_chunk(b'IEND', b''))

    output_path.parent.mkdir(parents=True, exist_ok=True)
    output_path.write_bytes(png)

def generate_sentinel_spritesheet(output_path: Path):
    # Initialize empty transparent grid
    grid = [[(0, 0, 0, 0) for _ in range(WIDTH)] for _ in range(HEIGHT)]

    # Color constants
    C_OUTLINE = (15, 23, 42, 255)       # Slate 900
    C_BODY = (14, 165, 233, 255)        # Sky 500
    C_BODY_SHADOW = (2, 132, 199, 255)  # Sky 600
    C_BODY_HIGHLIGHT = (186, 230, 253, 255) # Sky 200
    C_FACE = (15, 23, 42, 240)          # Dark faceplate
    C_WHITE = (255, 255, 255, 255)
    
    # State-specific accents
    C_IDLE_EYE = (56, 189, 248, 255)    # Sky 400
    C_RUN_EYE = (245, 158, 11, 255)     # Amber 500
    C_RUN_PULSE = (251, 191, 36, 255)   # Amber 400
    C_ATTN_EYE = (244, 63, 94, 255)     # Rose 500
    C_ATTN_EXCL = (239, 68, 68, 255)    # Red 500
    C_UNREAD_EYE = (16, 185, 129, 255)  # Emerald 500
    C_UNREAD_STAR = (52, 211, 153, 255) # Emerald 400
    C_FAIL_EYE = (225, 29, 72, 255)     # Rose 600
    C_STALE_EYE = (100, 116, 139, 255)  # Slate 500
    C_STALE_ZZZ = (148, 163, 184, 255)  # Slate 400

    def draw_pixel(gx, gy, color):
        if 0 <= gx < WIDTH and 0 <= gy < HEIGHT:
            grid[gy][gx] = color

    def draw_rect(gx, gy, w, h, color):
        for y in range(gy, gy + h):
            for x in range(gx, gx + w):
                draw_pixel(x, y, color)

    def draw_robot(ox, oy, state, frame):
        # Center of robot at (ox + 16, oy + 16)
        # Vertical bobbing
        bob = 0
        if state == "idle":
            bob = 0 if frame in (0, 2) else 1
        elif state == "running":
            bob = 1 if frame in (1, 3) else 0
        elif state == "attention":
            bob = -1 if frame in (1, 3) else 0
        elif state == "unread":
            bob = 0 if frame in (0, 1) else -1
        elif state == "stale":
            bob = 1

        cy = oy + bob

        # Antenna
        draw_rect(ox + 15, cy + 4, 2, 4, C_OUTLINE)
        antenna_color = C_BODY
        if state == "attention":
            antenna_color = C_ATTN_EXCL if frame % 2 == 0 else C_WHITE
        elif state == "running":
            antenna_color = C_RUN_PULSE if frame % 2 == 1 else C_RUN_EYE
        elif state == "unread":
            antenna_color = C_UNREAD_STAR
        draw_rect(ox + 14, cy + 2, 4, 3, antenna_color)
        draw_rect(ox + 15, cy + 3, 2, 1, C_WHITE)

        # Head / Body Dome
        # Outer outline
        draw_rect(ox + 9, cy + 7, 14, 16, C_OUTLINE)
        draw_rect(ox + 8, cy + 9, 16, 12, C_OUTLINE)
        # Body fill
        draw_rect(ox + 10, cy + 8, 12, 14, C_BODY)
        draw_rect(ox + 9, cy + 10, 14, 10, C_BODY)
        # Highlight and shadow
        draw_rect(ox + 10, cy + 8, 12, 1, C_BODY_HIGHLIGHT)
        draw_rect(ox + 9, cy + 9, 2, 10, C_BODY_HIGHLIGHT)
        draw_rect(ox + 21, cy + 9, 2, 10, C_BODY_SHADOW)
        draw_rect(ox + 10, cy + 21, 12, 1, C_BODY_SHADOW)

        # Visor / Face screen
        draw_rect(ox + 11, cy + 11, 10, 7, C_OUTLINE)
        draw_rect(ox + 12, cy + 12, 8, 5, C_FACE)

        # State-specific eyes & accessories
        if state == "idle":
            if frame == 2:
                # Blink
                draw_rect(ox + 13, cy + 14, 2, 1, C_IDLE_EYE)
                draw_rect(ox + 17, cy + 14, 2, 1, C_IDLE_EYE)
            else:
                draw_rect(ox + 13, cy + 13, 2, 3, C_IDLE_EYE)
                draw_rect(ox + 17, cy + 13, 2, 3, C_IDLE_EYE)
                draw_pixel(ox + 13, cy + 13, C_WHITE)
                draw_pixel(ox + 17, cy + 13, C_WHITE)

        elif state == "running":
            # Scanning visor line & wheels/jets
            scan_col = 13 + frame
            draw_rect(ox + 13, cy + 13, 6, 3, (30, 41, 59, 255))
            draw_pixel(ox + scan_col, cy + 14, C_RUN_EYE)
            draw_pixel(ox + scan_col, cy + 13, C_RUN_PULSE)
            # Thruster sparks
            jet_y = cy + 24
            draw_rect(ox + 14, jet_y, 4, 2 + (frame % 2) * 2, C_RUN_PULSE)
            draw_rect(ox + 15, jet_y, 2, 1 + (frame % 2) * 2, C_WHITE)

        elif state == "attention":
            # Alert wide eyes
            draw_rect(ox + 13, cy + 13, 2, 3, C_ATTN_EYE)
            draw_rect(ox + 17, cy + 13, 2, 3, C_ATTN_EYE)
            draw_pixel(ox + 13, cy + 13, C_WHITE)
            draw_pixel(ox + 17, cy + 13, C_WHITE)
            # Exclamation above head
            if frame in (1, 2, 3):
                draw_rect(ox + 24, cy + 2, 2, 4, C_ATTN_EXCL)
                draw_rect(ox + 24, cy + 7, 2, 1, C_ATTN_EXCL)

        elif state == "unread":
            # Happy smiling visor eyes
            draw_pixel(ox + 13, cy + 14, C_UNREAD_EYE)
            draw_pixel(ox + 14, cy + 13, C_UNREAD_EYE)
            draw_pixel(ox + 17, cy + 13, C_UNREAD_EYE)
            draw_pixel(ox + 18, cy + 14, C_UNREAD_EYE)
            # Star sparkle floating beside
            star_offsets = [(24, 6), (25, 4), (24, 3), (23, 5)]
            sx, sy = star_offsets[frame]
            draw_pixel(ox + sx, cy + sy, C_WHITE)
            draw_pixel(ox + sx - 1, cy + sy, C_UNREAD_STAR)
            draw_pixel(ox + sx + 1, cy + sy, C_UNREAD_STAR)
            draw_pixel(ox + sx, cy + sy - 1, C_UNREAD_STAR)
            draw_pixel(ox + sx, cy + sy + 1, C_UNREAD_STAR)

        elif state == "failed":
            # X eyes
            draw_pixel(ox + 13, cy + 13, C_FAIL_EYE)
            draw_pixel(ox + 14, cy + 14, C_FAIL_EYE)
            draw_pixel(ox + 13, cy + 15, C_FAIL_EYE)
            draw_pixel(ox + 17, cy + 13, C_FAIL_EYE)
            draw_pixel(ox + 18, cy + 14, C_FAIL_EYE)
            draw_pixel(ox + 17, cy + 15, C_FAIL_EYE)
            # Spark glitch
            if frame in (1, 3):
                draw_pixel(ox + 7, cy + 12, C_FAIL_EYE)
                draw_pixel(ox + 6, cy + 11, C_WHITE)

        elif state == "stale":
            # Sleeping dashed eyes
            draw_rect(ox + 13, cy + 14, 2, 1, C_STALE_EYE)
            draw_rect(ox + 17, cy + 14, 2, 1, C_STALE_EYE)
            # Floating Z's
            z_pos = [(24, 8), (25, 6), (26, 4), (27, 2)]
            zx, zy = z_pos[frame]
            draw_pixel(ox + zx, cy + zy, C_STALE_ZZZ)
            draw_pixel(ox + zx + 1, cy + zy, C_STALE_ZZZ)
            draw_pixel(ox + zx + 1, cy + zy + 1, C_STALE_ZZZ)
            draw_pixel(ox + zx, cy + zy + 2, C_STALE_ZZZ)
            draw_pixel(ox + zx + 1, cy + zy + 2, C_STALE_ZZZ)

        # Hover base / shadow underneath
        hover_shadow_w = 8 if bob == 0 else 6
        hover_shadow_x = ox + 16 - hover_shadow_w // 2
        draw_rect(hover_shadow_x, oy + 28, hover_shadow_w, 1, (15, 23, 42, 70))

    states = ["idle", "running", "attention", "unread", "failed", "stale"]
    for row_idx, state_name in enumerate(states):
        for col_idx in range(4):
            ox = col_idx * FRAME_WIDTH
            oy = row_idx * FRAME_HEIGHT
            draw_robot(ox, oy, state_name, col_idx)

    write_rgba_png(output_path, WIDTH, HEIGHT, grid)
    print(f"Generated {WIDTH}x{HEIGHT} sprite sheet at {output_path}")

if __name__ == "__main__":
    out = Path(sys.argv[1]) if len(sys.argv) > 1 else Path("avatars/starter/sprites.png")
    generate_sentinel_spritesheet(out)
