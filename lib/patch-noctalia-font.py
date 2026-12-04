#!/usr/bin/env python3
"""Replace Noctalia's rounded 'brand-windows-filled' icon with the sharp
Windows logo from a Nerd Font (U+F17A, 'fa-windows').

Usage: patch-noctalia-font.py <input.ttf> <output.ttf> [nerd-font.ttf]

Only that one glyph's outline changes; every other glyph and the cmap are
kept. The input file is never modified. Without a third argument, an
installed Nerd Font containing U+F17A is located with fc-list.
"""
import subprocess
import sys

from fontTools.pens.transformPen import TransformPen
from fontTools.pens.ttGlyphPen import TTGlyphPen
from fontTools.ttLib import TTFont

TARGET_NAME = "brand-windows-filled"  # icon name used in Noctalia's config
SOURCE_CP = 0xF17A                    # nf-fa-windows (sharp, slanted panes)


def find_nerd_font():
    out = subprocess.run(
        ["fc-list", ":charset=f17a", "file"], capture_output=True, text=True
    ).stdout
    files = sorted(
        {l.split(":")[0].strip() for l in out.splitlines()
         if "NerdFont" in l.replace(" ", "") and l.split(":")[0].endswith(".ttf")}
    )
    # Prefer a Regular weight for a clean outline.
    files.sort(key=lambda f: ("Regular" not in f, len(f)))
    return files[0] if files else None


def main():
    if len(sys.argv) < 3:
        sys.exit(__doc__)
    src_path, out_path = sys.argv[1], sys.argv[2]
    nerd_path = sys.argv[3] if len(sys.argv) > 3 else find_nerd_font()
    if not nerd_path:
        sys.exit("No Nerd Font with U+F17A found. Install one, e.g. ttf-meslo-nerd.")

    tab = TTFont(src_path)
    nerd = TTFont(nerd_path)
    if "glyf" not in tab or "glyf" not in nerd:
        sys.exit("Both fonts must be TrueType (glyf) fonts.")

    tglyf, sglyf = tab["glyf"], nerd["glyf"]
    if TARGET_NAME not in tglyf:
        sys.exit(f"'{TARGET_NAME}' not found in {src_path}.")
    sname = nerd.getBestCmap().get(SOURCE_CP)
    if not sname:
        sys.exit(f"U+{SOURCE_CP:04X} not found in {nerd_path}.")

    # Target box: same centre and size as the original icon.
    old = tglyf[TARGET_NAME]
    old.recalcBounds(tglyf)  # stored header bboxes can be wrong
    size = max(old.xMax - old.xMin, old.yMax - old.yMin)
    cx, cy = (old.xMin + old.xMax) / 2, (old.yMin + old.yMax) / 2

    new = sglyf[sname]
    new.recalcBounds(sglyf)
    w, h = new.xMax - new.xMin, new.yMax - new.yMin
    scale = size / max(w, h)
    dx = cx - (new.xMin + w / 2) * scale
    dy = cy - (new.yMin + h / 2) * scale

    pen = TTGlyphPen(tglyf)
    nerd.getGlyphSet()[sname].draw(TransformPen(pen, (scale, 0, 0, scale, dx, dy)))
    tglyf[TARGET_NAME] = pen.glyph()
    tglyf[TARGET_NAME].recalcBounds(tglyf)

    tab.save(out_path)
    print(f"Patched '{TARGET_NAME}' using {nerd_path} -> {out_path}")


if __name__ == "__main__":
    main()
