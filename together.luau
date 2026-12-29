-- Playing together: every player's game drives its own vehicle, and shows the others a copy of it.
--
-- The engine shares people and things of the game between players, but not what a code mod makes. So each game tells the
-- others where its vehicle is, how its wheels and guns stand and who is on it, and they draw that a moment later, moving
-- smoothly between the last two reports. A copy is only seen: nobody can bump into it, get in or open its trunk.
Together = {}

local PLAYER, PLAYER_BASE, ACTORS = 0x14, 0x7, 200
local CHANNEL, SHOTS = "vehicle", "shots"
local SIT = "meshes/characters/_male/idleanims/dynamicidle_chairsit.kf"
local STAND = "meshes/characters/_male/locomotion/mtidle.kf"
local OFTEN, SELDOM = 0.05, 1 -- seconds between reports, moving and parked
local LATE, LEAST, MOST = 0.27, 0.08, 0.6 -- how far behind the newest report a copy is drawn: to begin with, and at least and most
local GONE = 6 -- without a word for this long, it is taken away
local FAR = 12000 -- not drawn beyond this
local vec, length = vector.create, vector.magnitude

local copies = {} -- by the number of the player whose it is
local shots, fired = {}, {} -- of this game, to be told; and of guests, to be fired
local with, checked, seat = false, 0, 0 -- whether anyone else is here, when that was last asked, and Together.seat()
local guest = false -- of someone else's game
local clock, spoke, told = 0, 0, false
-- What was heard since the last step, unread, by player. On a loading screen the clock stands still and the engine does
-- not refill a script's budget, so hearing them all would stop the mod (see main.luau): it then stops listening.
local mail, heard, listening = {}, 0, false
local tools = nil -- what main.luau lends: define, kind_of, keys_of, pose_parts, height

local function ask(name, on, args)
    local ok, answer = pcall(script.call, name, on, args)
    return if ok then answer else nil
end

local function table_of(v)
    return { x = v.x, y = v.y, z = v.z }
end

function Together.setup(lent)
    tools = lent
end

--- Whether other players are in this game.
function Together.company(): boolean
    if clock > checked then
        checked = clock + 2
        local ok, lobby = pcall(coop_net.get_lobby_status)
        with = ok and lobby ~= nil and lobby.connected and #lobby.peers > 1 -- you are one of them
        guest = with and not lobby.is_host
        seat = if not with then 0 elseif lobby.is_host or #lobby.peers > 2 then 3 else 4
    end
    return with
end

--- Which seat of main.luau's the player's own body takes. The others' games show it standing there, and only the host's can sit
--- a guest's down. So it is on the seat for a guest who is alone with the host, and else out of sight below the ground: then the
--- host's stand-in is seen at the wheel (driver.luau), and nobody at the wheel of a guest's.
function Together.seat(): number
    Together.company()
    return seat
end

-- --- telling the others ----------------------------------------------------------------------
--- A guest's shots hurt nobody in their own game: the host's is told of them (weapons.luau).
function Together.shot(key, at, d)
    if guest then
        table.insert(shots, string.format("%s %.1f %.1f %.1f %.4f %.4f %.4f", key, at.x, at.y, at.z, d.x, d.y, d.z))
    end
end

--- Once a frame. `car` as in main.luau, or nil; `pos` and `turn` are where it is drawn.
function Together.tell(dt, car, pos, turn, seated, driver, gunner)
    if not Together.company() then
        return
    end
    if not car or car.away then
        if told then
            told = false
            coop_net.broadcast(CHANNEL, "gone", true)
        end
        return
    end
    local still = car.mode == "parked" and not seated
    if clock - spoke < (if still then SELDOM else OFTEN) then
        return
    end
    spoke, told = clock, true
    local out = {
        string.format("%.3f %d %d %d", clock, car.colour, car.world, if seated then 1 else 0),
        string.format("%.1f %.1f %.1f %.4f %.4f %.4f %.4f", pos.x, pos.y, pos.z, turn.x, turn.y, turn.z, turn.w),
        string.format("%.3f %.2f %d %d %d", car.controls.angle or 0, car.stand or 0, if car.lights then 1 else 0, driver or 0, gunner or 0),
    }
    for _, wheel in ipairs(Physics.wheels()) do
        table.insert(out, string.format("%.1f %.2f", wheel.height, wheel.spin % (2 * math.pi)))
    end
    table.insert(out, Weapons.stand())
    coop_net.broadcast(CHANNEL, table.concat(out, " "), still)
end

-- --- what the others tell --------------------------------------------------------------------
local function let_go(copy)
    for _, who in { "mate", "helper" } do
        local body = copy[who]
        if body then
            for _, limb in { "left-arm", "right-arm", "left-leg", "right-leg", "back" } do
                anim_ik.clear_ik_target(copy.name .. who .. "-" .. limb)
            end
            if body.pose then
                anim.stop(body.pose, 0)
            end
            copy[who] = nil
        end
    end
end

local function put_away(copy)
    let_go(copy)
    if copy.guns then
        Weapons.drop_copy(copy.guns)
        copy.guns = nil
    end
    for _, key in { "handle", "lamp" } do
        if copy[key] then
            mod_scope.release_handle(copy[key])
            copy[key] = nil
        end
    end
end

--- Before a save, which would keep them: they are back a frame later.
function Together.put_away()
    for _, copy in copies do
        put_away(copy)
    end
end

--- After a load, which has taken them out of the world.
function Together.forget()
    for _, copy in copies do
        if copy.guns then
            Weapons.drop_copy(copy.guns)
        end
    end
    copies, told = {}, false
end

local function read(text)
    local n, words = {}, {}
    for word in string.gmatch(text, "%S+") do
        table.insert(words, word)
        table.insert(n, tonumber(word) or 0)
    end
    if #n ~= 34 then
        return nil
    end
    local at = {
        time = n[1], look = n[2], world = n[3], seated = n[4] == 1, pos = vec(n[5], n[6], n[7]),
        turn = { x = n[8], y = n[9], z = n[10], w = n[11] }, angle = n[12], stand = n[13], lights = n[14] == 1,
        driver = n[15], gunner = n[16], wheels = {}, front = words[25], turret = words[26],
        aim = { front_yaw = n[27], front_pitch = n[28], yaw = n[29], pitch = n[30] }, spin = n[31], down = n[32] == 1,
        fired = { front = n[33], turret = n[34] },
    }
    for i = 1, 4 do
        at.wheels[i] = { height = n[15 + 2 * i], spin = n[16 + 2 * i], front = i < 3 }
    end
    return at
end

function Together.hear(data)
    heard += 1
    if heard > 40 and listening then
        listening = false
        events_v03.unsubscribe("net-message")
    end
    if data.kind == "peer-left" then
        mail[data.peer_id] = "gone"
        checked = 0
    elseif data.kind == "net-message" and data.channel == CHANNEL then
        mail[data.sender_peer] = data.payload
    elseif data.kind == "net-message" and data.channel == SHOTS and #fired < 20 then
        table.insert(fired, data.payload)
    end
end

local function open_mail(peer, text)
    local copy = copies[peer]
    local at = read(text)
    if not at then
        if copy then
            put_away(copy)
            copies[peer] = nil
        end
        return
    end
    if not copy then
        copy = { name = "copy" .. peer .. "-", follow = {}, looked = 0, late = LATE, reports = {} }
        copies[peer] = copy
        log.info(string.format("%s: player %d has one", CAR.id, peer))
    elseif at.time < copy.new.time and at.time > copy.new.time - 2 then
        return -- overtaken on the way
    end
    -- The clocks of the two games: the report that came quickest tells best how far they are apart.
    local apart = clock - at.time
    copy.apart = if copy.apart and math.abs(copy.apart - apart) < 1 then math.min(copy.apart + (apart - copy.apart) * 0.02, apart) else apart
    copy.new, copy.heard = at, clock
    if #copy.reports > 0 and copy.reports[#copy.reports].time > at.time then
        copy.reports = {} -- they went back to an older save
    end
    table.insert(copy.reports, at)
    if #copy.reports > 20 then
        table.remove(copy.reports, 1)
    end
end

-- --- drawing the copies ----------------------------------------------------------------------
local function between(a, b, t)
    return a + (b - a) * t
end

local function round(a, b, t) -- the short way
    return a + ((b - a + math.pi) % (2 * math.pi) - math.pi) * t
end

local function pose_now(copy)
    -- The two reports on either side of the moment that is drawn.
    local now, list = clock - copy.apart - copy.late, copy.reports
    while #list > 2 and list[2].time <= now do
        table.remove(list, 1)
    end
    local old, new = list[1], list[2] or list[1]
    -- Parked ones speak seldom, so when one sets off the last report but one is long ago.
    local from = math.max(old.time, new.time - 0.25)
    local t = if new.time > from then math.clamp((now - from) / (new.time - from), 0, 1.3) else 1
    if length(new.pos - old.pos) > 1500 then
        t = 1
    end
    copy.speed = if new.time > from then (new.pos - old.pos) / (new.time - from) else vec(0, 0, 0)
    local a, b = old.turn, new.turn
    local s = if a.x * b.x + a.y * b.y + a.z * b.z + a.w * b.w < 0 then -1 else 1
    local x, y, z, w = between(a.x, b.x * s, t), between(a.y, b.y * s, t), between(a.z, b.z * s, t), between(a.w, b.w * s, t)
    local n = 1 / math.max(0.001, math.sqrt(x * x + y * y + z * z + w * w))
    local wheels = {}
    for i, wheel in new.wheels do
        wheels[i] = { height = between(old.wheels[i].height, wheel.height, t), spin = round(old.wheels[i].spin, wheel.spin, t), front = wheel.front }
    end
    return old.pos + (new.pos - old.pos) * t, { x = x * n, y = y * n, z = z * n, w = w * n }, wheels, between(old.angle, new.angle, t), {
        yaw = round(old.aim.yaw, new.aim.yaw, t), pitch = between(old.aim.pitch, new.aim.pitch, t),
        front_yaw = between(old.aim.front_yaw, new.aim.front_yaw, t), front_pitch = between(old.aim.front_pitch, new.aim.front_pitch, t),
    }
end

--- The body at their wheel. The host's stand-in for themselves (driver.luau) is in every game; that of a guest is only in
--- their own, but the host's game has the guest's own body as someone that can be posed.
local function find_mate(copy, near, mine)
    local driver = copy.new.driver
    if driver ~= 0 and driver < 0xFF800000 then
        return if ask("GetIsID", driver, { { form = PLAYER_BASE } }) == 1 then driver else nil
    end
    local best, found = 260, nil
    local seen = ask("GetFirstRef", nil, { ACTORS, 1, 0 })
    while type(seen) == "table" and seen.form do
        local ref = seen.form
        if ref ~= PLAYER and ref ~= mine and ask("GetIsID", ref, { { form = PLAYER_BASE } }) == 1 and ask("GetDisabled", ref) == 0 then
            local at = vec(ask("GetPos", ref, { "X" }) or 0, ask("GetPos", ref, { "Y" }) or 0, ask("GetPos", ref, { "Z" }) or 0)
            if length(at - near) < best then
                best, found = length(at - near), ref
            end
        end
        seen = ask("GetNextRef")
    end
    return found
end

--- The engine brings the host's people here by its own ways, later than our reports. How much later shows while they move:
--- the copy is then drawn as late as they are, so that they stay on it.
local function keep_time(copy, dt, ref, at)
    local speed = vector.dot(copy.speed, copy.speed)
    if speed < 150 * 150 then
        return
    end
    local is = vec(ask("GetPos", ref, { "X" }) or 0, ask("GetPos", ref, { "Y" }) or 0, ask("GetPos", ref, { "Z" }) or 0)
    if length(is - at) < 600 then
        local by = vector.dot(at - is, copy.speed) / speed -- seconds
        copy.late, copy.off = math.clamp(copy.late + by * math.min(1, 3 * dt), LEAST, MOST), length(at - is)
    end
end

local function show_people(copy, dt, centre, origin, right, ahead, up, angle, aim, mine)
    local new = copy.new
    if not new.seated or (copy.mate and new.driver ~= copy.mate.driver) or (copy.helper and new.gunner ~= copy.helper.ref) then
        let_go(copy)
    end
    if not new.seated then
        return
    end
    if clock > copy.looked and not (copy.mate and copy.helper) then
        copy.looked = clock + 1
        if not copy.mate then
            local ref = find_mate(copy, centre, mine)
            if ref then
                copy.mate = { ref = ref, driver = new.driver, pose = anim.play(ref, SIT, 200, 0, 1, true) }
                log.info(string.format("%s: player's body %08X at the wheel, pose %s", CAR.id, ref, tostring(copy.mate.pose ~= nil)))
            end
        end
        if not copy.helper and new.gunner ~= 0 and new.gunner < 0xFF800000 then
            copy.helper = { ref = new.gunner, stay = true, pose = anim.play(new.gunner, if CAR.gunner_seat then SIT else STAND, 200, 0.2, 1, true) }
        end
    end
    if copy.mate then
        Driver.hold(copy.name .. "mate", copy.mate.ref, CAR, centre, right, ahead, up, angle, false, true)
        keep_time(copy, dt, copy.mate.ref, Driver.feet(CAR, centre, right, ahead, up))
    end
    if copy.helper then
        Gunner.hold(copy.name .. "helper", copy.helper, dt, origin, right, ahead, up, aim.yaw, aim.pitch, new.down)
    end
end

--- In the engine's own steps: keeps its bodies with the copies.
function Together.step(dt)
    clock += dt
    heard = 0
    if not listening then
        listening = true
        events_v03.subscribe("net-message")
        events_v03.subscribe("peer-left")
    end
    for peer, text in mail do
        open_mail(peer, text)
    end
    mail = {}
    for _, text in if guest then {} else fired do
        for key, x, y, z, a, b, c in string.gmatch(text, "(%S+) (%S+) (%S+) (%S+) (%S+) (%S+) (%S+)") do
            local at, d = vec(tonumber(x) or 0, tonumber(y) or 0, tonumber(z) or 0), vec(tonumber(a) or 0, tonumber(b) or 0, tonumber(c) or 0)
            if length(d) > 0.9 then
                Weapons.fire_for(key, at, d)
            end
        end
    end
    fired = {}
    if #shots > 0 then
        coop_net.send_to_host(SHOTS, table.concat(shots, " "), true)
        shots = {}
    end
    Weapons.settle(dt)
    for peer, copy in copies do
        if clock - copy.heard > GONE then
            put_away(copy)
            copies[peer] = nil
        elseif copy.handle and copy.pos then
            local state = vehicles.get_vehicle_state(copy.handle)
            local steps = state and Physics.count_steps(copy.follow, state, dt)
            if steps then
                Physics.apply(copy.handle, (Physics.follow(copy.follow, state, copy.pos, copy.turn, steps)))
            end
        end
    end
end

--- Once a frame. `mine` is the stand-in at the wheel of the player's own.
function Together.show(dt, world, feet, mine)
    for _, copy in copies do
        local new = copy.new
        local pos, turn, wheels, angle, aim = pose_now(copy)
        copy.pos, copy.turn = pos, turn
        if new.world ~= world or length(pos - feet) > FAR or not tools.keys_of(new.look) then
            put_away(copy)
            continue
        end
        if copy.handle and (copy.look ~= new.look or not vehicles.get_vehicle_state(copy.handle)) then
            copy.waited = (copy.waited or 0) + 1
            if copy.look ~= new.look or copy.waited > 120 then
                put_away(copy)
            end
        end
        if not copy.handle then
            tools.define(new.look)
            copy.handle = vehicles.spawn_vehicle(tools.kind_of(new.look), table_of(pos), turn)
            copy.look, copy.follow, copy.waited = new.look, {}, 0
        end
        local state = copy.handle and vehicles.get_vehicle_state(copy.handle)
        if not state then
            continue
        end
        copy.waited = 0
        local off, way = Physics.between(state, pos, turn)
        local _, _, high = Physics.axes(way)
        vehicles.set_part_transform(copy.handle, "car", table_of(off - high * tools.height()), way, { x = 1, y = 1, z = 1 })
        tools.pose_parts(copy.handle, wheels, angle, new.stand)

        local right, ahead, up = Physics.axes(turn)
        local centre = pos - up * Physics.LIFT
        local origin = centre - up * Physics.com_height()
        if copy.guns and (copy.guns.front ~= new.front or copy.guns.turret ~= new.turret) then
            Weapons.drop_copy(copy.guns)
            copy.guns = nil
        end
        copy.guns = copy.guns or Weapons.copy(new.front, new.turret)
        Weapons.show_copy(copy.guns, dt, origin, right, ahead, up, aim, new.spin, new.fired, copy.mate and copy.mate.ref)
        show_people(copy, dt, centre, origin, right, ahead, up, angle, aim, mine)
        copy.lamp = tools.shine(copy.lamp, new.lights, centre, ahead, up, copy, angle)
    end
end

--- For the log.
function Together.report(): string
    local out = {}
    for peer, copy in copies do
        local p = copy.pos or vec(0, 0, 0)
        table.insert(out, string.format("player %d at %.0f,%.0f,%.0f heard %.2f s ago, shown %.2f s late, people off by %.0f guns=%s/%s mate=%s helper=%s", peer, p.x, p.y, p.z, clock - copy.heard, copy.late, copy.off or 0,
            copy.new.front, copy.new.turret, tostring(copy.mate and copy.mate.ref), tostring(copy.helper and copy.helper.ref)))
    end
    return if #out > 0 then table.concat(out, "; ") else "none"
end
