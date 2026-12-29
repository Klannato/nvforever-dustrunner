-- Who stands at the turret.
--
-- A companion near you when you get in climbs into the bed and takes the gun: they pick their own targets, and
-- your buttons then only fire the front one. It is the companion themself, in a third seat of the vehicle, moved and posed
-- like the driver's copy (driver.luau) with their own thinking switched off for the ride. They can be hurt up
-- there. Knocked out they lie down in the bed and the gun is yours until they come to.
-- In a vehicle with a `gunner_seat` they sit beside you instead, with their hands on the grips there, and hang in their seat
-- when knocked out.
-- They get off when you do. Animals, robots and super mutants cannot hold the gun and follow as they always did.
Gunner = {}

local PLAYER = 0x14
local ACTORS = 200 -- GetFirstRef's code for people and creatures
local STAND = "meshes/characters/_male/locomotion/mtidle.kf"
local SIT = "meshes/characters/_male/idleanims/dynamicidle_chairsit.kf"
local LIE = "meshes/characters/_male/idleanims/deathpose1.kf"
local REACH = 900 -- how near a companion has to be to climb on
local vec, dot, cross, unit, length = vector.create, vector.dot, vector.cross, vector.normalize, vector.magnitude
Gunner.BACK = 66 -- how far behind the post they stand
Gunner.CLOSE = 44 -- and at least
Gunner.GRIP = { x = 8, y = -38, z = -4 } -- the grips, from the gun's pivot (build_mounts.py)
Gunner.WRIST = 6 -- from a wrist to its palm
Gunner.WEAK = 20 -- health at which fire or poison knocks out
Gunner.COMES_TO, Gunner.AT_MOST = 25, 60 -- seconds after being knocked out, once no enemy is near or whatever happens
local man = nil -- { ref, handle, pose, down, at }
local looked = 0

local function ask(name, on, args)
    local ok, answer = pcall(script.call, name, on, args)
    if not ok then
        log.warn("gunner: " .. name .. ": " .. tostring(answer))
        return nil
    end
    return answer
end

local function wake(ref)
    ask("SetRestrained", ref, { 0 })
    ask("SetActorsAI", ref, { 1 })
    ask("EvaluatePackage", ref)
end

--- One that a save made on the road has still standing at the gun.
function Gunner.tidy()
    man, looked = nil, 0
    local left = tonumber(storage.get("gunner") or "")
    if left and left ~= 0 then
        storage.set("gunner", "0")
        wake(left)
    end
end

local function fit_for_it(ref): boolean
    return ref ~= PLAYER and ask("GetPlayerTeammate", ref) == 1 and ask("GetIsCreature", ref) ~= 1 and ask("GetDisabled", ref) == 0
        and ask("GetDead", ref) ~= 1 and ask("GetUnconscious", ref) ~= 1 and ask("GetRestrained", ref) ~= 1
        and (ask("GetActorValue", ref, { "health" }) or 0) > 0
end

local function place_of(ref)
    return vec(ask("GetPos", ref, { "X" }) or 0, ask("GetPos", ref, { "Y" }) or 0, ask("GetPos", ref, { "Z" }) or 0)
end

local function nearest(from)
    local best, found = REACH, nil
    local seen = ask("GetFirstRef", nil, { ACTORS, 1, 0 })
    while type(seen) == "table" and seen.form do
        local ref = seen.form
        if fit_for_it(ref) then
            local far = length(place_of(ref) - from)
            if far < best then
                best, found = far, ref
            end
        end
        seen = ask("GetNextRef")
    end
    return found
end

local function pose(kf)
    if man.pose then
        anim.stop(man.pose, 0.2)
    end
    local problem
    man.pose, problem = anim.play(man.ref, kf, 200, 0.2, 1, true)
    if not man.pose then
        log.warn("gunner: no pose: " .. tostring(problem and problem.message))
    end
end

local function let_go()
    for _, limb in { "left-arm", "right-arm", "left-leg", "right-leg", "back" } do
        anim_ik.clear_ik_target("gunner-" .. limb)
    end
end

function Gunner.up(): boolean
    return man ~= nil
end

--- Whether the gun is theirs now.
function Gunner.at_gun(): boolean
    return man ~= nil and not man.down
end

function Gunner.report(): string
    if not man then
        return "nobody"
    end
    return string.format("%08X %s health=%.0f", man.ref, if man.down then "down" else "at the gun", ask("GetActorValue", man.ref, { "health" }) or -1)
end

--- For tests.
function Gunner.hurt(points): boolean
    if man and not Gunner.judge({ target = man.ref, base_damage = points }) then
        ask("DamageActorValue", man.ref, { "health", points })
    end
    return man ~= nil
end

--- While you drive slowly or stand: whoever is near climbs on.
function Gunner.call(clock, handle, seat, centre, speed)
    if man or not (CAR.bed or CAR.gunner_seat) or not Weapons.has("turret") or clock < looked or speed > 120 then
        return
    end
    looked = clock + 1
    local ref = nearest(centre)
    if not ref then
        return
    end
    ask("SetActorsAI", ref, { 0 })
    ask("SetRestrained", ref, { 1 })
    if not vehicles.mount_actor(handle, seat, ref) then
        wake(ref)
        return
    end
    storage.set("gunner", tostring(ref))
    man = { ref = ref, handle = handle, checked = 0 }
    pose(if CAR.gunner_seat then SIT else STAND)
    log.info(string.format("%s: %08X is at the gun", CAR.id, ref))
end

local function get_up()
    local most = ask("GetBaseActorValue", man.ref, { "health" }) or 100
    local health = ask("GetActorValue", man.ref, { "health" }) or most
    if health < most * 0.25 then
        ask("RestoreActorValue", man.ref, { "health", most * 0.25 - health })
    end
    man.down, man.long = nil, nil
end

function Gunner.leave()
    if not man then
        return
    end
    if man.down then
        get_up() -- you help them up
    end
    local gone = man
    let_go()
    if gone.pose then
        anim.stop(gone.pose, 0)
    end
    vehicles.dismount_actor(gone.handle, gone.ref)
    wake(gone.ref)
    storage.set("gunner", "0")
    man, looked = nil, 0
    log.info(string.format("%s: %08X got off", CAR.id, gone.ref))
end

--- Asked before every hit anywhere, like Weapons.judge. The blow that would knock them out is kept from them: the engine
--- would let the body drop through the bed, which is not solid to it. They are laid down here instead, and left alone.
--- Returns the answer, or nothing if it is not about them.
function Gunner.judge(event)
    if not man or event.target ~= man.ref then
        return nil
    end
    if man.down then
        return { cancel = true }
    end
    local health = ask("GetActorValue", man.ref, { "health" }) or 1
    if event.base_damage * (if event.is_critical or event.is_headshot then 3 else 1.3) >= health - 1 then
        man.falls = true
        return { cancel = true }
    end
    return nil
end

local function mind_health(clock, origin)
    if man.falls and not man.down then
        man.falls, man.down, man.long = nil, clock, 0
        man.kept = math.max(ask("GetActorValue", man.ref, { "health" }) or 0, Gunner.WEAK)
        let_go()
        if not CAR.gunner_seat then
            pose(LIE)
        end
        ui.show_message("Your gunner is down.")
        log.info(CAR.id .. ": the gunner is down")
    end
    if clock < man.checked then
        return
    end
    man.checked = clock + 0.3
    if ask("GetDead", man.ref) == 1 or ask("GetUnconscious", man.ref) == 1 then -- by something that is not a hit, such as poison
        ui.show_message("You have lost your gunner.")
        Gunner.leave()
        return
    end
    -- Fire and poison are not hits, so they are not judged: they too only knock out.
    local health = ask("GetActorValue", man.ref, { "health" })
    if man.down then
        if health and man.kept and health < man.kept then
            ask("RestoreActorValue", man.ref, { "health", man.kept - health })
        end
        man.long += 0.3
        if man.long < Gunner.AT_MOST and Weapons.danger(origin) then
            man.down = math.max(man.down, clock - Gunner.COMES_TO + 8)
        elseif clock - man.down > Gunner.COMES_TO then
            get_up()
            if not CAR.gunner_seat then
                pose(STAND)
            end
            ui.show_message("Your gunner is back at the gun.")
            log.info(CAR.id .. ": the gunner is up again")
        end
    elseif health and health < Gunner.WEAK then
        man.falls = true
    end
end

--- Where to stand behind a gun that points `yaw` away from ahead: on the floor of the bed, clear of the post.
local function spot(yaw)
    local post, bed = CAR.mounts.turret, CAR.bed
    local x, y = post.x - math.sin(yaw) * Gunner.BACK, post.y - math.cos(yaw) * Gunner.BACK
    x, y = math.clamp(x, bed.min.x, bed.max.x), math.clamp(y, bed.min.y, bed.max.y)
    local dx, dy = x - post.x, y - post.y
    if dx * dx + dy * dy < Gunner.CLOSE ^ 2 then -- against the side: along it instead, toward the tail
        local free = math.sqrt(math.max(0, Gunner.CLOSE ^ 2 - dx * dx))
        y = post.y + (if dy > 0 then free else -free)
    end
    return x, y
end

local function put(man, at, way)
    if man.stay then -- the engine brings them (together.luau)
        return
    end
    for name, value in { X = at.x, Y = at.y, Z = at.z } do
        ask("SetPos", man.ref, { name, value })
    end
    ask("SetAngle", man.ref, { "Z", math.deg(math.atan2(way.x, way.y)) % 360 })
end

--- Beside the driver, belted in: feet out in front, hands on the grips, or hanging forward when knocked out.
local function sit(who, man, origin, right, ahead, up)
    local seat = CAR.gunner_seat
    local hips = origin + right * seat.x + ahead * seat.y + up * seat.z
    put(man, hips - vec(0, 0, Driver.DROP), ahead)
    for i, side in { "left", "right" } do
        local foot = hips + right * (if i == 1 then -7 else 7) + ahead * Driver.LEGS - up * Driver.FLOOR
        Driver.reach(who, man.ref, side .. "-leg", foot, foot - ahead * 12 + up * 60)
    end
    local unleaned = Driver.lean(who, man.ref, hips, ahead, up, if man.down then 24 else Driver.STOOP, if man.down then 34 else 45)
    if man.down then
        return
    end
    for i, side in { "left", "right" } do
        local p = CAR.gunner_grips[i]
        local hand = origin + right * p.x + ahead * (p.y - Gunner.WRIST) + up * p.z
        Driver.reach(who, man.ref, side .. "-arm", unleaned(hand), unleaned(hand + right * (if i == 1 then -30 else 30) - up * 40))
    end
end

--- Once a frame, after the guns have been moved: `origin` is the car's place on the ground.
function Gunner.pose(clock, dt, origin, right, ahead, up)
    if not man then
        return
    end
    mind_health(clock, origin)
    if not man then
        return
    end
    local yaw, pitch = Weapons.turret_way()
    Gunner.hold("gunner", man, dt, origin, right, ahead, up, yaw, pitch, man.down)
end

function Gunner.who()
    return man and man.ref
end

--- The same for anyone at a gun that points there; `who` names their targets, `man` holds `ref` and is kept between frames.
function Gunner.hold(who, man, dt, origin, right, ahead, up, yaw, pitch, down)
    man.down = down
    if CAR.gunner_seat then
        sit(who, man, origin, right, ahead, up)
        return
    end
    if man.down then
        yaw = 0
    end
    local x, y = spot(yaw)
    local to = vec(x, y, CAR.bed.min.z)
    man.at = if man.at then man.at + (to - man.at) * (1 - math.exp(-dt * 7)) else to
    local at = origin + right * man.at.x + ahead * man.at.y + up * man.at.z
    local level = ahead * math.cos(yaw) + right * math.sin(yaw)
    put(man, at, level)
    if man.down then
        return
    end
    local post = CAR.mounts.turret
    local base = origin + right * post.x + ahead * post.y + up * post.z
    local r = right * math.cos(yaw) - ahead * math.sin(yaw)
    local f = level * math.cos(pitch) + up * math.sin(pitch)
    local u = cross(r, f)
    for i, side in { "left", "right" } do
        local s = if i == 1 then -1 else 1
        local grip = base + r * (Gunner.GRIP.x * s) + f * (Gunner.GRIP.y - Gunner.WRIST) + u * Gunner.GRIP.z
        local elbow = grip + r * (32 * s) - f * 10 - u * 30
        anim_ik.set_ik_target(who .. "-" .. side .. "-arm", {
            subject = { kind = "actor", id = man.ref },
            solver = "two-bone",
            limb = side .. "-arm",
            target_pos = { x = grip.x, y = grip.y, z = grip.z },
            pole_vec = { x = elbow.x, y = elbow.y, z = elbow.z },
            weight = 1,
        })
    end
end
