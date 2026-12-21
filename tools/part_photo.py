#!/usr/bin/env python3
"""Cut a part's top out of a photo and straighten it into a texture (#20).

    tools/part_photo.py photo.jpg game/textures/parts/vic_8565.png \
        --quad 812,403,2410,388,2421,941,820,958 --mm 52.6x16.3

--quad   the four corners of the package top in the photo, in pixels:
         pin 1 end top-left first, then clockwise (top-right, bottom-right,
         bottom-left). With legs in the shot, take the plastic body only:
         the game draws the legs itself.
--mm     body length x width in millimetres (long side first); the output
         is long side horizontal, pin 1 end on the left.
--px-mm  resolution, pixels per millimetre (default 16: a 40-pin DIP comes
         out 842x261).
--level  stretch the levels per channel (0.5 % clip) to even out colour casts.

Only Pillow is needed (pip install pillow).
"""
import argparse

from PIL import Image, ImageOps


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__,
                                 formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("photo")
    ap.add_argument("out")
    ap.add_argument("--quad", required=True)
    ap.add_argument("--mm", required=True)
    ap.add_argument("--px-mm", type=float, default=16.0)
    ap.add_argument("--level", action="store_true")
    a = ap.parse_args()

    q = [float(v) for v in a.quad.split(",")]
    if len(q) != 8:
        ap.error("--quad needs 8 numbers: x1,y1,...,x4,y4")
    length, width = (float(v) for v in a.mm.lower().split("x"))
    if width > length:
        length, width = width, length
    w = max(1, round(length * a.px_mm))
    h = max(1, round(width * a.px_mm))

    img = ImageOps.exif_transpose(Image.open(a.photo)).convert("RGB")
    # PIL's QUAD takes upper-left, lower-left, lower-right, upper-right.
    tl, tr, br, bl = q[0:2], q[2:4], q[4:6], q[6:8]
    out = img.transform((w, h), Image.Transform.QUAD, (*tl, *bl, *br, *tr),
                        resample=Image.Resampling.BICUBIC)
    if a.level:
        out = ImageOps.autocontrast(out, cutoff=0.5, preserve_tone=False)
    out.save(a.out)
    print(f"{a.out}: {w}x{h} px ({length} x {width} mm at {a.px_mm} px/mm)")


if __name__ == "__main__":
    main()
