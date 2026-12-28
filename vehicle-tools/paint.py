"""Lays a vehicle's surfaces out on one picture, knowing for every spot of it where on the vehicle it
lies. looks.py turns that into paint, layers.py into files. Needs numpy.

`bake` takes shells: objects whose `parts` maps a finish (a key of FINE) to pieces, each a tuple of
positions, normals, anything, triangles, shade, shape, tag. `shape` is (rows, columns) for a sheet of
points and None for a flat face. Space: x to the side, y to the tail, z up.
"""

import math

import numpy as np

PAD = 3  # texels round each sheet, so that neighbours do not bleed into it
# The finishes, and how finely each is painted.
FINE = {
    "paint": 1.0, "inner": 0.45, "disc": 0.8, "seat": 0.6, "grille": 1.2, "rocket": 1.0, "lamp": 1.6, "amber": 1.6, "glass": 1.6, "chrome": 0.8,
    "steel": 0.6, "engine": 0.8, "copper": 0.6, "scrap": 0.8, "wood": 0.7, "can": 0.8, "plate": 1.4, "dial": 1.5, "mirror": 0.7, "soot": 0.4, "rubber": 0.5,
    "metal": 0.33, "under": 0.15, "tyre": 1.0,
}
# The finishes that take a colour, and the name of their material.
SLOT = {"paint": "coat", "inner": "coat", "disc": "disc", "seat": "seat"}
rgb = lambda h: np.array([int(h[i:i + 2], 16) for i in (0, 2, 4)], float) / 255  # noqa: E731


# --- noise in space ---
def noise(p, seed=0):
    r = np.random.default_rng(seed).random(4096).astype(np.float32)
    i = np.floor(p).astype(np.int32)
    f = (p - i).astype(np.float32)
    f = f * f * (3 - 2 * f)
    out = 0
    for c in range(8):
        d = (c & 1, c >> 1 & 1, c >> 2 & 1)
        h = (i[:, 0] + d[0]) * 73856093 ^ (i[:, 1] + d[1]) * 19349663 ^ (i[:, 2] + d[2]) * 83492791
        h ^= h >> 13
        w = 1
        for k in range(3):
            w = w * (f[:, k] if d[k] else 1 - f[:, k])
        out = out + w * r[h & 4095]
    return out


def fbm(p, size, octaves=4, seed=0):
    p = (p / size).astype(np.float32)
    s = t = 0
    for k in range(octaves):
        s, t = s + noise(p * 2.03 ** k + 17.3 * k, seed + k) * 0.55 ** k, t + 0.55 ** k
    return s / t


def step(a, b, x):
    t = np.clip((x - a) / (b - a), 0, 1)
    return t * t * (3 - 2 * t)


def over(c, new, a):
    return c + (new - c) * np.asarray(a)[:, None]


# --- how much sky a point sees, from a coarse block model ---
def openness(shells, cell=3.0, rays=48):
    pts = []
    for s in shells:
        for pieces in s.parts.values():
            for pos, _, _, tri, *_ in pieces:
                a, b, c = (pos[tri[:, k]] for k in range(3))
                n = int(min(24, np.ceil(max(np.linalg.norm(b - a, axis=1).max(), np.linalg.norm(c - a, axis=1).max(), np.linalg.norm(c - b, axis=1).max()) / cell * 1.3))) + 1
                for i in range(n + 1):
                    for j in range(n + 1 - i):
                        pts.append(a + (b - a) * i / n + (c - a) * j / n)
    pts = np.concatenate(pts)
    lo = pts.min(0) - 2 * cell
    dim = np.ceil((pts.max(0) + 2 * cell - lo) / cell).astype(int)
    full = np.zeros(dim, bool)
    full[tuple(((pts - lo) / cell).astype(int).T)] = True
    k = np.arange(rays) + 0.5
    z, a = 1 - 2 * k / rays, k * 2.39996
    way = np.stack([np.sqrt(1 - z * z) * np.cos(a), np.sqrt(1 - z * z) * np.sin(a), z], 1)

    def look(pos, nor):
        got, most = np.zeros(len(pos)), np.zeros(len(pos))
        for w in way:
            face = nor @ w
            use = face > 0.1
            clear = use.copy()
            for d in np.linspace(cell, 22 * cell, 22):
                q = ((pos + nor * cell * 1.8 + w * d - lo) / cell).astype(int)
                inside = np.all((q >= 0) & (q < dim), 1)
                q = np.where(inside[:, None], q, 0)
                clear &= ~(inside & full[q[:, 0], q[:, 1], q[:, 2]])
            got += clear * face
            most += use * face
        return got / np.maximum(most, 1e-6)
    return look


# --- laying every sheet out flat ---
def flat_sheet(pos, nor):
    n = nor[0]
    u = max((pos[(i + 1) % len(pos)] - pos[i] for i in range(len(pos))), key=np.linalg.norm)
    u = u / max(np.linalg.norm(u), 1e-9)
    q = np.stack([(pos - pos[0]) @ u, (pos - pos[0]) @ np.cross(n, u)], 1)
    lo = q.min(0)
    return q - lo, pos[0] + u * lo[0] + np.cross(n, u) * lo[1], u, np.cross(n, u)


def lay_out(shells, size):
    sheets = []
    for shell in shells:
        for name, pieces in shell.parts.items():
            for i, piece in enumerate(pieces):
                pos, nor, shape = piece[0], piece[1], piece[5]
                if shape:
                    g = pos.reshape(*shape, 3)
                    across = np.r_[0, np.cumsum(np.maximum(np.linalg.norm(np.diff(g, axis=1), axis=2).mean(0), 1e-4))]
                    down = np.r_[0, np.cumsum(np.maximum(np.linalg.norm(np.diff(g, axis=0), axis=2).mean(1), 1e-4))]
                    ext, info = (across[-1], down[-1]), (across, down)
                else:
                    info = flat_sheet(pos, nor)
                    ext = info[0].max(0)
                k = FINE[name]
                sheets.append({"shell": shell, "name": name, "i": i, "info": info, "w": ext[0] * k, "h": ext[1] * k, "k": k, "turn": ext[1] > ext[0]})

    def pack(d):
        for s in sheets:
            w, h = (s["h"], s["w"]) if s["turn"] else (s["w"], s["h"])
            s["pw"], s["ph"] = max(2, math.ceil(w * d)), max(2, math.ceil(h * d))
        x = y = tall = 0
        for s in sorted(sheets, key=lambda s: -s["ph"]):
            w, h = s["pw"] + 2 * PAD, s["ph"] + 2 * PAD
            if x + w > size:
                x, y, tall = 0, y + tall, 0
            if w > size or y + h > size:
                return False
            s["x"], s["y"] = x + PAD, y + PAD
            x, tall = x + w, max(tall, h)
        return True

    lo, hi = 0.1, 40.0
    for _ in range(24):
        mid = (lo + hi) / 2
        lo, hi = (mid, hi) if pack(mid) else (lo, mid)
    assert pack(lo)
    return sheets, lo



def bake(shells, title, size):
    sheets, density = lay_out(shells, size)
    see = openness(shells)
    P, N, AO, B, where, kinds, tags, per = [], [], [], [], [], [], [], []
    for s in sheets:
        piece = s["shell"].parts[s["name"]][s["i"]]
        pos, nor, tri, dark, shape = piece[0], piece[1], piece[3], piece[4], piece[5]
        ao = see(pos, nor)
        w, h = (s["ph"], s["pw"]) if s["turn"] else (s["pw"], s["ph"])
        a, b = np.meshgrid((np.arange(-PAD, w + PAD) + 0.5) / w, (np.arange(-PAD, h + PAD) + 0.5) / h)  # along the sheet
        if shape:
            r, c = shape
            across, down = s["info"]
            gu, gv = np.meshgrid(across / across[-1], down / down[-1])
            uv = np.stack([gu.ravel(), gv.ravel()], 1)
            fa = np.interp(a[0], across / across[-1], np.arange(c))
            fb = np.interp(b[:, 0], down / down[-1], np.arange(r))
            j, i = np.minimum(fa.astype(int), c - 2), np.minimum(fb.astype(int), r - 2)
            ta, tb = (fa - j)[None, :, None], (fb - i)[:, None, None]

            def spread(v):
                g = np.asarray(v, float).reshape(r, c, -1)
                top = g[i][:, j] * (1 - ta) + g[i][:, j + 1] * ta
                return top * (1 - tb) + (g[i + 1][:, j] * (1 - ta) + g[i + 1][:, j + 1] * ta) * tb
            p, n, o = spread(pos), spread(nor), spread(ao)[..., 0]
            n /= np.maximum(np.linalg.norm(n, axis=2, keepdims=True), 1e-6)
            g, m = pos.reshape(r, c, 3), nor.reshape(r, c, 3)
            bend = sum(np.sum(np.gradient(g, axis=k) * np.gradient(m, axis=k), 2) / np.maximum(np.sum(np.gradient(g, axis=k) ** 2, 2), 0.3) for k in (0, 1))
            e = spread(bend)[..., 0]
        else:
            q, at, u, v = s["info"]
            ext = np.maximum(q.max(0), 1e-6)
            uv = q / ext
            p = at + a[..., None] * ext[0] * u + b[..., None] * ext[1] * v
            n, o, e = np.broadcast_to(nor[0], p.shape), np.full(a.shape, ao.mean()), np.zeros(a.shape)
        if s["turn"]:
            p, n, o, e, uv = p.transpose(1, 0, 2), n.transpose(1, 0, 2), o.T, e.T, uv[:, ::-1]
        x, y = np.meshgrid(np.arange(p.shape[1]) + s["x"] - PAD, np.arange(p.shape[0]) + s["y"] - PAD)
        s["uv"] = (uv * (s["pw"], s["ph"]) + (s["x"], s["y"])) / size
        s["ao"] = ao
        for box, val in zip((P, N, AO, B, where), (p.reshape(-1, 3), n.reshape(-1, 3), o.ravel(), e.ravel(), (y * size + x).ravel())):
            box.append(val)
        kinds.append(np.full(p.shape[0] * p.shape[1], list(FINE).index(s["name"])))
        tags.append((piece[6], p.shape[0] * p.shape[1]))
        per.append(np.full(p.shape[0] * p.shape[1], s["k"] * density))
    P, N, AO, B, where, kinds, per = (np.concatenate(v) for v in (P, N, AO, B, where, kinds, per))
    tags = np.repeat([t for t, _ in tags], [n for _, n in tags])
    names = set()
    for shell in shells:  # what takes a colour of its own is a material of its own
        new = {}
        for s in sheets:
            if s["shell"] is shell:
                q = shell.parts[s["name"]][s["i"]]
                new.setdefault(SLOT.get(s["name"], title), []).append(
                    (q[0], q[1], s["uv"], q[3], np.clip(0.42 + 0.68 * s["ao"], 0, 1) * np.minimum(1, q[4] * 0.5 + 0.5), None, q[6]))
        shell.parts = new
        names |= set(new)
    print(f"{title}: {len(sheets)} sheets, {density:.2f} texels to a unit, {len(P) / size / size:.0%} full")
    return {"title": title, "names": names, "size": size, "P": P, "N": N, "AO": AO, "B": B, "where": where, "kinds": kinds, "per": per, "tags": tags}
