"""Build the Dustrunner's sounds from nothing, and the one-seater it was at first.

    python vehicle-tools/build_dustrunner.py                  the sounds
    python vehicle-tools/build_dustrunner.py --first-model    and the first model, over the one that is there

Everything is generated here (no game or third-party assets), so the mod may be
shared. The looks need numpy and Pillow; the output is the same on every run.
"""

from __future__ import annotations

import math
import os
import random
import struct
import sys
import wave
import zlib

import glb

MOD = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

TRACK = 58.0  # half the distance between left and right hubs
AXLE = 86.0  # hubs ahead of and behind the middle
RADIUS = 27.0
TYRE_WIDTH = 20.0
STEERING_AXIS = (0.0, -0.82, 0.57)


# The finish of each material; the paint tools' names are in paint.py.
FINISH = {"paint": "paint", "frame": "metal", "steel": "steel", "rubber": "rubber", "seat": "seat", "spring": "copper", "lamp": "glass", "tail_lamp": "lamp"}


# --- vectors -----------------------------------------------------------------
def sub(a, b):
    return (a[0] - b[0], a[1] - b[1], a[2] - b[2])


def add(a, b):
    return (a[0] + b[0], a[1] + b[1], a[2] + b[2])


def mul(a, s):
    return (a[0] * s, a[1] * s, a[2] * s)


def dot(a, b):
    return a[0] * b[0] + a[1] * b[1] + a[2] * b[2]


def cross(a, b):
    return (a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0])


def unit(a):
    return mul(a, 1.0 / (math.sqrt(dot(a, a)) or 1.0))


# --- shapes ------------------------------------------------------------------
def face(mesh: glb.Mesh, points, outward) -> None:
    """One flat polygon seen from ``outward``, the texture laid flat on it."""
    n = unit(cross(sub(points[1], points[0]), sub(points[2], points[0])))
    if dot(n, outward) < 0:
        points, n = points[::-1], mul(n, -1)
    axis = max(range(3), key=lambda i: abs(n[i]))
    u, v = [i for i in range(3) if i != axis]
    uvs = [(p[u] / 64, -p[v] / 64) for p in points]
    mesh.add(list(points), [n] * len(points), uvs, [(0, i, i + 1) for i in range(1, len(points) - 1)])


def solid(mesh: glb.Mesh, sections) -> None:
    """A closed convex-sided body through cross-sections with the same number of points."""
    def middle(points):
        return mul((sum(p[0] for p in points), sum(p[1] for p in points), sum(p[2] for p in points)), 1 / len(points))

    face(mesh, sections[0], sub(middle(sections[0]), middle(sections[1])))
    face(mesh, sections[-1], sub(middle(sections[-1]), middle(sections[-2])))
    for a, b in zip(sections, sections[1:]):
        inside = middle(a + b)
        for i in range(len(a)):
            j = (i + 1) % len(a)
            quad = [a[i], a[j], b[j], b[i]]
            face(mesh, quad, sub(middle(quad), inside))


def ring(y, half_width, bottom, top, chamfer=0.0, x=0.0):
    """A rectangle across the car at ``y``, its corners cut by ``chamfer``."""
    w, c = half_width, chamfer
    if c:
        pts = [(-w + c, bottom), (w - c, bottom), (w, bottom + c), (w, top - c),
               (w - c, top), (-w + c, top), (-w, top - c), (-w, bottom + c)]
    else:
        pts = [(-w, bottom), (w, bottom), (w, top), (-w, top)]
    return [(x + px, y, pz) for px, pz in pts]


def box(mesh, lo, hi, chamfer=0.0):
    x, w = (lo[0] + hi[0]) / 2, (hi[0] - lo[0]) / 2
    solid(mesh, [ring(hi[1], w, lo[2], hi[2], chamfer, x), ring(lo[1], w, lo[2], hi[2], chamfer, x)])


def _quad(mesh, points, normals, uvs):
    """A smooth-shaded quad, wound to face the way its normals point."""
    flat = cross(sub(points[1], points[0]), sub(points[3], points[0]))
    if dot(flat, flat) < 1e-9:
        flat = cross(sub(points[2], points[1]), sub(points[3], points[1]))
    tris = [(0, 1, 2), (0, 2, 3)] if dot(flat, normals[0]) >= 0 else [(0, 2, 1), (0, 3, 2)]
    mesh.add(points, normals, uvs, tris)


def tube(mesh, path, radius, sides=8):
    """A round bar through the points of ``path``, closed at the ends."""
    rings, normal = [], None
    for i, p in enumerate(path):
        ahead = unit(sub(path[min(i + 1, len(path) - 1)], path[max(i - 1, 0)]))
        ref = normal or ((1.0, 0.0, 0.0) if abs(ahead[0]) < 0.9 else (0.0, 0.0, 1.0))
        side = unit(cross(ahead, ref))
        normal = cross(side, ahead)
        out = []
        for k in range(sides):
            a = math.tau * k / sides
            d = add(mul(side, math.cos(a)), mul(normal, math.sin(a)))
            out.append((add(p, mul(d, radius)), d))
        rings.append(out)
    for r1, r2 in zip(rings, rings[1:]):
        for k in range(sides):
            j = (k + 1) % sides
            quad = [r1[k], r1[j], r2[j], r2[k]]
            uvs = [(k / sides, 0.0), ((k + 1) / sides, 0.0), ((k + 1) / sides, 0.5), (k / sides, 0.5)]
            _quad(mesh, [q[0] for q in quad], [q[1] for q in quad], uvs)
    face(mesh, [q[0] for q in rings[0]], sub(path[0], path[1]))
    face(mesh, [q[0] for q in rings[-1]], sub(path[-1], path[-2]))


def lathe(mesh, profile, sides):
    """Turn ``profile``, (x, radius) points from left to right, about the x axis."""
    for (x0, r0), (x1, r1) in zip(profile, profile[1:]):
        slope = unit((r0 - r1, x1 - x0, 0.0))  # (along x, outward)
        for k in range(sides):
            a, b = math.tau * k / sides, math.tau * (k + 1) / sides
            points, normals = [], []
            for x, r, t in ((x0, r0, a), (x0, r0, b), (x1, r1, b), (x1, r1, a)):
                points.append((x, r * math.cos(t), r * math.sin(t)))
                normals.append((slope[0], slope[1] * math.cos(t), slope[1] * math.sin(t)))
            uvs = [(k / 4, x0 / 40), ((k + 1) / 4, x0 / 40), ((k + 1) / 4, x1 / 40), (k / 4, x1 / 40)]
            _quad(mesh, points, normals, uvs)


def place(target: glb.Mesh, source: glb.Mesh, turn, at) -> None:
    """Copy ``source`` into ``target``, turned and moved."""
    target.add([add(turn(p), at) for p in source.positions], [turn(n) for n in source.normals], source.uvs,
               source.triangles())


# --- textures ----------------------------------------------------------------
def png(size: int, pixel) -> bytes:
    rows = bytearray()
    for y in range(size):
        rows.append(0)
        for x in range(size):
            rows += bytes(max(0, min(255, int(c * 255 + 0.5))) for c in pixel(x, y))

    def chunk(kind: bytes, data: bytes) -> bytes:
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))

    header = struct.pack(">IIBBBBB", size, size, 8, 2, 0, 0, 0)
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", header) + chunk(b"IDAT", zlib.compress(bytes(rows), 9)) + chunk(b"IEND", b"")


def noise(size: int, seed: int, cells: int, octaves: int):
    """Tileable value noise, about 0 to 1."""
    rng = random.Random(seed)
    table = [[0.0] * size for _ in range(size)]
    for o in range(octaves):
        n = cells << o
        grid = [[rng.random() for _ in range(n)] for _ in range(n)]
        for y in range(size):
            y0, ty = divmod(y * n / size, 1.0)
            ty = ty * ty * (3 - 2 * ty)
            top, low = grid[int(y0)], grid[(int(y0) + 1) % n]
            for x in range(size):
                x0, tx = divmod(x * n / size, 1.0)
                x0, tx = int(x0), tx * tx * (3 - 2 * tx)
                x1 = (x0 + 1) % n
                a = top[x0] + (top[x1] - top[x0]) * tx
                b = low[x0] + (low[x1] - low[x0]) * tx
                table[y][x] += (a + (b - a) * ty) * 0.5 ** (o + 1)
    return table


def blend(a, b, t):
    t = max(0.0, min(1.0, t))
    return tuple(p + (q - p) * t for p, q in zip(a, b))


def worn(seed, base, under, dust, wear, size=256):
    """Paint (``base``) worn through to ``under`` in patches, with dust over both."""
    patches, grain, film = noise(size, seed, 4, 5), noise(size, seed + 1, 32, 2), noise(size, seed + 2, 3, 3)

    def pixel(x, y):
        c = blend(base, under, (patches[y][x] + 0.25 * grain[y][x] - wear) * 14)
        c = blend(c, dust, 0.15 + 0.7 * (film[y][x] - 0.3))
        return mul(c, 0.82 + 0.36 * grain[y][x])

    return png(size, pixel)


# --- the car -----------------------------------------------------------------
def wheel() -> glb.Part:
    part = glb.Part()
    half, r = TYRE_WIDTH / 2, RADIUS
    tyre, rim = part.mesh("rubber"), part.mesh("steel")
    lathe(tyre, [(3 - half, 15), (-half, 18), (-half, r - 5), (3 - half, r - 2),
                 (half - 3, r - 2), (half, r - 5), (half, 18), (half - 3, 15)], 28)
    for k in range(18):  # tread blocks, staggered left and right
        for side in (-1, 1):
            a = math.tau * (k + (0.5 if side > 0 else 0.0)) / 18
            c, s = math.cos(a), math.sin(a)

            def at(x, along, out):
                return (side * x, out * c - along * s, out * s + along * c)

            inner = [at(0.7, -2.7, r - 2.6), at(0.7, 2.7, r - 2.6), at(0.7, 2.2, r), at(0.7, -2.2, r)]
            outer = [at(half + 0.4, -2.7, r - 5.5), at(half + 0.4, 2.7, r - 5.5), at(half - 1.4, 2.2, r), at(half - 1.4, -2.2, r)]
            solid(tyre, [inner, outer])
    for side in (-1, 1):  # dished steel discs on both sides, with a hub and nuts
        disc = [(half - 3, 15.2), (half - 5, 13.5), (half - 9, 11), (half - 6, 5.5), (half - 2, 4.5), (half - 2, 0.01)]
        disc = [(side * x, radius) for x, radius in disc]
        lathe(rim, disc if side > 0 else disc[::-1], 20)
        for k in range(6):
            y, z = 8 * math.cos(math.tau * k / 6), 8 * math.sin(math.tau * k / 6)
            tube(rim, [(side * (half - 8.5), y, z), (side * (half - 5.5), y, z)], 1.1, 6)
    return part


def steering_wheel(pivot) -> glb.Part:
    part = glb.Part(pivot)
    mesh = part.mesh("frame")
    axis, side = unit(STEERING_AXIS), (1.0, 0.0, 0.0)
    up = cross(axis, side)

    def rim(degrees):
        a = math.radians(degrees)
        return add(mul(side, 10.5 * math.cos(a)), mul(up, 10.5 * math.sin(a)))

    tube(mesh, [rim(20 * k) for k in range(19)], 1.1, 6)
    for degrees in (0, 180, 270):
        tube(mesh, [(0.0, 0.0, 0.0), rim(degrees)], 0.9, 5)
    tube(mesh, [mul(axis, 1.0), mul(axis, -2.0)], 2.4, 8)
    return part


def _running_gear(part: glb.Part) -> None:
    frame, steel = part.mesh("frame"), part.mesh("steel")
    for x in (-24, 24):
        box(frame, (x - 3, -112, 27), (x + 3, 112, 34))
    for y in (-108, -60, 0, 60, 108):
        box(frame, (-24, y - 3, 28), (24, y + 3, 33))
    diff = glb.Mesh()
    lathe(diff, [(-9, 0.01), (-9, 5), (-5, 9), (5, 9), (9, 5), (9, 0.01)], 12)
    for y in (-AXLE, AXLE):
        tube(steel, [(9 - TRACK, y, RADIUS), (TRACK - 9, y, RADIUS)], 3.0)
        place(steel, diff, lambda p: p, (0, y, RADIUS))
        for side in (-1, 1):
            tube(part.mesh("spring"), [(side * 40, y, RADIUS + 3), (side * 32, y - 4, 62)], 3.4)


def _body(part: glb.Part) -> None:
    paint, dark, steel = part.mesh("paint"), part.mesh("rubber"), part.mesh("steel")
    solid(paint, [ring(118, 27, 36, 50, 4), ring(110, 32, 34, 57, 5), ring(74, 36, 34, 66, 5), ring(44, 40, 34, 70, 5)])
    solid(paint, [ring(44, 42, 31, 38), ring(-52, 42, 31, 38)])  # floor
    for x in (-41, 41):  # sills, cut low where a driver climbs in
        a, b = x - 2.5, x + 2.5
        for front, back, top_front, top_back in ((44, 30, 70, 58), (30, -28, 58, 58), (-28, -52, 58, 72)):
            solid(paint, [[(a, y, 36), (b, y, 36), (b, y, top), (a, y, top)] for y, top in ((front, top_front), (back, top_back))])
    box(paint, (-42, -60, 34), (42, -52, 72), 3)
    solid(paint, [ring(-60, 34, 40, 54, 3), ring(-116, 28, 42, 52, 3)])
    box(dark, (-36, 40, 66), (36, 45, 74))  # dashboard
    box(steel, (-22, 118, 38), (22, 119.5, 48))  # grille
    for z in (40, 43, 46):
        box(dark, (-20, 119.4, z), (20, 120, z + 1.4))
    arch = [(31 * math.cos(math.radians(d)), RADIUS + 6 + 31 * math.sin(math.radians(d))) for d in (25, 55, 90, 125, 155)]
    for side in (-1, 1):
        lo, hi = sorted((side * 38, side * (TRACK + 12)))
        for axle in (-AXLE, AXLE):
            for (y1, z1), (y0, z0) in zip(arch, arch[1:]):
                solid(paint, [[(lo, axle + y, z), (hi, axle + y, z), (hi, axle + y, z + 2), (lo, axle + y, z + 2)]
                              for y, z in ((y1, z1), (y0, z0))])


def _cage_and_lights(part: glb.Part) -> None:
    frame, dark, steel = part.mesh("frame"), part.mesh("rubber"), part.mesh("steel")
    lamp, tail = part.mesh("lamp"), part.mesh("tail_lamp")
    top = 118
    for x in (-37, 37):
        tube(frame, [(x, 42, 70), (x * 0.9, 18, top - 3), (x * 0.88, 12, top), (x * 0.88, -44, top),
                     (x * 0.9, -51, top - 3), (x, -56, 70)], 2.2)
        tube(frame, [(x * 0.88, -46, top - 1), (x * 0.7, -104, 52)], 1.8)
        tube(frame, [(x * 0.97, -54, 84), (x * 0.95, 32, 86)], 1.6)
    for y, z, half in ((14, top, 33), (-18, top, 33), (-47, top - 1, 33), (-54, 82, 36)):
        tube(frame, [(-half, y, z), (half, y, z)], 1.8)
    for x in (-21, -7, 7, 21):
        box(dark, (x - 5, 15, top + 2), (x + 5, 21, top + 11), 1.5)
        box(lamp, (x - 4, 21, top + 3), (x + 4, 21.6, top + 10), 1.0)

    tube(frame, [(-34, 112, 36), (-34, 126, 40), (-30, 129, 60), (30, 129, 60), (34, 126, 40), (34, 112, 36)], 2.4)
    tube(frame, [(-33, 126, 44), (33, 126, 44)], 2.4)
    shell, lens = glb.Mesh(), glb.Mesh()
    lathe(shell, [(-6, 0.01), (-6, 6.5), (4, 8), (5, 8)], 16)
    lathe(lens, [(4.8, 7.4), (6.2, 0.01)], 16)
    for x in (-24, 24):
        for source, target in ((shell, steel), (lens, lamp)):
            place(target, source, lambda p: (-p[1], p[0], p[2]), (x, 118, 58))  # the lathe's x becomes forward
        box(tail, (x - 4, -117.4, 44), (x + 4, -116, 50))


def _cabin_and_cargo(part: glb.Part, steering_pivot) -> None:
    frame, dark, steel, seat = (part.mesh(m) for m in ("frame", "rubber", "steel", "seat"))
    for x in (-19, 19):
        solid(seat, [ring(10, 14, 40, 49, 2, x), ring(-20, 14, 40, 46, 2, x)])
        solid(seat, [[(x + a, y - b, z) for a, b, z in ((-13, 0, 44), (13, 0, 44), (13, 12, 84), (-13, 12, 84))]
                     for y in (-18, -25)])
    tube(steel, [steering_pivot, (steering_pivot[0], 41, 60)], 1.6)
    box(steel, (-15, -92, 54), (15, -66, 74), 3)  # engine
    for side in (-1, 1):
        solid(frame, [[(side * 9 + dx, y, z) for dx, z in ((-6, 72), (6, 72), (6, 82), (-6, 82))] for y in (-67, -91)])
        tube(steel, [(side * 17, -74, 64), (side * 27, -80, 62), (side * 29, -100, 60), (side * 29, -122, 66)], 2.6)
    filter_ = glb.Mesh()
    lathe(filter_, [(-9, 0.01), (-9, 8), (9, 8), (9, 0.01)], 14)
    place(dark, filter_, lambda p: p, (0, -78, 90))
    box(part.mesh("spring"), (31, -76, 54), (40, -54, 82), 1.5)  # jerrycan
    for material, mesh in wheel().meshes.items():  # the spare, leaning on the tail
        place(part.mesh(material), mesh, lambda p: (p[1], 0.35 * p[2] - 0.94 * p[0], 0.94 * p[2] + 0.35 * p[0]), (0, -110, 78))


def chassis(steering_pivot) -> glb.Part:
    part = glb.Part()
    _running_gear(part)
    _body(part)
    _cage_and_lights(part)
    _cabin_and_cargo(part, steering_pivot)
    return part


def shade(part: glb.Part) -> None:
    """Dust low down and darker undersides, in the vertex colours."""
    for mesh in part.meshes.values():
        colors = []
        for p, n in zip(mesh.positions, mesh.normals):
            light = 0.72 + 0.28 * max(0.0, min(1.0, 0.65 + 0.6 * n[2]))
            low = max(0.0, min(1.0, (58 - p[2] - part.pivot[2]) / 40))
            colors.append(tuple(round(light * c, 4) for c in blend((1.0, 1.0, 1.0), (0.86, 0.72, 0.55), 0.6 * low)))
        mesh.colors = colors


def paint_all(parts: dict) -> tuple[list, dict]:
    """The pictures, and the parts laid out on them. The paint tools count y towards the tail, and draw a
    face at a time: neighbours that make one smooth or flat sheet need not be one here."""
    import numpy as np

    looks.use("dustrunner")
    turn = np.array([-1.0, -1.0, 1.0])

    class Sheets:
        def __init__(self, part, about_hub):
            self.parts, at = {}, np.zeros(3) if about_hub else np.array(part.pivot)
            for material, mesh in part.meshes.items():
                pos, nor = (np.array(mesh.positions) + at) * turn, np.array(mesh.normals) * turn
                tris = np.array(mesh.triangles())
                for corners in _faces(tris):
                    name = FINISH[material]
                    if about_hub:
                        name = {"rubber": "tyre", "steel": "disc"}[material]
                    elif material == "rubber" and part is parts["chassis"] and _is_spare(pos[corners]):
                        name = "tyre"
                    old = {c: i for i, c in enumerate(corners)}
                    tri = [[old[c] for c in t] for t in tris[np.isin(tris[:, 0], corners)]]
                    self.parts.setdefault(name, []).append(
                        (pos[corners], nor[corners], np.zeros((len(corners), 2)), np.array(tri), np.ones(len(corners)), None, "body"))

    body, stick, wheel_ = Sheets(parts["chassis"], False), Sheets(parts[glb.STEERING], False), Sheets(parts["wheel_fl"], True)
    skins = [bake([body, stick], "skin", 2048), bake([wheel_], "wheels", 1024)]
    out = {}
    for name, part in parts.items():
        hub = name in glb.WHEELS
        new = out[name] = glb.Part(part.pivot)
        for material, pieces in (wheel_ if hub else stick if name == glb.STEERING else body).parts.items():
            mesh = new.mesh(material)
            for pos, nor, uv, tri, dark, *_ in pieces:
                pos, nor = pos * turn - (0 if hub else np.array(part.pivot)), nor * turn
                shade_ = dark * (0.78 + 0.22 * np.clip(0.65 + 0.6 * nor[:, 2], 0, 1))
                rows = (np.round(a, 5).tolist() for a in (pos, nor, uv))
                mesh.add(*([tuple(r) for r in a] for a in rows), [tuple(map(int, t)) for t in tri], [(round(float(c), 4),) * 3 for c in shade_])
    return skins, out


def _faces(tris):
    """`face` and `_quad` add corners of their own, so what shares a corner is one face."""
    groups = []
    for t in tris.tolist():
        if groups and groups[-1] & set(t):
            groups[-1] |= set(t)
        else:
            groups.append(set(t))
    return [sorted(g) for g in groups]


def _is_spare(points):
    return points[:, 1].min() > 96 and points[:, 2].max() > 48


# --- sound -------------------------------------------------------------------
def engine_sound(path: str, rate: int = 22050) -> None:
    """One second of a four-cylinder engine that loops without a click: every
    partial fits it a whole number of times."""
    rng = random.Random(7)
    partials = []
    for f in range(15, 1500, 15):
        level = 1.0 if f % 60 == 0 else 0.42 if f % 30 == 0 else 0.2
        partials.append((f, level / (1 + f / 85) ** 1.25, rng.random() * math.tau))
    partials += [(f, 0.008, rng.random() * math.tau) for f in rng.sample(range(500, 3500), 60)]
    samples = [0.0] * rate
    for f, level, phase in partials:
        step = math.tau * f / rate
        for i in range(rate):
            samples[i] += level * math.sin(phase + step * i)
    peak = max(abs(s) for s in samples)
    loud = 26000 / math.tanh(1.6)
    with wave.open(path, "wb") as fh:
        fh.setnchannels(1)
        fh.setsampwidth(2)
        fh.setframerate(rate)
        fh.writeframes(b"".join(struct.pack("<h", int(loud * math.tanh(1.6 * s / peak))) for s in samples))


def boost_sound(path: str, rate: int = 22050) -> None:
    """One second of a rocket's roar that loops without a click, for the same reason."""
    rng = random.Random(3)
    samples = [0.0] * rate
    for f in rng.sample(range(35, 420), 110) + rng.sample(range(420, 3200), 150):
        level, phase, step = 1 / (1 + (f / 160) ** 1.1), rng.random() * math.tau, math.tau * f / rate
        for i in range(rate):
            samples[i] += level * math.sin(phase + step * i)
    peak = max(abs(s) for s in samples)
    with wave.open(path, "wb") as fh:
        fh.setnchannels(1)
        fh.setsampwidth(2)
        fh.setframerate(rate)
        fh.writeframes(b"".join(struct.pack("<h", int(27000 * math.tanh(2.2 * s / peak))) for s in samples))


def main() -> int:
    os.makedirs(os.path.join(MOD, "assets", "audio"), exist_ok=True)
    engine_sound(os.path.join(MOD, "assets", "audio", "engine.wav"))
    boost_sound(os.path.join(MOD, "assets", "audio", "boost.wav"))
    if "--first-model" not in sys.argv:
        return 0
    global bake, layers, looks
    import layers
    import looks
    from paint import bake

    pivot = (-19.0, 26.0, 74.0)
    parts = {"chassis": chassis(pivot)}
    for name in glb.WHEELS:
        parts[name] = wheel()
        parts[name].pivot = (TRACK * (-1 if name[-1] == "l" else 1), AXLE * (1 if name[-2] == "f" else -1), RADIUS)
    parts[glb.STEERING] = steering_wheel(pivot)
    for part in parts.values():
        shade(part)

    exhausts = [(-29, -124, 66.5), (29, -124, 66.5)]
    skins, painted = paint_all(parts)
    materials = layers.plain(skins)
    glb.add_flames(painted, materials, exhausts)
    glb.write_measurements(
        os.path.join(MOD, "car.luau"), "dustrunner", "Dust_", "Dustrunner", "assets/rust_none_worn.gltf", parts, STEERING_AXIS,
        exhausts,
    )
    return layers.finish(MOD, painted, materials, skins)


if __name__ == "__main__":
    raise SystemExit(main())
