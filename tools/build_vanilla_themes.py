#!/usr/bin/env python3
"""Build the multi-game HUD actionbar button and the Classic EE theme skins.

Generates:
  1. buffbot/BFBOTAB.BAM (54x54 BAM V1, 3 cycles x 2 frames:
     cycle 0 = BG1 cool blue-grey granite,
     cycle 1 = BG2/EET/IWD warm sandstone + bronze/bone relief gears,
     cycle 2 = SoD dark iron + pewter relief gears;
     frame 1 adds recessed press + glowing orange-red selection border).
  2. Classic EE control/frame skins (cycles 4..6 on BFBPLAT, BFBTAB, BFBCAST,
     BFBSEAR, BFBCORN, BFBRAH, BFBRAV, plus BFBCHK4..6.BAM and
     buffbot/visual/MOS88994..88996.PVRZ):
     - Skin 4 (vbg2, MOS88994): Warm Original BG2:EE sandstone + ruby + leather/gold
     - Skin 5 (vbg1, MOS88995): Classic BG1:EE blue-grey granite + sapphire + walnut/gold
     - Skin 6 (vsod, MOS88996): Classic SoD obsidian dragon-iron + ember + charcoal/bronze
"""

from __future__ import annotations

import argparse
import math
import struct
import sys
from pathlib import Path

from PIL import Image, ImageDraw

ROOT = Path(__file__).resolve().parents[1]
BUFFBOT = ROOT / "buffbot"
VISUAL = BUFFBOT / "visual"
DEFAULT_ASSETS_DIR = ROOT / "assets" / "themes"

sys.path.insert(0, str(ROOT / "tools"))
import extract_bamv2 as eb  # noqa: E402
import png_to_pvrz as p2p   # noqa: E402


# ---------------------------------------------------------------------------
# Color / image helpers
# ---------------------------------------------------------------------------

def _clamp(v: float) -> int:
    return max(0, min(255, int(round(v))))


def _lerp_rgb(a: tuple[int, int, int], b: tuple[int, int, int], t: float) -> tuple[int, int, int]:
    t = max(0.0, min(1.0, t))
    return (
        _clamp(a[0] + (b[0] - a[0]) * t),
        _clamp(a[1] + (b[1] - a[1]) * t),
        _clamp(a[2] + (b[2] - a[2]) * t),
    )


def _scale_rgb(
    c: tuple[int, int, int],
    f: float,
    add: tuple[int, int, int] = (0, 0, 0),
) -> tuple[int, int, int]:
    return (
        _clamp(c[0] * f + add[0]),
        _clamp(c[1] * f + add[1]),
        _clamp(c[2] * f + add[2]),
    )


def _load_textures(assets_dir: Path) -> dict[str, Image.Image]:
    return {
        "leather": Image.open(assets_dir / "vanilla_leather.png").convert("RGBA"),
        "sandstone": Image.open(assets_dir / "vanilla_sandstone.png").convert("RGBA"),
        "granite": Image.open(assets_dir / "vanilla_blue_granite.png").convert("RGBA"),
        "obsidian": Image.open(assets_dir / "vanilla_obsidian_iron.png").convert("RGBA"),
    }


def _sample_patch(tex: Image.Image, w: int, h: int, ox: int = 0, oy: int = 0) -> Image.Image:
    tw, th = tex.size
    out = Image.new("RGBA", (w, h))
    src = tex.load()
    dst = out.load()
    for y in range(h):
        sy = (oy + y) % th
        for x in range(w):
            sx = (ox + x) % tw
            dst[x, y] = src[sx, sy]
    return out


# ---------------------------------------------------------------------------
# 1. Multi-game HUD Actionbar Button (BFBOTAB.BAM, 54x54 BAM V1)
# ---------------------------------------------------------------------------

def _extract_gear_height(assets_dir: Path, target_size: int = 40) -> list[list[float]]:
    """Load normalized [0..1] gear silhouette + relief height from BuffBot's
    canonical grayscale emblem asset."""
    src_path = assets_dir / "hud_gear_relief.png"
    small = Image.open(src_path).convert("L").resize((target_size, target_size), Image.LANCZOS)
    px = small.load()
    # Background speckle is <= 32; gear metal ranges ~45..195
    grid = [[0.0] * target_size for _ in range(target_size)]
    for y in range(target_size):
        for x in range(target_size):
            v = px[x, y]
            if v > 32:
                grid[y][x] = min(1.0, (v - 32) / 135.0)
    return grid


def _build_hud_button_frame(
    gear: list[list[float]],
    stone_tex: Image.Image,
    skin: str,
    active: bool,
) -> Image.Image:
    """Render one 54x54 actionbar slot matching vanilla GUIBTACT proportions."""
    W = H = 54
    img = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    px = img.load()
    tex = _sample_patch(stone_tex, W * 2, H * 2, ox=120, oy=80).resize((W, H), Image.BILINEAR)
    tpx = tex.load()

    palettes = {
        "bg1": {
            "rim_hi": (106, 122, 138),
            "rim_mid": (70, 82, 94),
            "rim_lo": (34, 42, 50),
            "cavity": (16, 20, 26),
            "gear_lo": (72, 84, 98),
            "gear_mid": (132, 146, 162),
            "gear_hi": (196, 208, 220),
            "tex_tint": (0.95, 1.00, 1.06),
            "tex_base": 115.0,
        },
        "bg2": {
            "rim_hi": (204, 174, 120),
            "rim_mid": (146, 118, 76),
            "rim_lo": (68, 50, 30),
            "cavity": (22, 16, 11),
            "gear_lo": (92, 68, 38),
            "gear_mid": (172, 142, 92),
            "gear_hi": (228, 202, 148),
            "tex_tint": (1.06, 0.96, 0.80),
            "tex_base": 145.0,
        },
        "sod": {
            "rim_hi": (112, 104, 102),
            "rim_mid": (66, 60, 58),
            "rim_lo": (28, 24, 24),
            "cavity": (13, 11, 11),
            "gear_lo": (78, 72, 70),
            "gear_mid": (144, 136, 132),
            "gear_hi": (206, 198, 192),
            "tex_tint": (1.04, 1.00, 1.00),
            "tex_base": 58.0,
        },
    }
    pal = palettes[skin]

    rim = 5
    for y in range(H):
        for x in range(W):
            if (x + y < 2) or ((W - 1 - x) + y < 2) or (x + (H - 1 - y) < 2) or ((W - 1 - x) + (H - 1 - y) < 2):
                continue
            in_border = x < rim or x >= W - rim or y < rim or y >= H - rim
            tr, tg, tb = tpx[x, y][:3]
            grain = ((tr * pal["tex_tint"][0] + tg * pal["tex_tint"][1] + tb * pal["tex_tint"][2]) / 3.0) / pal["tex_base"]
            grain = max(0.76, min(1.24, grain))

            if x == 0 or y == 0 or x == W - 1 or y == H - 1:
                col = _scale_rgb(pal["rim_lo"], 0.55)
                px[x, y] = (*col, 255)
                continue

            if in_border:
                d_edge = min(x, y, W - 1 - x, H - 1 - y)
                if x < rim and y < H - 1 - x:
                    tl_bias = 1.0
                elif y < rim and x < W - 1 - y:
                    tl_bias = 1.0
                else:
                    tl_bias = 0.0
                if d_edge == 1:
                    base = pal["rim_hi"] if tl_bias > 0.5 else pal["rim_lo"]
                elif d_edge == 4:
                    base = pal["rim_lo"] if tl_bias > 0.5 else pal["rim_hi"]
                else:
                    base = _lerp_rgb(pal["rim_mid"], pal["rim_hi"], 0.35 if tl_bias > 0.5 else 0.0)
                if active:
                    base = _scale_rgb(base, 0.90)
                px[x, y] = (*_scale_rgb(base, grain), 255)
            else:
                cx, cy = (x - W / 2.0) / (W / 2.0), (y - H / 2.0) / (H / 2.0)
                vig = max(0.65, 1.0 - 0.32 * (cx * cx + cy * cy))
                cav = _scale_rgb(pal["cavity"], vig * (0.85 + 0.25 * grain))
                if x == rim or y == rim:
                    cav = _scale_rgb(cav, 0.55)
                px[x, y] = (*cav, 255)

    gw = len(gear)
    ox = (W - gw) // 2 + (1 if active else 0)
    oy = (H - gw) // 2 + (1 if active else 0)

    def g_at(gx: int, gy: int) -> float:
        if 0 <= gx < gw and 0 <= gy < gw:
            return gear[gy][gx]
        return 0.0

    for gy in range(gw):
        for gx in range(gw):
            h = gear[gy][gx]
            sx, sy = ox + gx + 1, oy + gy + 1
            if h > 0.22 and rim <= sx < W - rim and rim <= sy < H - rim:
                cur = px[sx, sy][:3]
                px[sx, sy] = (*_scale_rgb(cur, 0.45), 255)

    for gy in range(gw):
        for gx in range(gw):
            h = gear[gy][gx]
            if h <= 0.05:
                continue
            dx, dy = ox + gx, oy + gy
            if not (rim <= dx < W - rim and rim <= dy < H - rim):
                continue
            nx = g_at(gx - 1, gy) - g_at(gx + 1, gy)
            ny = g_at(gx, gy - 1) - g_at(gx, gy + 1)
            slope = (nx + ny) * 0.65
            lit = max(0.0, min(1.0, 0.35 + h * 0.55 - slope))
            if lit < 0.5:
                gcol = _lerp_rgb(pal["gear_lo"], pal["gear_mid"], lit * 2.0)
            else:
                gcol = _lerp_rgb(pal["gear_mid"], pal["gear_hi"], (lit - 0.5) * 2.0)
            if active:
                gcol = _scale_rgb(gcol, 1.06, (10, 4, 0))
            bg = px[dx, dy][:3]
            alpha = min(1.0, h * 2.4)
            blended = _lerp_rgb(bg, gcol, alpha)
            px[dx, dy] = (*blended, 255)

    if active:
        glow_outer = (196, 56, 18)
        glow_inner = (242, 108, 36)
        for y in range(rim, H - rim):
            for x in range(rim, W - rim):
                d = min(x - rim, y - rim, (W - 1 - rim) - x, (H - 1 - rim) - y)
                if d == 0:
                    px[x, y] = (*glow_outer, 255)
                elif d == 1:
                    px[x, y] = (*_lerp_rgb(px[x, y][:3], glow_inner, 0.72), 255)

    return img


def _write_bam_v1(frames: list[Image.Image], cycles: list[tuple[int, int]], out_path: Path) -> None:
    """Write an uncompressed multi-frame, multi-cycle BAM V1 file."""
    opaque: list[tuple[int, int, int]] = []
    masks: list[list[bool]] = []
    for im in frames:
        m = []
        for r, g, b, a in im.getdata():
            if a < 128:
                m.append(True)
            else:
                m.append(False)
                opaque.append((r, g, b))
        masks.append(m)

    tmp = Image.new("RGB", (len(opaque), 1))
    tmp.putdata(opaque)
    q = tmp.quantize(colors=255, method=Image.Quantize.MEDIANCUT)
    qpal = q.getpalette()
    qidx = list(q.getdata())

    palette = [(0, 255, 0)]  # index 0 = transparent
    for i in range(min(len(qpal) // 3, 255)):
        palette.append((qpal[i * 3], qpal[i * 3 + 1], qpal[i * 3 + 2]))
    while len(palette) < 256:
        palette.append((0, 0, 0))

    frame_data_list: list[bytes] = []
    pos = 0
    for m in masks:
        raw = bytearray()
        for trans in m:
            if trans:
                raw.append(0)
            else:
                raw.append(qidx[pos] + 1)
                pos += 1
        frame_data_list.append(bytes(raw))

    n_frames = len(frames)
    n_cycles = len(cycles)
    lookup = list(range(n_frames))

    frame_entries_off = 24
    cycle_entries_off = frame_entries_off + n_frames * 12
    palette_off = cycle_entries_off + n_cycles * 4
    lookup_off = palette_off + 256 * 4
    data_off = lookup_off + len(lookup) * 2

    header = struct.pack(
        "<8sHBBIII",
        b"BAM V1  ",
        n_frames,
        n_cycles,
        0,
        frame_entries_off,
        palette_off,
        lookup_off,
    )

    frame_entries = bytearray()
    cur = data_off
    for i, fbytes in enumerate(frame_data_list):
        fw, fh = frames[i].size
        frame_entries += struct.pack("<HHhhI", fw, fh, 0, 0, cur | 0x80000000)
        cur += len(fbytes)

    cycle_entries = b"".join(struct.pack("<HH", cnt, start) for cnt, start in cycles)
    pal_bytes = b"".join(struct.pack("<BBBB", b, g, r, 255) for r, g, b in palette)
    lookup_bytes = b"".join(struct.pack("<H", idx) for idx in lookup)

    out_path.write_bytes(header + bytes(frame_entries) + cycle_entries + pal_bytes + lookup_bytes + b"".join(frame_data_list))


# ---------------------------------------------------------------------------
# 2. Classic EE Skin Definitions (4 = vbg2, 5 = vbg1, 6 = vsod)
# ---------------------------------------------------------------------------

SKIN_SPECS = {
    4: {
        "name": "vbg2",
        "page": 88994,
        "stone_key": "sandstone",
        "stone_base": 145.0,
        "plates": {
            "normal": {
                "fill_mul": (1.00, 0.92, 0.82),
                "fill_add": (8, 2, -2),
                "outer": (18, 11, 6, 235),
                "rim_hi": (212, 174, 96),
                "rim_mid": (152, 114, 54),
                "rim_lo": (72, 48, 22),
                "groove": (28, 18, 10),
            },
            "active": {
                "fill_mul": (1.32, 1.18, 0.92),
                "fill_add": (28, 16, 2),
                "outer": (18, 11, 6, 235),
                "rim_hi": (250, 220, 128),
                "rim_mid": (206, 164, 78),
                "rim_lo": (112, 80, 32),
                "groove": (42, 26, 12),
            },
            "disabled": {
                "fill_mul": (0.72, 0.70, 0.68),
                "fill_add": (2, 2, 2),
                "outer": (18, 11, 6, 235),
                "rim_hi": (124, 110, 82),
                "rim_mid": (92, 80, 58),
                "rim_lo": (48, 40, 28),
                "groove": (22, 18, 14),
            },
        },
        "search": {
            "outer": (20, 13, 8, 235),
            "rim_top": (192, 156, 86),
            "rim_bot": (138, 104, 50),
            "groove": (54, 36, 20),
            "fill_mul": (0.56, 0.52, 0.46),
            "lens_lo": (152, 114, 52),
            "lens_hi": (242, 210, 128),
            "handle_lo": (128, 92, 42),
            "handle_hi": (236, 204, 122),
        },
        "checkbox": {
            "outer": (20, 12, 7, 240),
            "bevel_tl": (206, 168, 92),
            "bevel_br": (120, 88, 42),
            "groove": (46, 30, 16),
            "fill_mul": (0.55, 0.50, 0.44),
            "tick": (242, 204, 98),
            "tick_hi": (255, 240, 178),
            "dot": (224, 184, 88),
            "dot_outline": (42, 26, 12),
        },
        "frame": {
            "rail_rows": [
                (108, 82, 42),
                (216, 180, 104),
                (164, 128, 68),
                (34, 22, 12),
            ],
            "boss_hi": (222, 186, 108),
            "boss_mid": (174, 138, 76),
            "clasp_hi": (198, 162, 88),
            "clasp_mid": (148, 114, 58),
            "edge": (34, 22, 12),
            "bezel_lo": (128, 92, 38),
            "bezel_hi": (244, 212, 124),
            "gem_lo": (92, 14, 18),
            "gem_hi": (196, 36, 42),
            "gem_glint": (252, 198, 192),
            "rivet_hi": (232, 198, 116),
            "rivet_lo": (72, 50, 22),
        },
    },
    5: {
        "name": "vbg1",
        "page": 88995,
        "stone_key": "granite",
        "stone_base": 115.0,
        "plates": {
            "normal": {
                "fill_mul": (1.12, 0.94, 0.72),
                "fill_add": (10, 4, -2),
                "outer": (48, 58, 70, 240),
                "rim_hi": (242, 206, 98),
                "rim_mid": (182, 142, 54),
                "rim_lo": (82, 92, 106),
                "groove": (30, 20, 12),
            },
            "active": {
                "fill_mul": (1.38, 1.18, 0.86),
                "fill_add": (26, 16, 2),
                "outer": (56, 68, 82, 240),
                "rim_hi": (255, 232, 134),
                "rim_mid": (222, 178, 74),
                "rim_lo": (118, 94, 40),
                "groove": (44, 28, 14),
            },
            "disabled": {
                "fill_mul": (0.72, 0.70, 0.68),
                "fill_add": (4, 4, 6),
                "outer": (34, 40, 48, 240),
                "rim_hi": (132, 124, 96),
                "rim_mid": (94, 90, 74),
                "rim_lo": (50, 54, 60),
                "groove": (24, 24, 26),
            },
        },
        "search": {
            "outer": (42, 50, 62, 240),
            "rim_top": (222, 186, 84),
            "rim_bot": (152, 118, 52),
            "groove": (42, 30, 18),
            "fill_mul": (0.58, 0.50, 0.40),
            "lens_lo": (166, 128, 48),
            "lens_hi": (248, 222, 126),
            "handle_lo": (142, 104, 40),
            "handle_hi": (242, 212, 116),
        },
        "checkbox": {
            "outer": (42, 50, 62, 240),
            "bevel_tl": (236, 198, 92),
            "bevel_br": (132, 102, 46),
            "groove": (36, 26, 16),
            "fill_mul": (0.56, 0.48, 0.38),
            "tick": (248, 214, 96),
            "tick_hi": (255, 246, 184),
            "dot": (236, 196, 86),
            "dot_outline": (34, 24, 14),
        },
        "frame": {
            "rail_rows": [
                (78, 92, 108),
                (156, 174, 192),
                (186, 156, 86),
                (24, 30, 38),
            ],
            "boss_hi": (166, 184, 202),
            "boss_mid": (96, 112, 128),
            "clasp_hi": (144, 162, 182),
            "clasp_mid": (84, 98, 114),
            "edge": (24, 30, 38),
            "bezel_lo": (148, 114, 42),
            "bezel_hi": (248, 218, 114),
            "gem_lo": (16, 44, 108),
            "gem_hi": (48, 124, 224),
            "gem_glint": (204, 232, 255),
            "rivet_hi": (246, 214, 108),
            "rivet_lo": (72, 56, 24),
        },
    },
    6: {
        "name": "vsod",
        "page": 88996,
        "stone_key": "obsidian",
        "stone_base": 58.0,
        "plates": {
            "normal": {
                "fill_mul": (0.52, 0.50, 0.52),
                "fill_add": (8, 5, 6),
                "outer": (16, 13, 13, 242),
                "rim_hi": (214, 158, 86),
                "rim_mid": (146, 102, 52),
                "rim_lo": (58, 44, 34),
                "groove": (22, 17, 15),
            },
            "active": {
                "fill_mul": (0.86, 0.74, 0.64),
                "fill_add": (24, 14, 8),
                "outer": (16, 13, 13, 242),
                "rim_hi": (250, 196, 104),
                "rim_mid": (206, 142, 62),
                "rim_lo": (106, 66, 30),
                "groove": (36, 22, 14),
            },
            "disabled": {
                "fill_mul": (0.56, 0.55, 0.55),
                "fill_add": (4, 4, 4),
                "outer": (16, 14, 14, 242),
                "rim_hi": (116, 98, 78),
                "rim_mid": (82, 70, 56),
                "rim_lo": (44, 38, 34),
                "groove": (20, 18, 18),
            },
        },
        "search": {
            "outer": (18, 14, 14, 242),
            "rim_top": (182, 128, 68),
            "rim_bot": (118, 82, 42),
            "groove": (40, 26, 18),
            "fill_mul": (0.46, 0.42, 0.39),
            "lens_lo": (142, 92, 42),
            "lens_hi": (236, 178, 96),
            "handle_lo": (118, 76, 36),
            "handle_hi": (224, 168, 90),
        },
        "checkbox": {
            "outer": (16, 13, 13, 242),
            "bevel_tl": (194, 138, 72),
            "bevel_br": (104, 72, 38),
            "groove": (34, 22, 16),
            "fill_mul": (0.46, 0.42, 0.39),
            "tick": (244, 176, 82),
            "tick_hi": (255, 226, 156),
            "dot": (220, 152, 72),
            "dot_outline": (34, 22, 14),
        },
        "frame": {
            "rail_rows": [
                (52, 48, 48),
                (116, 108, 104),
                (154, 106, 56),
                (18, 15, 15),
            ],
            "boss_hi": (124, 114, 110),
            "boss_mid": (74, 68, 66),
            "clasp_hi": (114, 96, 82),
            "clasp_mid": (68, 58, 54),
            "edge": (18, 15, 15),
            "bezel_lo": (116, 76, 36),
            "bezel_hi": (218, 158, 84),
            "gem_lo": (112, 34, 8),
            "gem_hi": (234, 114, 26),
            "gem_glint": (255, 228, 160),
            "rivet_hi": (216, 156, 84),
            "rivet_lo": (62, 40, 22),
        },
    },
}


# ---------------------------------------------------------------------------
# 3. Skin Component Renderers
# ---------------------------------------------------------------------------

def _draw_chamfered_plate(
    w: int,
    h: int,
    leather: Image.Image,
    plate_cfg: dict,
    state: str,
    ox: int = 0,
    oy: int = 0,
) -> Image.Image:
    """Draw a classic chamfered leather plate with double-bevel rim."""
    img = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    px = img.load()
    ltex = _sample_patch(leather, w, h, ox=ox, oy=oy).load()

    p = plate_cfg[state]
    cut = 5

    for y in range(h):
        for x in range(w):
            dx = min(x, w - 1 - x)
            dy = min(y, h - 1 - y)
            d_diag = (dx + dy - cut) * 0.7071
            d = min(dx, dy, d_diag)
            if d < 0:
                continue

            tl = (x + y) < (w * 0.55 + h * 0.55)
            if d < 1.0:
                px[x, y] = p["outer"]
                continue
            if d < 2.1:
                col = p["rim_hi"] if (y < h * 0.45 or x < 6) else p["rim_mid"]
                px[x, y] = (*col, 255)
                continue
            if d < 3.4:
                col = p["rim_mid"] if tl else p["rim_lo"]
                px[x, y] = (*col, 255)
                continue
            if d < 4.8:
                px[x, y] = (*p["groove"], 255)
                continue

            lr, lg, lb = ltex[x, y][:3]
            ny = (y - h / 2.0) / (h / 2.0)
            nx = (x - w / 2.0) / (w / 2.0)
            vig = max(0.72, 1.04 - 0.18 * (ny * ny) - 0.10 * (nx * nx))
            if state == "active" and d < 9.0:
                vig *= 1.12
            r = _clamp((lr * p["fill_mul"][0] + p["fill_add"][0]) * vig)
            g = _clamp((lg * p["fill_mul"][1] + p["fill_add"][1]) * vig)
            b = _clamp((lb * p["fill_mul"][2] + p["fill_add"][2]) * vig)
            px[x, y] = (r, g, b, 255)
    return img


def _draw_search_bar_strip(
    w: int,
    h: int,
    leather: Image.Image,
    cfg: dict,
) -> Image.Image:
    """Draw a 660x66 sunken leather search bar with metallic bevel and crisp
    round magnifying glass inside the left 76px cap."""
    img = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    px = img.load()
    ltex = _sample_patch(leather, w, h, ox=300, oy=200).load()
    cut = 4

    for y in range(h):
        for x in range(w):
            dx = min(x, w - 1 - x)
            dy = min(y, h - 1 - y)
            d = min(dx, dy, (dx + dy - cut) * 0.7071)
            if d < 0:
                continue
            if d < 1.0:
                px[x, y] = cfg["outer"]
            elif d < 2.2:
                col = cfg["rim_top"] if y < h // 2 else cfg["rim_bot"]
                px[x, y] = (*col, 255)
            elif d < 3.6:
                px[x, y] = (*cfg["groove"], 255)
            else:
                lr, lg, lb = ltex[x, y][:3]
                top_shad = 0.62 if d < 7.0 and y < h // 2 else 1.0
                r = _clamp(lr * cfg["fill_mul"][0] * top_shad)
                g = _clamp(lg * cfg["fill_mul"][1] * top_shad)
                b = _clamp(lb * cfg["fill_mul"][2] * top_shad)
                px[x, y] = (r, g, b, 255)

    cx, cy = 38.0, 28.0
    r_outer, r_inner = 13.5, 9.8
    for y in range(h):
        for x in range(76):
            dist = math.hypot(x - cx, y - cy)
            if dist < r_inner:
                cur = px[x, y][:3]
                px[x, y] = (*_scale_rgb(cur, 0.78, (4, 6, 8)), 255)
            if 2.0 < abs(dist - 5.5) < 4.5 and x < cx - 1 and y < cy - 1 and (x - cx + y - cy) < -5:
                cur = px[x, y][:3]
                px[x, y] = (*_lerp_rgb(cur, (235, 224, 198), 0.25), 255)
            if r_inner - 0.8 <= dist <= r_outer + 0.8:
                edge_cov = 1.0
                if dist < r_inner:
                    edge_cov = max(0.0, 1.0 - (r_inner - dist) / 0.8)
                elif dist > r_outer:
                    edge_cov = max(0.0, 1.0 - (dist - r_outer) / 0.8)
                mid = (r_outer + r_inner) * 0.5
                profile = 1.0 - abs(dist - mid) / ((r_outer - r_inner) * 0.5 + 0.6)
                tl = (x - cx) + (y - cy)
                col = _lerp_rgb(cfg["lens_lo"], cfg["lens_hi"], max(0.0, min(1.0, 0.55 - tl * 0.03 + profile * 0.35)))
                px[x, y] = (*_lerp_rgb(px[x, y][:3], col, edge_cov), 255)

    ax, ay = cx - 8.2, cy + 8.2
    bx, by = cx - 19.5, cy + 19.5
    vx, vy = bx - ax, by - ay
    vlen2 = vx * vx + vy * vy
    for y in range(int(ay) - 4, int(by) + 6):
        for x in range(int(bx) - 5, int(ax) + 5):
            if not (0 <= x < 76 and 0 <= y < h):
                continue
            t = max(0.0, min(1.0, ((x - ax) * vx + (y - ay) * vy) / vlen2))
            px_proj, py_proj = ax + t * vx, ay + t * vy
            d_line = math.hypot(x - px_proj, y - py_proj)
            hw = 2.6 + (0.6 if t > 0.7 else 0.0)
            if d_line <= hw + 0.7:
                cov = 1.0 if d_line <= hw else max(0.0, 1.0 - (d_line - hw) / 0.7)
                cross = ((x - px_proj) * (-vy) + (y - py_proj) * vx) / math.sqrt(vlen2)
                col = _lerp_rgb(cfg["handle_lo"], cfg["handle_hi"], max(0.0, min(1.0, 0.5 - cross * 0.25)))
                px[x, y] = (*_lerp_rgb(px[x, y][:3], col, cov), 255)
    return img


def _draw_checkbox_frames(leather: Image.Image, cfg: dict) -> list[Image.Image]:
    """Build 6 frames (28x28) for BFBCHK*.BAM: checked, unchecked, dot/lock."""
    W = H = 28
    base = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    px = base.load()
    ltex = _sample_patch(leather, W, H, ox=420, oy=160).load()
    for y in range(2, 26):
        for x in range(2, 26):
            d = min(x - 2, y - 2, 25 - x, 25 - y)
            if d == 0:
                px[x, y] = cfg["outer"]
            elif d == 1:
                col = cfg["bevel_tl"] if (x < y or y == 3) else cfg["bevel_br"]
                px[x, y] = (*col, 255)
            elif d == 2:
                px[x, y] = (*cfg["groove"], 255)
            else:
                lr, lg, lb = ltex[x, y][:3]
                px[x, y] = (
                    _clamp(lr * cfg["fill_mul"][0]),
                    _clamp(lg * cfg["fill_mul"][1]),
                    _clamp(lb * cfg["fill_mul"][2]),
                    255,
                )

    def with_check() -> Image.Image:
        im = base.copy()
        d = ImageDraw.Draw(im)
        pts = [(7, 14), (12, 19), (21, 8)]
        d.line([(p[0] + 1, p[1] + 1) for p in pts], fill=(16, 10, 5, 220), width=4, joint="curve")
        d.line(pts, fill=(*cfg["tick"], 255), width=3, joint="curve")
        d.line([(7, 13), (12, 18), (21, 7)], fill=(*cfg["tick_hi"], 255), width=1, joint="curve")
        return im

    def with_dot() -> Image.Image:
        im = base.copy()
        d = ImageDraw.Draw(im)
        d.rectangle([10, 12, 18, 16], fill=(*cfg["dot"], 255), outline=(*cfg["dot_outline"], 255))
        return im

    checked = with_check()
    unchecked = base.copy()
    dot = with_dot()
    return [checked, checked.copy(), unchecked, unchecked.copy(), dot, dot.copy()]


def _draw_rails_and_corners(
    stone_tex: Image.Image,
    stone_base: float,
    cfg: dict,
) -> tuple[Image.Image, Image.Image, Image.Image, Image.Image]:
    """Build BFBRAH (256x10), BFBRAV (10x128), and BFBCORN topLeft + bottomRight (38x28)
    matching build_frame_atlas.py's RAIL_AT = slice(6, 10) convention."""
    rail_rows = cfg["rail_rows"]

    stex_h = _sample_patch(stone_tex, 256, 10, ox=50, oy=50).load()
    brah = Image.new("RGBA", (256, 10), (0, 0, 0, 0))
    ph = brah.load()
    for x in range(256):
        g = (sum(stex_h[x, 6][:3]) / 3.0) / stone_base
        g = max(0.84, min(1.16, g))
        for dy, base in enumerate(rail_rows):
            ph[x, 6 + dy] = (*_scale_rgb(base, g), 255)

    stex_v = _sample_patch(stone_tex, 10, 128, ox=180, oy=40).load()
    brav = Image.new("RGBA", (10, 128), (0, 0, 0, 0))
    pv = brav.load()
    for y in range(128):
        g = (sum(stex_v[6, y][:3]) / 3.0) / stone_base
        g = max(0.84, min(1.16, g))
        for dx, base in enumerate(rail_rows):
            pv[6 + dx, y] = (*_scale_rgb(base, g), 255)

    # Top-Left Corner (38x28): ornate stone/metal L-boss with faceted cabochon gem at (10, 9)
    tl = Image.new("RGBA", (38, 28), (0, 0, 0, 0))
    ptl = tl.load()
    st = _sample_patch(stone_tex, 38, 28, ox=220, oy=220).load()
    for y in range(28):
        for x in range(38):
            grain = max(0.84, min(1.16, (sum(st[x, y][:3]) / 3.0) / stone_base))
            in_boss = (x < 25 and y < 10) or (x < 14 and y < 22) or (x + y < 26 and x < 24 and y < 21)
            if in_boss:
                d_outer = min(x, y)
                d_diag = (25 - (x + y)) * 0.7071
                if d_outer == 0 or (x == 24 and y < 10) or (y == 21 and x < 14) or (0 <= d_diag < 1.1 and x >= 10 and y >= 7):
                    ptl[x, y] = (*cfg["edge"], 255)
                elif d_outer == 1 or (x == 1 and y < 21) or (y == 1 and x < 24):
                    ptl[x, y] = (*_scale_rgb(cfg["boss_hi"], grain), 255)
                else:
                    ptl[x, y] = (*_scale_rgb(cfg["boss_mid"], grain), 255)
            elif y < 4:
                ptl[x, y] = (*_scale_rgb(rail_rows[y], grain), 255)
            elif x < 4:
                ptl[x, y] = (*_scale_rgb(rail_rows[x], grain), 255)

    rcx, rcy = 10.0, 9.0
    for y in range(28):
        for x in range(38):
            dist = math.hypot(x - rcx, y - rcy)
            if dist <= 6.2:
                if dist >= 4.4:
                    col = _lerp_rgb(cfg["bezel_lo"], cfg["bezel_hi"], 0.5 - (x - rcx + y - rcy) * 0.06)
                    ptl[x, y] = (*col, 255)
                else:
                    shade = max(0.25, 1.0 - dist / 5.2)
                    col = _lerp_rgb(cfg["gem_lo"], cfg["gem_hi"], shade)
                    if math.hypot(x - (rcx - 1.5), y - (rcy - 1.5)) < 1.3:
                        col = cfg["gem_glint"]
                    ptl[x, y] = (*col, 255)

    # Bottom-Right Corner (38x28): compact corner clasp with rivet (asymmetric vs topLeft)
    br = Image.new("RGBA", (38, 28), (0, 0, 0, 0))
    pbr = br.load()
    st2 = _sample_patch(stone_tex, 38, 28, ox=420, oy=310).load()
    for y in range(28):
        for x in range(38):
            grain = max(0.84, min(1.16, (sum(st2[x, y][:3]) / 3.0) / stone_base))
            rx, ry = 37 - x, 27 - y
            in_clasp = (rx < 18 and ry < 7) or (rx < 9 and ry < 16) or (rx + ry < 18 and rx < 16 and ry < 15)
            if in_clasp:
                if rx == 0 or ry == 0 or rx == 17 or ry == 15 or (rx + ry >= 16 and rx >= 8 and ry >= 6):
                    pbr[x, y] = (*cfg["edge"], 255)
                elif rx <= 2 or ry <= 2:
                    pbr[x, y] = (*_scale_rgb(cfg["clasp_hi"], grain), 255)
                else:
                    pbr[x, y] = (*_scale_rgb(cfg["clasp_mid"], grain), 255)
            elif y >= 24:
                pbr[x, y] = (*_scale_rgb(rail_rows[27 - y], grain), 255)
            elif x >= 34:
                pbr[x, y] = (*_scale_rgb(rail_rows[37 - x], grain), 255)

    for y in range(28):
        for x in range(38):
            d = math.hypot(x - 32.0, y - 22.0)
            if d < 2.6:
                pbr[x, y] = (*cfg["rivet_hi"], 255) if d < 1.6 else (*cfg["rivet_lo"], 255)

    return brah, brav, tl, br


# ---------------------------------------------------------------------------
# 4. BAM V2 Read/Write Helpers
# ---------------------------------------------------------------------------

def _write_bam_v2_with_tail_cycles(
    bam_path: Path,
    base_cycle_count: int,
    new_cycles: list[list[tuple[int, int, int, int, int]]],
) -> None:
    """Preserve cycles 0..base_cycle_count-1 of an existing BAM V2 file and
    set/replace cycles starting at `base_cycle_count`."""
    raw = bam_path.read_bytes()
    old_frames, old_blocks, old_cycles = eb.parse_bam_v2(raw)
    assert len(old_cycles) >= base_cycle_count, f"{bam_path.name}: expected >={base_cycle_count} cycles"

    keep_frames = []
    keep_blocks = []
    keep_cycles = []
    for cnt, st in old_cycles[:base_cycle_count]:
        new_st = len(keep_frames)
        keep_cycles.append((cnt, new_st))
        for fi in range(st, st + cnt):
            w, h, cx, cy, bs, bc = old_frames[fi]
            new_bs = len(keep_blocks)
            for bi in range(bs, bs + bc):
                keep_blocks.append(old_blocks[bi])
            keep_frames.append((w, h, cx, cy, new_bs, bc))

    for frames_blocks in new_cycles:
        cyc_start = len(keep_frames)
        keep_cycles.append((len(frames_blocks), cyc_start))
        for page, sx, sy, w, h in frames_blocks:
            b_idx = len(keep_blocks)
            keep_blocks.append((page, sx, sy, w, h, 0, 0))
            keep_frames.append((w, h, 0, 0, b_idx, 1))

    frames_off = 32
    cycles_off = frames_off + len(keep_frames) * 12
    blocks_off = cycles_off + len(keep_cycles) * 4

    header = struct.pack(
        "<8sIIIIII",
        b"BAM V2  ",
        len(keep_frames),
        len(keep_cycles),
        len(keep_blocks),
        frames_off,
        cycles_off,
        blocks_off,
    )
    fbin = b"".join(struct.pack("<HHhhHH", *f) for f in keep_frames)
    cbin = b"".join(struct.pack("<HH", *c) for c in keep_cycles)
    bbin = b"".join(struct.pack("<IIIIIII", *b) for b in keep_blocks)
    bam_path.write_bytes(header + fbin + cbin + bbin)


def _write_fresh_bam_v2(
    bam_path: Path,
    cycles_spec: list[list[tuple[int, int, int, int, int]]],
) -> None:
    """Write a brand new BAM V2 file from per-cycle lists of (page, sx, sy, w, h)."""
    frames = []
    blocks = []
    cycles = []
    for spec in cycles_spec:
        st = len(frames)
        cycles.append((len(spec), st))
        for page, sx, sy, w, h in spec:
            bi = len(blocks)
            blocks.append((page, sx, sy, w, h, 0, 0))
            frames.append((w, h, 0, 0, bi, 1))
    frames_off = 32
    cycles_off = frames_off + len(frames) * 12
    blocks_off = cycles_off + len(cycles) * 4
    header = struct.pack(
        "<8sIIIIII",
        b"BAM V2  ",
        len(frames),
        len(cycles),
        len(blocks),
        frames_off,
        cycles_off,
        blocks_off,
    )
    fbin = b"".join(struct.pack("<HHhhHH", *f) for f in frames)
    cbin = b"".join(struct.pack("<HH", *c) for c in cycles)
    bbin = b"".join(struct.pack("<IIIIIII", *b) for b in blocks)
    bam_path.write_bytes(header + fbin + cbin + bbin)


# ---------------------------------------------------------------------------
# 5. Main Builder
# ---------------------------------------------------------------------------

def _build_skin_page(
    skin_id: int,
    spec: dict,
    textures: dict[str, Image.Image],
    preview_dir: Path | None,
) -> dict[str, list]:
    page = spec["page"]
    leather = textures["leather"]
    stone_tex = textures[spec["stone_key"]]
    atlas = Image.new("RGBA", (1024, 1024), (0, 0, 0, 0))

    def place(im: Image.Image, x: int, y: int) -> tuple[int, int, int, int, int]:
        atlas.paste(im, (x, y))
        return (page, x, y, im.width, im.height)

    plat_rects = [
        place(_draw_chamfered_plate(360, 68, leather, spec["plates"], "normal", ox=0, oy=0), 0, 0),
        place(_draw_chamfered_plate(360, 68, leather, spec["plates"], "active", ox=40, oy=20), 0, 68),
        place(_draw_chamfered_plate(360, 68, leather, spec["plates"], "active", ox=40, oy=20), 0, 136),
        place(_draw_chamfered_plate(360, 68, leather, spec["plates"], "disabled", ox=80, oy=40), 0, 204),
    ]
    tab_rects = [
        place(_draw_chamfered_plate(320, 68, leather, spec["plates"], "normal", ox=120, oy=60), 364, 0),
        place(_draw_chamfered_plate(320, 68, leather, spec["plates"], "active", ox=160, oy=80), 364, 68),
        place(_draw_chamfered_plate(320, 68, leather, spec["plates"], "active", ox=160, oy=80), 364, 136),
        place(_draw_chamfered_plate(320, 68, leather, spec["plates"], "disabled", ox=200, oy=100), 364, 204),
    ]
    cast_rects = [
        place(_draw_chamfered_plate(350, 90, leather, spec["plates"], "normal", ox=240, oy=120), 0, 280),
        place(_draw_chamfered_plate(350, 90, leather, spec["plates"], "active", ox=280, oy=140), 0, 370),
        place(_draw_chamfered_plate(350, 90, leather, spec["plates"], "active", ox=280, oy=140), 0, 460),
        place(_draw_chamfered_plate(350, 90, leather, spec["plates"], "disabled", ox=320, oy=160), 0, 550),
    ]
    search_im = _draw_search_bar_strip(660, 66, leather, spec["search"])
    place(search_im, 0, 650)
    search_rects = [
        (page, 0, 650, 660, 66),
        (page, 0, 650, 76, 66),
        (page, 76, 650, 518, 66),
        (page, 594, 650, 66, 66),
    ]
    chk_frames = _draw_checkbox_frames(leather, spec["checkbox"])
    chk_on = place(chk_frames[0], 700, 0)
    chk_off = place(chk_frames[2], 700, 28)
    chk_dot = place(chk_frames[4], 700, 56)

    brah_im, brav_im, tl_im, br_im = _draw_rails_and_corners(
        stone_tex, spec["stone_base"], spec["frame"]
    )
    brah_rect = place(brah_im, 0, 730)
    brav_rect = place(brav_im, 740, 0)
    tl_rect = place(tl_im, 760, 0)
    br_rect = place(br_im, 800, 0)

    pvrz_bytes = p2p.write_pvrz(atlas, VISUAL / f"MOS{page}.PVRZ")
    if preview_dir:
        atlas.save(preview_dir / f"MOS{page}_{spec['name']}_preview.png")
    print(f"Wrote buffbot/visual/MOS{page}.PVRZ for skin {skin_id} ({spec['name']}, {pvrz_bytes} bytes)")

    _write_fresh_bam_v2(
        VISUAL / f"BFBCHK{skin_id}.BAM",
        [[chk_on, chk_on], [chk_off, chk_off], [chk_dot, chk_dot]],
    )

    return {
        "plat": plat_rects,
        "tab": tab_rects,
        "cast": cast_rects,
        "search": search_rects,
        "corn": [tl_rect, br_rect],
        "brah": [brah_rect],
        "brav": [brav_rect],
    }


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--assets-dir",
        type=Path,
        default=DEFAULT_ASSETS_DIR,
        help="directory holding vanilla_*.png and hud_gear_relief.png",
    )
    parser.add_argument(
        "--preview",
        type=Path,
        default=None,
        help="optional directory to save PNG previews of generated art",
    )
    args = parser.parse_args(argv)
    assets_dir = args.assets_dir.resolve()
    preview_dir = args.preview.resolve() if args.preview else None
    if preview_dir:
        preview_dir.mkdir(parents=True, exist_ok=True)

    textures = _load_textures(assets_dir)

    # 1. Build BFBOTAB.BAM (54x54, 3 cycles x 2 frames)
    gear = _extract_gear_height(assets_dir, 40)
    hud_frames: list[Image.Image] = []
    for skin, tex_key in (("bg1", "granite"), ("bg2", "sandstone"), ("sod", "obsidian")):
        hud_frames.append(_build_hud_button_frame(gear, textures[tex_key], skin, active=False))
        hud_frames.append(_build_hud_button_frame(gear, textures[tex_key], skin, active=True))
    _write_bam_v1(hud_frames, [(2, 0), (2, 2), (2, 4)], BUFFBOT / "BFBOTAB.BAM")
    print("Wrote buffbot/BFBOTAB.BAM (54x54, 3 cycles x 2 frames)")

    if preview_dir:
        hud_sheet = Image.new("RGBA", (6 * 120, 128), (20, 20, 20, 255))
        for i, im in enumerate(hud_frames):
            scaled = im.resize((108, 108), Image.NEAREST)
            hud_sheet.paste(scaled, (6 + i * 120, 10), scaled)
        hud_sheet.save(preview_dir / "bfbotab_preview.png")

    # 2. Build Skins 4 (vbg2), 5 (vbg1), 6 (vsod)
    skin_cycles = {key: [] for key in ("plat", "tab", "cast", "search", "corn", "brah", "brav")}
    for skin_id in (4, 5, 6):
        built = _build_skin_page(skin_id, SKIN_SPECS[skin_id], textures, preview_dir)
        for key in skin_cycles:
            skin_cycles[key].append(built[key])

    _write_bam_v2_with_tail_cycles(VISUAL / "BFBPLAT.BAM", 4, skin_cycles["plat"])
    _write_bam_v2_with_tail_cycles(VISUAL / "BFBTAB.BAM", 4, skin_cycles["tab"])
    _write_bam_v2_with_tail_cycles(VISUAL / "BFBCAST.BAM", 4, skin_cycles["cast"])
    _write_bam_v2_with_tail_cycles(VISUAL / "BFBSEAR.BAM", 4, skin_cycles["search"])
    _write_bam_v2_with_tail_cycles(VISUAL / "BFBCORN.BAM", 4, skin_cycles["corn"])
    _write_bam_v2_with_tail_cycles(VISUAL / "BFBRAH.BAM", 4, skin_cycles["brah"])
    _write_bam_v2_with_tail_cycles(VISUAL / "BFBRAV.BAM", 4, skin_cycles["brav"])
    print("Updated cycles 4..6 on 7 BAM V2 files and wrote BFBCHK4..6.BAM")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
