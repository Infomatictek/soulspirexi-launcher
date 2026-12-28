#!/usr/bin/env python3
"""
SoulspireXI Custom Status Icon & 57.DAT Builder.

Reads modules/custom/data/custom_status_manifest.json, generates 32x32 FFXI-styled
status icons (exported as PNGs under assets/status_icons/<iconId>.png), and patches
ROM/119/57.DAT with the encoded 32-bit BGRA icons (0x00..0x80 alpha) and English
hover tooltips.
"""

from __future__ import annotations

import argparse
import json
import math
import shutil
import struct
import zlib
from pathlib import Path

try:
    from PIL import Image, ImageDraw
except ImportError:
    Image = None
    ImageDraw = None

RECORD_SIZE = 6144
TEXT_OFFSET = 0x2C
TEXT_END = 0x280
IMG_HDR_OFFSET = 0x280
PIXEL_OFFSET = 0x2BD
PIXEL_SIZE = 32 * 32 * 4  # 4096 bytes

# Standard 44-byte header template (bytes 0x02..0x2B) from retail rol1 status records
STANDARD_HDR_TAIL = bytes.fromhex(
    "0000"
    "80000000"
    "06000000"
    "00000000"
    "80000000"
    "0000000000000000"
    "0000000000000000"
    "0000000000000000"
)

BITMAP_INFO_HEADER = struct.pack("<IIIHHIIIIII", 40, 32, 32, 1, 32, 0, 0, 0, 0, 0, 32)


def ror1(b: int) -> int:
    return ((b >> 1) | ((b & 1) << 7)) & 0xFF


def encode_ffxi_text(text: str, max_bytes: int) -> bytes:
    raw = text.encode("cp932", errors="replace")[: max_bytes - 1]
    encoded = bytes(ror1(b) for b in raw)
    return encoded.ljust(max_bytes, b"\x00")


def hex_to_rgb(hex_str: str) -> tuple[int, int, int]:
    h = hex_str.lstrip("#")
    return int(h[0:2], 16), int(h[2:4], 16), int(h[4:6], 16)


def mix_rgb(c1: tuple[int, int, int], c2: tuple[int, int, int], t: float) -> tuple[int, int, int]:
    return (
        int(c1[0] * (1.0 - t) + c2[0] * t),
        int(c1[1] * (1.0 - t) + c2[1] * t),
        int(c1[2] * (1.0 - t) + c2[2] * t),
    )


def draw_motif(draw: ImageDraw.ImageDraw, motif: str, accent: tuple[int, int, int], hi: tuple[int, int, int], s: int = 4) -> None:
    """Draw a high-contrast silhouette glyph on a 32*s x 32*s supersampled canvas."""
    cx, cy = 16 * s, 16 * s

    def p(x: float, y: float) -> tuple[float, float]:
        return (x * s, y * s)

    if motif in ("shield_ward", "spartan_shield", "rune_shield", "blood_shield", "templar_shield", "gear_shield", "radiant_shield"):
        pts = [p(9, 8), p(23, 8), p(23, 17), p(16, 25), p(9, 17)]
        draw.polygon(pts, fill=accent, outline=hi)
        inner = [p(12, 11), p(20, 11), p(20, 16), p(16, 21), p(12, 16)]
        draw.polygon(inner, fill=mix_rgb(accent, (20, 20, 30), 0.45))
        if motif == "spartan_shield":
            draw.line([p(16, 10), p(16, 22)], fill=hi, width=2 * s)
            draw.line([p(11, 15), p(21, 15)], fill=hi, width=2 * s)
        elif motif in ("rune_shield", "radiant_shield", "templar_shield"):
            draw.polygon([p(16, 11), p(19, 15), p(16, 20), p(13, 15)], fill=hi)
        elif motif == "gear_shield":
            draw.ellipse([p(13, 12), p(19, 18)], outline=hi, width=2 * s)

    elif motif in ("sword_surge", "sun_sword", "rapier_arc", "fencing_thrust", "sheathed_blade"):
        draw.line([p(9, 23), p(22, 10)], fill=hi, width=3 * s)
        draw.polygon([p(20, 9), p(24, 8), p(23, 12)], fill=hi)
        draw.line([p(11, 17), p(15, 21)], fill=accent, width=2 * s)
        draw.line([p(8, 24), p(11, 21)], fill=accent, width=3 * s)
        if motif == "sun_sword":
            draw.ellipse([p(19, 8), p(24, 13)], outline=accent, width=s)

    elif motif in ("crossed_blades", "twin_shuriken", "ashura_crest"):
        draw.line([p(9, 23), p(23, 9)], fill=hi, width=2 * s)
        draw.line([p(9, 9), p(23, 23)], fill=accent, width=2 * s)
        draw.ellipse([p(14, 14), p(18, 18)], fill=hi)

    elif motif == "severed_blade":
        draw.line([p(9, 23), p(15, 17)], fill=accent, width=3 * s)
        draw.line([p(18, 14), p(23, 9)], fill=hi, width=3 * s)
        draw.line([p(13, 12), p(20, 19)], fill=(255, 80, 60), width=2 * s)

    elif motif == "shattered_armor":
        pts = [p(9, 9), p(23, 9), p(22, 22), p(16, 25), p(10, 22)]
        draw.polygon(pts, fill=accent, outline=hi)
        draw.line([p(17, 9), p(14, 15), p(18, 18), p(14, 24)], fill=(25, 10, 10), width=2 * s)

    elif motif == "crosshair_expose":
        draw.ellipse([p(9, 9), p(23, 23)], outline=accent, width=2 * s)
        draw.ellipse([p(14, 14), p(18, 18)], fill=hi)
        for a, b in [(p(16, 6), p(16, 12)), (p(16, 20), p(16, 26)), (p(6, 16), p(12, 16)), (p(20, 16), p(26, 16))]:
            draw.line([a, b], fill=hi, width=2 * s)

    elif motif in ("chain_burst", "astral_ring", "cosmic_sigil"):
        draw.ellipse([p(8, 11), p(17, 20)], outline=accent, width=2 * s)
        draw.ellipse([p(15, 11), p(24, 20)], outline=hi, width=2 * s)
        draw.polygon([p(16, 7), p(18, 12), p(16, 15), p(14, 12)], fill=hi)

    elif motif in ("dice_debt", "crown_dice", "card_pip"):
        draw.rounded_rectangle([p(9, 9), p(23, 23)], radius=3 * s, fill=accent, outline=hi, width=s)
        for px, py in [(12.5, 12.5), (19.5, 12.5), (16, 16), (12.5, 19.5), (19.5, 19.5)]:
            draw.ellipse([p(px - 1.3, py - 1.3), p(px + 1.3, py + 1.3)], fill=(20, 20, 25))
        if motif == "crown_dice":
            draw.polygon([p(10, 9), p(13, 5), p(16, 8), p(19, 5), p(22, 9)], fill=hi)

    elif motif in ("heart_cross", "leaf_heart", "rose_waltz"):
        draw.ellipse([p(9, 10), p(16, 17)], fill=accent)
        draw.ellipse([p(16, 10), p(23, 17)], fill=accent)
        draw.polygon([p(9, 14), p(23, 14), p(16, 23)], fill=accent)
        draw.line([p(16, 12), p(16, 19)], fill=hi, width=2 * s)
        draw.line([p(13, 15), p(19, 15)], fill=hi, width=2 * s)

    elif motif == "covenant_might":
        draw.line([p(16, 7), p(16, 23)], fill=hi, width=3 * s)
        draw.polygon([p(16, 6), p(19, 11), p(13, 11)], fill=hi)
        draw.line([p(10, 19), p(22, 19)], fill=accent, width=2 * s)
        draw.ellipse([p(14, 22), p(18, 26)], fill=accent)

    elif motif == "covenant_guard":
        pts = [p(16, 7), p(24, 11), p(22, 20), p(16, 25), p(10, 20), p(8, 11)]
        draw.polygon(pts, fill=mix_rgb(accent, (20, 30, 45), 0.35), outline=hi)
        draw.line([p(16, 10), p(16, 22)], fill=hi, width=2 * s)
        draw.line([p(11, 15), p(21, 15)], fill=accent, width=2 * s)

    elif motif == "covenant_wisdom":
        draw.ellipse([p(8, 8), p(24, 24)], outline=accent, width=2 * s)
        draw.polygon([p(16, 8), p(19, 14), p(24, 16), p(19, 18), p(16, 24), p(13, 18), p(8, 16), p(13, 14)], fill=hi)

    elif motif == "covenant_life":
        draw.ellipse([p(8, 8), p(24, 24)], outline=accent, width=2 * s)
        draw.rectangle([p(14, 9), p(18, 23)], fill=hi)
        draw.rectangle([p(9, 14), p(23, 18)], fill=hi)

    elif motif in ("light_cross", "chalice_glow", "angel_veil", "sanctuary_halo", "holy_crest"):
        draw.rectangle([p(14, 8), p(18, 24)], fill=hi)
        draw.rectangle([p(10, 12), p(22, 16)], fill=hi)
        draw.ellipse([p(9, 9), p(23, 23)], outline=accent, width=s)

    elif motif in ("lightning_rune", "overcharge_bolt", "azure_bolt", "flame_blade"):
        pts = [p(18, 7), p(11, 16), p(16, 16), p(13, 25), p(21, 15), p(16, 15)]
        draw.polygon(pts, fill=hi, outline=accent)

    elif motif in ("music_note", "double_note", "harp_wave", "sonic_burst", "iron_clef"):
        draw.ellipse([p(10, 18), p(15, 23)], fill=accent, outline=hi)
        draw.line([p(15, 20), p(15, 9)], fill=hi, width=2 * s)
        draw.line([p(15, 9), p(22, 11)], fill=hi, width=2 * s)
        if motif in ("double_note", "harp_wave", "sonic_burst"):
            draw.ellipse([p(18, 17), p(23, 22)], fill=accent, outline=hi)
            draw.line([p(22, 19), p(22, 11)], fill=hi, width=2 * s)

    elif motif in ("lotus_chi", "yin_yang_chi", "lifebinder_drop", "azure_orb", "water_spiral", "moon_sanctuary"):
        draw.ellipse([p(9, 9), p(23, 23)], fill=mix_rgb(accent, (20, 30, 45), 0.35), outline=hi, width=2 * s)
        draw.polygon([p(16, 10), p(21, 17), p(16, 22), p(11, 17)], fill=accent, outline=hi)

    elif motif in ("axe_fury", "wolf_fang", "claw_slash", "roar_wave"):
        draw.polygon([p(10, 9), p(22, 13), p(19, 23), p(13, 18)], fill=accent, outline=hi)
        draw.line([p(10, 22), p(21, 11)], fill=hi, width=2 * s)

    elif motif in ("bow_arrow", "katana_guard"):
        draw.arc([p(9, 8), p(21, 24)], start=270, end=90, fill=accent, width=2 * s)
        draw.line([p(15, 8), p(15, 24)], fill=hi, width=s)
        draw.line([p(9, 16), p(24, 16)], fill=hi, width=2 * s)

    elif motif in ("smoke_cloud", "white_wing", "wyvern_wing", "ribbon_veil"):
        draw.ellipse([p(8, 13), p(16, 21)], fill=accent)
        draw.ellipse([p(13, 10), p(22, 19)], fill=hi)
        draw.ellipse([p(16, 14), p(24, 22)], fill=accent)

    elif motif in ("canopy_leaf", "bark_plate", "dragon_scale", "azure_shell", "diamond_crest", "blood_shield", "dread_helm", "paw_emblem", "beast_link", "rune_burst", "ascendant_star"):
        draw.polygon([p(16, 7), p(24, 16), p(16, 25), p(8, 16)], fill=accent, outline=hi)
        draw.polygon([p(16, 11), p(20, 16), p(16, 21), p(12, 16)], fill=hi)

    elif motif == "covenant_might":
        img.line(15.5, 7, 15.5, 22, hi, 1.8)
        img.diamond(15.5, 9, 3.0, 2.5, hi)
        img.line(10, 19, 21, 19, accent, 1.5)
        img.circle(15.5, 23.5, 2.0, accent)
    elif motif == "covenant_guard":
        img.rect(10, 9, 21, 19, accent)
        img.diamond(15.5, 19.5, 5.8, 4.5, accent)
        img.line(15.5, 10, 15.5, 22, hi, 1.2)
        img.line(11, 15, 20, 15, hi, 1.2)
    elif motif == "covenant_wisdom":
        img.circle(15.5, 15.5, 8.0, accent, outline=True, width=1.8)
        img.diamond(15.5, 15.5, 5.5, 5.5, hi)
        img.circle(15.5, 15.5, 2.0, accent)
    elif motif == "covenant_life":
        img.circle(15.5, 15.5, 8.0, accent, outline=True, width=1.8)
        img.rect(14, 9, 17, 22, hi)
        img.rect(9, 14, 22, 17, hi)
    else:
        draw.polygon([p(16, 8), p(23, 16), p(16, 24), p(9, 16)], fill=accent, outline=hi)


class SimpleIcon:
    """Minimal pure-Python 32x32 RGBA canvas + PNG encoder fallback when Pillow is unavailable."""

    def __init__(self, width: int = 32, height: int = 32) -> None:
        self.width = width
        self.height = height
        self.pixels: list[list[tuple[int, int, int, int]]] = [
            [(0, 0, 0, 0) for _ in range(width)] for _ in range(height)
        ]

    def set_px(self, x: int, y: int, rgba: tuple[int, int, int, int]) -> None:
        if 0 <= x < self.width and 0 <= y < self.height:
            self.pixels[y][x] = rgba

    def rect(self, x0: int, y0: int, x1: int, y1: int, fill: tuple[int, int, int, int]) -> None:
        for y in range(max(0, y0), min(self.height, y1 + 1)):
            for x in range(max(0, x0), min(self.width, x1 + 1)):
                self.pixels[y][x] = fill

    def line(self, x0: float, y0: float, x1: float, y1: float, color: tuple[int, int, int, int], radius: float = 1.0) -> None:
        steps = max(1, int(max(abs(x1 - x0), abs(y1 - y0)) * 2))
        r2 = radius * radius
        for step in range(steps + 1):
            t = step / steps
            px = x0 + (x1 - x0) * t
            py = y0 + (y1 - y0) * t
            for yy in range(int(py - radius - 1), int(py + radius + 2)):
                for xx in range(int(px - radius - 1), int(px + radius + 2)):
                    if (xx - px) ** 2 + (yy - py) ** 2 <= r2:
                        self.set_px(xx, yy, color)

    def circle(self, cx: float, cy: float, r: float, color: tuple[int, int, int, int], outline: bool = False, width: float = 1.6) -> None:
        inner = max(0.0, r - width)
        for y in range(self.height):
            for x in range(self.width):
                d = math.hypot(x - cx, y - cy)
                if outline:
                    if inner <= d <= r:
                        self.pixels[y][x] = color
                elif d <= r:
                    self.pixels[y][x] = color

    def diamond(self, cx: float, cy: float, rx: float, ry: float, color: tuple[int, int, int, int]) -> None:
        for y in range(self.height):
            for x in range(self.width):
                if abs(x - cx) / rx + abs(y - cy) / ry <= 1.0:
                    self.pixels[y][x] = color

    def to_png_bytes(self) -> bytes:
        def chunk(tag: bytes, data: bytes) -> bytes:
            return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)

        raw = bytearray()
        for y in range(self.height):
            raw.append(0)
            for x in range(self.width):
                raw.extend(self.pixels[y][x])
        ihdr = struct.pack(">IIBBBBB", self.width, self.height, 8, 6, 0, 0, 0)
        return (
            b"\x89PNG\r\n\x1a\n"
            + chunk(b"IHDR", ihdr)
            + chunk(b"IDAT", zlib.compress(bytes(raw), 9))
            + chunk(b"IEND", b"")
        )

    def save(self, path: Path, format: str = "PNG") -> None:
        Path(path).write_bytes(self.to_png_bytes())


def render_icon_fallback(entry: dict) -> SimpleIcon:
    theme = entry["visualTheme"]
    role = theme["role"]
    border_rgb = hex_to_rgb(theme["border"])
    accent_rgb = hex_to_rgb(theme["accent"])
    hi_rgb = mix_rgb(accent_rgb, (255, 255, 255), 0.55)
    rim_dark = mix_rgb(border_rgb, (0, 0, 0), 0.5)
    bg_dark = (28, 10, 14, 240) if role == "debuff" else (12, 16, 28, 240)
    border = (*border_rgb, 255)
    dark = (*rim_dark, 255)
    accent = (*accent_rgb, 255)
    hi = (*hi_rgb, 255)

    img = SimpleIcon(32, 32)
    img.rect(2, 2, 29, 29, dark)
    img.rect(3, 3, 28, 28, border)
    img.rect(5, 5, 26, 26, bg_dark)
    if role == "debuff":
        for cx, cy in ((4, 4), (27, 4), (4, 27), (27, 27)):
            img.rect(cx - 1, cy - 1, cx + 1, cy + 1, border)

    motif = theme.get("motif", "")
    if motif == "severed_blade":
        img.line(9, 22, 15, 16, accent, 1.8)
        img.line(17, 14, 22, 9, hi, 1.8)
        img.line(12, 12, 20, 20, (255, 80, 60, 255), 1.4)
    elif motif == "shattered_armor":
        img.rect(10, 9, 21, 20, accent)
        img.diamond(15.5, 20, 6, 4.5, accent)
        img.line(16, 9, 14, 15, (25, 10, 10, 255), 1.4)
        img.line(14, 15, 18, 18, (25, 10, 10, 255), 1.4)
        img.line(18, 18, 14, 23, (25, 10, 10, 255), 1.4)
    elif motif == "astral_ring":
        img.circle(15.5, 15.5, 8.0, accent, outline=True, width=2.2)
        img.diamond(15.5, 15.5, 4.0, 4.0, hi)
    elif motif == "chain_burst":
        img.circle(12.5, 15.5, 5.5, accent, outline=True, width=1.8)
        img.circle(18.5, 15.5, 5.5, hi, outline=True, width=1.8)
    elif motif == "crosshair_expose":
        img.circle(15.5, 15.5, 7.0, accent, outline=True, width=1.8)
        img.line(15.5, 7, 15.5, 11.5, hi, 1.1)
        img.line(15.5, 19.5, 15.5, 24, hi, 1.1)
        img.line(7, 15.5, 11.5, 15.5, hi, 1.1)
        img.line(19.5, 15.5, 24, 15.5, hi, 1.1)
        img.circle(15.5, 15.5, 2.2, hi)
    elif motif == "cosmic_sigil":
        img.diamond(15.5, 15.5, 8.0, 8.0, accent)
        img.circle(15.5, 15.5, 4.2, hi, outline=True, width=1.5)
        img.circle(15.5, 15.5, 1.8, bg_dark)
    elif motif == "covenant_might":
        img.line(15.5, 7, 15.5, 22, hi, 1.8)
        img.diamond(15.5, 9, 3.0, 2.5, hi)
        img.line(10, 19, 21, 19, accent, 1.5)
        img.circle(15.5, 23.5, 2.0, accent)
    elif motif == "covenant_guard":
        img.rect(10, 9, 21, 19, accent)
        img.diamond(15.5, 19.5, 5.8, 4.5, accent)
        img.line(15.5, 10, 15.5, 22, hi, 1.2)
        img.line(11, 15, 20, 15, hi, 1.2)
    elif motif == "covenant_wisdom":
        img.circle(15.5, 15.5, 8.0, accent, outline=True, width=1.8)
        img.diamond(15.5, 15.5, 5.5, 5.5, hi)
        img.circle(15.5, 15.5, 2.0, accent)
    elif motif == "covenant_life":
        img.circle(15.5, 15.5, 8.0, accent, outline=True, width=1.8)
        img.rect(14, 9, 17, 22, hi)
        img.rect(9, 14, 22, 17, hi)
    else:
        img.diamond(15.5, 15.5, 7.5, 7.5, accent)
        img.diamond(15.5, 15.5, 3.8, 3.8, hi)
    return img


def render_icon(entry: dict):
    if Image is None or ImageDraw is None:
        return render_icon_fallback(entry)
    theme = entry["visualTheme"]
    role = theme["role"]
    border_rgb = hex_to_rgb(theme["border"])
    accent_rgb = hex_to_rgb(theme["accent"])
    hi_rgb = mix_rgb(accent_rgb, (255, 255, 255), 0.55)

    s = 4
    img = Image.new("RGBA", (32 * s, 32 * s), (0, 0, 0, 0))
    draw = ImageDraw.Draw(img)

    # Outer FFXI-style beveled badge frame
    bg_dark = (28, 10, 14, 240) if role == "debuff" else (12, 16, 28, 240)
    rim_light = mix_rgb(border_rgb, (255, 255, 255), 0.4)
    rim_dark = mix_rgb(border_rgb, (0, 0, 0), 0.5)

    if role == "debuff":
        # Diamond/octagonal beveled debuff frame for instant visual distinction
        draw.rounded_rectangle([2 * s, 2 * s, 30 * s, 30 * s], radius=4 * s, fill=bg_dark, outline=rim_dark, width=2 * s)
        draw.rounded_rectangle([3 * s, 3 * s, 29 * s, 29 * s], radius=3 * s, outline=border_rgb, width=s)
        # Corner crimson ticks
        for cx, cy in [(4 * s, 4 * s), (28 * s, 4 * s), (4 * s, 28 * s), (28 * s, 28 * s)]:
            draw.ellipse([cx - 2 * s, cy - 2 * s, cx + 2 * s, cy + 2 * s], fill=border_rgb)
    elif motif == "covenant_might":
        img.line(15.5, 7, 15.5, 22, hi, 1.8)
        img.diamond(15.5, 9, 3.0, 2.5, hi)
        img.line(10, 19, 21, 19, accent, 1.5)
        img.circle(15.5, 23.5, 2.0, accent)
    elif motif == "covenant_guard":
        img.rect(10, 9, 21, 19, accent)
        img.diamond(15.5, 19.5, 5.8, 4.5, accent)
        img.line(15.5, 10, 15.5, 22, hi, 1.2)
        img.line(11, 15, 20, 15, hi, 1.2)
    elif motif == "covenant_wisdom":
        img.circle(15.5, 15.5, 8.0, accent, outline=True, width=1.8)
        img.diamond(15.5, 15.5, 5.5, 5.5, hi)
        img.circle(15.5, 15.5, 2.0, accent)
    elif motif == "covenant_life":
        img.circle(15.5, 15.5, 8.0, accent, outline=True, width=1.8)
        img.rect(14, 9, 17, 22, hi)
        img.rect(9, 14, 22, 17, hi)
    else:
        draw.rounded_rectangle([2 * s, 2 * s, 30 * s, 30 * s], radius=5 * s, fill=bg_dark, outline=rim_dark, width=2 * s)
        draw.arc([2 * s, 2 * s, 30 * s, 30 * s], start=135, end=315, fill=rim_light, width=s)
        draw.rounded_rectangle([3 * s, 3 * s, 29 * s, 29 * s], radius=4 * s, outline=border_rgb, width=s)

    draw_motif(draw, theme["motif"], accent_rgb, hi_rgb, s=s)
    return img.resize((32, 32), Image.Resampling.LANCZOS)


def encode_icon_pixels(img) -> bytes:
    """Encode 32x32 RGBA image into bottom-up BGRA with FFXI 0x00..0x80 alpha."""
    if isinstance(img, SimpleIcon):
        buf = bytearray()
        for y in range(31, -1, -1):
            for x in range(32):
                r, g, b, a = img.pixels[y][x]
                ffxi_a = (a * 128 + 127) // 255
                buf.extend((b, g, r, ffxi_a))
        assert len(buf) == PIXEL_SIZE
        return bytes(buf)
    rgba = img.convert("RGBA")
    px = rgba.load()
    buf = bytearray()
    for y in range(31, -1, -1):  # bottom-up BMP order
        for x in range(32):
            r, g, b, a = px[x, y]
            ffxi_a = (a * 128 + 127) // 255
            buf.extend((b, g, r, ffxi_a))
    assert len(buf) == PIXEL_SIZE
    return bytes(buf)


def build_record(entry: dict, img) -> bytes:
    icon_id = entry["iconId"]
    tooltip = entry["tooltip"]

    rec = bytearray(RECORD_SIZE)
    # 0x00..0x01: encoded iconId
    rec[0] = ror1(icon_id & 0xFF)
    rec[1] = ror1((icon_id >> 8) & 0xFF)
    rec[2:TEXT_OFFSET] = STANDARD_HDR_TAIL

    # 0x2C..0x280: encoded tooltip
    rec[TEXT_OFFSET:TEXT_END] = encode_ffxi_text(tooltip, TEXT_END - TEXT_OFFSET)

    # 0x280..0x2BD: image header
    tex_name = f"sts_iconox{icon_id:03d}_32".encode("ascii")[:16].ljust(16, b" ")
    rec[IMG_HDR_OFFSET : IMG_HDR_OFFSET + 4] = b"\x39\x10\x00\x00"
    rec[IMG_HDR_OFFSET + 4] = 0x91
    rec[IMG_HDR_OFFSET + 5 : IMG_HDR_OFFSET + 21] = tex_name
    rec[IMG_HDR_OFFSET + 21 : PIXEL_OFFSET] = BITMAP_INFO_HEADER

    # 0x2BD..0x12BD: 32x32 BGRA pixels
    rec[PIXEL_OFFSET : PIXEL_OFFSET + PIXEL_SIZE] = encode_icon_pixels(img)
    rec[RECORD_SIZE - 1] = 0xFF
    return bytes(rec)


D_MSG_HEADER_SIZE = 64
D_MSG_TOC_SIZE = 8192
D_MSG_ENTRY_COUNT = 1024
D_MSG_STR_SUBHDR = b"\x01\x00\x00\x00" + (b"\x00" * 24)


def encode_d_msg_str_field(text: str) -> bytes:
    raw = text.encode("cp932", errors="replace") + b"\x00"
    pad = (4 - (len(raw) % 4)) % 4
    return D_MSG_STR_SUBHDR + raw + (b"\x00" * pad)


def build_d_msg_status_record(name: str) -> bytes:
    """Build a 2-field d_msg status-name record (field 0 = singular/hover title, field 1 = log name)."""
    f0 = encode_d_msg_str_field(name)
    f1 = encode_d_msg_str_field(name)
    off0 = 20
    off1 = off0 + len(f0)
    hdr = struct.pack("<IIIII", 2, off0, 0, off1, 0)
    return hdr + f0 + f1


def decode_d_msg_status_record(rec: bytes) -> tuple[str, str]:
    """Decode both string fields from a 2-field d_msg status-name record."""
    nfields, off0, _t0, off1, _t1 = struct.unpack_from("<IIIII", rec, 0)
    if nfields < 2:
        raise ValueError(f"Expected 2 fields in d_msg record, got {nfields}")
    s0_raw = rec[off0 + 28 : off1].split(b"\x00", 1)[0]
    s1_raw = rec[off1 + 28 :].split(b"\x00", 1)[0]
    return s0_raw.decode("cp932", errors="replace"), s1_raw.decode("cp932", errors="replace")


def patch_status_names_dat(base_bytes: bytes, effects: list[dict]) -> bytes:
    """Patch ROM/180/102.DAT (d_msg status-name table) at record[iconId] for every custom effect."""
    if len(base_bytes) < D_MSG_HEADER_SIZE + D_MSG_TOC_SIZE or base_bytes[:5] != b"d_msg":
        raise ValueError("Invalid d_msg status-name DAT header")

    hdr = bytearray(base_bytes[:D_MSG_HEADER_SIZE])
    enc_flag = struct.unpack_from("<H", hdr, 0x0A)[0]
    toc_size = struct.unpack_from("<I", hdr, 0x1C)[0]
    entry_count = struct.unpack_from("<I", hdr, 0x28)[0]
    if toc_size != D_MSG_TOC_SIZE or entry_count != D_MSG_ENTRY_COUNT:
        raise ValueError(f"Unexpected d_msg TOC geometry: toc_size={toc_size}, entry_count={entry_count}")

    body = bytes((~b & 0xFF) for b in base_bytes[D_MSG_HEADER_SIZE:]) if enc_flag else base_bytes[D_MSG_HEADER_SIZE:]
    toc = body[:toc_size]
    data = body[toc_size:]

    records: list[bytes] = []
    for i in range(entry_count):
        off, length = struct.unpack_from("<II", toc, i * 8)
        records.append(data[off : off + length])

    for entry in effects:
        icon_id = entry["iconId"]
        name = entry.get("displayName", entry["name"])
        records[icon_id] = build_d_msg_status_record(name)

    new_toc = bytearray(toc_size)
    new_data = bytearray()
    for i, rec in enumerate(records):
        struct.pack_into("<II", new_toc, i * 8, len(new_data), len(rec))
        new_data.extend(rec)

    new_body_plain = bytes(new_toc) + bytes(new_data)
    new_body = bytes((~b & 0xFF) for b in new_body_plain) if enc_flag else new_body_plain

    total_size = D_MSG_HEADER_SIZE + len(new_body)
    data_size = toc_size + len(new_data)
    struct.pack_into("<I", hdr, 0x14, total_size)
    struct.pack_into("<I", hdr, 0x24, data_size)
    return bytes(hdr) + new_body


def verify_status_names_dat(patched_bytes: bytes, effects: list[dict]) -> int:
    """Round-trip decode all patched custom effect names from ROM/180/102.DAT and assert exact match."""
    enc_flag = struct.unpack_from("<H", patched_bytes, 0x0A)[0]
    toc_size = struct.unpack_from("<I", patched_bytes, 0x1C)[0]
    body = (
        bytes((~b & 0xFF) for b in patched_bytes[D_MSG_HEADER_SIZE:])
        if enc_flag
        else patched_bytes[D_MSG_HEADER_SIZE:]
    )
    toc = body[:toc_size]
    data = body[toc_size:]

    verified = 0
    for entry in effects:
        icon_id = entry["iconId"]
        expected = entry.get("displayName", entry["name"])
        off, length = struct.unpack_from("<II", toc, icon_id * 8)
        s0, s1 = decode_d_msg_status_record(data[off : off + length])
        if s0 != expected or s1 != expected:
            raise AssertionError(
                f"Round-trip mismatch in 102.DAT for iconId={icon_id} (effectId={entry['effectId']}): "
                f"expected={expected!r}, got=({s0!r}, {s1!r})"
            )
        verified += 1
    return verified


HUD_ICON_THEMES = {
    # name: (role, border, accent, motif)  -- virtual Soul resource icons (hud_<name>.png)
    "stack":    ("support", "#d97706", "#fde68a", "card_pip"),
    "shield":   ("tank",    "#2563eb", "#93c5fd", "shield_ward"),
    "charge":   ("offense", "#7c3aed", "#c4b5fd", "overcharge_bolt"),
    "timer":    ("support", "#0891b2", "#67e8f9", "astral_ring"),
    "cooldown": ("support", "#475569", "#cbd5e1", "moon_sanctuary"),
    "gauge":    ("healer",  "#059669", "#6ee7b7", "water_spiral"),
    "toggle":   ("offense", "#ca8a04", "#fef08a", "sun_sword"),
    "counter":  ("offense", "#b45309", "#fcd34d", "crown_dice"),
    "status":   ("support", "#64748b", "#cbd5e1", "diamond_crest"),
}

CATALOG_ADDONS = ["soulspire_soulhud", "kazenoeye"]          # always generated
OPTIONAL_ENEMY_BAR_ADDONS = ["enemybar", "targetbar", "mobbar", "enemyhud"]  # only if present


def lua_str(s: str) -> str:
    return "'" + s.replace("\\", "\\\\").replace("'", "\\'").replace("\n", " ") + "'"


def build_catalog_lua(effects: list[dict]) -> str:
    def row(e: dict) -> str:
        return (
            "{ effectId = %d, iconId = %d, name = %s, tooltip = %s, isDebuff = %s, soulKey = %s, isShared = %s }"
            % (
                e["effectId"], e["iconId"], lua_str(e.get("displayName", e["name"])), lua_str(e["tooltip"]),
                str(bool(e.get("isDebuff"))).lower(), lua_str(e.get("soulKey", "")),
                str(bool(e.get("isShared"))).lower(),
            )
        )

    lines = [
        "-- GENERATED by soulspirexi-launcher/tools/build_custom_status_dats.py -- do not edit.",
        "-- Source of truth: soulspirexi/modules/custom/data/custom_status_manifest.json",
        "local byEffectId = {}",
        "local byIconId = {}",
        "local list = {",
    ]
    lines += ["    " + row(e) + "," for e in effects]
    lines += [
        "}",
        "for _, e in ipairs(list) do",
        "    byEffectId[e.effectId] = e",
        "    byIconId[e.iconId] = e",
        "end",
        "return { byEffectId = byEffectId, byIconId = byIconId, list = list }",
        "",
    ]
    return "\n".join(lines)


def build_vanacore_catalog_lua(effects: list[dict]) -> str:
    # Testing uses Bishop Ward for the legacy Solace Ward slot.
    return build_catalog_lua([
        dict(e, displayName="Bishop Ward", soulKey="bishop",
             tooltip="Absorbs incoming damage and reduces damage taken by 8%.")
        if e["effectId"] == 860 and e["key"] == "SOLACE_WARD" else e
        for e in effects
    ])


# The original table contains slots 0..639. Both forms of the server's status
# packet can represent 640..766. 767 has the empty-slot low byte (0xff).
FIRST_EXTENDED_SLOT = 640
MAX_ICON = 766


def validate_icon_slots(effects: list[dict]) -> None:
    slots = [entry["iconId"] for entry in effects]
    if len(slots) != len(set(slots)):
        raise ValueError("Duplicate status icon slot")
    for slot in slots:
        if not 1 <= slot <= MAX_ICON or slot in (255, 511, 639):
            raise ValueError(f"Invalid status icon slot {slot}")


def write_testing_overlay(repo: Path, effects: list[dict]) -> None:
    """Append extended icons to the shipped overlay and preserve every existing record."""
    validate_icon_slots(effects)
    extended = [e for e in effects if e["iconId"] >= FIRST_EXTENDED_SLOT]
    overlay = repo / "dat-overlay/ROM"
    payload = repo / "channels/testing/payload"
    icons = bytearray((overlay / "119/57.DAT").read_bytes())
    if len(icons) != FIRST_EXTENDED_SLOT * RECORD_SIZE:
        raise ValueError("Unexpected base icon table size; review extended slot allocations")
    existing_testing_dat_path = payload / "dat-overlay/ROM/119/57.DAT"
    existing_testing_dat = existing_testing_dat_path.read_bytes() if existing_testing_dat_path.is_file() else b""
    names = (overlay / "180/102.DAT").read_bytes()
    # Guard against reusing a named slot added to the base client.
    body = names[D_MSG_HEADER_SIZE:]
    if struct.unpack_from("<H", names, 0x0a)[0]:
        body = bytes(b ^ 255 for b in body)
    for entry in extended:
        offset, length = struct.unpack_from("<II", body, 8 * entry["iconId"])
        record = body[D_MSG_TOC_SIZE + offset:D_MSG_TOC_SIZE + offset + length]
        field_count = struct.unpack_from("<I", record)[0] if record else 0
        if field_count and (field_count != 2 or any(decode_d_msg_status_record(record))):
            raise ValueError(f"Occupied base status name at slot {entry['iconId']}")

    targets = {
        "ashita4/kazenoeye": "status_catalog.lua",
        "ashita4/soulspire_soulhud": "status_catalog.lua",
        "vanacore/soulspire_core": "soulhud/status_catalog.lua",
    }
    catalog = build_catalog_lua(effects)
    vanacore_catalog = build_vanacore_catalog_lua(effects)
    for root, filename in targets.items():
        target = payload / "addons" / root / filename
        target.parent.mkdir(parents=True, exist_ok=True)
        content = vanacore_catalog if root == "vanacore/soulspire_core" else catalog
        target.write_text(content, encoding="utf-8", newline="\n")

    for entry in sorted(extended, key=lambda e: e["iconId"]):
        slot = entry["iconId"]
        offset = slot * RECORD_SIZE
        icons.extend(bytes(offset - len(icons)))
        # Preserve already-shipped Pillow-rendered Testing records/PNGs when Pillow is absent.
        has_existing = (
            Image is None
            and len(existing_testing_dat) >= offset + RECORD_SIZE
            and all((payload / "addons" / root / "assets/status_icons" / f"{slot}.png").is_file() for root in targets)
        )
        if has_existing:
            icons.extend(existing_testing_dat[offset : offset + RECORD_SIZE])
            continue
        image = render_icon(entry)
        icons.extend(build_record(entry, image))
        for root in targets:
            icon_dir = payload / "addons" / root / "assets/status_icons"
            icon_dir.mkdir(parents=True, exist_ok=True)
            image.save(icon_dir / f"{slot}.png")

    names = patch_status_names_dat(names, extended)
    verify_status_names_dat(names, extended)
    for name, data in (("119/57.DAT", icons), ("180/102.DAT", names)):
        path = payload / "dat-overlay/ROM" / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(data)


def main() -> None:
    here = Path(__file__).resolve().parent
    repo = here.parent
    parser = argparse.ArgumentParser(description="Build SoulspireXI custom status icons, ROM/119/57.DAT + ROM/180/102.DAT patches and addon status catalogs.")
    parser.add_argument("--manifest", type=Path, default=here / "custom_status_manifest.json")
    parser.add_argument("--base-dat", type=Path, default=Path(r"D:\PlayOnline\SquareEnix\FINAL FANTASY XI\ROM\119\57.DAT"))
    parser.add_argument("--out-dat", type=Path, default=repo / "dat-overlay" / "ROM" / "119" / "57.DAT")
    parser.add_argument("--base-names-dat", type=Path, default=Path(r"D:\PlayOnline\SquareEnix\FINAL FANTASY XI\ROM\180\102.DAT"))
    parser.add_argument("--out-names-dat", type=Path, default=repo / "dat-overlay" / "ROM" / "180" / "102.DAT")
    parser.add_argument("--png-dir", type=Path, default=repo / "assets" / "status_icons")
    parser.add_argument("--addons-dir", type=Path, default=repo / "addons" / "ashita4")
    parser.add_argument("--testing", action="store_true", help="Build the Testing overlay and its addon resources from the shipped base.")
    args = parser.parse_args()

    local_manifest = here / "custom_status_manifest.json"
    if args.manifest.exists():
        manifest_text = args.manifest.read_text(encoding="utf-8")
        if args.manifest.resolve() != local_manifest.resolve():
            local_manifest.write_text(manifest_text, encoding="utf-8", newline="\n")
    elif local_manifest.exists():
        manifest_text = local_manifest.read_text(encoding="utf-8")
    elif motif == "covenant_might":
        img.line(15.5, 7, 15.5, 22, hi, 1.8)
        img.diamond(15.5, 9, 3.0, 2.5, hi)
        img.line(10, 19, 21, 19, accent, 1.5)
        img.circle(15.5, 23.5, 2.0, accent)
    elif motif == "covenant_guard":
        img.rect(10, 9, 21, 19, accent)
        img.diamond(15.5, 19.5, 5.8, 4.5, accent)
        img.line(15.5, 10, 15.5, 22, hi, 1.2)
        img.line(11, 15, 20, 15, hi, 1.2)
    elif motif == "covenant_wisdom":
        img.circle(15.5, 15.5, 8.0, accent, outline=True, width=1.8)
        img.diamond(15.5, 15.5, 5.5, 5.5, hi)
        img.circle(15.5, 15.5, 2.0, accent)
    elif motif == "covenant_life":
        img.circle(15.5, 15.5, 8.0, accent, outline=True, width=1.8)
        img.rect(14, 9, 17, 22, hi)
        img.rect(9, 14, 22, 17, hi)
    else:
        raise SystemExit(f"manifest not found: {args.manifest}")
    effects = sorted(json.loads(manifest_text)["effects"], key=lambda e: e["effectId"])

    validate_icon_slots(effects)
    if args.testing:
        write_testing_overlay(repo, effects)
        return

    args.out_dat.parent.mkdir(parents=True, exist_ok=True)
    args.out_names_dat.parent.mkdir(parents=True, exist_ok=True)
    args.png_dir.mkdir(parents=True, exist_ok=True)

    backup_dir = here / "backups"
    backup_dir.mkdir(parents=True, exist_ok=True)
    backup_dat = backup_dir / "57.DAT.bak"
    if not backup_dat.exists():
        shutil.copy2(args.base_dat if args.base_dat.exists() else args.out_dat, backup_dat)

    backup_names_dat = backup_dir / "102.DAT.bak"
    if not backup_names_dat.exists():
        src_names = args.base_names_dat if args.base_names_dat.exists() else args.out_names_dat
        if not src_names.exists():
            raise SystemExit(f"base status-names DAT not found: {args.base_names_dat}")
        shutil.copy2(src_names, backup_names_dat)

    # Always start from the pristine retail DAT so removed/re-assigned slots never leave stale icons behind.
    dat_bytes = bytearray(backup_dat.read_bytes())
    required_size = (max(e["iconId"] for e in effects) + 1) * RECORD_SIZE
    if len(dat_bytes) < required_size:
        dat_bytes.extend(bytes(required_size - len(dat_bytes)))

    rendered: dict[int, Image.Image] = {}
    for entry in effects:
        icon_id = entry["iconId"]
        img = render_icon(entry)
        rendered[icon_id] = img
        img.save(args.png_dir / f"{icon_id}.png", format="PNG")
        start = icon_id * RECORD_SIZE
        dat_bytes[start : start + RECORD_SIZE] = build_record(entry, img)

    args.out_dat.write_bytes(dat_bytes)

    # Patch ROM/180/102.DAT (d_msg English status names) and verify round-trip decoding of all 71 custom names.
    names_base_bytes = backup_names_dat.read_bytes()
    patched_names_bytes = patch_status_names_dat(names_base_bytes, effects)
    args.out_names_dat.write_bytes(patched_names_bytes)
    verified_count = verify_status_names_dat(args.out_names_dat.read_bytes(), effects)

    # Virtual Soul resource icons (hud_*.png): generic resource types + one per soulKey.
    hud_icons: dict[str, Image.Image] = {}
    for name, (role, border, accent, motif) in HUD_ICON_THEMES.items():
        hud_icons[f"hud_{name}"] = render_icon({"visualTheme": {"role": role, "border": border, "accent": accent, "motif": motif}})
    for e in effects:
        sk = e.get("soulKey") or ""
        if sk and f"hud_{sk}" not in hud_icons:
            hud_icons[f"hud_{sk}"] = rendered[e["iconId"]]
    for name, img in hud_icons.items():
        img.save(args.png_dir / f"{name}.png", format="PNG")

    # Per-addon status_catalog.lua + cached icon PNGs.
    catalog_lua = build_catalog_lua(effects)
    targets = list(CATALOG_ADDONS) + [a for a in OPTIONAL_ENEMY_BAR_ADDONS if (args.addons_dir / a).is_dir()]
    for addon in targets:
        adir = args.addons_dir / addon
        icon_dir = adir / "assets" / "status_icons"
        icon_dir.mkdir(parents=True, exist_ok=True)
        (adir / "status_catalog.lua").write_text(catalog_lua, encoding="utf-8", newline="\n")
        for icon_id, img in rendered.items():
            img.save(icon_dir / f"{icon_id}.png", format="PNG")
        for name, img in hud_icons.items():
            img.save(icon_dir / f"{name}.png", format="PNG")

    print(f"Patched {len(effects)} status icons & tooltips into {args.out_dat}")
    print(f"Patched & round-trip verified {verified_count} status names into {args.out_names_dat}")
    print(f"Exported {len(effects)} icon PNGs + {len(hud_icons)} hud_*.png to {args.png_dir}")
    print(f"Wrote status_catalog.lua + icon cache for addons: {', '.join(targets)}")
    print(f"Backups preserved at {backup_dat} and {backup_names_dat}")


if __name__ == "__main__":
    main()
