-- The weapons of a vehicle: one in front, and a turret further back.
--
-- The guns and what they sit on are models in assets/mounts, drawn with the car frame by frame. A weapon put into the
-- world instead is a loose thing with a body of its own, and lags and shakes on a moving car. The mounts are made by
-- vehicle-tools/build_mounts.py; a vehicle that carries guns brings their models itself.
--
-- They fire through the game's FireWeapon, so a shot is the real one, with its tracer, missile, blast and
-- marks. It is fired from an invisible marker held in front of the barrel: from the gun itself it would hit the
-- gun. The engine then takes the marker for the attacker, so three things are done here instead:
--   only enemies are hurt (never you, your companions or people who mean no harm),
--   the last blow is given to the player, for the karma and the standing,
--   and the experience is paid by the game's own table.
Weapons = {}

local PLAYER, PLAYER_BASE, MARKER = 0x14, 0x7, 0x3B
local HUNT = 5500 -- how far a gunner shoots
local ACTORS = 200 -- GetFirstRef's code for people and creatures
local vec, dot, cross, unit, length = vector.create, vector.dot, vector.cross, vector.normalize, vector.magnitude
local clamp = math.clamp
local TRUNK = forms.resolve("FalloutNV.esm", 0x0FD6E6)

local function nv(id)
    return forms.resolve("FalloutNV.esm", id)
end

-- For each gun: `parts`, its models and what each does: "gun" turns and tilts, "yaw" only turns, "foot" stands still,
-- "spin" is a gun's barrels, which turn while it fires. `fires`, the game's weapon whose shots it fires. `muzzle`, how far in
-- front of the mount they begin. `speed` and `drop`, how they fly and fall, in units a second (squared); 7000 and
-- nothing if left out. `rate` is in shots a second. `scale` makes up for the player's skill, which the engine does not
-- count for these shots. Energy weapons overheat: `heat` is what a shot adds, of 1. All others use `ammo` from the trunk,
-- the first kind there is. `low` and `high`: how far a turret can tilt without touching what is under it, -0.3 and 1 if left out. `signal` is its number for the HUD mod, or `base` where its numbers begin and `most` how many it has.
local RIFLE = { nv(0x4240), nv(0x140A9F), nv(0x13E441), nv(0x13E440) } -- 5.56mm
Weapons.FRONT = {
    { key = "none", name = "No weapon" },
    {
        key = "guns", name = "Twin machine guns", fires = nv(0x906DF), mount = "pair", parts = { bracket = "foot", guns = "gun" }, signal = 1,
        rate = 14, scale = 1.6, muzzle = 58, sound = nv(0x36ADB), reach = 0.2, ammo = RIFLE, unit = "5.56mm rounds",
    },
    {
        key = "laser", name = "Gatling laser", fires = nv(0x432E), mount = "single", parts = { bracket = "foot", laser = "gun" }, signal = 3,
        rate = 18, heat = 0.019, scale = 1.8, muzzle = 54, loop = nv(0x9B8DD), reach = 0.2, beam = true,
    },
    {
        key = "turrets", name = "Small turrets", fires = nv(0x906DF), mount = "pair", parts = { turret_foot = "yaw", turret_head = "gun" }, signal = 2,
        rate = 10, scale = 1.6, muzzle = 46, sound = nv(0x36ADB), reach = math.rad(55), ammo = RIFLE, unit = "5.56mm rounds", most = 4999,
    },
    -- at a motorcycle's side
    {
        key = "bike_gun", name = "Light machine gun", fires = nv(0x906DF), mount = "side", parts = { bracket = "foot", guns = "gun" }, base = 25000, most = 4999,
        rate = 11, scale = 1.6, muzzle = 60, sound = nv(0x36ADB), reach = 0.2, ammo = RIFLE, unit = "5.56mm rounds",
    },
    {
        key = "bike_missiles", name = "Missile launcher", fires = nv(0x4340), mount = "side", parts = { bike_post = "foot", bike_missiles = "gun" }, base = 31000, most = 499,
        rate = 0.6, scale = 1, muzzle = 48, sound = nv(0x3C942), speed = 1550, kick = 3, reach = 0.2,
        ammo = { nv(0x29383), nv(0x13E44C), nv(0x13E44B) }, unit = "missiles",
    },
    {
        key = "bike_flamer", name = "Flamer", fires = nv(0x432D), mount = "side", parts = { bike_post = "foot", bike_tank = "foot", bike_flamer = "gun" }, base = 31500, most = 1200,
        rate = 8, scale = 2, muzzle = 47, loop = nv(0x50F8E), kick = 0.3, reach = 0.2, ammo = { nv(0x29371), nv(0x166F62) }, unit = "flamer fuel",
    },
}
Weapons.TURRET = {
    { key = "none", name = "No weapon" },
    {
        key = "minigun", name = "Minigun", fires = nv(0x433F), mount = "turret", signal = 1,
        parts = { pintle = "yaw", cradle = "gun", minigun = "gun", minigun_pack = "yaw", minigun_barrels = "spin" },
        rate = 20, scale = 2, muzzle = 70, high = 0.8, loop = nv(0x3BDF1), spin = 0.35,
        ammo = { nv(0x6B53D), nv(0x13E43F), nv(0x1613FF), nv(0x121150) }, unit = "5mm rounds",
    },
    {
        key = "grenades", name = "Grenade machinegun", fires = nv(0x90A6A), mount = "turret", signal = 2,
        parts = { pintle = "yaw", cradle = "gun", grenades = "gun", grenades_pack = "yaw" }, near = 500, most = 4999, high = 0.7,
        rate = 3, scale = 1, muzzle = 56, sound = nv(0x1236AA), speed = 2000, drop = 1030, kick = 3,
        ammo = { nv(0x96C40), nv(0x13E449) }, unit = "25mm grenades",
    },
    {
        key = "missiles", name = "Missile launcher", fires = nv(0x4340), mount = "turret", signal = 3,
        parts = { pintle = "yaw", cradle = "gun", missiles = "gun", missiles_pack = "yaw" }, near = 500, most = 999, high = 0.8,
        rate = 0.6, scale = 1, muzzle = 54, sound = nv(0x3C942), speed = 1550, kick = 4,
        ammo = { nv(0x29383), nv(0x13E44C), nv(0x13E44B) }, unit = "missiles",
    },
    -- on a roll cage or a roof, worked from inside
    {
        key = "cage_gun", name = "Machine gun turret", fires = nv(0x906DF), mount = "cage", parts = { cage_foot = "yaw", cage_gun = "gun" }, base = 25000, most = 4999, low = -0.2,
        rate = 12, scale = 1.6, muzzle = 52, sound = nv(0x36ADB), ammo = RIFLE, unit = "5.56mm rounds",
    },
    {
        key = "cage_long", name = "Long gun", fires = nv(0x8F21C), mount = "cage_long", parts = { cage_long_foot = "yaw", cage_long = "gun" }, base = 31000, most = 999,
        rate = 1.6, scale = 1.3, muzzle = 80, sound = nv(0x13307A), kick = 5, ammo = { nv(0x8ECFF), nv(0x13E445), nv(0x13E444), nv(0x140AA1) }, unit = ".50 MG rounds",
    },
    {
        key = "cage_laser", name = "Laser turret", fires = nv(0x7B239), mount = "cage_small", parts = { cage_laser_foot = "yaw", cage_laser = "gun" }, base = 32100, most = 120,
        rate = 12, heat = 0.022, scale = 3, muzzle = 23, sound = nv(0x4452C), beam = true, kick = 0.4,
    },
    {
        key = "cage_heavy", name = "Heavy laser turret", fires = nv(0x7B23A), mount = "cage", parts = { cage_heavy_foot = "yaw", cage_heavy = "gun" }, base = 32300, most = 120,
        rate = 15, heat = 0.024, scale = 4, muzzle = 39, sound = nv(0x4452C), beam = true, kick = 0.6,
    },
}

local fitted = { front = nil, turret = nil } -- the entries above, or nil
local things = {} -- what is drawn
local marker = nil
local theirs, served, served_at = nil, {}, 0 -- the marker for the shots of guests, how strong their guns are, and when the last came
local out = false -- whether the guns are standing in the world
local aim = { yaw = 0, pitch = 0, front_yaw = 0, front_pitch = 0 }
local state = {
    front = { heat = 0, wait = 0, side = 1, kick = 0 },
    turret = { heat = 0, wait = 0, side = 1, kick = 0, spin = 0, turned = 0 },
}
local clock, looked, picked = 0, 0, nil
local quarry = nil -- what the gunner shoots at, as `picked`
local hunted, burst = 0, 0
local dying, minds = {}, {}
local seen, walked = {}, 0 -- the enemies around, and when to look again
local waiting, sorted, batch = {}, {}, -1 -- who is still to be judged, the enemies among those who were, and when last
local AT_ONCE, MOST = 20, 400 -- judged in a frame, and looked at in all
local tally = { shots = 0, hits = 0, spared = 0, kills = 0, paid = 0 } -- since the last report

local function ask(name, on, args)
    local ok, answer = pcall(script.call, name, on, args)
    if not ok then
        log.warn("weapons: " .. name .. ": " .. tostring(answer))
        return nil
    end
    return answer
end

local function table_of(v)
    return { x = v.x, y = v.y, z = v.z }
end

local function place(form)
    local made = ask("PlaceAtMe", PLAYER, { { form = form }, 1 })
    return if type(made) == "table" then made.form else nil
end

local function move(ref, at)
    ask("SetPos", ref, { "X", at.x })
    ask("SetPos", ref, { "Y", at.y })
    ask("SetPos", ref, { "Z", at.z })
end

-- --- fitting ---------------------------------------------------------------------------------
local function entry(list, key)
    for _, item in list do
        if item.key == key and item.mount then
            return item
        end
    end
    return nil
end

--- What this vehicle can carry, as names: a station asks.
function Weapons.offers(part)
    local names = {}
    for _, item in if part == "front" then Weapons.FRONT else Weapons.TURRET do
        if not item.mount or (CAR.mounts and CAR.mounts[item.mount]) then
            table.insert(names, item.key)
        end
    end
    return if #names > 1 then table.concat(names, "|") else ""
end

local function save_refs()
    local list = {}
    if marker then
        table.insert(list, tostring(marker))
    end
    if theirs then
        table.insert(list, tostring(theirs))
    end
    storage.set("guns_out", table.concat(list, " "))
end

local function discard(ref)
    ask("Disable", ref)
    ask("MarkForDelete", ref)
end

--- Takes the guns out of the world; they stay fitted.
function Weapons.put_away()
    Weapons.hush()
    for _, thing in things do
        mod_scope.release_handle(thing.mesh)
    end
    if marker then
        discard(marker)
    end
    things, marker, out = {}, nil, false
    save_refs()
end

--- Any that a save made with the guns out has kept.
function Weapons.tidy()
    things, marker, theirs, out = {}, nil, nil, false
    dying, minds, picked, seen, walked, hunted = {}, {}, nil, {}, 0, 0
    waiting, sorted = {}, {}
    for _, part in state do
        part.heat, part.loop = 0, nil
    end
    for word in string.gmatch(storage.get("guns_out") or "", "%S+") do
        local ref = tonumber(word)
        if ref and ask("GetDisabled", ref) == 0 then
            discard(ref)
        end
    end
    storage.set("guns_out", "")
end

function Weapons.fit(front, turret)
    Weapons.put_away()
    fitted.front, fitted.turret = nil, nil
    if CAR.mounts then
        local f, t = entry(Weapons.FRONT, front), entry(Weapons.TURRET, turret)
        fitted.front = if f and CAR.mounts[f.mount] then f else nil
        fitted.turret = if t and CAR.mounts[t.mount] then t else nil
    end
    state.front.heat, state.turret.heat = 0, 0
    storage.set("weapons", (if fitted.front then fitted.front.key else "none") .. " " .. (if fitted.turret then fitted.turret.key else "none"))
end

function Weapons.load()
    Weapons.tidy()
    local front, turret = string.match(storage.get("weapons") or "", "^(%S+) (%S+)$")
    Weapons.fit(front, turret)
end

function Weapons.armed(): boolean
    return fitted.front ~= nil or fitted.turret ~= nil
end

--- Whether they still have to be put into the world: fitted, but away.
function Weapons.missing(): boolean
    return Weapons.armed() and not out
end

function Weapons.has(part): boolean
    return fitted[part] ~= nil
end

local function add_mesh(into, name, part, mount, role)
    local mesh, problem = vfx.spawn_mesh_instance({
        asset = "assets/mounts/" .. name .. ".glb", transform = { translation = { x = 0, y = 0, z = -30000 }, scale = 1 }, visible = false,
    })
    if mesh then
        table.insert(into, { mesh = mesh, part = part, mount = mount, role = role })
    else
        log.warn("weapons: no " .. name .. ": " .. tostring(problem and problem.message))
    end
end

local function build(into, items)
    for part, item in items do
        local at = CAR.mounts[item.mount]
        local under = CAR.carriers and CAR.carriers[item.mount]
        if under then -- what this vehicle has between itself and guns there, made in its own place
            add_mesh(into, under, part, vec(0, 0, 0), "foot")
        end
        for _, mount in if at.x then { at } else at do
            for model, role in item.parts do
                add_mesh(into, model, part, mount, role)
            end
        end
    end
end

local function bring_out()
    out = true
    marker = place(MARKER)
    build(things, fitted)
    save_refs()
end

-- --- where they point ------------------------------------------------------------------------
local function ammo_left(item): number
    local all = 0
    for _, form in item.ammo do
        all += inventory.count(TRUNK, form)
    end
    return all
end

--- Who may be hurt: whoever is fighting you, or would.
local function is_enemy(ref): boolean
    if ref == PLAYER then
        return false
    end
    local mind = minds[ref]
    if not mind or clock > mind.til then
        local angry = false
        if ask("GetPlayerTeammate", ref) ~= 1 and ask("GetIsID", ref, { { form = PLAYER_BASE } }) ~= 1 then
            local target = ask("GetCombatTarget", ref)
            local bold, reaction = ask("GetActorValue", ref, { "aggression" }) or 0, ask("GetFactionReaction", ref, { { form = PLAYER } }) or 0
            angry = (type(target) == "table" and target.form == PLAYER) or (ask("GetShouldAttack", ref, { { form = PLAYER } }) or 0) > 0
                or (bold >= 1 and reaction == 1) or (bold >= 2 and reaction == 0) or bold >= 3
        end
        mind = { angry = angry, til = clock + 1.5 }
        minds[ref] = mind
    end
    return mind.angry
end

--- The living enemies in the cells around. spatial.actors_in_radius leaves out everyone made in play, which is
--- most of whom you meet, so this walks the cells. The engine stops a mod for good that does too much in one frame, and
--- judging someone takes nine calls, so in a crowd that is spread over some frames.
local function enemies()
    if #waiting == 0 and clock >= walked then
        walked, sorted = clock + 0.4, {}
        local found = ask("GetFirstRef", nil, { ACTORS, 2, 0 })
        while type(found) == "table" and found.form and #waiting < MOST do
            if found.form ~= PLAYER then
                table.insert(waiting, found.form)
            end
            found = ask("GetNextRef")
        end
    end
    if #waiting > 0 and batch ~= clock then
        batch = clock
        for _ = 1, math.min(#waiting, AT_ONCE) do
            local ref = table.remove(waiting)
            if ask("GetDead", ref) ~= 1 and ask("GetDisabled", ref) == 0 and is_enemy(ref) then
                table.insert(sorted, ref)
            end
        end
        if #waiting == 0 then
            seen = sorted
        end
    end
    return seen
end

local function chest_of(ref)
    return vec(ask("GetPos", ref, { "X" }) or 0, ask("GetPos", ref, { "Y" }) or 0, (ask("GetPos", ref, { "Z" }) or 0) + 45)
end

--- Where the nearest living enemy is, for tests.
function Weapons.nearest(from)
    local best, found = math.huge, nil
    for _, ref in enemies() do
        local at = chest_of(ref)
        if length(at - from) < best and ask("GetDead", ref) ~= 1 then
            best, found = length(at - from), at
        end
    end
    return found
end

--- Puts `count` of a person or creature `far` ahead of a place, for tests.
function Weapons.foes(form, count, from, way)
    for i = 1, count do
        local ref = place(form)
        if ref then
            move(ref, from + way + cross(unit(way), vec(0, 0, 1)) * ((i - (count + 1) / 2) * 130) + vec(0, 0, 60))
        end
    end
end

--- What the guns did since the last time this was asked, for tests.
function Weapons.report(): string
    local parts = {}
    for _, part in { "front", "turret" } do
        local item, s = fitted[part], state[part]
        table.insert(parts, string.format("%s=%s heat=%.2f ammo=%d", part, if item then item.key else "none", s.heat, if item and item.ammo then ammo_left(item) else -1))
    end
    for _, name in { "shots", "hits", "spared", "kills", "paid" } do
        table.insert(parts, name .. "=" .. tally[name])
        tally[name] = 0
    end
    return table.concat(parts, " ")
end

--- The point the crosshair is on. An enemy near its line counts as on it, or the shots, which start beside
--- the camera and not in it, would pass him by.
function Weapons.look(eye, way, wall)
    local far = if wall then math.max(length(wall - eye), 250) else 9000
    if clock > looked then
        local last = picked
        looked, picked = clock + 0.12, nil
        local best = math.rad(2.6)
        for _, ref in enemies() do
            if ask("GetDead", ref) ~= 1 then
                local at = chest_of(ref)
                local to = at - eye
                local along = dot(to, way)
                local off = math.atan2(length(to - way * along) - 30, along)
                if along > 200 and along < far + 150 and off < best then
                    best, picked = off, { ref = ref, at = at, when = clock, pace = vec(0, 0, 0) }
                end
            end
        end
        if picked and last and last.ref == picked.ref and clock - last.when < 0.5 then
            local pace = (picked.at - last.at) / math.max(clock - last.when, 0.02)
            picked.pace = if length(pace) < 900 then last.pace * 0.5 + pace * 0.5 else vec(0, 0, 0)
        end
    end
    return if picked then picked.at + picked.pace * (clock - picked.when) else eye + way * far
end

local function near_to(from, to, most)
    local off = (to - from + math.pi) % (2 * math.pi) - math.pi
    return from + clamp(off, -most, most)
end

--- The way from a mount to a point, as angles to the car.
local function angles_to(at, target, right, ahead, up)
    local d = unit(target - at)
    return math.atan2(dot(d, right), dot(d, ahead)), math.asin(clamp(dot(d, up), -1, 1))
end

--- How far along its barrel a shot is clear of the car. The engine has the car as one box, as high over
--- the hood as over the cab, and would stop a shot that goes through it.
local function clear_of_car(mount, yaw, pitch): number
    local way = vec(math.sin(yaw) * math.cos(pitch), math.cos(yaw) * math.cos(pitch), math.sin(pitch))
    local enter, leave = 0, math.huge
    for _, axis in { "x", "y", "z" } do
        local at, along, lo, hi = mount[axis], (way :: any)[axis], CAR.hull_min[axis] - 12, CAR.hull_max[axis] + (if axis == "z" then 30 else 12) -- a gun low on a roof is still too close
        if math.abs(along) < 1e-4 then
            if at < lo or at > hi then
                return 0
            end
        else
            local a, b = (lo - at) / along, (hi - at) / along
            enter, leave = math.max(enter, math.min(a, b)), math.min(leave, math.max(a, b))
        end
    end
    return if enter < leave then leave else 0
end

--- The gunner's own choice: the nearest enemy that the turret can see, and they stay on one until it is dead or out of sight.
--- Returns where it is, or nil.
function Weapons.hunt(origin, right, ahead, up)
    local item = fitted.turret
    if not item then
        quarry = nil
        return nil
    end
    local mount = CAR.mounts[item.mount]
    if clock > hunted then
        hunted = clock + 0.25
        local base = origin + right * mount.x + ahead * mount.y + up * mount.z
        local list, rays = {}, {}
        for _, ref in enemies() do
            if ask("GetDead", ref) ~= 1 then
                local at = chest_of(ref)
                local far = length(at - base)
                local yaw, pitch = angles_to(base, at, right, ahead, up)
                if far < HUNT and far > (item.near or 200) and pitch > (item.low or -0.3) and pitch < (item.high or 1) then
                    local free = math.max(item.muzzle, clear_of_car(mount, yaw, pitch))
                    if free < far - 40 then
                        table.insert(list, { ref = ref, at = at, far = far * (if quarry and quarry.ref == ref then 0.6 else 1), way = { base + unit(at - base) * free, at } })
                    end
                end
            end
        end
        table.sort(list, function(a, b)
            return a.far < b.far
        end)
        for i = 1, math.min(#list, 8) do
            rays[i] = list[i].way
        end
        local seen = if #rays > 0 then Physics.look(rays) else nil
        local last, next_one = quarry, nil
        for i = 1, #rays do
            if seen and not seen[i] then
                next_one = list[i]
                break
            end
        end
        if next_one then
            quarry = { ref = next_one.ref, at = next_one.at, when = clock, pace = vec(0, 0, 0) }
            if last and last.ref == quarry.ref and clock - last.when < 1 then
                local pace = (quarry.at - last.at) / math.max(clock - last.when, 0.02)
                quarry.pace = if length(pace) < 900 then last.pace * 0.5 + pace * 0.5 else vec(0, 0, 0)
            end
        else
            quarry = nil
        end
    end
    return if quarry then quarry.at + quarry.pace * (clock - quarry.when) else nil
end

--- Whether the gunner pulls the trigger: on the mark, and in bursts.
function Weapons.gunner_fires(dt): boolean
    local s = state.turret
    if not quarry or not s.close then
        burst = 0
        return false
    end
    burst = (burst + dt) % 3.2
    return burst < 2.4 or (s.ammo or 1) <= 0
end

--- How the turret points now, from ahead and from level.
function Weapons.turret_way(): (number, number)
    return aim.yaw, aim.pitch
end

--- Whether an enemy is close.
function Weapons.danger(from): boolean
    for _, ref in enemies() do
        if length(chest_of(ref) - from) < 3000 and ask("GetDead", ref) ~= 1 then
            return true
        end
    end
    return false
end

--- Where to point so that a shot meets a target that moves, and falls on it if the shots of this gun fall.
local function sight_for(item, from, target, picked)
    local speed = item.speed or 7000
    if picked then
        target += picked.pace * (length(target - from) / speed)
    end
    if item.drop then
        local d = target - from
        local flat = math.max(1, math.sqrt(d.x * d.x + d.y * d.y))
        local v2, g = speed * speed, item.drop
        local under = v2 * v2 - g * (g * flat * flat + 2 * d.z * v2)
        local rise = if under > 0 then (v2 - math.sqrt(under)) / (g * flat) else 1 -- too far: as far as it goes
        target = from + vec(d.x, d.y, flat * rise)
    end
    return target
end

local function frame_of(right, ahead, up, yaw, pitch)
    local r = right * math.cos(yaw) - ahead * math.sin(yaw)
    local level = ahead * math.cos(yaw) + right * math.sin(yaw)
    local f = level * math.cos(pitch) + up * math.sin(pitch)
    return r, f, cross(r, f), level
end

--- Once a frame, with the car's place as it is drawn: moves everything to its mount and aims it.
--- `theirs`: the gunner has the turret, and points it at that, or ahead if it is false.
local function draw(dt, list, items, aim, state, point, right, ahead, up)
    for _, thing in list do
        local item = items[thing.part]
        local yaw, pitch = aim.front_yaw, aim.front_pitch
        if thing.part == "turret" then
            yaw, pitch = aim.yaw, aim.pitch
        end
        local base = point(thing.mount)
        local r, f, u, level = frame_of(right, ahead, up, yaw, pitch)
        local back = f * -state[thing.part].kick
        local at, rot = base, nil
        if thing.role == "gun" then
            at, rot = base + back, Physics.turn(r, f, u)
        elseif thing.role == "spin" then
            local s = state[thing.part]
            s.turned = (s.turned + 38 * dt * s.spin / item.spin) % (2 * math.pi)
            local a, b = r * math.cos(s.turned) + u * math.sin(s.turned), u * math.cos(s.turned) - r * math.sin(s.turned)
            at, rot = base + back, Physics.turn(a, f, b)
        elseif thing.role == "yaw" then
            rot = Physics.turn(r, level, up)
        else
            rot = Physics.turn(right, ahead, up)
        end
        vfx.update_mesh_instance(thing.mesh, { translation = table_of(at), rotation = rot, scale = 1 }, true)
        thing.base, thing.way, thing.yaw, thing.pitch = base, f, yaw, pitch
    end
end

function Weapons.pose(dt, origin, right, ahead, up, target, theirs)
    if not out then
        if not Weapons.armed() then
            return
        end
        bring_out()
    end
    local function point(p)
        return origin + right * p.x + ahead * p.y + up * p.z
    end
    for part, item in fitted do
        local at = CAR.mounts[item.mount]
        local middle = if at.x then point(at) else (point(at[1]) + point(at[2])) * 0.5
        local yaw, pitch = 0, 0
        local mark, who = target, picked
        if part == "turret" and theirs ~= nil then
            mark, who = theirs or nil, quarry
        end
        if mark then
            yaw, pitch = angles_to(middle, sight_for(item, middle, mark, who), right, ahead, up)
        end
        local s = state[part]
        if part == "turret" then
            pitch = clamp(pitch, item.low or -0.3, item.high or 1)
            aim.yaw = near_to(aim.yaw, yaw, 4.5 * dt)
            aim.pitch += clamp(pitch - aim.pitch, -3 * dt, 3 * dt)
        else
            -- Out of its reach it looks ahead again.
            if math.abs(yaw) > item.reach + 0.35 then
                yaw, pitch = 0, 0
            end
            aim.front_yaw += clamp(clamp(yaw, -item.reach, item.reach) - aim.front_yaw, -5 * dt, 5 * dt)
            aim.front_pitch += clamp(clamp(pitch, -0.2, math.min(item.reach, 0.6)) - aim.front_pitch, -4 * dt, 4 * dt)
        end
        s.kick *= math.exp(-dt * 9)
        s.on = math.abs(near_to(if part == "turret" then aim.yaw else aim.front_yaw, yaw, 9) - (if part == "turret" then aim.yaw else aim.front_yaw)) < 0.2
        if part == "turret" then
            s.close = mark ~= nil and math.abs(near_to(aim.yaw, yaw, 9) - aim.yaw) < 0.06 and math.abs(pitch - aim.pitch) < 0.06
        end
    end
    draw(dt, things, fitted, aim, state, point, right, ahead, up)
end

-- --- firing ----------------------------------------------------------------------------------
local function use_ammo(item): boolean
    for _, form in item.ammo do
        if inventory.count(TRUNK, form) > 0 then
            inventory.remove(TRUNK, form, 1)
            return true
        end
    end
    return false
end

function Weapons.hush()
    for _, s in state do
        if s.loop then
            audio.stop_sound_fade(s.loop, 180)
            s.loop = nil
        end
    end
end

local function fire(from, item, at, d)
    move(from, at)
    ask("SetAngle", from, { "X", -math.deg(math.asin(clamp(d.z, -1, 1))) })
    ask("SetAngle", from, { "Z", math.deg(math.atan2(d.x, d.y)) % 360 })
    ask("FireWeapon", from, { { form = item.fires } })
end

--- What is seen and heard of a shot at the barrel.
local function flash(item, at, way)
    if item.sound then
        audio.play_sound_3d({ form = item.sound }, table_of(at), 0.8, 0.97 + math.random() * 0.06, 300, 6000)
    end
    vfx.burst_particles({
        position = table_of(at - way * 5), lifetime = 0.05, size_start = if item.kick then 26 else 15, size_end = 5, burst_count = 3, spread_angle = 0.25,
        velocity = table_of(way * 260), gravity = 0, additive = true, alpha = 0.95,
        color_start = if item.beam then { r = 1, g = 0.25, b = 0.15 } else { r = 1, g = 0.8, b = 0.4 },
        color_end = if item.beam then { r = 0.8, g = 0.05, b = 0.02 } else { r = 1, g = 0.35, b = 0.05 },
    })
end

local function shoot(part, item, s, speed)
    local barrels = {}
    for _, thing in things do
        if thing.part == part and thing.role == "gun" and thing.base then
            table.insert(barrels, thing)
        end
    end
    if #barrels == 0 then
        return
    end
    s.side = s.side % #barrels + 1
    local gun = barrels[s.side]
    local d = gun.way -- the weapon scatters its shots by itself
    local at = gun.base + gun.way * item.muzzle
    -- You sit unseen in the car, but the engine has you standing, taller than the roof, and would stop
    -- the shots of a turret behind you. So those begin just past you.
    local from = item.muzzle + math.max(0, speed) * 0.02 -- or a fast car runs into its own shot
    local you = chest_of(PLAYER) - gun.base
    local along = you.x * gun.way.x + you.y * gun.way.y
    if along > 0 and math.abs(you.x * gun.way.y - you.y * gun.way.x) < 45 then
        from = math.max(from, along + 50)
    end
    from = math.max(from, clear_of_car(gun.mount, gun.yaw, gun.pitch))
    fire(marker, item, gun.base + gun.way * from, d)
    Together.shot(item.key, gun.base + gun.way * from, d)
    tally.shots += 1
    s.fired = (s.fired or 0) + 1
    s.kick = math.max(s.kick, item.kick or 1.2)
    flash(item, at, gun.way)
end

--- The two numbers for the screen, or nil for a weapon that is not there: 10000 * which + its rounds, or its heat in
--- twentieths + 100 when overheated. The game's numbers hold 32767.
function Weapons.signals(): (number?, number?)
    local function number_of(part)
        local item, s = fitted[part], state[part]
        if not item then
            return nil
        end
        local value = if item.heat then math.floor(s.heat * 20 + 0.5) + (if s.hot then 100 else 0) else s.ammo or 0
        return (item.base or 10000 * item.signal) + math.min(value, item.most or if item.signal == 3 then 2000 else 9999)
    end
    return number_of("front"), number_of("turret")
end

--- Once a tick. `want` says which of the two is held.
function Weapons.step(dt, want, speed)
    for part, s in state do
        local item = fitted[part]
        if not item then
            continue
        end
        s.wait -= dt
        local firing = want[part] and out and s.on ~= false
        if item.heat then
            s.heat = math.max(0, s.heat - dt * (if s.hot then 0.45 elseif firing then 0 else 0.32))
            if s.heat >= 1 then
                s.hot = true
            elseif s.hot and s.heat < 0.3 then
                s.hot = false
            end
            firing = firing and not s.hot
        else
            if clock > (s.counted or 0) then
                s.counted, s.ammo = clock + 0.5, ammo_left(item)
            end
            if firing and (s.ammo or 0) <= 0 then
                firing = false
                if not s.dry then
                    s.dry = true
                    ui.show_message(string.format("No %s in the trunk.", item.unit))
                    audio.play_sound_2d({ form = nv(0x1F21C) }, 0.8)
                end
            end
        end
        if not want[part] then
            s.dry = false
        end
        if item.loop and firing and not s.loop then
            s.loop = audio.attach_sound_to_ref({ form = item.loop }, PLAYER, 0.75, 1, 300, 5000, true)
        elseif s.loop and not firing then
            audio.stop_sound_fade(s.loop, 180)
            s.loop = nil
        end
        if item.spin then -- the barrels have to turn first
            s.spin = if firing then math.min(item.spin, s.spin + dt) else math.max(0, s.spin - dt)
            firing = firing and s.spin >= item.spin
        end
        if firing and s.wait <= 0 then
            if not item.ammo or use_ammo(item) then
                shoot(part, item, s, speed)
                s.heat = math.min(1, s.heat + (item.heat or 0))
                if item.ammo then
                    s.ammo = math.max(0, (s.ammo or 1) - 1)
                end
            end
            s.wait = math.max(s.wait, -dt) + 1 / item.rate
        end
    end
end

-- --- what a hit does ---------------------------------------------------------------------------
local TIERS = { { "VeryHard", 13, 50 }, { "Hard", 10, 25 }, { "Average", 7, 10 }, { "Easy", 1, 5 }, { "VeryEasy", 0, 1 } }

local function setting(name, usual): number
    local ok, value = pcall(script.call, "GetGameSetting", nil, { name })
    return if ok and type(value) == "number" then value else usual
end

--- The engine pays no experience for this kind of kill, so it is paid here, as much as the game's settings say.
function Weapons.reward(level)
    for _, tier in TIERS do
        if level >= setting("iXPLevelKillNPC" .. tier[1], tier[2]) then
            local worth = setting("iXPRewardKillOpponent" .. tier[1], tier[3])
            tally.paid += worth
            ask("RewardXP", nil, { worth })
            return
        end
    end
end

--- Asked before every hit anywhere, so what is not ours has to leave quickly.
function Weapons.judge(event)
    local mine = marker ~= nil and event.attacker == marker
    if not mine and (not theirs or event.attacker ~= theirs) then
        return nil
    end
    local ref = event.target
    if not is_enemy(ref) then
        tally.spared += 1
        return { cancel = true }
    end
    tally.hits += 1
    local scale = if mine then 1 else served[event.weapon] or 1
    for _, item in if mine then fitted else {} do
        if item.fires == event.weapon then
            scale = item.scale
        end
    end
    local health = ask("GetActorValue", ref, { "health" })
    if health and health <= event.base_damage * scale then
        if not table.find(dying, ref) then
            table.insert(dying, ref)
        end
        return { cancel = true }
    end
    minds[ref] = { angry = true, til = clock + 20 }
    return if scale ~= 1 then { scale = scale } else nil
end

-- --- another player's (together.luau) ----------------------------------------------------------
--- What the others need to draw these: which they are, where they point, how the barrels turn, whether the gunner is down,
--- and how often each has fired.
function Weapons.stand(): string
    return string.format("%s %s %.3f %.3f %.3f %.3f %.2f %d %d %d", if fitted.front then fitted.front.key else "none", if fitted.turret then fitted.turret.key else "none",
        aim.front_yaw, aim.front_pitch, aim.yaw, aim.pitch, state.turret.spin, if Gunner.up() and not Gunner.at_gun() then 1 else 0,
        state.front.fired or 0, state.turret.fired or 0)
end

function Weapons.copy(front, turret)
    local set = { front = front, turret = turret, things = {}, items = {}, state = { front = { kick = 0 }, turret = { kick = 0, spin = 0, turned = 0 } } }
    if CAR.mounts then
        local f, t = entry(Weapons.FRONT, front), entry(Weapons.TURRET, turret)
        set.items.front = if f and CAR.mounts[f.mount] then f else nil
        set.items.turret = if t and CAR.mounts[t.mount] then t else nil
        build(set.things, set.items)
    end
    return set
end

function Weapons.show_copy(set, dt, origin, right, ahead, up, way, spin, fired, driver)
    set.state.turret.spin = spin
    draw(dt, set.things, set.items, way, set.state, function(p)
        return origin + right * p.x + ahead * p.y + up * p.z
    end, right, ahead, up)
    -- One flash for all that was fired since the last time, or for each barrel in turn.
    for part, count in fired do
        local item, s = set.items[part], set.state[part]
        if item and s.fired and count > s.fired then
            local barrels = {}
            for _, thing in set.things do
                if thing.part == part and thing.role == "gun" then
                    table.insert(barrels, thing)
                end
            end
            s.side = (s.side or 0) % math.max(1, #barrels) + 1
            local gun = barrels[s.side]
            if gun then
                flash(item, gun.base + gun.way * item.muzzle, gun.way)
            end
            s.kick = item.kick or 1.2
        end
        s.quiet = if s.fired == nil or s.fired == count then (s.quiet or 1) + dt else 0
        if item and item.loop and driver and s.quiet < 0.25 and not s.loop then
            s.loop = audio.attach_sound_to_ref({ form = item.loop }, driver, 0.75, 1, 300, 5000, true)
        elseif s.loop and s.quiet >= 0.25 then
            audio.stop_sound_fade(s.loop, 180)
            s.loop = nil
        end
        s.fired = count
    end
end

function Weapons.drop_copy(set)
    for _, s in set.state do
        if s.loop then
            audio.stop_sound_fade(s.loop, 180)
            s.loop = nil
        end
    end
    for _, thing in set.things do
        mod_scope.release_handle(thing.mesh)
    end
    set.things = {}
end

--- For the host: a shot that a guest fired with `key`, from `at` along `d`. Only the host's game can hurt anyone, so it is
--- fired again here, by a marker of its own.
function Weapons.fire_for(key, at, d)
    local item = entry(Weapons.FRONT, key) or entry(Weapons.TURRET, key)
    if not item or not CAR.mounts or not CAR.mounts[item.mount] then
        return
    end
    if not theirs then
        theirs = place(MARKER)
        save_refs()
    end
    served[item.fires], served_at = item.scale, clock
    fire(theirs, item, at, d)
end

--- Every tick, with a car or without: the kills.
function Weapons.settle(dt)
    clock += dt
    if theirs and clock > served_at + 30 then
        discard(theirs)
        theirs = nil
        save_refs()
    end
    while #dying > 0 do
        local ref = table.remove(dying)
        if ask("GetDead", ref) ~= 1 then
            local level = ask("GetLevel", ref) or 1
            ask("KillActor", ref, { { form = PLAYER } })
            tally.kills += 1
            Weapons.reward(level)
        end
    end
end
