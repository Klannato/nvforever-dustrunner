"""What each finish looks like at a point of the vehicle. All of it is worked out here; no game art.

Space: x to the side, y to the tail, z up from the ground, in the vehicle's own units. What differs
between vehicles is in VEHICLES; `use` picks one.
"""

import math

import numpy as np
from paint import fbm, over, rgb, step

RUST, RUST2, STEEL, DUST, PRIMER = rgb("452a1d"), rgb("70452b"), rgb("6c6a66"), rgb("a08a66"), rgb("4a4640")
CREAM = "d8cbb0"
line = lambda d, w: 1 - step(w * 0.5, w, np.abs(d))  # noqa: E731
Y = lambda ys, vs, y: np.interp(y, ys, vs)  # noqa: E731

# size:    1 for a car, more for something smaller: how much finer dirt and rust are
# low:     dirt gathers from the first height down to the second
# tyre:    its radius; tread: whether the pattern has to be painted on; white: whitewalls
# nose:    where the flames begin; reach: how long they are; wide: half the body's width
# stripe:  inner and outer edge of a racing stripe
# stars:   side ones as (y, z, radius), top ones likewise as (y, None, radius)
# holes:   bullet holes in the flanks: how many, from y to y, from z to z
VEHICLES = {
    "muscle-car": dict(size=1.0, low=(72, 42), tyre=40.0, tread=True, white=True, nose=-200, reach=1.0, wide=64, stripe=(4.2, 15.7),
                       stars=[(0, 98, 17), (-112, None, 19)], holes=(9, -30, 150, 66, 128)),
    "technical": dict(size=1.0, low=(66, 34), tyre=39.0, tread=True, white=False, nose=-212, reach=1.05, wide=88, stripe=(5, 17),
                      stars=[(-50, 89, 12), (-14, None, 11)], holes=(10, -100, 200, 45, 100)),
    "motorcycle": dict(size=1.7, low=(22, 0), tyre=25.5, tread=True, white=False, nose=-52, reach=0.32, wide=15, stripe=(1.0, 3.6),
                       stars=[(-27, 57.5, 5.4), (20, 31, 5.6)], holes=None),
    "dustrunner": dict(size=1.2, low=(48, 16), tyre=27.0, tread=False, white=False, nose=-122, reach=0.55, wide=42, stripe=(3.5, 12.5),
                       stars=[(5, 48, 9), (-78, None, 15)], holes=None),
    "buggy": dict(size=1.35, low=(46, 16), tyre=27.0, tread=False, white=False, nose=-131, reach=0.62, wide=38, stripe=(3.4, 12.2),
                  stars=[(20, 38, 9.5), (-92, None, 14)], holes=(5, -40, 30, 26, 50)),
}
V: dict = {}


def use(key):
    V.clear()
    V.update(VEHICLES[key], key=key)


# --- patterns: each lies over the coat and says where it covers it ---------------------------------
def stripes(P, N, tags):
    a, b = V["stripe"]
    x, w = abs(P[:, 0]), (b - a) / 11.5
    on = step(a - 0.25, a + 0.25, x) - step(b - 0.25, b + 0.25, x)
    return np.tile(rgb(CREAM), (len(P), 1)), np.maximum(on, line(x - b - 2.9 * w, 1.1 * w))


def flames(P, N, tags):
    """Licks from the nose back; `q` runs up the flank and on over the top without a break."""
    k = 1 / V["size"] if V["key"] == "motorcycle" else V["wide"] / 64
    y, q = P[:, 1], P[:, 2] + V["wide"] - abs(P[:, 0])
    fender = np.isin(tags, ["fenders", "front_fender", "rear_fenders"])  # thin red licks: most of a fender keeps its colour
    if V["key"] == "motorcycle":
        start = np.select([tags == "front_fender", y > 6], [-98.0, 12.0], V["nose"])
    else:
        start = np.where(fender & (y > 0), 60.0, V["nose"] - 12.0 * fender)
        if V["key"] == "technical":  # its fender and door are one sheet
            fender = fender | ((tags == "sides") & (y < -95))
        elif V["key"] == "dustrunner":
            fender = (abs(P[:, 0]) > 37.9) & (P[:, 2] > 30) & (abs(abs(y) - 86) < 36)
            start = np.where(fender, np.where(y > 0, 54.0, -120.0), start)
    best = np.full(len(P), -9.0)
    lengths = (120, 165, 125, 200, 150, 215, 150, 190, 130, 170)
    gap = 15.2 * k
    for i in range(16):
        reach = lengths[i % 10] * V["reach"] * np.where(fender, 0.62, 1.0)
        t = (y - start) / reach
        mid = (3 + i) * gap + 6 * k * np.sin(t * 5.2 + i * 1.7) * np.clip(t, 0, 1)
        half = np.where(fender, 4.6, 10.5) * k * np.clip(1 - t, 0, 1) ** 0.75
        best = np.maximum(best, np.where((t < 1) & (t >= 0), half - abs(q - mid), -9))
    t = np.clip((y - start) / (190 * V["reach"]), 0, 1) + 0.42 * fender
    c = over(np.tile(rgb("e0a62c"), (len(P), 1)), rgb("d4661a"), step(0.0, 0.34, t))
    c = over(c, rgb("a3200f"), step(0.34, 0.8, t))
    edge = line(best + 0.9 * k, 1.3 * k)
    return over(c, rgb("cfc6b0"), edge), np.maximum(step(-0.3 * k, 0.3 * k, best), edge)


def star(u, v, r):
    a = np.arctan2(u, v)
    a = abs((a + math.pi / 5) % (math.tau / 5) - math.pi / 5)
    d = np.hypot(u, v)
    inner = r * math.cos(math.pi / 5 * 2) / math.cos(math.pi / 5)
    px, py = d * np.sin(a), d * np.cos(a)
    ex, ey = inner * math.sin(math.pi / 5), inner * math.cos(math.pi / 5) - r
    s = (ex * (py - r) - ey * px) / math.hypot(ex, ey)
    soft = 0.018 * r
    return np.maximum(step(soft, -soft, s), line(d - r * 1.22, 0.105 * r))


def faction(P, N, tags):
    x, y, z = P.T
    a = np.zeros(len(P))
    for cy, cz, r in V["stars"]:
        if cz is None:
            a = np.maximum(a, star(x, -(y - cy), r) * (N[:, 2] > 0.6))
        else:
            a = np.maximum(a, star(np.sign(x) * -(y - cy), z - cz, r) * (abs(N[:, 0]) > 0.6))
    return np.tile(rgb("cfc9b4"), (len(P), 1)), a


def raider(P, N, tags):
    """Panels from other wrecks, hazard bands and a tally."""
    x, y, z = P.T
    c, a = np.zeros((len(P), 3)), np.zeros(len(P))

    def panel(colour, where):
        nonlocal c, a
        c, a = over(c, rgb(colour), where), np.maximum(a, where)

    side, key = abs(N[:, 0]) > 0.55, V["key"]
    if key == "muscle-car":
        front, back = (tags == "sides") & (y > -36) & (y < 36), (tags == "sides") & (y > 36) & (y < 110)
        panel("7c2c1c", front & (x > 0))
        panel("39545a", (back & (x > 0)) | (front & (x < 0)))
        panel("26241f", np.isin(tags, ["hood", "tail"]))
        panel("6e6238", tags == "roof")
        bands, tally = (tags == "fenders") & (y < -92), (0, 98, 1.0, tags == "sides")
    elif key == "technical":
        door = np.isin(tags, ["sides", "cab"]) & (y > -73) & (y < 16.5) & side
        panel("7c2c1c", door & (x > 0))
        panel("39545a", door & (x < 0))
        panel("26241f", (tags == "hood") & (N[:, 2] > 0.2))
        panel("6e6238", (tags == "cab") & (z > 164))
        panel("6e6238", (tags == "bed") & (y > 150))
        bands, tally = (tags == "rear_fenders") | ((tags == "sides") & (y < -93.5)), (-48, 90, 0.7, np.isin(tags, ["sides", "cab"]))
    elif key == "motorcycle":
        panel("7c2c1c", tags == "tank")
        panel("39545a", (tags == "rear") & (y < 50) & side)
        bands, tally = (tags == "front_fender") | ((tags == "rear") & (y > 58)), (-26, 57, 0.36, tags == "tank")
    else:
        panel("7c2c1c", (y > -44) & (y < 30) & side & (x > 0))
        panel("39545a", (y > -44) & (y < 30) & side & (x < 0))
        panel("26241f", (y < -44) & (N[:, 2] > 0.5) & (abs(x) < 40))
        bands, tally = (abs(x) > 41.5) & (abs(abs(y) - 86) < 36) & (z > 30), (8, 48, 0.5, side)
    k = 1 / V["size"]
    turn = step(0.46, 0.5, ((y + z * 0.9 + abs(x) * 0.5) / (26 * k)) % 1)
    panel("b8912a", bands)
    panel("1c1a18", bands * turn)
    ty, tz, s, where = tally
    u, v = (y - ty) / s, (z - tz) / s
    jag = (fbm(P / s, 9, 2, 71) - 0.5) * 6
    for i in range(5):
        panel("c9c0a8", line(u + 14 - i * 7 + jag - v * 0.12, 1.6) * (abs(v) < 14 + jag) * where)
    panel("c9c0a8", line(v - u * 0.55 + jag, 1.6) * (abs(u) < 22) * where)
    return c, a


PATTERNS = {"stripes": stripes, "flames": flames, "faction": faction, "raider": raider}


# --- the lines between panels ----------------------------------------------------------------------
def gaps(P, tags):
    x, y, z = P.T
    if V["key"] == "muscle-car":
        side = tags == "sides"
        lines = [line(y - at, 1.0) * side * (z > 60) for at in (-36, 35.9, 109.8)]
        lines += [line(z - 60, 1.0) * side * (y > -36) * (y < 109.8), line(y + 47, 1.0) * np.isin(tags, ["hood", "sides"]),
                  line(z - 124.5 - 0.04 * (y + 140), 0.9) * side * (y < -47), line(np.maximum(abs(x) - 44, 62 - z), 1.1) * (tags == "tail")]
    elif V["key"] == "technical":
        side = np.isin(tags, ["sides", "cab"]) & (abs(x) > 58)
        lines = [line(y - at, 1.0) * side * (z > 31) * (z < 163) for at in (-73, 16.5)] + [line(z - 31, 1.0) * side * (y > -73) * (y < 16.5)]
        lines += [line(abs(x) - 52, 1.0) * (tags == "bed") * (y > 208)]
    elif V["key"] == "dustrunner":
        lines = [line(y + 45.5, 0.8) * (abs(x) < 38) * (z > 45)]
    elif V["key"] == "buggy":  # the lid of the nose, and where the nose is bolted on
        on = tags == "nose"
        lines = [line(y + 58, 0.7) * on, line(abs(x) - np.interp(y, [-112, -104, -58], [6, 19, 27]), 0.8) * on * (z > 50) * (y > -112) * (y < -58),
                 line(y + 112, 0.7) * on * (abs(x) < 6) * (z > 50), line(y + 31, 0.6) * (tags == "tub") * (abs(x) > 30), line(y - 20, 0.6) * (tags == "tub") * (abs(x) > 30)]
    else:
        lines = [line(y - 49.6, 0.35) * (tags == "rear") * (abs(x) > 12)]
    return np.max(lines, axis=0)


def louvers(P, tags):
    """The bright strips on the vent boxes of the Gang Rocket's hood."""
    y, z = P[:, 1], P[:, 2]
    low, high = Y([-147, -140, -110, -80, -47], [101, 97, 87, 78, 72], y), Y([-147, -47], [118.5, 124], y)
    t, w = (z - low) / (high - low), 1.9 / (high - low)
    return np.clip(sum(line(t - k, w) for k in (0.14, 0.32, 0.5, 0.68, 0.86)), 0, 1) * (tags == "louvers") * (y > -141) * (y < -54)


# --- the finishes ------------------------------------------------------------------------------------
def colour(name, coat, wear, P, N, ao, bend, tags, vehicle):
    """Colour, roughness, metal and height of points with one finish. `coat` is what paint, wheel discs
    and seats are dyed; `wear` how far gone it all is; `vehicle` says the points are not about a hub."""
    x, y, z = P.T
    n, one, size = len(P), np.ones(len(P)), V["size"]
    F = P * size
    coat = np.tile(rgb(coat), (n, 1))
    big, mid, fine = fbm(F, 38, 4, 1), fbm(F, 11, 4, 11), fbm(F, 2.6, 3, 21)
    top, low = V["low"]
    dust = np.clip(N[:, 2], 0, 1) * 0.30 * step(0.35, 0.65, big) + (0.45 * step(top, low, z) * step(0.3, 0.7, mid) if vehicle else 0.35 * step(0.35, 0.7, mid))
    grime = np.clip(1 - ao, 0, 1) * 0.5
    flat = lambda h: np.tile(rgb(h), (n, 1))  # noqa: E731

    def rusted(c, rough, metal, high, amount, thick=0.10):
        """Chips down to primer, then rust, with runs below."""
        run = fbm(F * (1, 1, 0.16), 5, 3, 31)
        s = 0.36 * big + 0.34 * mid + 0.16 * fine + 0.14 * run
        s = s + 0.10 * np.clip(bend * 4 / size, 0, 1) + 0.07 * step(0.55, 0.15, ao) + amount
        if vehicle:
            s = s + 0.05 * step(top + 3, low + 8, z)
        chip, rust = step(0.605, 0.615, s), step(0.625, 0.65, s)
        r = over(np.tile(RUST, (n, 1)), RUST2, step(0.42, 0.62, fine)) * (0.72 + 0.56 * mid)[:, None]
        c = over(c, c * 0.45 + RUST * 0.55, step(0.53, 0.61, s) * 0.45)
        c = over(over(c, PRIMER, chip), r, rust)
        return c, rough + (0.9 - rough) * np.maximum(chip * 0.8, rust), metal * (1 - rust), high - thick * chip + 0.16 * rust * (fine - 0.4)

    def finish(c, rough, metal, high, d=1.0):
        a = np.clip(dust * d, 0, 0.8)
        return over(c * (1 - grime[:, None] * 0.6), DUST * (0.8 + 0.4 * fine)[:, None], a), np.clip(rough + a * 0.5, 0, 1), metal * (1 - a), high

    def bare(h, rough, metal, more=0.0, d=0.6, low=0.8):
        return finish(*rusted(flat(h) * (low + 0.4 * mid)[:, None], rough + 0.25 * mid, metal * one, 0 * one, wear + more, 0.04), d)

    if name in ("paint", "inner"):
        c = coat * (0.90 + 0.2 * big)[:, None]
        c = over(c, c * 0.6 + 0.4 * np.array([0.62, 0.58, 0.52]), np.clip(N[:, 2], 0, 1) * 0.35 * step(0.4, 0.7, big))  # sun-bleached
        rough, metal, high = 0.42 + 0.25 * mid, 0.0 * one, 0.25 * (big - 0.5)
        if name == "inner":
            return finish(*rusted(c * 0.85, rough + 0.15, metal, high, wear))
        gap, strip, hole, ring = gaps(P, tags), louvers(P, tags) if V["key"] == "muscle-car" else np.zeros(n), np.zeros(n), np.zeros(n)
        if V["holes"]:
            count, y0, y1, z0, z1 = V["holes"]
            rnd = np.random.default_rng(5)
            for _ in range(int(count + 60 * max(wear, 0))):
                sx, hy, hz, r = rnd.choice((-1, 1)), rnd.uniform(y0, y1), rnd.uniform(z0, z1), rnd.uniform(0.9, 1.5)
                m = (abs(N[:, 0]) > 0.8) & (x * sx > 0) & (abs(y - hy) < 8) & (abs(z - hz) < 8)
                d = np.hypot(y[m] - hy, z[m] - hz) / r
                hole[m], ring[m] = np.maximum(hole[m], step(1.1, 0.8, d)), np.maximum(ring[m], step(2.6, 1.6, d + fine[m]))
        c, rough, metal, high = rusted(c, rough, metal, high, wear)
        c = over(over(c, STEEL * 1.1, ring * 0.9), rgb("0c0a09"), hole)
        c = over(c, rgb("a5a196") * (0.7 + 0.5 * mid)[:, None], strip * 0.9)
        metal = np.maximum(metal * (1 - ring), ring * 0.8 * (1 - hole)) + strip * 0.7
        high = high - 0.9 * hole - 0.5 * ring - 0.7 * gap / size + 0.4 * strip
        return finish(over(c, rgb("0d0b0a"), gap * 0.85), rough + 0.2 * hole, np.clip(metal, 0, 1), high)
    if name == "disc":  # wheels: the hub cap stays bright
        r = np.hypot(y, z) * 40 / V["tyre"]
        cap = step(8.6, 8.2, r)
        c = over(coat, rgb("b9b6ac"), cap) * (0.85 + 0.3 * mid)[:, None]
        return finish(*rusted(c, 0.45 - 0.2 * cap, 0.85 * cap, 0 * one, wear + 0.01))
    if name == "seat":
        pleat = abs(((x * size + 58) / 9.5) % 1 - 0.5) * 2
        crack = step(*((0.02, 0.006) if V["key"] == "buggy" else (0.06, 0.02)), abs(fbm(F, 6, 3, 41) - 0.5)) * step(0.45, 0.6, big)
        c = coat * (0.75 + 0.45 * mid)[:, None] * (0.72 + 0.28 * step(1, 0.75, pleat))[:, None]
        return finish(over(c, rgb("9a8560"), crack * 0.6), 0.55 + 0.2 * mid, 0 * one, (-0.8 * pleat ** 4 - 0.2 * crack) / size, 0.6)
    if name == "rocket":
        c = over(flat("77746e"), rgb("4b4a5c"), step(196, 217, y) * 0.6) * (0.8 + 0.4 * mid)[:, None]
        c = over(c, rgb("8a6236"), line(y - 205, 6) * 0.45)
        seam = np.maximum(line(y - 183, 0.9), line(y - 192, 0.9))
        return finish(*rusted(c * (1 - 0.7 * seam)[:, None], 0.42 * one, 0.75 * one, 0.25 * (big - 0.5) - 0.5 * seam, wear - 0.03), 0.6)
    if name == "grille":
        f = x / Y([45, 52, 60, 68, 80, 100, 120, 131, 139], [22, 27, 30, 31, 30.2, 28.2, 26.2, 25, 24.6], z)
        a = np.maximum(step(-0.1, 0.35, np.cos(f * math.pi * 12)) * (abs(f) < 0.93), step(0.92, 0.95, abs(f)))
        c = over(flat("0e0d0c"), rgb("aaa69a") * (0.75 + 0.4 * mid)[:, None], a)
        return finish(*rusted(c, 0.8 - 0.45 * a, 0.85 * a, 0.3 * a, wear - 0.02), 0.5)
    if name in ("lamp", "amber"):
        ribs = 0.5 + 0.5 * np.cos((z + x) * 3.2) * np.cos((z - x) * 3.2)
        return finish(rgb("8c1510" if name == "lamp" else "b0651a") * (0.7 + 0.6 * ribs)[:, None], 0.18 * one, 0 * one, 0.12 * ribs, 0.4)
    if name == "glass":
        ribs = 0.5 + 0.5 * np.cos(x * 3)
        return finish(rgb("c9c6ae") * (0.78 + 0.25 * ribs)[:, None], 0.12 * one, 0.1 * one, 0.1 * ribs, 0.5)
    if name == "dial":
        return finish(over(flat("c8bd98"), rgb("1a1613"), step(0.5, 0.6, mid) * 0.5), 0.3 * one, 0 * one, 0 * one)
    if name == "mirror":
        return finish(flat("8d9294") * (0.8 + 0.3 * mid)[:, None], 0.10 + 0.3 * step(0.5, 0.7, mid), 0.95 * one, 0 * one, 0.5)
    if name == "wood":
        grain = fbm(F * (1, 0.08, 1), 1.6, 3, 51)
        crack = step(0.62, 0.70, grain)
        c = over(flat("6b5a42"), rgb("9a8767"), step(0.3, 0.7, grain)) * (0.7 + 0.5 * mid)[:, None]
        return finish(over(c, rgb("241c14"), crack * 0.7), 0.88 * one, 0 * one, -0.5 * crack, 0.8)
    if name == "plate":
        side = np.sign(y)
        u, v = (x - np.where(side < 0, 12, -26)) / 15, (z - np.where(side < 0, 33, 41)) / 6.5
        if V["key"] == "buggy":
            u, v = x / 11, (z - 40) / 4.5
        marks = (np.sin(u * 17) * np.sin(u * 7 + 1) > 0.05) * (abs(v) < 0.55) * (abs(u) < 0.82) + (np.maximum(abs(u), abs(v)) > 0.92)
        return finish(*rusted(over(flat("b9ab7c"), rgb("2c3a50"), np.clip(marks, 0, 1) * 0.85), 0.5 * one, 0 * one, 0.2 * np.clip(marks, 0, 1), wear + 0.01))
    if name == "soot":
        return rgb("0b0a0a") * (0.7 + 0.8 * mid)[:, None], 0.95 * one, 0 * one, 0 * one
    if name == "rubber":
        return finish(rgb("1b1a18") * (0.8 + 0.5 * mid)[:, None], 0.88 * one, 0 * one, 0.1 * fine, 0.8)
    if name == "tyre":
        k = 40 / V["tyre"]
        r, w = np.hypot(y, z) * k, abs(x) * k
        band = (step(26, 26.5, r) - step(32.5, 33, r)) * V["white"] * step(9, 11, w)
        c = over(rgb("1d1b19") * (0.8 + 0.5 * mid)[:, None], rgb("b5ac98") * (0.8 + 0.3 * mid)[:, None], band * 0.9)
        cut = np.zeros(n)
        if V["tread"]:
            a = np.arctan2(y, z) * 36 / math.tau + 0.35 * np.sign(x) * step(0, 6, w)
            cut = np.maximum(line(a % 1 - 0.5, 0.16), line(w - 4.2, 1.0)) * (r > 36.5) * (w < 11.5)
        rim = line(r - 34.5, 0.7) + line(r - 24, 0.7)
        return finish(c * (1 - 0.65 * cut)[:, None], 0.88 * one, 0 * one, (-1.3 * cut + 0.35 * rim * (w > 9)) / k)
    #            colour, roughness, metal, more rust, dust
    look = {"chrome": ("b9b6ac", 0.24, 0.9, -0.03, 0.5), "steel": ("6f6c66", 0.42, 0.75, 0.0, 0.6), "engine": ("4b4946", 0.5, 0.6, 0.01, 0.8),
            "copper": ("8a5a38", 0.38, 0.8, -0.03, 0.6), "scrap": ("7a766d", 0.55, 0.6, 0.045, 0.8), "can": ("5d6135", 0.6, 0.0, 0.0, 0.8),
            "metal": ("302c28", 0.75, 0.3, 0.05, 1.0), "under": ("2a2622", 0.85, 0.1, 0.07, 1.0)}[name]
    return bare(*look)
