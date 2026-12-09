#!/usr/bin/env python3
"""Build the "True Vanilla EE" HUD button + Warm Original BG2:EE skin prototype.

Generates:
  1. buffbot/BFBOTAB.BAM (54x54 BAM V1, 3 cycles x 2 frames:
     cycle 0 = BG1 cool granite stone,
     cycle 1 = BG2/EET/IWD warm sandstone + bronze/bone relief gears,
     cycle 2 = SoD dark iron + pewter relief gears;
     frame 1 adds recessed press + glowing orange-red selection border).
  2. buffbot/visual/MOS88994.PVRZ (1024x1024 texture atlas for Skin 4: vbg2).
  3. Appends/updates Cycle 4 on BFBPLAT, BFBTAB, BFBCAST, BFBSEAR, BFBCORN,
     BFBRAH, BFBRAV, and writes buffbot/visual/BFBCHK4.BAM.
"""

from __future__ import annotations

import math
import struct
import sys
from pathlib import Path

from PIL import Image, ImageDraw, ImageFilter

ROOT = Path(__file__).resolve().parents[1]
BUFFBOT = ROOT / "buffbot"
VISUAL = BUFFBOT / "visual"
SCRATCH_ART = Path(
    r"C:\Users\chris\.gemini\antigravity\brain\ce93728d-ac65-4358-8887-a0d990e20221\scratch\gen_art"
)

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


def _scale_rgb(c: tuple[int, int, int], f: float, add: tuple[int, int, int] = (0, 0, 0)) -> tuple[int, int, int]:
    return (
        _clamp(c[0] * f + add[0]),
        _clamp(c[1] * f + add[1]),
        _clamp(c[2] * f + add[2]),
    )


def _load_textures() -> tuple[Image.Image, Image.Image]:
    leather = Image.open(SCRATCH_ART / "bg2_leather_bronze.png").convert("RGBA")
    sandstone = Image.open(SCRATCH_ART / "bg2_sandstone_gold.png").convert("RGBA")
    return leather, sandstone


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

def _extract_gear_height(target_size: int = 40) -> list[list[float]]:
    """Extract normalized [0..1] gear silhouette + relief height from BuffBot's
    original gear emblem without its old blue-grey border."""
    src_path = ROOT / "local_assets_deletemeafter" / "action_bar_buffbotmenu_shadowed.png"
    src = Image.open(src_path).convert("L")
    # Crop vertically from y=46..466 (420px) centered horizontally at x=261 -> 420x420 square
    crop = src.crop((261 - 210, 46, 261 + 210, 466))
    small = crop.resize((target_size, target_size), Image.LANCZOS)
    px = small.load()
    # Background speckle is <= 28; gear metal ranges ~45..195
    grid = [[0.0] * target_size for _ in range(target_size)]
    for y in range(target_size):
        for x in range(target_size):
            v = px[x, y]
            if v > 32:
                grid[y][x] = min(1.0, (v - 32) / 135.0)
    return grid


def _build_hud_button_frame(
    gear: list[list[float]],
    sandstone: Image.Image,
    skin: str,
    active: bool,
) -> Image.Image:
    """Render one 54x54 actionbar slot matching vanilla GUIBTACT proportions."""
    W = H = 54
    img = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    px = img.load()
    tex = _sample_patch(sandstone, W * 2, H * 2, ox=120, oy=80).resize((W, H), Image.BILINEAR)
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
            "tex_tint": (0.62, 0.72, 0.86),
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
        },
        "sod": {
            "rim_hi": (112, 104, 102),
            "rim_mid": (66, 60, 58),
            "rim_lo": (28, 24, 24),
            "cavity": (13, 11, 11),
            "gear_lo": (78, 72, 70),
            "gear_mid": (144, 136, 132),
            "gear_hi": (206, 198, 192),
            "tex_tint": (0.66, 0.60, 0.60),
        },
    }
    pal = palettes[skin]

    # Outer 54x54 frame with 2px chamfered corners and 5px sculpted stone bezel
    rim = 5
    for y in range(H):
        for x in range(W):
            # 2px chamfer on outer corners
            if (x + y < 2) or ((W - 1 - x) + y < 2) or (x + (H - 1 - y) < 2) or ((W - 1 - x) + (H - 1 - y) < 2):
                continue
            in_border = x < rim or x >= W - rim or y < rim or y >= H - rim
            tr, tg, tb = tpx[x, y][:3]
            grain = ((tr * pal["tex_tint"][0] + tg * pal["tex_tint"][1] + tb * pal["tex_tint"][2]) / 3.0) / 145.0
            grain = max(0.76, min(1.24, grain))

            if x == 0 or y == 0 or x == W - 1 or y == H - 1:
                col = _scale_rgb(pal["rim_lo"], 0.55)
                px[x, y] = (*col, 255)
                continue

            if in_border:
                # Top-left vs bottom-right bevel lighting
                d_edge = min(x, y, W - 1 - x, H - 1 - y)
                tl_bias = 1.0 if (x < y and x < W - 1 - y) or (y < x and y < H - 1 - x) else 0.0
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
                # Recessed inner cavity
                cx, cy = (x - W / 2.0) / (W / 2.0), (y - H / 2.0) / (H / 2.0)
                vig = max(0.65, 1.0 - 0.32 * (cx * cx + cy * cy))
                cav = _scale_rgb(pal["cavity"], vig * (0.85 + 0.25 * grain))
                # Inner bezel drop shadow at top and left edges of cavity
                if x == rim or y == rim:
                    cav = _scale_rgb(cav, 0.55)
                px[x, y] = (*cav, 255)

    # Composite sculpted relief gears inside (7..47, 7..47)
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
            # Drop shadow behind gear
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
            # Directional top-left relief gradient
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

    # Active / running frame: authentic GUIBTACT glowing orange-red inner selection ring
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
    w, h = frames[0].size
    # Build one shared 255-color palette from all opaque pixels across all frames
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
# 2. Warm Original BG2:EE Panel Skin (Skin 4 + MOS88994.PVRZ)
# ---------------------------------------------------------------------------

def _draw_chamfered_plate(
    w: int,
    h: int,
    leather: Image.Image,
    state: str,
    ox: int = 0,
    oy: int = 0,
) -> Image.Image:
    """Draw a classic BG2 chamfered dark brown tooled-leather plate with an
    antique gold double-bevel rim."""
    img = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    px = img.load()
    ltex = _sample_patch(leather, w, h, ox=ox, oy=oy).load()

    presets = {
        "normal": {
            "fill_mul": (1.00, 0.92, 0.82),
            "fill_add": (8, 2, -2),
            "rim_hi": (212, 174, 96),
            "rim_mid": (152, 114, 54),
            "rim_lo": (72, 48, 22),
            "groove": (28, 18, 10),
        },
        "active": {
            "fill_mul": (1.32, 1.18, 0.92),
            "fill_add": (28, 16, 2),
            "rim_hi": (250, 220, 128),
            "rim_mid": (206, 164, 78),
            "rim_lo": (112, 80, 32),
            "groove": (42, 26, 12),
        },
        "disabled": {
            "fill_mul": (0.72, 0.70, 0.68),
            "fill_add": (2, 2, 2),
            "rim_hi": (124, 110, 82),
            "rim_mid": (92, 80, 58),
            "rim_lo": (48, 40, 28),
            "groove": (22, 18, 14),
        },
    }
    p = presets[state]
    cut = 5

    for y in range(h):
        for x in range(w):
            # Distance from chamfered outer boundary (positive inside)
            dx = min(x, w - 1 - x)
            dy = min(y, h - 1 - y)
            d_diag = (dx + dy - cut) * 0.7071
            d = min(dx, dy, d_diag)
            if d < 0:
                continue

            tl = (x + y) < (w * 0.55 + h * 0.55)
            # Outer 1px dark outline
            if d < 1.0:
                px[x, y] = (18, 11, 6, 235)
                continue
            # Gold bevel ridge (1.0 .. 4.0)
            if d < 2.1:
                col = p["rim_hi"] if (y < h * 0.45 or x < 6) else p["rim_mid"]
                px[x, y] = (*col, 255)
                continue
            if d < 3.4:
                col = p["rim_mid"] if tl else p["rim_lo"]
                px[x, y] = (*col, 255)
                continue
            # Inner dark recessed groove (3.4 .. 4.8)
            if d < 4.8:
                px[x, y] = (*p["groove"], 255)
                continue

            # Leather interior with subtle vertical/edge vignette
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


def _draw_search_bar_strip(w: int, h: int, leather: Image.Image) -> Image.Image:
    """Draw a 660x66 sunken umber-leather search bar with thin antique-gold
    bevel and a crisp round magnifying glass inside the left 76px cap."""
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
                px[x, y] = (20, 13, 8, 235)
            elif d < 2.2:
                col = (192, 156, 86) if y < h // 2 else (138, 104, 50)
                px[x, y] = (*col, 255)
            elif d < 3.6:
                px[x, y] = (54, 36, 20, 255)
            else:
                lr, lg, lb = ltex[x, y][:3]
                # Deep sunken well + stronger shadow along top inner edge
                top_shad = 0.62 if d < 7.0 and y < h // 2 else 1.0
                r = _clamp(lr * 0.56 * top_shad)
                g = _clamp(lg * 0.52 * top_shad)
                b = _clamp(lb * 0.46 * top_shad)
                px[x, y] = (r, g, b, 255)

    # Draw crisp round antique-gold magnifying glass inside x=14..56 (well within 76px left cap)
    cx, cy = 38.0, 28.0
    r_outer, r_inner = 13.5, 9.8
    for y in range(h):
        for x in range(76):
            dist = math.hypot(x - cx, y - cy)
            # Subtle dark glass fill inside lens
            if dist < r_inner:
                cur = px[x, y][:3]
                px[x, y] = (*_scale_rgb(cur, 0.78, (4, 6, 8)), 255)
            # Specular glints on upper-left lens
            if 2.0 < abs(dist - 5.5) < 4.5 and x < cx - 1 and y < cy - 1 and (x - cx + y - cy) < -5:
                cur = px[x, y][:3]
                px[x, y] = (*_lerp_rgb(cur, (235, 224, 198), 0.25), 255)
            # Gold rim of lens
            if r_inner - 0.8 <= dist <= r_outer + 0.8:
                edge_cov = 1.0
                if dist < r_inner:
                    edge_cov = max(0.0, 1.0 - (r_inner - dist) / 0.8)
                elif dist > r_outer:
                    edge_cov = max(0.0, 1.0 - (dist - r_outer) / 0.8)
                mid = (r_outer + r_inner) * 0.5
                profile = 1.0 - abs(dist - mid) / ((r_outer - r_inner) * 0.5 + 0.6)
                tl = (x - cx) + (y - cy)
                col = _lerp_rgb((152, 114, 52), (242, 210, 128), max(0.0, min(1.0, 0.55 - tl * 0.03 + profile * 0.35)))
                px[x, y] = (*_lerp_rgb(px[x, y][:3], col, edge_cov), 255)

    # 45-degree handle from (cx - 8.5, cy + 8.5) down-left to (cx - 19.5, cy + 19.5)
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
                # Cross-axis highlight (top-left of handle lit)
                cross = ((x - px_proj) * (-vy) + (y - py_proj) * vx) / math.sqrt(vlen2)
                col = _lerp_rgb((128, 92, 42), (236, 204, 122), max(0.0, min(1.0, 0.5 - cross * 0.25)))
                px[x, y] = (*_lerp_rgb(px[x, y][:3], col, cov), 255)
    return img


def _draw_checkbox_frames(leather: Image.Image) -> list[Image.Image]:
    """Build 6 frames (28x28) for BFBCHK4.BAM:
    cycle 0 = checked, cycle 1 = unchecked, cycle 2 = dot/lock socket."""
    W = H = 28
    base = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    px = base.load()
    ltex = _sample_patch(leather, W, H, ox=420, oy=160).load()
    # 24x24 socket centered at (2..26, 2..26)
    for y in range(2, 26):
        for x in range(2, 26):
            d = min(x - 2, y - 2, 25 - x, 25 - y)
            if d == 0:
                px[x, y] = (20, 12, 7, 240)
            elif d == 1:
                col = (206, 168, 92) if (x < y or y == 3) else (120, 88, 42)
                px[x, y] = (*col, 255)
            elif d == 2:
                px[x, y] = (46, 30, 16, 255)
            else:
                lr, lg, lb = ltex[x, y][:3]
                px[x, y] = (_clamp(lr * 0.55), _clamp(lg * 0.50), _clamp(lb * 0.44), 255)

    def with_check() -> Image.Image:
        im = base.copy()
        d = ImageDraw.Draw(im)
        pts = [(7, 14), (12, 19), (21, 8)]
        d.line([(p[0] + 1, p[1] + 1) for p in pts], fill=(16, 10, 5, 220), width=4, joint="curve")
        d.line(pts, fill=(242, 204, 98, 255), width=3, joint="curve")
        d.line([(7, 13), (12, 18), (21, 7)], fill=(255, 240, 178, 255), width=1, joint="curve")
        return im

    def with_dot() -> Image.Image:
        im = base.copy()
        d = ImageDraw.Draw(im)
        d.rectangle([10, 12, 18, 16], fill=(224, 184, 88, 255), outline=(42, 26, 12, 255))
        return im

    checked = with_check()
    unchecked = base.copy()
    dot = with_dot()
    return [checked, checked.copy(), unchecked, unchecked.copy(), dot, dot.copy()]


def _draw_rails_and_corners(sandstone: Image.Image) -> tuple[Image.Image, Image.Image, Image.Image, Image.Image]:
    """Build BFBRAH (256x10), BFBRAV (10x128), and BFBCORN topLeft + bottomRight (38x28)
    matching build_frame_atlas.py's RAIL_AT = slice(6, 10) convention."""
    # Rail strip colors (4px wide): outer lip -> sunlit gold ridge -> mid bronze -> dark inner edge
    rail_rows = [
        (108, 82, 42),   # row 6 / col 6 (outer edge)
        (216, 180, 104), # row 7 / col 7 (bright ridge)
        (164, 128, 68),  # row 8 / col 8 (body)
        (34, 22, 12),    # row 9 / col 9 (inner crisp border)
    ]
    stex_h = _sample_patch(sandstone, 256, 10, ox=50, oy=50).load()
    brah = Image.new("RGBA", (256, 10), (0, 0, 0, 0))
    ph = brah.load()
    for x in range(256):
        g = (sum(stex_h[x, 6][:3]) / 3.0) / 145.0
        g = max(0.86, min(1.14, g))
        for dy, base in enumerate(rail_rows):
            ph[x, 6 + dy] = (*_scale_rgb(base, g), 255)

    stex_v = _sample_patch(sandstone, 10, 128, ox=180, oy=40).load()
    brav = Image.new("RGBA", (10, 128), (0, 0, 0, 0))
    pv = brav.load()
    for y in range(128):
        g = (sum(stex_v[6, y][:3]) / 3.0) / 145.0
        g = max(0.86, min(1.14, g))
        for dx, base in enumerate(rail_rows):
            pv[6 + dx, y] = (*_scale_rgb(base, g), 255)

    # Top-Left Corner (38x28): ornate sandstone-and-gold corner boss with crimson ruby gem
    tl = Image.new("RGBA", (38, 28), (0, 0, 0, 0))
    ptl = tl.load()
    st = _sample_patch(sandstone, 38, 28, ox=220, oy=220).load()
    # Sculpted L-shaped boss spanning x=0..24, y=0..20 with chamfered inner edge + ruby bezel at (10, 9)
    for y in range(28):
        for x in range(38):
            grain = max(0.85, min(1.16, (sum(st[x, y][:3]) / 3.0) / 145.0))
            in_boss = (x < 25 and y < 10) or (x < 14 and y < 22) or (x + y < 26 and x < 24 and y < 21)
            if in_boss:
                # Outer dark outline on outer edges and inner stepped silhouette
                d_outer = min(x, y)
                d_diag = (25 - (x + y)) * 0.7071
                if d_outer == 0 or (x == 24 and y < 10) or (y == 21 and x < 14) or (0 <= d_diag < 1.1 and x >= 10 and y >= 7):
                    ptl[x, y] = (34, 22, 12, 255)
                elif d_outer == 1 or (x == 1 and y < 21) or (y == 1 and x < 24):
                    ptl[x, y] = (*_scale_rgb((222, 186, 108), grain), 255)
                else:
                    ptl[x, y] = (*_scale_rgb((174, 138, 76), grain), 255)
            elif y < 4:
                ptl[x, y] = (*_scale_rgb(rail_rows[y], grain), 255)
            elif x < 4:
                ptl[x, y] = (*_scale_rgb(rail_rows[x], grain), 255)

    # Faceted crimson cabochon ruby in gold bezel at (10, 9)
    rcx, rcy = 10.0, 9.0
    for y in range(28):
        for x in range(38):
            dist = math.hypot(x - rcx, y - rcy)
            if dist <= 6.2:
                if dist >= 4.4:
                    col = _lerp_rgb((128, 92, 38), (244, 212, 124), 0.5 - (x - rcx + y - rcy) * 0.06)
                    ptl[x, y] = (*col, 255)
                else:
                    # Deep ruby body + top-left glint
                    shade = max(0.25, 1.0 - dist / 5.2)
                    col = _lerp_rgb((92, 14, 18), (196, 36, 42), shade)
                    if math.hypot(x - (rcx - 1.5), y - (rcy - 1.5)) < 1.3:
                        col = (252, 198, 192)
                    ptl[x, y] = (*col, 255)

    # Bottom-Right Corner (38x28): distinct antique-bronze scrolled bracket clasp (no ruby,
    # shifted and shaped specifically for bottom-right so topLeft != bottomRight)
    br = Image.new("RGBA", (38, 28), (0, 0, 0, 0))
    pbr = br.load()
    st2 = _sample_patch(sandstone, 38, 28, ox=420, oy=310).load()
    for y in range(28):
        for x in range(38):
            grain = max(0.85, min(1.16, (sum(st2[x, y][:3]) / 3.0) / 145.0))
            rx, ry = 37 - x, 27 - y
            in_clasp = (rx < 18 and ry < 7) or (rx < 9 and ry < 16) or (rx + ry < 18 and rx < 16 and ry < 15)
            if in_clasp:
                if rx == 0 or ry == 0 or rx == 17 or ry == 15 or (rx + ry >= 16 and rx >= 8 and ry >= 6):
                    pbr[x, y] = (34, 22, 12, 255)
                elif rx <= 2 or ry <= 2:
                    pbr[x, y] = (*_scale_rgb((198, 162, 88), grain), 255)
                else:
                    pbr[x, y] = (*_scale_rgb((148, 114, 58), grain), 255)
            elif y >= 24:
                pbr[x, y] = (*_scale_rgb(rail_rows[27 - y], grain), 255)
            elif x >= 34:
                pbr[x, y] = (*_scale_rgb(rail_rows[37 - x], grain), 255)
    # Small gold rivet on bottom-right clasp
    for y in range(28):
        for x in range(38):
            d = math.hypot(x - 32.0, y - 22.0)
            if d < 2.6:
                pbr[x, y] = (232, 198, 116, 255) if d < 1.6 else (72, 50, 22, 255)

    return brah, brav, tl, br


def _write_bam_v2_with_cycle4(
    bam_path: Path,
    new_frames_blocks: list[tuple[int, int, int, int, int, int]],
) -> None:
    """Preserve cycles 0..3 of an existing BAM V2 file and set/replace cycle 4.
    `new_frames_blocks` is a list of `(page, sx, sy, w, h, dx_dummy)` for cycle 4."""
    raw = bam_path.read_bytes()
    old_frames, old_blocks, old_cycles = eb.parse_bam_v2(raw)
    assert len(old_cycles) >= 4, f"{bam_path.name}: expected >=4 cycles"

    # Keep only frames/blocks belonging to cycles 0..3
    keep_frames = []
    keep_blocks = []
    keep_cycles = []
    for cnt, st in old_cycles[:4]:
        new_st = len(keep_frames)
        keep_cycles.append((cnt, new_st))
        for fi in range(st, st + cnt):
            w, h, cx, cy, bs, bc = old_frames[fi]
            new_bs = len(keep_blocks)
            for bi in range(bs, bs + bc):
                keep_blocks.append(old_blocks[bi])
            keep_frames.append((w, h, cx, cy, new_bs, bc))

    c4_start = len(keep_frames)
    keep_cycles.append((len(new_frames_blocks), c4_start))
    for page, sx, sy, w, h in new_frames_blocks:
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


def main() -> int:
    leather, sandstone = _load_textures()

    # 1. Build BFBOTAB.BAM (54x54, 3 cycles x 2 frames)
    gear = _extract_gear_height(40)
    hud_frames: list[Image.Image] = []
    for skin in ("bg1", "bg2", "sod"):
        hud_frames.append(_build_hud_button_frame(gear, sandstone, skin, active=False))
        hud_frames.append(_build_hud_button_frame(gear, sandstone, skin, active=True))
    _write_bam_v1(hud_frames, [(2, 0), (2, 2), (2, 4)], BUFFBOT / "BFBOTAB.BAM")
    print("Wrote buffbot/BFBOTAB.BAM (54x54, 3 cycles x 2 frames)")

    # Save HUD preview in scratch
    prev_dir = SCRATCH_ART.parent / "proto_preview"
    prev_dir.mkdir(parents=True, exist_ok=True)
    hud_sheet = Image.new("RGBA", (6 * 120, 128), (20, 20, 20, 255))
    for i, im in enumerate(hud_frames):
        hud_sheet.paste(im.resize((108, 108), Image.NEAREST), (6 + i * 120, 10), im.resize((108, 108), Image.NEAREST))
    hud_sheet.save(prev_dir / "bfbotab_preview.png")

    # 2. Pack Skin 4 (vbg2) art onto MOS88994.PVRZ (1024x1024)
    PAGE = 88994
    atlas = Image.new("RGBA", (1024, 1024), (0, 0, 0, 0))

    # Helper to paste and record (PAGE, x, y, w, h)
    def place(im: Image.Image, x: int, y: int) -> tuple[int, int, int, int, int]:
        atlas.paste(im, (x, y))
        return (PAGE, x, y, im.width, im.height)

    # BFBPLAT (360x68 x 4) at y=0..272, x=0
    plat_rects = [
        place(_draw_chamfered_plate(360, 68, leather, "normal", ox=0, oy=0), 0, 0),
        place(_draw_chamfered_plate(360, 68, leather, "active", ox=40, oy=20), 0, 68),
        place(_draw_chamfered_plate(360, 68, leather, "active", ox=40, oy=20), 0, 136),
        place(_draw_chamfered_plate(360, 68, leather, "disabled", ox=80, oy=40), 0, 204),
    ]
    # BFBTAB (320x68 x 4) at y=0..272, x=364
    tab_rects = [
        place(_draw_chamfered_plate(320, 68, leather, "normal", ox=120, oy=60), 364, 0),
        place(_draw_chamfered_plate(320, 68, leather, "active", ox=160, oy=80), 364, 68),
        place(_draw_chamfered_plate(320, 68, leather, "active", ox=160, oy=80), 364, 136),
        place(_draw_chamfered_plate(320, 68, leather, "disabled", ox=200, oy=100), 364, 204),
    ]
    # BFBCAST (350x90 x 4) at y=280..640, x=0
    cast_rects = [
        place(_draw_chamfered_plate(350, 90, leather, "normal", ox=240, oy=120), 0, 280),
        place(_draw_chamfered_plate(350, 90, leather, "active", ox=280, oy=140), 0, 370),
        place(_draw_chamfered_plate(350, 90, leather, "active", ox=280, oy=140), 0, 460),
        place(_draw_chamfered_plate(350, 90, leather, "disabled", ox=320, oy=160), 0, 550),
    ]
    # BFBSEAR strip (660x66) at x=0, y=650
    search_im = _draw_search_bar_strip(660, 66, leather)
    place(search_im, 0, 650)
    search_rects = [
        (PAGE, 0, 650, 660, 66),    # full
        (PAGE, 0, 650, 76, 66),     # left cap
        (PAGE, 76, 650, 518, 66),   # middle
        (PAGE, 594, 650, 66, 66),   # right cap
    ]
    # Checkboxes (28x28 x 3 unique states) at x=700, y=0..84
    chk_frames = _draw_checkbox_frames(leather)
    chk_on = place(chk_frames[0], 700, 0)
    chk_off = place(chk_frames[2], 700, 28)
    chk_dot = place(chk_frames[4], 700, 56)

    # 9-slice rails & corners at y=730..
    brah_im, brav_im, tl_im, br_im = _draw_rails_and_corners(sandstone)
    brah_rect = place(brah_im, 0, 730)
    brav_rect = place(brav_im, 740, 0)
    tl_rect = place(tl_im, 760, 0)
    br_rect = place(br_im, 800, 0)

    pvrz_bytes = p2p.write_pvrz(atlas, VISUAL / f"MOS{PAGE}.PVRZ")
    atlas.save(prev_dir / f"MOS{PAGE}_preview.png")
    print(f"Wrote buffbot/visual/MOS{PAGE}.PVRZ ({pvrz_bytes} bytes)")

    # 3. Update BAM V2 files
    _write_bam_v2_with_cycle4(VISUAL / "BFBPLAT.BAM", plat_rects)
    _write_bam_v2_with_cycle4(VISUAL / "BFBTAB.BAM", tab_rects)
    _write_bam_v2_with_cycle4(VISUAL / "BFBCAST.BAM", cast_rects)
    _write_bam_v2_with_cycle4(VISUAL / "BFBSEAR.BAM", search_rects)
    _write_bam_v2_with_cycle4(VISUAL / "BFBCORN.BAM", [tl_rect, br_rect])
    _write_bam_v2_with_cycle4(VISUAL / "BFBRAH.BAM", [brah_rect])
    _write_bam_v2_with_cycle4(VISUAL / "BFBRAV.BAM", [brav_rect])
    _write_fresh_bam_v2(
        VISUAL / "BFBCHK4.BAM",
        [
            [chk_on, chk_on],
            [chk_off, chk_off],
            [chk_dot, chk_dot],
        ],
    )
    print("Updated Cycle 4 on 7 BAM V2 files and wrote buffbot/visual/BFBCHK4.BAM")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
