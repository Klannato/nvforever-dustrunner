-- Who sits at the wheel.
--
-- The engine draws no body for a player in a mod's vehicle (player_body.rs: a seat without a
-- piece of furniture hides it), and nothing a mod can set changes that. It does draw the other
-- people it seats. So while the player drives, a copy of them sits in a second seat in the same
-- place: the same face, wearing what the player wears. It goes when the player gets out.
Driver = {}

local PLAYER, PLAYER_BASE = 0x14, 0x7
local SIT = "meshes/characters/_male/idleanims/dynamicidle_chairsit.kf"
local WEAPON = 40 -- what GetType calls one
local vec = vector.create
-- How a body sits: from its hips to where the engine puts it, and from a wrist to its palm.
Driver.DROP, Driver.BACK, Driver.WRIST = 34, 0, 6
Driver.LEGS, Driver.FLOOR = 38, 12 -- how far the feet are in front of the hips, and below them
Driver.ANKLE = 5 -- how far an ankle is above the sole
Driver.SINK = 4 -- and how far a wrist is below the rim
Driver.STOOP = -3 -- how far the head is in front of the hips
Driver.CROUCH = 20 -- the same, on a motorcycle
local double = nil -- { ref, pose, worn, look_at }

local function ask(name, on, args)
    local ok, answer = pcall(script.call, name, on, args)
    if not ok then
        log.warn("driver: " .. name .. ": " .. tostring(answer))
        return nil
    end
    return answer
end

--- What the player has on, as one string, to notice a change.
local function dress()
    local worn = {}
    for _, item in actors.equipped(PLAYER) do
        worn[tostring(item)] = item
    end
    local key = {}
    for name in worn do
        table.insert(key, name)
    end
    table.sort(key)
    key = table.concat(key, " ")
    if key == double.worn then
        return
    end
    double.worn = key
    for _, item in actors.equipped(double.ref) do
        if not worn[tostring(item)] then
            pcall(actors.unequip, double.ref, item, true)
        end
    end
    for _, item in worn do
        if ask("GetType", nil, { { form = item } }) ~= WEAPON then
            pcall(function()
                if inventory.count(double.ref, item) < 1 then
                    inventory.add(double.ref, item, 1, true)
                end
                actors.equip(double.ref, item, true)
            end)
        end
    end
end

local function discard(ref)
    ask("Disable", ref)
    ask("MarkForDelete", ref)
end

--- One left behind by a save made at the wheel.
function Driver.tidy()
    double = nil
    local left = tonumber(storage.get("driver") or "")
    if left and left ~= 0 then
        storage.set("driver", "0")
        if ask("GetIsID", left, { { form = PLAYER_BASE } }) == 1 then
            discard(left)
        end
    end
end

function Driver.sit(handle, seat)
    local made = ask("PlaceAtMe", PLAYER, { { form = PLAYER_BASE }, 1 })
    local ref = if type(made) == "table" then made.form else nil
    if not ref then
        return
    end
    storage.set("driver", tostring(ref))
    double = { ref = ref, worn = nil, checked = 0 }
    ask("SetRestrained", ref, { 1 })
    ask("SetGhost", ref, { 1 })
    ask("SetActorsAI", ref, { 0 })
    if not vehicles.mount_actor(handle, seat, ref) then
        Driver.leave()
        return
    end
    double.handle = handle
    log.debug(string.format("driver: %08X is at the wheel", ref))
    local problem
    double.pose, problem = anim.play(ref, SIT, 200, 0, 1, true)
    if not double.pose then
        log.warn("driver: no sitting pose: " .. tostring(problem and problem.message))
    end
end

function Driver.leave()
    if not double then
        return
    end
    anim_ik.clear_all_ik_targets()
    if double.pose then
        anim.stop(double.pose, 0)
    end
    if double.handle then
        vehicles.dismount_actor(double.handle, double.ref)
    end
    discard(double.ref)
    storage.set("driver", "0")
    double = nil
end

--- `v` turned by the angle whose sine and cosine are given.
local function turned(v, axis, sine, cosine)
    return v * cosine + vector.cross(axis, v) * sine + axis * (vector.dot(axis, v) * (1 - cosine))
end

local function reach(limb, to, bend)
    anim_ik.set_ik_target("driver-" .. limb, {
        subject = { kind = "actor", id = double.ref },
        solver = "two-bone",
        limb = limb,
        target_pos = { x = to.x, y = to.y, z = to.z },
        pole_vec = { x = bend.x, y = bend.y, z = bend.z },
        weight = 1,
    })
end

--- Once a frame: where the car is drawn, facing ahead, hands on the wheel.
function Driver.pose(clock, car, centre, right, ahead, up, angle, stopped)
    if not double then
        return
    end
    if clock > double.checked then
        double.checked = clock + 1
        dress()
    end
    local seat, wheel, axis = car.seat or { x = -19, y = -8, z = 40 }, car.steering, car.steering_axis
    local hips = centre + right * seat.x + ahead * (seat.y + Driver.BACK) + up * (seat.z - Physics.com_height())
    local function place(p) -- a point of the model, in the world
        return centre + right * p.x + ahead * p.y + up * (p.z - Physics.com_height())
    end
    -- Down from the hips to where a body that sits on a chair has its feet.
    local at = hips - vec(0, 0, Driver.DROP)
    for name, value in { X = at.x, Y = at.y, Z = at.z } do
        ask("SetPos", double.ref, { name, value })
    end
    ask("SetAngle", double.ref, { "Z", math.deg(math.atan2(ahead.x, ahead.y)) % 360 })
    -- Feet forward on the pedals rather than down through the floor.
    for i, side in { "left", "right" } do
        if car.pegs then
            local peg = car.pegs[i]
            local foot = place(peg) + up * Driver.ANKLE - ahead * 4
            if i == 1 and stopped then -- on the ground, to hold it up
                foot = place({ x = peg.x - 9, y = peg.y - 4, z = 0 }) + up * Driver.ANKLE
            end
            reach(side .. "-leg", foot, foot + ahead * 60 + right * (if i == 1 then -25 else 25) + up * 40)
        else
            local foot = hips + right * (if i == 1 then -7 else 7) + ahead * Driver.LEGS - up * Driver.FLOOR
            reach(side .. "-leg", foot, foot - ahead * 12 + up * 60)
        end
    end
    -- The engine stands everyone upright, whatever the car does, so the back is bent to lean
    -- with it. The arms hang from the back and are worked out as if it had not moved, so their
    -- targets are turned the other way first.
    local spine = hips + vec(0, 0, 5)
    local stoop = if car.grips then Driver.CROUCH else Driver.STOOP
    local lean = vector.cross(vec(0, 0, 1), up)
    local sine, cosine = vector.magnitude(lean), up.z
    lean = if sine > 0.001 then lean / sine else ahead
    if cosine < 0.7 then
        sine, cosine = 0.714, 0.7
    end
    local head = spine + turned(vec(ahead.x * stoop, ahead.y * stoop, if car.grips then 41 else 45), lean, sine, cosine)
    anim_ik.set_ik_target("driver-back", {
        subject = { kind = "actor", id = double.ref },
        solver = "fabrik",
        limb = "custom-chain",
        chain_bones = { "Bip01 Spine", "Bip01 Head" },
        target_pos = { x = head.x, y = head.y, z = head.z },
        weight = 1,
    })
    if car.grips then -- bent forward as well: undo the shortest turn from sitting up to that
        local level = vector.normalize(vec(ahead.x, ahead.y, 0))
        local from, to = vector.normalize(level * Driver.STOOP + vec(0, 0, 45)), vector.normalize(head - spine)
        lean = vector.cross(from, to)
        sine, cosine = vector.magnitude(lean), vector.dot(from, to)
        lean = if sine > 0.001 then lean / sine else ahead
    end
    local function unleaned(point)
        return spine + turned(point - spine, lean, -sine, cosine)
    end
    if not wheel or not axis then
        return
    end
    if car.grips then
        local head, way = place(wheel), right * axis.x + ahead * axis.y + up * axis.z
        local sine, cosine = math.sin(-angle), math.cos(angle)
        for i, side in { "left", "right" } do
            local hand = head + turned(place(car.grips[i]) - head, way, sine, cosine) + up * 2
            local elbow = hand + right * (if i == 1 then -35 else 35) - ahead * 20 - up * 25
            reach(side .. "-arm", unleaned(hand), unleaned(elbow))
        end
        return
    end
    local hub = centre + right * wheel.x + ahead * wheel.y + up * (wheel.z - Physics.com_height())
    local n = right * axis.x + ahead * axis.y + up * axis.z -- away from the driver when y < 0 is not so
    if vector.dot(n, ahead) > 0 then
        n = -n
    end
    local top = vector.normalize(up - n * vector.dot(up, n))
    local turn = math.clamp(angle * 3, -0.9, 0.9) -- further than that and he would cross his arms
    for i, side in { "left", "right" } do
        local a = (if i == 1 then math.pi - 0.25 else 0.25) - turn
        local hand = hub + (right * math.cos(a) + top * math.sin(a)) * wheel.radius + n * Driver.WRIST - top * Driver.SINK
        local elbow = hand + right * (if i == 1 then -30 else 30) - up * 40
        reach(side .. "-arm", unleaned(hand), unleaned(elbow))
    end
end
