# Dustrunner — a drivable car for NVForever

> **This repository is no longer updated.** The Dustrunner is continued as part of
> [Rob-Co Catch-A-Ride](https://github.com/Klannato/RobCo-Catch-A-Ride), which is private for now. The version
> here still works on its own.

This is a car you can drive, as a NVForever code mod: no ESP, no
xNVSE, no game assets. It replaces the upstream `wasteland-buggy` example, which
cannot be driven on NVForever 0.10.1 ([why](https://github.com/Klannato/nvforever-testsuite/blob/main/docs/engine-bugs.md)). `vehicle-tools`
builds its model, checks models you make, and turns the game's own cars into
mods for your own use.

Tested on NVForever 0.10.1 with the base game and its DLC, on Windows. The mod
finds its place from where you stand, so nothing in it is tied to the Mojave; it
has not been tried on a TTW stack yet.

## Install

1. Copy this folder into the `codemods` folder of your NVForever home and call it
   `dustrunner`, for example `<profile>/NVForever/codemods/dustrunner`.
2. Start the game, open **Settings → Code Mods**, switch **Dustrunner** on and
   accept its permissions. Switch **Wasteland Buggy** off: it uses the same keys.
3. Restart the game.

To write `codemods.ini` by hand instead, the permissions must be exactly these,
in this order:

```ini
[CodeMods]
dustrunner=1

[CodeModPermissions]
dustrunner=audio.play, config, events, game.read, game.write, input.bind, interop.export, save, script.functions, ui, ui.overlay, vehicles.control, vfx.draw
```

## Driving

| Key | Controller | Does |
|---|---|---|
| B | D-pad down | parks the car on clear, level ground near you, whichever way you look |
| E | Y | gets in (standing beside it) and out |
| W | RT | drives |
| S | LT | brakes, then reverses |
| A D | left stick | steers |
| Space | A | handbrake |
| Shift | left stick click | boost: hold the key, or click once. 3 seconds of it, full again after 8 |
| L | D-pad left | headlights |
| G | X | trunk (T is the game's Wait key) |

The mouse or the right stick looks around; the camera swings back behind the car by itself. A car
left on its side or roof is lifted and set on its wheels again. The car and its
trunk are kept in your saves.

**Settings → Code Mods → Dustrunner** has the top speed, engine power, grip,
camera distance, km/h, the trunk limit, every key and every controller button.

### On a controller

- **Settings → Input Device must be Controller**, or Automatic Input Switching on. The
  engine hands a mod either the keys or the controller, never both, so with Controller
  chosen the car's keys do nothing. The game's *Keyboard and Mouse With a Controller* tweak
  makes both work.
- Button names need `Pad` in front: `PadY`, `PadRT`, `PadDpadLeft`, `PadL3`. A plain `Y` is
  the Y *key*. The names are listed in the settings; `none` leaves one out.
- RT and LT are on or off: 0.10.1 does not tell a Luau mod how far a trigger is pressed. For
  a gentle start, push the left stick well forward instead.
- While you sit in the car, or its prompt is on screen, those buttons do not also do what
  the game uses them for. D-pad down on foot does: whatever is on that hotkey is used too.

### On the screen

The mod draws its prompts and speed itself, in the only font a code mod has. A companion HUD mod can draw
them in the game's font instead: the two talk through the unused game global `PortableTurretDamage`, as
described above `SIGNAL` in `main.luau`. While the crosshair is on something to use or loot, that mod says so
and the car leaves its buttons alone. With any button changed from its default, the car draws the text itself.

### Paint and vehicle stations

The car comes in sixteen colours, plain or with racing stripes, flames, an army star or a raider's patchwork, road-worn or
rusted out. Called with its key it is rust, or whatever look it already has. The others are for vehicle station mods: another
code mod can have the car built on a spot in a look through `mod_interop`; the calls are described in `main.luau`
under "vehicle stations". With such a mod installed the call key stops working, unless *call_anywhere* is on.
`Dust_Paint <look>` in the console repaints the car standing there, for testing.

Colour, pattern and dirt are three layers in the same place (`vehicle-tools/layers.py`). All 160 looks share the shape and the
pictures in `assets/paint`; each has a small `.gltf` that says which of them to use and how to dye them.

### Weapons

The Dustrunner has room for a weapon on its hood or fenders and a turret on its roof cage, but the gun models are not part of this
repository, so without them nothing is shown there. The code is here for every vehicle (`weapons.luau`): LB (left mouse) fires the front
weapon, RB (right mouse) the turret, which follows the camera; with only one fitted, either does. A vehicle takes the
weapons it has `mounts` for in `car.luau`. Machine guns, launchers and small turrets fire
the game's own ammo from the shared trunk; only energy weapons need none, and they overheat instead. What the guns sit on is
made by `vehicle-tools/build_mounts.py`. A vehicle that carries guns brings their models itself, in `assets/mounts`.

A vehicle with a `bed` in `car.luau` has room for a gunner (`gunner.luau`): the nearest companion who can hold a gun gets on with you and
fires the turret at enemies. With a `gunner_seat` and `gunner_grips` instead, as in the Dustrunner, they sit beside you. `bay` is
room that is kept free behind the cage; nothing uses it yet.

### Lit lamps

A model may have a part named `shine`, and on two wheels, where that one turns with the fork, a `shine_tail`: glowing glass a hair in front of the lamps' own,
drawn at a hundredth of its size until the lights are on. The engine (0.10.2) ignores glow pictures, so a lamp cannot light up by itself.

### Playing together

In co-op everyone has their own vehicle and sees the others': the paint, wheels, guns, driver and gunner, shots and headlights
(`together.luau`). All players need exactly the same version: with different files the game passes nothing on, and
nobody sees the others' vehicles. What it cannot do:

- Nobody can get into, bump into or open the trunk of someone else's.
- The host's game decides who is hurt, so it fires a guest's shots. Kills count as the host's; the experience is shared by the game.
- A guest's gunner is not seen by the others. With three or more players, neither is a guest at the wheel.
- In co-op your own body is kept below the ground while you drive as the host, or it would stand through the roof in the others' games.

### Good to know

- **Get out before you fast-travel.** The engine keeps the driver in the seat, so
  a trip that starts there ends with you and the car back where it last stood.
- **All vehicles share one trunk**, so nothing is lost when a car is replaced or swapped for another. It is a
  box in your own save (an unused one of the game's), so weapons keep their condition and mods.
- **The trunk has no weight limit.** `trunk_limit` in the settings sets one for Hardcore mode: with more
  pounds than that inside, the vehicle only crawls and cannot boost. This needs the HUD mod, which does the weighing.
- A car from a save made before version 1.6.0 opens its old trunk once more, with a message, to be emptied.
- **You see yourself at the wheel**, in what you are wearing. The engine hides the player's own body in a
  vehicle, so the one you see is a copy that exists only while you drive (`driver.luau`). It holds no weapon.
- People are not solid to it. You drive through them, unharmed.
- The keys do nothing while another window is in front of the game.
- **Leave the game's Physics rate at 60**, its default. The mod counts the engine's steps to
  keep its hidden body near the car.

## Your own model

The mod takes its measurements from `car.luau`, which the tools write, so there
is nothing to tune by hand when the model changes.

### One of the game's cars

```bash
python3 vehicle-tools/from_nif.py "meshes/vehicles/car10.nif" --mod my-mods/old-sedan --name "Old sedan"
```

This finds the model and its textures in the game's archives, fits new wheels
where the old hubs were, and writes a complete mod with its own id. It is the
one tool here that needs
[nvforever-testsuite](https://github.com/Klannato/nvforever-testsuite): put this
folder at `mods/dustrunner` in it, or its folder in `PYTHONPATH`. It finds
`fnvtool` and the game's files through `nvts.json`, or `--engine-dir` and
`--data-dir`. Copy the folder into
`codemods` like any other mod.

| Option | For |
|---|---|
| `--list` | the model's loose pieces with their numbers, and stop |
| `--front -y` | a car that drives backwards (`meshes/vehicles/nv_chp-patrol-car.nif` needs it) |
| `--axles 80 -75`, `--track`, `--radius`, `--lift` | wheels in the wrong place or size |
| `--wheel fl=12 --wheel fr=13 --wheel rl=14 --wheel rr=15` | a model with four good wheels of its own |
| `--drop 7 9` | leaving pieces out |
| `--texture-size 512` | a smaller file |

`car10.nif`, `nv_chp-patrol-car.nif` and `nv_golfcart_01.nif` were converted and
driven in the game. **What it writes holds Bethesda's artwork: keep it to
yourself.** `my-mods/` is ignored by git for that reason.

### A model from Blender

Export a `.glb` (+Y up, images embedded, no compression) in which one node named
`car` sits at the origin and directly holds:

- `chassis`: everything that does not move;
- `wheel_fl`, `wheel_fr`, `wheel_rl`, `wheel_rr`: each with its origin at the
  hub, and with its rotation and scale applied;
- `steering_wheel`: optional, origin at its middle.

70 units are a metre, the ground is at height 0, and the car faces -Z in the
file. Then:

```bash
python3 vehicle-tools/glb.py my-car.glb   # says what would stop it loading or driving
```

It checks names, pivots and the engine's limits (16 MB, 200,000 vertices, 256
parts, 32 textures of 2048). Copy this folder, give it its own `id`,
`name` and `function-prefix` in `codemod.toml`, and put the same id and prefix
and the hub positions that `glb.py` printed into `car.luau`.
Take `"colours.luau"` out of `scripts` in `codemod.toml`: it lists the Dustrunner's own looks.
For the driver, `seat` in `car.luau` is where the hips go and `steering` is the wheel's middle and radius.
`exhausts` are the places the boost's flames come out of; `add_flames` in `vehicle-tools/glb.py` puts them in a model.

### A motorcycle

With `two_wheels = true` in `car.luau` the same code rides on two wheels. The model then has `wheel_f` and `wheel_r`
in its middle, `steering_wheel` is everything that turns with the handlebars (its origin on the axis they turn about),
and `stand` is the side stand. `grips` and `pegs` are where the rider's hands and feet go, left first. The physics
stands on two close pairs of wheels and is kept upright; the lean into a bend is worked out for the picture
(`Physics.lean`). `wheels` names each of the two parts twice, left and right of the middle.

The Dustrunner is a buggy for two. Its shapes were made with a script that is not in this repository, and painted by `vehicle-tools`; nothing in it
is the game's, and it is under this repository's licence. `python3 vehicle-tools/build_dustrunner.py` makes the engine and boost
sounds; with `--first-model` it also puts back the one-seater of earlier versions, over the model that is there (needs numpy and
Pillow).

## Handling

`physics.luau` works out springs, tyres, engine, boost and knocks itself, 120 times a
second, and keeps the car's place and speed itself too. The engine puts an unseen solid box
around every vehicle that a fast car runs into on a slow frame, so the engine's own body is
only a small weight that is pulled along after the car, and the model is drawn where the car
really is. Change numbers there, then:

```bash
python3 vehicle-tools/simulate.py                    # driving tests in a few seconds, no game
python3 -m nvts run --layer vehicle                  # seven tests in the game
```

`simulate.py` needs [`luau`](https://github.com/luau-lang/luau/releases) on the
path or in the `LUAU` variable. Its limits fit the Dustrunner; a car of another
shape may miss one or two and still drive well.

## Testing a car

These console functions exist for tests (a converted car has its own prefix):

| Function | Does |
|---|---|
| `Dust_Spawn` | the same as B |
| `Dust_Enter`, `Dust_Exit` | get in from any distance, get out |
| `Dust_Drive <throttle> <steer> <seconds> [handbrake]` | drives by itself |
| `Dust_Boost <seconds>` | boosts for as long, while something else drives |
| `Dust_Lights`, `Dust_Trunk` | the same as L and G |
| `Dust_Status` | logs what the car did since the last call |
| `Dust_Look <degrees> <tilt> <distance>` | holds the camera there, for pictures; without numbers it lets go |
| `Dust_Spawn 1` | also works indoors, for a test room. The engine stops drawing cars indoors after any change of cell |

```
codemod[dustrunner]: dustrunner: status loose seated=1 lag=0 boost=100% travelled=57m speed=37kmh top=49kmh wheels=4 upright=1.00 clearance=2 highest=70 knocks=0 at=-62975,-76342,5407
```

`lag` is how far the engine's body is behind the car, `wheels` how many touch the ground, `highest` the greatest height above it in
game units. Check those numbers, not only a screenshot: the upstream buggy
passes `exit_ok`, `no_errors` and "the picture exists" while it climbs into the
sky. `cases/vehicles.json` shows how:

```json
"log_peak:travelled=(\\d+)m >= 50",
"log_peak:highest=(-?\\d+) <= 250"
```

`vehicle-keys` presses real keys, so leave the game window in front while it runs.

## Install

Copy this repo's folder (the one holding `codemod.toml`) into your NVForever home's `codemods` folder, then enable it in Settings → Code Mods. MIT licensed.
