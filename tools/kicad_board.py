#!/usr/bin/env python3
"""Extract board geometry from a KiCad .kicad_pcb into game data.

Reads the bwack C64C 250469 KiCad replica (CERN OHL v1.2) and writes
game/board/250469/*.json. The output is derived from that design and stays
under CERN OHL v1.2 (see game/board/250469/LICENSE.md); this script is MIT.

Coordinates in the output: millimetres, board frame of the game (origin at the
top-left corner of the Edge.Cuts outline, x to the right, y towards the front).

    python3 tools/kicad_board.py PATH/C64-250469-KiCad.kicad_pcb game/board/250469 \
        [--toml crates/c64-hw/data/boards/250469.toml]

With --toml, the board size and each component's pos_mm/size_mm in the
simulation's board file are set from the replica (parts the replica lacks are
scaled from the old board frame to the new one).
"""
import json
import math
import re
import sys
from pathlib import Path

TOKEN = re.compile(r'\(|\)|"(?:[^"\\]|\\.)*"|[^\s()"]+')


def parse(text):
    """S-expression -> nested lists of str (quotes removed)."""
    stack = [[]]
    for m in TOKEN.finditer(text):
        t = m.group(0)
        if t == "(":
            stack.append([])
        elif t == ")":
            done = stack.pop()
            stack[-1].append(done)
        elif t[0] == '"':
            stack[-1].append(t[1:-1].replace('\\"', '"'))
        else:
            stack[-1].append(t)
    return stack[0][0]


def items(node, name):
    return [c for c in node if isinstance(c, list) and c and c[0] == name]


def first(node, name):
    for c in node:
        if isinstance(c, list) and c and c[0] == name:
            return c
    return None


def num(v):
    return float(v)


def outline_bbox(pcb):
    xs, ys = [], []
    for kind in ("gr_line", "gr_arc", "gr_rect"):
        for g in items(pcb, kind):
            lay = first(g, "layer")
            if not lay or lay[1] != "Edge.Cuts":
                continue
            for key in ("start", "end", "mid"):
                p = first(g, key)
                if p:
                    xs.append(num(p[1]))
                    ys.append(num(p[2]))
    return min(xs), min(ys), max(xs), max(ys)


def rot(x, y, deg):
    """KiCad rotation (y down, positive angle = counter-clockwise on screen)."""
    a = math.radians(deg)
    return x * math.cos(a) + y * math.sin(a), -x * math.sin(a) + y * math.cos(a)


def r3(v):
    return round(v, 3)


def graphic_points(fp, layers):
    pts = []
    for kind in ("fp_line", "fp_rect", "fp_arc", "fp_poly", "fp_circle"):
        for g in items(fp, kind):
            lay = first(g, "layer")
            if not lay or lay[1] not in layers:
                continue
            if kind == "fp_circle":
                c, e = first(g, "center"), first(g, "end")
                cx, cy = num(c[1]), num(c[2])
                r = math.hypot(num(e[1]) - cx, num(e[2]) - cy)
                pts += [(cx - r, cy - r), (cx + r, cy + r), (cx - r, cy + r), (cx + r, cy - r)]
                continue
            for key in ("start", "mid", "end"):
                q = first(g, key)
                if q:
                    pts.append((num(q[1]), num(q[2])))
            poly = first(g, "pts")
            if poly:
                pts += [(num(q[1]), num(q[2])) for q in items(poly, "xy")]
    return pts


def body_box(fp, ref, fx, fy, frot, pads, ox, oy):
    """Axis-aligned body rectangle [x, y, w, h] in board mm.

    DIP chips: plastic between the pad rows (legs drawn separately). Others:
    the fabrication outline, else the silkscreen, else the pads."""
    if ref.startswith("U") and len(pads) >= 4:
        xs = [p["x"] for p in pads]
        ys = [p["y"] for p in pads]
        w, h = max(xs) - min(xs), max(ys) - min(ys)
        cx, cy = (max(xs) + min(xs)) / 2, (max(ys) + min(ys)) / 2
        # Long side = along the rows: pad span + 1.3 mm each end; short side
        # = row spacing less the bent legs (about 1.9 mm in total).
        if w >= h:
            bw, bh = w + 2.6, h - 1.9
        else:
            bw, bh = w - 1.9, h + 2.6
        return [r3(cx - bw / 2), r3(cy - bh / 2), r3(bw), r3(bh)]
    pts = graphic_points(fp, ("F.Fab", "B.Fab")) or graphic_points(fp, ("F.SilkS", "B.SilkS"))
    if pts:
        world = [rot(x, y, frot) for x, y in pts]
        xs = [fx + x - ox for x, _ in world]
        ys = [fy + y - oy for _, y in world]
    else:
        xs = [p["x"] for p in pads] or [fx - ox]
        ys = [p["y"] for p in pads] or [fy - oy]
    return [r3(min(xs)), r3(min(ys)), r3(max(xs) - min(xs)), r3(max(ys) - min(ys))]


def outline_loop(pcb, ox, oy):
    """The Edge.Cuts lines chained into one closed polygon (board mm)."""
    segs = []
    for g in items(pcb, "gr_line"):
        lay = first(g, "layer")
        if lay and lay[1] == "Edge.Cuts":
            a, b = first(g, "start"), first(g, "end")
            segs.append(((num(a[1]), num(a[2])), (num(b[1]), num(b[2]))))
    key = lambda p: (round(p[0], 2), round(p[1], 2))
    loops = []
    while segs:
        a, b = segs.pop(0)
        loop = [a, b]
        while True:
            for i, (c, d) in enumerate(segs):
                if key(c) == key(loop[-1]):
                    loop.append(d); segs.pop(i); break
                if key(d) == key(loop[-1]):
                    loop.append(c); segs.pop(i); break
            else:
                break
        loops.append(loop[:-1] if key(loop[0]) == key(loop[-1]) else loop)
    loops.sort(key=len, reverse=True)
    return [[[r3(x - ox), r3(y - oy)] for x, y in l] for l in loops]


def footprints(pcb, ox, oy):
    out = []
    for fp in items(pcb, "footprint"):
        at = first(fp, "at")
        fx, fy = num(at[1]), num(at[2])
        frot = num(at[3]) if len(at) > 3 and at[3] != "unlocked" else 0.0
        side = "bottom" if first(fp, "layer")[1] == "B.Cu" else "top"
        ref = ""
        for t in items(fp, "fp_text"):
            if t[1] == "reference":
                ref = t[2]
        for p in items(fp, "property"):
            if p[1] == "Reference":
                ref = p[2]
        pads = []
        for pad in items(fp, "pad"):
            pat = first(pad, "at")
            px, py = num(pat[1]), num(pat[2])
            prot = num(pat[3]) if len(pat) > 3 and pat[3] != "unlocked" else frot
            dx, dy = rot(px, py, frot)
            size = first(pad, "size")
            drill = first(pad, "drill")
            net = first(pad, "net")
            layers = first(pad, "layers")[1:]
            d = 0.0
            if drill:
                vals = [v for v in drill[1:] if not isinstance(v, list) and v != "oval"]
                d = num(vals[0]) if vals else 0.0
            pads.append({
                "n": pad[1],
                "x": r3(fx + dx - ox), "y": r3(fy + dy - oy),
                "w": r3(num(size[1])), "h": r3(num(size[2])), "rot": r3(prot),
                "shape": pad[3], "drill": r3(d),
                "type": pad[2],
                "side": "both" if any(l.startswith("*.") for l in layers)
                        else ("bottom" if any(l.startswith("B.") for l in layers) else "top"),
                "net": net[2] if net and len(net) > 2 else "",
            })
        body = body_box(fp, ref, fx, fy, frot, pads, ox, oy)
        out.append({"ref": ref, "lib": fp[1], "side": side,
                    "x": r3(fx - ox), "y": r3(fy - oy), "rot": r3(frot),
                    "body": body, "pads": pads})
    out.sort(key=lambda f: (re.sub(r"\d", "", f["ref"]), int(re.sub(r"\D", "", f["ref"]) or 0)))
    return out


def update_toml(path, data):
    text = path.read_text(encoding="utf-8")
    old = re.search(r"^size_mm = \[([^\]]+)\]", text, re.M)
    ow, oh = (float(v) for v in old.group(1).split(","))
    nw, nh = data["size_mm"]
    text = text[:old.start()] + f"size_mm = [{nw}, {nh}]" + text[old.end():]
    bodies = {f["ref"]: f["body"] for f in data["footprints"]}
    blocks = re.split(r"(?=^\[\[components\]\])", text, flags=re.M)
    missing = []
    for i, b in enumerate(blocks):
        m = re.search(r'^designator = "([^"]+)"', b, re.M)
        if not m or re.search(r"^off_board = true", b, re.M):
            continue
        d = m.group(1)
        pos = re.search(r"^pos_mm = \[([^\]]+)\]\n", b, re.M)
        size = re.search(r"^size_mm = \[([^\]]+)\]\n", b, re.M)
        if d in bodies:
            x, y, w, h = bodies[d]
            new = f"pos_mm = [{x}, {y}]  # KiCad replica\nsize_mm = [{w}, {h}]\n"
        else:
            missing.append(d)
            x, y = (float(v) for v in pos.group(1).split("#")[0].split(","))
            w, h = (float(v) for v in size.group(1).split(","))
            new = (f"pos_mm = [{round(x * nw / ow, 1)}, {round(y * nh / oh, 1)}]"
                   f"  # not in the KiCad replica: scaled guess\nsize_mm = [{w}, {h}]\n")
        b = b[:pos.start()] + new + b[size.end():] if pos.start() < size.start() else b
        blocks[i] = b
    path.write_text("".join(blocks), encoding="utf-8")
    print("not in the replica:", ", ".join(missing) or "none")


def main():
    args = [a for a in sys.argv[1:] if not a.startswith("--")]
    src, dst = Path(args[0]), Path(args[1])
    pcb = parse(src.read_text(encoding="utf-8"))
    x0, y0, x1, y1 = outline_bbox(pcb)
    dst.mkdir(parents=True, exist_ok=True)
    fps = footprints(pcb, x0, y0)
    data = {
        "source": "bwack/C64C-250469-KiCAD-Replica, C64-250469-KiCad.kicad_pcb (CERN OHL v1.2)",
        "size_mm": [r3(x1 - x0), r3(y1 - y0)],
        "outline": outline_loop(pcb, x0, y0),
        "footprints": fps,
    }
    (dst / "pads.json").write_text(json.dumps(data, separators=(",", ":")) + "\n")
    print(f"outline {x1 - x0:.2f} x {y1 - y0:.2f} mm, {len(fps)} footprints, "
          f"{sum(len(f['pads']) for f in fps)} pads")
    if "--toml" in sys.argv:
        update_toml(Path(sys.argv[sys.argv.index("--toml") + 1]), data)


if __name__ == "__main__":
    main()
