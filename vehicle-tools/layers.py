"""Colour, pattern and wear as separate layers, each in the very same place on the vehicle.

    coat     flat white in the picture; its colour is a few digits in the model's text
    pattern  stripes, flames...: a small cut-out picture, a hair above the coat
    wear     dirt, chips, rust and unevenness, shared by all: seen = below * (1 - a) + own

so a new colour costs a few kilobytes and a new pattern about a hundred. Needs numpy and Pillow.
"""

import copy
import json
import multiprocessing
import os
import struct
import tempfile

import numpy as np
from PIL import Image

import glb
import looks
from paint import FINE, SLOT, rgb

G = 2.2
TOP = 1.1 ** G  # the coat is this much too bright, as wear can only darken it
UP = {"pattern": 0.05, "wear": 0.10}  # game units above the coat
lin = lambda a: np.where(a <= 0.04045, a / 12.92, ((np.maximum(a, 0) + 0.055) / 1.055) ** 2.4)  # noqa: E731
srgb = lambda a: np.where(a <= 0.0031308, a * 12.92, 1.055 * np.maximum(a, 1e-9) ** (1 / 2.4) - 0.055)  # noqa: E731
# What there is to choose. Saves keep the places in these lists: add at the end only.
WEARS = {"worn": ("Road-worn", 0.0), "rusty": ("Rusted out", 0.045)}
PATTERNS = {"none": "Plain", "stripes": "Racing stripes", "flames": "Hot-rod flames", "faction": "Faction marks", "raider": "Raider scrap"}
#          name, then the body, the wheels, the seats
COLOURS = {
    "rust": ("Rust", "96481f", "4a4640", "4a3020"), "olive": ("Olive Drab", "4c5136", "4c5136", "4d4630"),
    "blue": ("Atomic Blue", "2f5f78", "2f5f78", "5a231c"), "black": ("Highwayman Black", "17181b", "8a1c14", "6a1a14"),
    "red": ("Nuka Red", "7a1a16", "7a1a16", "8c7a5c"), "cream": ("Desert Cream", "b9ab88", "6a1f18", "5a231c"),
    "teal": ("Diner Teal", "3d7a72", "3d7a72", "8c7a5c"), "grey": ("Primer Grey", "5b5a55", "2a2826", "3a2a22"),
    "mustard": ("Mustard", "a8842c", "3a3630", "4a3020"), "white": ("Bone White", "d6d2c4", "6a1f18", "5a231c"),
    "orange": ("Sunset Orange", "cf5c10", "3a3630", "4a3020"), "pink": ("Bubblegum Pink", "c4707f", "b9ab88", "6a1f18"),
    "purple": ("Grape Mentats", "54306e", "54306e", "3a2a22"), "forest": ("Ranger Green", "1c4a2c", "b9ab88", "4a3020"),
    "navy": ("Midnight Navy", "18264c", "5b5a55", "5a231c"), "glow": ("Glowing Green", "7fa62c", "2a2826", "4d4630"),
}
tint = lambda h: np.clip(lin(rgb(h)) * TOP, 0, 1)  # noqa: E731
SKINS = []


def shades(skin, coat, wear, only=None):
    n = len(skin["P"])
    col, rough, metal, high = np.zeros((n, 3)), np.full(n, 0.8), np.zeros(n), np.zeros(n)
    for k, name in enumerate(FINE):
        m = skin["kinds"] == k
        if m.any() and (only is None or name in only):
            col[m], rough[m], metal[m], high[m] = looks.colour(name, coat, wear, *(skin[q][m] for q in ("P", "N", "AO", "B", "tags")), skin["title"] == "skin")
    return lin(np.clip(col, 0, 1)), rough, metal, high


def save(a, path, to=None):
    im = Image.fromarray((np.clip(a, 0, 1) * 255 + 0.5).astype(np.uint8))
    (im.resize((to, to), Image.BOX) if to else im).save(path, "PNG", compress_level=6)


def cut_out(skin, pattern):
    """A pattern's own colour and whether it covers a spot."""
    m = skin["kinds"] == list(FINE).index("paint")
    P, N, tags = (skin[k][m] for k in ("P", "N", "tags"))
    c, a = looks.PATTERNS[pattern](P, N, tags)
    return m, c, a


def work(a):
    kind, i, key, folder = a
    skin = SKINS[i]
    size, where, t = skin["size"], skin["where"], skin["title"]
    if kind == "pattern":
        m, c, a = cut_out(skin, key)
        img = np.zeros((size * size, 4))
        img[where[m], :3], img[where[m], 3] = np.clip(srgb(lin(c) * TOP), 0, 1) * (a > 0.4)[:, None], np.where(a > 0.4, np.maximum(a, 0.41), 0)
        img = img.reshape(size, size, 4)
        for _ in range(6):  # carry the colour past its edge, so that distance does not darken it
            has = img[..., :3].max(2) > 0
            near = [np.roll(img[..., :3], s, k) for s, k in ((1, 0), (-1, 0), (1, 1), (-1, 1))]
            count = sum((n.max(2) > 0).astype(float) for n in near)
            fill = ~has & (count > 0)
            img[fill, :3] = (sum(near)[fill] / count[fill][:, None])
        save(img, f"{folder}/{t}_{key}.png")
        return
    wear = WEARS[key][1]
    coated = np.isin(skin["kinds"], [list(FINE).index(k) for k in SLOT])
    dark = shades(skin, "000000", wear)
    orm = np.ones((size * size, 3))
    orm[where] = np.clip(np.stack([skin["AO"], *dark[1:3]], 1), 0.03, 1)
    H, D = np.zeros(size * size), np.ones(size * size)
    H[where], D[where] = dark[3], skin["per"]
    H, D = H.reshape(size, size), D.reshape(size, size)
    dx, dy = (np.roll(H, -1, 1) - np.roll(H, 1, 1)) / 2 * D, (np.roll(H, -1, 0) - np.roll(H, 1, 0)) / 2 * D
    n = np.stack([-dx, dy, np.ones_like(dx)], 2)
    save(n / np.linalg.norm(n, axis=2, keepdims=True) * 0.5 + 0.5, f"{folder}/{t}_{key}_n.png", size // 2)
    save(orm.reshape(size, size, 3), f"{folder}/{t}_{key}_orm.png", size // 2)
    mid, ref = shades(skin, "666666", wear, SLOT)[0], lin(np.array(0.4))
    keep = np.clip((mid - dark[0]).mean(1) / ref / TOP, 0, 1)
    own = np.clip(mid - ref * (keep * TOP)[:, None], 0, None)
    a = np.where(coated, np.maximum(1 - keep, own.max(1)), 0)
    img = np.zeros((size * size, 4))
    img[where, :3], img[where, 3] = srgb(own / np.maximum(a, 1e-3)[:, None]) * coated[:, None], a
    save(img.reshape(size, size, 4), f"{folder}/{t}_{key}_wear.png")
    img = np.full((size * size, 3), 0.15)
    img[where] = np.where(coated[:, None], 1.0, srgb(dark[0]))
    save(img.reshape(size, size, 3), f"{folder}/{t}_{key}.png")


def export(model, folder, skins):
    """Takes a finished .glb whose materials are named after its skins and SLOT, and writes to `folder` one
    .gltf for each look, with what they share in paint/. Returns the text of colours.luau."""
    SKINS[:] = skins
    paint = os.path.join(folder, "paint")
    os.makedirs(paint, exist_ok=True)
    jobs = [("set", i, k, paint) for k in WEARS for i in range(len(skins))] + [("pattern", 0, p, paint) for p in looks.PATTERNS]
    with multiprocessing.get_context("fork").Pool(min(5, os.cpu_count() or 1)) as pool:
        pool.map(work, jobs, 1)
    with open(model, "rb") as fh:
        data = fh.read()
    n = struct.unpack_from("<I", data, 12)[0]
    doc, blob = json.loads(data[20:20 + n]), bytearray(data[28 + n:])
    names = [m["name"] for m in doc["materials"]]

    def floats(i):
        v = doc["bufferViews"][doc["accessors"][i]["bufferView"]]
        return np.frombuffer(bytes(blob[v["byteOffset"]:v["byteOffset"] + v["byteLength"]]), "<f4").reshape(-1, 3)
    lifted = {}
    for mesh in doc["meshes"]:
        for q in mesh["primitives"]:
            if names[q["material"]] in SLOT.values():
                for layer, up in UP.items():
                    pos = (floats(q["attributes"]["POSITION"]) + floats(q["attributes"]["NORMAL"]) * up).astype("<f4")
                    blob.extend(b"\0" * (-len(blob) % 4))
                    doc["bufferViews"].append({"buffer": 0, "byteOffset": len(blob), "byteLength": pos.nbytes, "target": 34962})
                    blob.extend(pos.tobytes())
                    doc["accessors"].append({"bufferView": len(doc["bufferViews"]) - 1, "componentType": 5126, "count": len(pos), "type": "VEC3",
                                             "min": pos.min(0).tolist(), "max": pos.max(0).tolist()})
                    lifted[q["attributes"]["POSITION"], layer] = len(doc["accessors"]) - 1
    with open(os.path.join(paint, "shape.bin"), "wb") as fh:
        fh.write(blob)
    doc["buffers"] = [{"uri": "paint/shape.bin", "byteLength": len(blob)}]
    doc["samplers"] = [{"wrapS": 10497, "wrapT": 10497}]

    def look(colour, pattern, wear):
        d = copy.deepcopy(doc)
        d["images"], d["textures"], d["materials"] = [], [], []

        def tex(uri):
            for i, im in enumerate(d["images"]):
                if im["uri"] == uri:
                    return {"index": i}
            d["images"].append({"uri": uri})
            d["textures"].append({"source": len(d["images"]) - 1, "sampler": 0})
            return {"index": len(d["images"]) - 1}

        def material(name, skin, picture, dye=None, **more):
            c = tint(dye).round(5).tolist() if dye else [1, 1, 1]
            d["materials"].append({"name": name, "doubleSided": True, "normalTexture": tex(f"paint/{skin}_{wear}_n.png"),
                "pbrMetallicRoughness": {"baseColorFactor": [*c, 1], "baseColorTexture": tex(picture), "metallicFactor": 1, "roughnessFactor": 1,
                                         "metallicRoughnessTexture": tex(f"paint/{skin}_{wear}_orm.png")}, **more})
            return len(d["materials"]) - 1
        dyes = dict(zip(("coat", "disc", "seat"), COLOURS[colour][1:]))
        titles = [skin["title"] for skin in skins]
        home = {name: next(t for t in titles if name in skins[titles.index(t)]["names"]) for name in names if name in dyes or name in titles}
        to = {name: material(name, t, f"paint/{t}_{wear}.png", dyes.get(name)) for name, t in home.items()}
        over = {}
        for name in dyes:
            if name in home:
                t = home[name]
                if f"wear of {t}" not in to:
                    to[f"wear of {t}"] = material(f"{t}_wear", t, f"paint/{t}_{wear}_wear.png", alphaMode="BLEND")
                over[name] = [("wear", to[f"wear of {t}"])]
        if pattern != "none":
            over["coat"].insert(0, ("pattern", material("pattern", home["coat"], f"paint/{home['coat']}_{pattern}.png", alphaMode="MASK", alphaCutoff=0.5)))
        for m in doc["materials"]:
            if m["name"] not in to:
                d["materials"].append(m)
                to[m["name"]] = len(d["materials"]) - 1
        for mesh in d["meshes"]:
            for q in list(mesh["primitives"]):
                name = names[q["material"]]
                q["material"] = to[name]
                for layer, m in over.get(name, ()):
                    mesh["primitives"].append({**q, "material": m, "attributes": {**q["attributes"], "POSITION": lifted[q["attributes"]["POSITION"], layer]}})
        return d
    for c in COLOURS:
        for p in PATTERNS:
            for w in WEARS:
                with open(os.path.join(folder, f"{c}_{p}_{w}.gltf"), "w") as fh:
                    json.dump(look(c, p, w), fh, separators=(",", ":"))
    text = "-- Written by vehicle-tools/layers.py. A look is one of each; its model is assets/<colour>_<pattern>_<wear>.gltf.\n"
    text += "-- The first of each is what a new vehicle has. Saves keep the places in these lists.\nPAINT = {\n"
    for title, items in (("colours", COLOURS), ("patterns", PATTERNS), ("wears", WEARS)):
        text += f"    {title} = {{\n"
        for key, value in items.items():
            text += f'        {{ key = "{key}", name = "{value if isinstance(value, str) else value[0]}" }},\n'
        text += "    },\n"
    return text + "}\n"


def plain(skins):
    """The materials the parts wear until `export` replaces them."""
    return [glb.Material(n, double_sided=True) for skin in skins for n in sorted(skin["names"])]


def finish(mod, parts, materials, skins) -> int:
    """Writes the looks into a mod's assets/ and its colours.luau, checks one, and says what came out."""
    folder = os.path.join(mod, "assets")
    for name in os.listdir(folder):  # looks that are no longer made
        if name.endswith((".gltf", ".glb")):
            os.remove(os.path.join(folder, name))
    with tempfile.TemporaryDirectory() as tmp:
        model = os.path.join(tmp, "car.glb")
        glb.write(model, parts, materials)
        text = export(model, folder, skins)
    with open(os.path.join(mod, "colours.luau"), "w", encoding="utf-8", newline="\n") as fh:
        fh.write(text)
    errors, facts = glb.check(os.path.join(folder, "rust_flames_worn.gltf"))
    print("\n".join(facts + [f"FAIL {e}" for e in errors]))
    size = sum(os.path.getsize(os.path.join(at, f)) for at, _, files in os.walk(folder) for f in files)
    print("triangles", sum(len(m.indices) // 3 for p in parts.values() for m in p.meshes.values()), f"  {size / 1e6:.0f} MB")
    return 1 if errors else 0
