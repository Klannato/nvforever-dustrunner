"""Writes a copy of the Dustrunner that drives another model."""

from __future__ import annotations

import json
import os
import re
import shutil

import glb

NOTICE = "Holds artwork converted from the game. For your own use: do not share or upload it."
OWN = "Written by the Dustrunner's vehicle-tools."
TEMPLATE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))  # the Dustrunner itself


class ConvertError(RuntimeError):
    pass


def write_mod(folder: str, name: str, parts: dict, materials: list | None, source: str, track: float = 0.0, settings: dict | None = None) -> str:
    """A copy of the Dustrunner that drives this model instead, with its own defaults for some
    settings. Returns the model's path. Without materials the caller paints it (layers.finish)."""
    mod_id = re.sub(r"[^a-z0-9]+", "-", os.path.basename(os.path.abspath(folder)).lower()).strip("-")
    if not mod_id or not mod_id[0].isalpha() or mod_id == "dustrunner":
        raise ConvertError(f"the folder's name becomes the mod's id: {mod_id or folder!r} will not do, pick another")
    prefix = "".join(w.capitalize() for w in mod_id.split("-")) + "_"
    toml_path = os.path.join(folder, "codemod.toml")
    if os.path.exists(toml_path):
        with open(toml_path, encoding="utf-8") as fh:
            text = fh.read()
            if NOTICE not in text and OWN not in text:
                raise ConvertError(f"{folder} holds a mod that this tool did not make")
    elif os.path.isdir(folder) and os.listdir(folder):
        raise ConvertError(f"{folder} is not empty")
    os.makedirs(os.path.join(folder, "assets", "audio"), exist_ok=True)
    for file in ("physics.luau", "driver.luau", "weapons.luau", "gunner.luau", "together.luau", "main.luau", "config.toml", "assets/audio/engine.wav", "assets/audio/boost.wav"):
        shutil.copyfile(os.path.join(TEMPLATE, file), os.path.join(folder, file))
    shutil.copytree(os.path.join(TEMPLATE, "assets", "mounts"), os.path.join(folder, "assets", "mounts"), dirs_exist_ok=True)
    config = os.path.join(folder, "config.toml")
    with open(config, encoding="utf-8") as fh:
        text = fh.read()
    for key, value in (settings or {}).items():
        text, n = re.subn(rf"(?m)^(\[{key}\]\ntype = .*\ndefault = ).*$", lambda m: m[1] + json.dumps(value), text)
        if n != 1:
            raise ConvertError(f"{TEMPLATE}/config.toml has no setting {key!r}")
    with open(config, "w", encoding="utf-8", newline="\n") as fh:
        fh.write(text)
    with open(os.path.join(TEMPLATE, "codemod.toml"), encoding="utf-8") as fh:
        toml = fh.read()
    for key, value in {
        "id": mod_id,
        "name": name,
        "license": "LicenseRef-personal-use",
        "description": f"{NOTICE if materials is not None else OWN} Made from {source}.",
        "function-prefix": prefix,
    }.items():
        toml, n = re.subn(rf"(?m)^{key} = .*$", lambda _: f"{key} = {json.dumps(value)}", toml)
        if n != 1:
            raise ConvertError(f"{TEMPLATE}/codemod.toml has no single {key!r} line")
    if materials is not None:
        toml = toml.replace('"colours.luau", ', "")  # that lists the looks of a painted model
    with open(toml_path, "w", encoding="utf-8", newline="\n") as fh:
        fh.write(toml)
    asset = "assets/car.glb" if materials is not None else "assets/rust_none_worn.gltf"
    model = os.path.join(folder, asset)
    if materials is not None:
        glb.write(model, parts, materials)
    glb.write_measurements(os.path.join(folder, "car.luau"), mod_id, prefix, name, asset, parts, None, track=track)
    return model
