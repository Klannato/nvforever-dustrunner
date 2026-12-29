#!/usr/bin/env python3
"""Builds what the vehicles' weapons sit on, as models of our own.

    python vehicle-tools/build_mounts.py

Writes assets/mounts/*.glb of the Dustrunner; new_mod.py copies them into every other vehicle. Each model's origin is
the point it turns about, with y ahead and z up. weapons.luau places them. The guns are not in this repository:
a vehicle that carries some brings their models itself. Bed guns fit the cradle (inside x +-9.6, above z -12).
Needs numpy and Pillow.
"""

from __future__ import annotations

import io
import math
import os

import numpy as np
from PIL import Image

import glb

OUT = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "assets", "mounts")


def metal(seed, base, bright, rough, rust=0.0):
    """A worn surface, as a picture that repeats: blotches, fine grain, scratches and some rust."""
    size, rng = 256, np.random.default_rng(seed)

    def noise(cells):
        grid = rng.random((cells, cells))
        at = np.arange(size) * cells / size
        a = at.astype(int)
        f = at - a
        f = f * f * (3 - 2 * f)
        b = (a + 1) % cells
        rows = grid[a] * (1 - f)[:, None] + grid[b] * f[:, None]
        return rows[:, a] * (1 - f) + rows[:, b] * f

    blot = 0.5 * noise(5) + 0.3 * noise(13) + 0.2 * noise(37)
    shade = 0.72 + 0.5 * (blot - 0.5) + rough * (rng.random((size, size)) - 0.5)
    for _ in range(26):
        x, y, a, n = *rng.integers(0, size, 2), rng.uniform(-0.5, 0.5) + (math.pi / 2) * rng.integers(0, 2), rng.integers(8, 46)
        for t in range(n):
            shade[int(y + t * math.sin(a)) % size, int(x + t * math.cos(a)) % size] += bright * rng.uniform(0.3, 1)
    colour = np.clip(shade, 0.25, 1.6)[..., None] * np.array(base)
    where = np.clip((noise(9) * 0.6 + noise(29) * 0.4 - (1 - rust)) * 6, 0, 1)[..., None]
    colour = colour * (1 - where) + np.array((0.30, 0.15, 0.07)) * (0.6 + 0.8 * noise(41)[..., None]) * where
    out = io.BytesIO()
    Image.fromarray((np.clip(colour, 0, 1) * 255).astype(np.uint8)).save(out, "PNG")
    return out.getvalue()


WHITE = (1.0, 1.0, 1.0)
MATERIALS = [
    glb.Material("steel", WHITE, 0.55, 0.5, texture=metal(1, (0.235, 0.23, 0.225), 0.25, 0.12, 0.30)),
    glb.Material("dark", WHITE, 0.6, 0.42, texture=metal(2, (0.145, 0.145, 0.15), 0.3, 0.08, 0.18)),
    glb.Material("worn", WHITE, 0.6, 0.42, texture=metal(3, (0.46, 0.44, 0.40), 0.2, 0.16, 0.34)),
    glb.Material("drab", WHITE, 0.15, 0.65, texture=metal(4, (0.27, 0.285, 0.18), 0.35, 0.10, 0.38)),
    glb.Material("rust", WHITE, 0.1, 0.9, texture=metal(5, (0.36, 0.21, 0.13), 0.1, 0.25, 0.55)),
    glb.Material("brass", (0.55, 0.36, 0.12), 0.8, 0.35),
    glb.Material("tip", (0.30, 0.05, 0.03), 0.1, 0.5),
    glb.Material("rubber", (0.03, 0.03, 0.03), 0.0, 0.85),
    glb.Material("eye", (0.3, 0.01, 0.01), 0.0, 0.3, (2.2, 0.05, 0.03)),
    glb.Material("cell", (0.3, 0.2, 0.02), 0.0, 0.4, (0.9, 0.45, 0.05)),
]


class Model:
    def __init__(self):
        self.part = glb.Part()

    @staticmethod
    def flat(p, n):
        """Where a point is on the picture: laid on from the side the face looks to, 40 units to a repeat."""
        k = max(range(3), key=lambda i: abs(n[i]))
        a, b = ((1, 2), (0, 2), (0, 1))[k]
        return (p[a] / 40 + k * 0.31, p[b] / 40 + k * 0.17)

    def face(self, material, points):
        """A flat face, seen from the side its points go round counter-clockwise."""
        a, b, c = points[0], points[1], points[2]
        u, v = [b[i] - a[i] for i in range(3)], [c[i] - a[i] for i in range(3)]
        n = (u[1] * v[2] - u[2] * v[1], u[2] * v[0] - u[0] * v[2], u[0] * v[1] - u[1] * v[0])
        size = math.sqrt(sum(k * k for k in n)) or 1.0
        n = tuple(k / size for k in n)
        self.part.mesh(material).add([tuple(map(float, p)) for p in points], [n] * len(points), [self.flat(p, n) for p in points],
                                     [(0, i, i + 1) for i in range(1, len(points) - 1)])

    def slab(self, material, outline, way, thick):
        """A flat outline made `thick` the way of `way`."""
        a, b, c = outline[:3]
        u, v = [b[i] - a[i] for i in range(3)], [c[i] - a[i] for i in range(3)]
        n = (u[1] * v[2] - u[2] * v[1], u[2] * v[0] - u[0] * v[2], u[0] * v[1] - u[1] * v[0])
        if sum(p * q for p, q in zip(n, way)) < 0:
            outline = outline[::-1]
        top = [tuple(p[i] + way[i] * thick for i in range(3)) for p in outline]
        self.face(material, top)
        self.face(material, list(reversed(outline)))
        for i, p in enumerate(outline):
            k = (i + 1) % len(outline)
            self.face(material, [p, outline[k], top[k], top[i]])

    def block(self, material, lo, hi, cut=0.7, edge="worn"):
        """A box with its edges cut off, and those worn bright."""
        mid = [(a + b) / 2 for a, b in zip(lo, hi)]
        half = [(b - a) / 2 for a, b in zip(lo, hi)]
        cut = min(cut, *(h * 0.6 for h in half))

        def corner(signs, full):  # the corner of the face across axis `full`
            return tuple(mid[i] + signs[i] * (half[i] - (0 if i == full else cut)) for i in range(3))

        def add(name, points):
            a, b, c = points[:3]
            u, v = [b[i] - a[i] for i in range(3)], [c[i] - a[i] for i in range(3)]
            n = (u[1] * v[2] - u[2] * v[1], u[2] * v[0] - u[0] * v[2], u[0] * v[1] - u[1] * v[0])
            out = [sum(p[i] for p in points) / len(points) - mid[i] for i in range(3)]
            self.face(name, points if sum(p * q for p, q in zip(n, out)) > 0 else points[::-1])

        for i in range(3):
            j, k = (i + 1) % 3, (i + 2) % 3
            for s in (-1, 1):
                def at(a, b, full, i=i, j=j, k=k, s=s):
                    signs = [0, 0, 0]
                    signs[i], signs[j], signs[k] = s, a, b
                    return corner(signs, full)
                add(material, [at(-1, -1, i), at(1, -1, i), at(1, 1, i), at(-1, 1, i)])
                for t in (-1, 1):  # the edge between this face and the next axis' one
                    add(edge, [at(t, -1, i), at(t, 1, i), at(t, 1, j), at(t, -1, j)])
                    for w in (-1, 1) if i == 0 else ():
                        add(edge, [at(t, w, i), at(t, w, j), at(t, w, k)])

    def ring(self, material, at, radius, count, shape):
        """Calls `shape` for places round the y axis."""
        for i in range(count):
            a = math.tau * i / count
            shape(material, (at[0] + radius * math.cos(a), at[1], at[2] + radius * math.sin(a)))

    def pipe(self, material, points, radius, sides=8):
        """A hose along a curve."""
        rows = []
        for i, p in enumerate(points):
            a, b = points[max(0, i - 1)], points[min(len(points) - 1, i + 1)]
            d = np.array(b, float) - np.array(a, float)
            d /= np.linalg.norm(d)
            side = np.cross(d, (0, 0, 1) if abs(d[2]) < 0.9 else (0, 1, 0))
            side /= np.linalg.norm(side)
            up = np.cross(side, d)
            rows.append([(np.array(p) + radius * (math.cos(t) * side + math.sin(t) * up), math.cos(t) * side + math.sin(t) * up)
                         for t in (math.tau * k / sides for k in range(sides + 1))])
        points_, normals, uvs, triangles = [], [], [], []
        for i, row in enumerate(rows):
            for k, (q, n) in enumerate(row):
                points_.append(tuple(map(float, q)))
                normals.append(tuple(map(float, n)))
                uvs.append((k / sides, i * 0.3))
        for i in range(len(rows) - 1):
            for k in range(sides):
                a = i * (sides + 1) + k
                b = a + sides + 1
                triangles += [(a, b, b + 1), (a, b + 1, a + 1)]
        self.part.mesh(material).add(points_, normals, uvs, triangles)

    def turned(self, material, at, axis, profile, sides=20):
        """Round about an axis ("x", "y" or "z"): (along, radius) pairs."""
        i = "xyz".index(axis)
        j, k = (i + 1) % 3, (i + 2) % 3
        points, normals, uvs, triangles = [], [], [], []
        for (a0, r0), (a1, r1) in zip(profile, profile[1:]):
            base, size = len(points), math.hypot(a1 - a0, r1 - r0) or 1.0
            for s in range(sides + 1):
                t = math.tau * s / sides
                for along, radius in ((a0, r0), (a1, r1)):
                    p, n = list(at), [0.0, 0.0, 0.0]
                    p[i] += along
                    p[j] += radius * math.cos(t)
                    p[k] += radius * math.sin(t)
                    n[i], n[j], n[k] = (r0 - r1) / size, (a1 - a0) / size * math.cos(t), (a1 - a0) / size * math.sin(t)
                    points.append(tuple(map(float, p)))
                    normals.append(tuple(n))
                    uvs.append((s / sides * max(1, round(max(r0, r1) / 6)), along / 40))
            for s in range(sides):
                q = base + 2 * s
                triangles += [(q, q + 2, q + 3), (q, q + 3, q + 1)]
        self.part.mesh(material).add(points, normals, uvs, triangles)

    def write(self, name):
        used = [m for m in MATERIALS if m.name in self.part.meshes]
        glb.write(os.path.join(OUT, name + ".glb"), {"chassis": self.part}, used)


def pintle():
    """Turns on top of the post: a bearing and a fork that holds the gun at its sides."""
    m = Model()
    m.turned("worn", (0, 0, 0), "z", [(-27, 0.01), (-27, 11), (-24, 11.5), (-23, 9), (-20, 8), (-19, 0.01)])
    m.block("steel", (-15, -5, -20), (15, 5, -16.5))
    for s in (-1, 1):
        x = sorted((s * 12.4, s * 15))
        m.slab("steel", [(x[0], -5, -18), (x[0], 5, -18), (x[0], 3.4, 4), (x[0], -3.4, 4)], (1, 0, 0), x[1] - x[0])
        m.turned("worn", (s * 14, 0, 0), "x", [(-3.4, 0.01), (-3.4, 3), (3.4, 3), (3.4, 0.01)], 12)
    m.write("pintle")


def cradle():
    """Tilts in the fork: a tray under the gun, two grips behind it and a shield in front."""
    m = Model()
    for s in (-1, 1):
        x = sorted((s * 9.6, s * 11.6))
        m.block("steel", (x[0], -22, -12), (x[1], 14, 2))
        m.turned("steel", (s * 8, -38, -4), "z", [(-7, 0.01), (-7, 1.9), (7, 1.9), (7, 0.01)], 10)
        m.block("steel", (min(s * 6.8, s * 10.6), -38, -6), (max(s * 6.8, s * 10.6), -20, -3))
        # half the shield, bent back, with room for the gun between the halves
        near, far = s * 12, s * 33
        out = [(near, 17, -15), (far, 9, -13), (far, 9, 10), (near + s * 9, 13.6, 21), (near, 17, 21)]
        m.slab("steel", [(near, 18.4, -15), (near + s * 2.2, 17.6, -15), (near + s * 2.2, 17.6, 21), (near, 18.4, 21)], (0, 1, 0), 1)  # its edge
        m.slab("drab", out, (0, 1, 0), 1.3)
        patch = [(s * 19, 16.2, -9), (s * 31, 11.6, -8), (s * 30, 12, 4), (s * 20, 15.8, 6)]
        m.slab("rust", patch, (0, 1, 0), 0.9)
        m.block("steel", (min(s * 10, s * 14.5), 11, -9), (max(s * 10, s * 14.5), 17.5, -5))
        for x, y, z in ((16, 17.4, -11), (17, 17.2, 18), (31, 11.4, -10), (31, 11.4, 7)):
            m.turned("worn", (s * x, y, z), "y", [(0, 1.5), (0.9, 1.3), (1.2, 0.01)], 7)
    m.block("drab", (-12, 17, -15), (12, 18.3, -9.5))
    for s in (-1, 1):  # what carries the shield
        m.slab("steel", [(s * 10, 10, -11), (s * 12, 10, -11), (s * 24, 12.4, 2), (s * 22, 12.8, 2)], (0, 0, 1), 1.6)
        m.slab("steel", [(s * 10.6, 6, -4), (s * 12, 6, -4), (s * 26, 11.9, -4), (s * 25, 12.4, -4)], (0, 0, 1), 1.6)
    m.block("steel", (-11, -20, -13.5), (11, 18, -12))
    m.write("cradle")


def bracket():
    """Under a gun on the hood or a fender: a plate 17 below it, a post and a clamp. High enough for a gun's back end to stay
    off a hood when it points up."""
    m = Model()
    m.block("steel", (-8, -11, -17), (8, 11, -15))
    m.turned("worn", (0, 0, 0), "z", [(-15.5, 5.6), (-13.5, 5.2), (-11.5, 3.6), (-8.5, 3.2), (-5, 3.2), (-4, 4.4), (-2.6, 4.4), (-2.6, 0.01)], 16)
    for s in (-1, 1):
        m.block("steel", (min(s * 3.4, s * 4.8), -9, -3.4), (max(s * 3.4, s * 4.8), 9, 2.5))
        for y in (-8.5, 8.5):
            m.turned("worn", (s * 6, y, -15), "z", [(0, 1.5), (0.8, 1.3), (1.1, 0.01)], 7)
    m.write("bracket")


if __name__ == "__main__":
    os.makedirs(OUT, exist_ok=True)
    for make in (pintle, cradle, bracket):
        make()
    for name in sorted(os.listdir(OUT)):
        print(f"{name}: {os.path.getsize(os.path.join(OUT, name)) / 1024:.0f} KB")
