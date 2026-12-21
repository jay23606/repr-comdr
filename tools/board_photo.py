#!/usr/bin/env python3
"""Straighten a top-down board photo into the board texture (#20).

    tools/board_photo.py assets/photos/250469-revB/c64c_250469.jpg \
        game/textures/parts/board_250469.jpg \
        --map 5.2509,28.93,5.0116,60.08 --board 371x126

--map    photo pixel = a*mm + b, as "ax,bx,ay,by": fitted from the centres
         of the big chips (their pos_mm/size_mm in the board TOML) against
         the same chips on the photo. The photo must be straight (rotate it
         first if it is not).
--board  board size in mm (board TOML size_mm).
--px-mm  output resolution (default 5, about what a 2000 px photo gives).

The game cuts every part's top out of this one texture (part_textures.gd),
so the parts sit on the board as they look on the photo.
"""
import argparse

from PIL import Image, ImageOps


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__,
                                 formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("photo")
    ap.add_argument("out")
    ap.add_argument("--map", required=True)
    ap.add_argument("--board", required=True)
    ap.add_argument("--px-mm", type=float, default=5.0)
    a = ap.parse_args()
    ax, bx, ay, by = (float(v) for v in a.map.split(","))
    bw, bh = (float(v) for v in a.board.lower().split("x"))
    img = ImageOps.exif_transpose(Image.open(a.photo)).convert("RGB")
    box = (bx, by, ax * bw + bx, ay * bh + by)
    w, h = round(bw * a.px_mm), round(bh * a.px_mm)
    out = img.transform((w, h), Image.Transform.EXTENT, box,
                        resample=Image.Resampling.BICUBIC)
    out.save(a.out, quality=92)
    print(f"{a.out}: {w}x{h} px, photo box {tuple(round(v) for v in box)}")


if __name__ == "__main__":
    main()
