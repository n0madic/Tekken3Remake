"""The attract loop's 2D screens: the title pictures and their texts.

- `screens/title.png`, `screens/title_enbu.png`: the 368 × 480 title picture of `title.ovl`
  (archive `0x800EC570`) and the red-lightning variant `enbu.ovl` shows after the
  demonstration (archive `0x800B9E60`), assembled from their six strips as FUN_800DAAD8 draws
  them (menu_sim.title_backdrop);
- `screens/namco.png`, `screens/namco_enbu.png`: the Namco logo drawn above the copyright;
- `icon.png`: the application icon, the TEKKEN 3 logo cut square from the title picture, and
  Android's adaptive layers `icon_foreground.png` (the logo inside the 66 % safe zone the launcher
  never masks), `icon_background.png` (black) and `icon_monochrome.png` (the logo's bright parts);
- `screens/screens.json`: the texts (format escapes removed; the font's `@` is ©) with their
  colour, font and position on the 368 × 480 screen (the glyphs are `hud.py`'s sheets).
"""

from __future__ import annotations

import struct

import numpy as np

from common import Disc, Output
from vram import Vram, png_bytes, rgba, unpack_indices
import icons
import overlay_images
import sources
import system_textures

SCREEN_W, SCREEN_H = 0x170, 0x1E0
TITLE_ARCHIVE = 0x800EC570
ENBU_ARCHIVE = 0x800B9E60
# FUN_800DAAD8: screen position of each strip member (the six strips, then the logo).
STRIPS = ((0, 0), (0x80, 0), (0x100, 0), (0, 0x100), (0x80, 0x100), (0x100, 0x100))
LOGO_MEMBER = 6
OPTIONS_STRIPS = 9                 # title.ovl's archive: the options backdrop's six strips (CLUT rows 500–505)
PAD_ARCHIVE = 0x800D5384           # title.ovl: the key configuration's pad pictures (digital, analog)
LOGO_AT = (0x97, 0x184)
ICON_CROP = (28, 44, 312)          # the title picture's logo: x, y and side of the square
PRESENTS = 0x80022678
START_PROMPTS = 0x80022328         # 4 × (string, half width): no pad, P1, P2, both
COPYRIGHT = (0x800B9378, 0x800B93A0)   # title.ovl
COPYRIGHT_AT = ((0x2D, 0x19C), (0x2D, 0x1B0))
PROMPT_Y = 0x16C
PRESENTS_AT = (0x75, 0xF0)


def _blocks(tim: bytes) -> dict[str, tuple[int, int, int, int]]:
    """A TIM's blocks by kind: x, y, w, h in VRAM words."""
    return {kind: (x, y, w, h) for kind, x, y, w, h, _ in system_textures.tim_blocks(tim)}


def _tim_source(tim: bytes, palette_tim: bytes | None = None) -> tuple[Vram, int, int, int, int, int, np.ndarray]:
    """A TIM uploaded as the game does (its CLUT row belongs to it), or its pixels with another
    TIM's CLUT (a CLUT-only TIM uploaded for this picture): the VRAM, the picture's first texel
    (x in texels of its depth, y), its size, depth and CLUT."""
    vram = Vram()
    vram.upload_tim(tim)
    blocks = _blocks(tim)
    x, y, w, h = blocks["image"]
    if palette_tim is None:
        cx, cy, _, _ = blocks["clut"]
    else:
        vram.upload_tim(palette_tim)
        cx, cy, _, _ = _blocks(palette_tim)["clut"]
    depth = 8 if struct.unpack_from("<I", tim, 4)[0] & 7 == 1 else 4
    per_word = 16 // depth
    return vram, x * per_word, y, w * per_word, h, depth, vram.words[cy, cx:cx + (1 << depth)]


def _tim_rgba(out: Output, rel: str | None, x: int, y: int, tim: bytes, palette_tim: bytes | None = None) -> np.ndarray:
    """A TIM through its own CLUT, or through `palette_tim`'s; recorded as the VRAM piece drawn at
    (x, y) of picture `rel` (unless None)."""
    vram, tx, ty, w, h, depth, clut = _tim_source(tim, palette_tim)
    if rel is not None:
        sources.piece(out, rel, x, y, vram.words, tx, ty, w, h, depth, clut)
    per_word = 16 // depth
    return rgba(clut[unpack_indices(vram.words[ty:ty + h, tx // per_word:(tx + w) // per_word], depth)])


def _title(out: Output, rel: str, logo_rel: str | None, members: list[bytes]) -> tuple[np.ndarray, np.ndarray]:
    """The title picture of six strips and the logo (their pieces recorded for `rel`, `logo_rel`)."""
    picture = np.zeros((SCREEN_H, SCREEN_W, 4), dtype=np.uint8)
    for member, (sx, sy) in zip(members, STRIPS):
        strip = _tim_rgba(out, rel, sx, sy, member)
        h, w = strip.shape[:2]
        picture[sy:sy + h, sx:sx + w] = strip
    return picture, _tim_rgba(out, logo_rel, 0, 0, members[LOGO_MEMBER])


def _text(raw: str) -> str:
    """A format string's literal text: escapes (`%c`, `%f`, `%H`, `%V`) removed, `@` as ©."""
    out, i = [], 0
    while i < len(raw):
        if raw[i] == "%":
            i += 2
            continue
        out.append("©" if raw[i] == "@" else raw[i])
        i += 1
    return "".join(out)


def convert(disc: Disc, out: Output) -> None:
    for name, block, archive in (("", "title", TITLE_ARCHIVE), ("_enbu", "enbu", ENBU_ARCHIVE)):
        members = overlay_images.archive_members(*disc.source(block, archive))
        picture, logo = _title(out, f"screens/title{name}.png", f"screens/namco{name}.png", members)
        out.write(f"screens/title{name}.png", png_bytes(picture))
        if not name:
            icons.write(out, picture, ICON_CROP)
        out.write(f"screens/namco{name}.png", png_bytes(logo))
        if not name:
            backdrop = np.zeros((SCREEN_H, SCREEN_W, 4), dtype=np.uint8)
            for member, palette, (sx, sy) in zip(members, members[OPTIONS_STRIPS:OPTIONS_STRIPS + 6], STRIPS):
                strip = _tim_rgba(out, "screens/options.png", sx, sy, member, palette)
                h, w = strip.shape[:2]
                backdrop[sy:sy + h, sx:sx + w] = strip
            out.write("screens/options.png", png_bytes(backdrop))
    for i, member in enumerate(overlay_images.archive_members(*disc.source("title", PAD_ARCHIVE))):
        out.write(f"screens/pad_{i}.png", png_bytes(_tim_rgba(out, f"screens/pad_{i}.png", 0, 0, member)))
    prompts = []
    for i in range(4):
        pointer, half_width = struct.unpack_from("<II", disc.exe_bytes(START_PROMPTS + 8 * i, 8))
        prompts.append({"text": _text(disc.exe_text(pointer)), "half_width": half_width})
    presents = _text(disc.exe_text(PRESENTS))
    first = presents.index(" ") + 1
    out.write_json("screens/screens.json", {
        "presents": {"font": 0, "at": list(PRESENTS_AT),
                     "parts": [{"text": presents[:first], "colour": 2}, {"text": presents[first:], "colour": 6}]},
        "start_prompts": {"font": 0, "colour": 5, "centre_x": SCREEN_W // 2, "y": PROMPT_Y, "texts": prompts},
        "copyright": [{"text": _text(disc.text("title", a)), "font": 0, "colour": 6, "at": list(at)}
                      for a, at in zip(COPYRIGHT, COPYRIGHT_AT)],
        "logo_at": list(LOGO_AT),
    })
