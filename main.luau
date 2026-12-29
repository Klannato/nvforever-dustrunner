-- The Dustrunner: a car to drive around the wasteland. No plugin and no quest needed.
--
-- car.luau      the model's measurements, written by vehicle-tools
-- physics.luau  how it moves
-- driver.luau   the player seen at the wheel
-- weapons.luau  the guns: where they sit and point, and what their shots do
-- together.luau showing the other players' vehicles, and them yours
-- main.luau     calling it, getting in and out, the camera, sound, lights and saves
--
-- To drive another model, replace assets/ and car.luau (see README.md).
-- Nothing below knows what the car looks like.

local PLAYER = 0x14
local vec, dot, length = vector.create, vector.dot, vector.magnitude
local clamp = math.clamp
local REACH = 170 -- how close to its body you must stand to use the car
local LIFT = Physics.LIFT
local CRAWL = 10 * 0.44704 * 70 -- how fast it goes with too much in the trunk
local MPH, KMH = 0.44704 * 70, 70 / 3.6 -- game units a second

local DEEP = 132 -- how far below the ground the player's own body then is: a little more than its height

local settings = {}
local origin_height = 0 -- the origin above the ground at rest

local car = nil -- { handle, mode, ... } while there is one
local seated = false
local player = { feet = vec(0, 0, 0), world = nil }
local demo = nil -- controls held by Dust_Drive instead of the keys
local asked_again = 0 -- until when a second press of the call key moves the car
local clock = 0
local world_check = 0 -- when to ask again which world the player is in
local firing_test = nil -- the triggers held by Dust_Fire
local aim_test = 0 -- until when Dust_Aim keeps the camera on an enemy
local on_pad = false -- the player is using a controller, as far as can be told
-- What the screen says. The Dustrunner HUD mod, when installed, draws it in the game's own font;
-- without it, it is drawn here, in the only font a code mod has. A code mod and a script can only
-- share the game's globals, so the two talk through one that nothing in the game uses: a number
-- above 0 from here says what to draw, and the HUD mod answers -1, or -2 while the crosshair is on
-- something that needs the same buttons.
local lines = { prompt = "", hint = "", speed = "" }
local SIGNAL = forms.resolve("FalloutNV.esm", 0xA080C) -- PortableTurretDamage
local hud_answered = -10 -- when it last did
local spoke = false -- whether it said anything in the last frame
local hud_wait = 0 -- for how long there has been something to draw and no answer
local aiming = false
-- The boost: BOOST_TIME seconds of it, back in BOOST_REFILL.
local BOOST_TIME, BOOST_REFILL, BOOST_LEAST = 3, 8, 0.15
local boost = { left = 1, on = false, held = false, began = 0, try = 0 }
local usual = true -- the buttons are the usual ones, which are all that the HUD mod can name

local function tell(text)
    ui.show_message(text)
end

--- A controller button as it is printed on the controller: "PadDpadLeft" is "D-Pad Left".
local function button(bind: string): string
    local name = string.gsub(bind, "^[Pp]ad", "")
    local way = string.match(name, "^[Dd]pad(%a+)$")
    return if way then "D-Pad " .. way else name
end

--- What to press, in words, on whichever the player is using.
local function press_for(name: string): string
    if on_pad and settings.pad[name] then
        return button(settings.pad[name])
    end
    local key = settings.keys[name]
    return if string.match(string.lower(key), "^[lr]shift$") then "Shift" else key
end

--- "Y) Drive   X) Trunk", as the game writes its own.
local function prompts(list): string
    local out = {}
    for i, pair in list do
        out[i] = press_for(pair[1]) .. ") " .. pair[2]
    end
    return table.concat(out, "   ")
end

--- 0.10.1 does not say whether the player uses a controller, but the axes give it away: keys
--- move by whole ones and a stick seldom does, and a stick never looks further than 1, which
--- a mouse soon does.
local function notice_device()
    if math.abs(input.axis("look-x") or 0) > 1 or math.abs(input.axis("look-y") or 0) > 1 then
        on_pad = false
    elseif (input.axis("move-x") or 0) % 1 ~= 0 or (input.axis("move-y") or 0) % 1 ~= 0 then
        on_pad = true
    end
end

local function table_of(v)
    return { x = v.x, y = v.y, z = v.z }
end

local function key(name, fallback)
    local text = config.get_text(name)
    return if text and text ~= "" then text else fallback
end

local function release(handle)
    if handle then
        mod_scope.release_handle(handle)
    end
    return nil
end

-- --- where the player is ---------------------------------------------------------
--- The worldspace's form, or 0 indoors.
local function current_world(): number
    if script.call("IsInInterior", PLAYER) == 1 then
        return 0
    end
    local world = script.call("GetParentWorldspace", PLAYER)
    return if type(world) == "table" then world.form else 0
end

local function player_view()
    local angle = math.rad(tonumber(script.call("GetAngle", PLAYER, { "Z" })) or 0)
    return vec(math.sin(angle), math.cos(angle), 0)
end

-- --- the car's life ----------------------------------------------------------------
-- A look is a colour, a pattern and a wear from colours.luau, as one number: the colour's place there,
-- 100 for each pattern after the first and 10000 for each wear after the first. The first four colours are
-- those of older versions, whose saves so still mean the same. A model without paint has one look.
local paint = PAINT
local defined = {}

--- The keys of a look, or nil if there is no such look.
local function keys_of(look: number): { string }?
    if not paint then
        return if look == 1 then {} else nil
    end
    local colour, pattern, wear = paint.colours[look % 100], paint.patterns[look // 100 % 100 + 1], paint.wears[look // 10000 + 1]
    return if look % 1 == 0 and colour and pattern and wear then { colour.key, pattern.key, wear.key } else nil
end

local function asset_of(look: number): string
    return if paint then "assets/" .. table.concat(keys_of(look), "_") .. ".gltf" else CAR.asset
end

--- The engine's name for the car in a look. Those of older versions keep the names their saves know.
local function kind_of(look: number): string
    return if look == 1 then "car" else "car_" .. (if look < 100 then keys_of(look)[1] else table.concat(keys_of(look), "_"))
end

--- Tells the engine of a look, the first time it is wanted.
local function define(look: number)
    if defined[look] then
        return
    end
    defined[look] = true
    local seat = CAR.seat or { x = -19, y = -8, z = 40 }
    -- The engine keeps a box of 96 by 180 around every car, which does not turn with it. A spot
    -- that touches it counts as blocked, and with both doors blocked the player lands on the
    -- roof; 140 is clear of the box whichever way the car faces.
    local doors = math.max(-CAR.hull_min.x + 36, CAR.hull_max.x + 36, 140)
    local ok, problem = vehicles.define_vehicle({
        vehicle_key = kind_of(look),
        name = CAR.name,
        asset = asset_of(look),
        drive_kind = "wheeled",
        mass = Physics.MASS,
        half_extents = { x = 2, y = 2, z = 2 },
        com_offset = { x = 0, y = 0, z = -LIFT },
        wheels = {},
        seats = {
            {
                role = "driver",
                local_pos = { x = seat.x, y = seat.y, z = seat.z - origin_height },
                exit_offset = { x = -doors, y = seat.y, z = 10 - origin_height },
            },
            { -- the copy of the player that is seen at the wheel (driver.luau)
                role = "passenger",
                local_pos = { x = seat.x, y = seat.y, z = seat.z - origin_height },
                exit_offset = { x = -doors, y = seat.y, z = 10 - origin_height },
            },
            { -- a companion at the turret (gunner.luau)
                role = "gunner",
                local_pos = if CAR.gunner_seat then { x = CAR.gunner_seat.x, y = CAR.gunner_seat.y, z = CAR.gunner_seat.z - origin_height }
                    else { x = 0, y = if CAR.bed then CAR.bed.min.y else seat.y, z = (if CAR.bed then CAR.bed.min.z else seat.z) - origin_height },
                exit_offset = { x = doors, y = seat.y, z = 10 - origin_height },
            },
            { -- the player when others are there: their games stand the player's own body on the seat, where only the copy should be seen
                role = "driver",
                local_pos = { x = seat.x, y = seat.y, z = -DEEP - origin_height },
                exit_offset = { x = -doors, y = seat.y, z = 10 - origin_height },
            },
            { -- a guest of the host alone, whose game sits this body down
                role = "driver",
                local_pos = { x = seat.x, y = seat.y + Driver.BACK, z = seat.z - Driver.DROP - origin_height },
                exit_offset = { x = -doors, y = seat.y, z = 10 - origin_height },
            },
        },
        trunk_capacity = 300, -- only for what an old save has in it
        tuning = { linear_drag = 0, angular_drag = 0 },
    })
    if not ok then
        log.error(CAR.id .. ": the engine refused the car: " .. tostring(problem and problem.message))
    end
end

local function remember()
    if not car then
        storage.remove("car")
        return
    end
    local p, q = car.home, car.home_turn
    local numbers = { p.x, p.y, p.z, q.x, q.y, q.z, q.w, car.world, if seated then 1 else 0, if car.old_trunk then 1 else 0, car.colour }
    for i, n in ipairs(numbers) do
        numbers[i] = string.format("%.5f", n)
    end
    storage.set("car", table.concat(numbers, " "))
end

local function show_model(shown)
    local size = if shown then 1 else 0.001
    vehicles.set_part_transform(car.handle, "car", { x = 0, y = 0, z = -origin_height }, nil, { x = size, y = size, z = size })
    car.shown, car.drawn = shown, nil
end

--- Draw the model at a pose (an origin and a turn) that is not quite the engine's.
local function draw_at(state, pose)
    local off, turn = Physics.between(state, pose.pos, pose.turn)
    local _, _, up = Physics.axes(turn)
    vehicles.set_part_transform(car.handle, "car", table_of(off - up * origin_height), turn)
end

local function put(pos, turn, world, colour): boolean
    colour = if colour and keys_of(colour) then colour else 1
    define(colour)
    local handle, problem = vehicles.spawn_vehicle(kind_of(colour), table_of(pos), turn)
    if not handle then
        log.error(CAR.id .. ": the engine would not make the car: " .. tostring(problem and problem.message))
        return false
    end
    car = {
        handle = handle, mode = "loose", world = world, colour = colour, home = pos, home_turn = turn, still = 0, upset = 0,
        follow = {}, last = nil, waited = 0, dust = {}, controls = { throttle = 0, steer = 0, brake = 1, handbrake = true },
        travelled = 0, clearance = 0, highest = 0, top = 0, knocks = 0, astray = 0, lag = 0, body = Physics.stand(pos, turn),
    }
    boost.left, boost.on = 1, false
    show_model(true)
    remember()
    log.info(string.format("%s: parked at %.0f %.0f %.0f", CAR.id, pos.x, pos.y, pos.z))
    return true
end

local function drop_effects()
    if car then
        for i, emitter in car.dust do
            car.dust[i] = release(emitter)
        end
        car.lamp = release(car.lamp)
        car.glow = release(car.glow)
    end
end

local function remove()
    drop_effects()
    Weapons.put_away()
    release(car.handle)
    car = nil
end

--- The ground under a car standing at `centre`, side on to `out`: middle, up and ahead, or
--- nil where it is too steep, too rough, out of reach or something stands in the way.
local function try_spot(feet, out, away)
    local half_x, half_y = CAR.hull_max.x + 10, math.max(CAR.hull_max.y, -CAR.hull_min.y) + 10
    local right, ahead = out, vec(-out.y, out.x, 0) -- the driver's door is on this side
    local centre = feet + out * away
    local rays = { { feet + vec(0, 0, 100), centre + vec(0, 0, 100) } }
    for _, k in { { 0, 0 }, { -1, 1 }, { 1, 1 }, { -1, -1 }, { 1, -1 } } do
        local at = centre + right * (k[1] * half_x) + ahead * (k[2] * half_y)
        table.insert(rays, { at + vec(0, 0, 230), at - vec(0, 0, 330) })
    end
    local hits = Physics.look(rays)
    if not hits or hits[1] then
        return nil
    end
    local ground = {}
    for i = 2, 6 do
        if not hits[i] then
            return nil
        end
        ground[i - 1] = hits[i][1]
    end
    local across = (ground[3] - ground[2]) + (ground[5] - ground[4])
    local along = (ground[2] - ground[4]) + (ground[3] - ground[5])
    local up = vector.normalize(vector.cross(across, along))
    local middle = (ground[2] + ground[3] + ground[4] + ground[5]) / 4
    local bump = ground[1].z - middle.z
    local twist = math.abs(ground[2].z + ground[5].z - ground[3].z - ground[4].z)
    if up.z < 0.85 or math.abs(bump) > 25 or twist > 50 or math.abs(middle.z - feet.z) > 130 then
        return nil
    end

    -- Nothing may stand in the space the body will fill. The lines are close enough
    -- together to find a fence post.
    local lines = {}
    local function line(at, way)
        table.insert(lines, { middle + at - way, middle + at + way })
    end
    for i = -6, 6 do
        line(right * (i / 6 * half_x) + up * 45, ahead * half_y)
    end
    for i = -12, 12 do
        line(ahead * (i / 12 * half_y) + up * 45, right * half_x)
    end
    for i = -2, 2 do
        line(right * (i / 2 * half_x) + up * 100, ahead * half_y)
    end
    for _, blocked in Physics.look(lines) or {} do
        if blocked then
            return nil
        end
    end
    return middle + up * math.max(0, bump), up, ahead
end

local AWAY, AROUND = { 230, 330, 430 }, { 0, 25, -25, 50, -50, 80, -80, 115, -115, 150, -150, 180 }
local search = nil -- { feet, view, world, tried } while looking for a place to park

--- Try a few places a frame: a script may only do so much at once.
local function look_for_spot()
    for _ = 1, 3 do
        local n = search.tried
        if n >= #AWAY * #AROUND then
            search = nil
            tell("No room for the " .. CAR.name .. " here. Try somewhere flatter and more open.")
            return
        end
        search.tried = n + 1
        local turn = math.rad(AROUND[n % #AROUND + 1])
        local c, s, view = math.cos(turn), math.sin(turn), search.view
        local out = vec(view.x * c + view.y * s, view.y * c - view.x * s, 0)
        local ground, up, ahead = try_spot(search.feet, out, AWAY[n // #AROUND + 1])
        if ground then
            local pos, rot = Physics.rest_pose(ground, up, ahead)
            local colour = if car then car.colour else 1
            if car then
                remove()
            end
            put(pos, rot, search.world, colour)
            search = nil
            return
        end
    end
end

local COMPASS = { "north", "northeast", "east", "southeast", "south", "southwest", "west", "northwest" }

local function call_car(indoors): boolean
    if seated or search or build then
        return false
    end
    local world = current_world()
    if world == 0 and indoors ~= 1 then
        tell("There is no room for the " .. CAR.name .. " in here.")
        return false
    end
    if car and clock > asked_again then
        asked_again = clock + 8
        if car.old_trunk then
            tell("Empty the " .. CAR.name .. "'s trunk first: bringing it here now loses what is in it. Press again to go ahead.")
            return false
        end
        if car.world == world then
            local way = car.home - player.feet
            local point = COMPASS[math.floor(math.deg(math.atan2(way.x, way.y)) / 45 + 0.5) % 8 + 1]
            local metres = math.floor(length(vec(way.x, way.y, 0)) / 70 + 0.5)
            tell(string.format("The %s is %d m to the %s. Press again to bring it here.", CAR.name, metres, point))
        else
            tell(string.format("The %s is parked in another part of the world. Press again to bring it here.", CAR.name))
        end
        return false
    end
    asked_again = 0
    search = { feet = player.feet, view = player_view(), world = world, tried = 0 }
    return true
end

-- --- the trunk ---------------------------------------------------------------------------
-- All vehicles have one trunk between them: TRUNK, an empty metal box of the game's own, in a room that
-- no door leads to and that nothing else uses. It is part of your save like any other box, so whatever is in
-- it keeps its condition and its weapon mods, and no vehicle has to be there for it to be kept.
--
-- A code mod can neither weigh a box nor rename it. The HUD mod does both, asked through another
-- global that nothing uses: Loop.gek describes it.
local TRUNK = forms.resolve("FalloutNV.esm", 0x0FD6E6)
-- The weapons on the screen: PersuasionFailureMod and SpeechFailureMod, leftovers too. Loop.gek of the HUD mod
-- says what they mean. Out of the car they hold what they always held.
local FRONT_SIGNAL, TURRET_SIGNAL, NO_WEAPON = forms.resolve("FalloutNV.esm", 0x018F95), forms.resolve("FalloutNV.esm", 0x018F94), -10
local BOX_SIGNAL = forms.resolve("FalloutNV.esm", 0x038AF0) -- CG03TestValue
local trunk = { station = 0, checked = 0, asked = false, opening = 0, open = false, weight = 0, heavy = false }

--- The most it should hold, in pounds, or 0: only in the game's Hardcore mode, and only if one is set.
local function trunk_limit(): number
    local limit = if trunk.station > 0 then trunk.station else settings.trunk_limit
    return if limit > 0 and script.call("IsHardcore") == 1 then limit else 0
end

--- Over the limit the vehicle only crawls, as you do when you carry too much.
local function mind_trunk()
    if trunk.opening > 0 then
        trunk.opening -= 1
        if trunk.opening == 0 then
            script.call("Activate", TRUNK, { { form = PLAYER }, 1 })
            trunk.open = true -- the clock stands still until its menu closes
        end
        return
    end
    if trunk.asked then
        local weight = globals.get(BOX_SIGNAL)
        if weight >= 0 then
            local limit = trunk_limit()
            local heavy = limit > 0 and weight > limit
            if heavy and (trunk.open or not trunk.heavy) then
                tell(string.format("The trunk is too heavy: %.0f of %.0f lbs. The %s can only crawl.", weight, limit, CAR.name))
            elseif limit > 0 and trunk.open then
                tell(string.format("Trunk: %.0f of %.0f lbs.", weight, limit))
            end
            trunk.asked, trunk.open, trunk.weight, trunk.heavy = false, false, weight, heavy
        end
    elseif trunk.open or clock > trunk.checked then
        trunk.checked = clock + 2 -- another vehicle may have filled it, or Hardcore been turned on
        if trunk.open or trunk_limit() > 0 then
            trunk.asked = true
            globals.set(BOX_SIGNAL, -3)
        else
            trunk.heavy = false
        end
    end
end

-- --- vehicle stations --------------------------------------------------------------------
-- Another code mod can have the car built on a spot of its choosing. It calls, with numbers in text:
--   colours, patterns, wears ""       -> "Rust|Olive Drab|...", or "" from a car without paint
--   state     ""                      -> "<look, or 0 without a car> <always 0> <1 if driving>"
--   trunk_limit "<pounds>"            -> "ok"; more than 0 comes before the car's own setting
--   menu      "1" or "0"             -> "ok"; between the two the car leaves the buttons and the screen alone
--   fronts, turrets ""                -> "none|guns|..." the weapons it can carry, or "" if none (weapons.luau)
--   build     "x y z heading look [front turret]" -> "ok", or "blocked", "driving", "busy" or "indoors"
--   remove    ""                      -> "ok", or "driving"; takes the car away, for when another is built instead
-- Once one has asked for the colours, the call key no longer works, unless call_anywhere is on.
local station = false
local menu_open = false
local build = nil -- { pos, rot, world, colour, left, ghost, sparks, light } while one is being built
local BUILD_TIME = 2.2

local function drop_build()
    if build then
        release(build.ghost)
        release(build.sparks)
        release(build.light)
        build = nil
    end
end

local function start_build(x, y, z, heading, colour, front, turret): string
    if seated then
        return "driving"
    elseif build or search then
        return "busy"
    end
    local world = current_world()
    if world == 0 then
        return "indoors"
    end
    local a = math.rad(heading)
    local ground, up, ahead = try_spot(vec(x, y, z), vec(math.cos(a), -math.sin(a), 0), 1)
    if not ground then
        return "blocked"
    end
    if car then
        remove()
        remember()
    end
    local pos, rot = Physics.rest_pose(ground, up, ahead)
    build = { pos = pos, rot = rot, ground = ground, world = world, colour = colour, left = BUILD_TIME, front = front, turret = turret }
    build.ghost = vfx.spawn_mesh_instance({
        asset = asset_of(colour), tint = { r = 0.02, g = 0.22, b = 0.9 },
        transform = { translation = table_of(ground), rotation = rot, scale = 0.05 },
    })
    build.sparks = vfx.spawn_particle_emitter({
        anchor = { world = table_of(ground + vec(0, 0, 20)) }, rate = 90, lifetime = 0.9, size_start = 5, size_end = 1,
        velocity = { x = 0, y = 0, z = 110 }, spread_angle = 0.35, gravity = 0, emit_radius = 95, alpha = 0.9, additive = true,
        color_start = { r = 0.4, g = 0.8, b = 1 }, color_end = { r = 0.1, g = 0.3, b = 1 },
    })
    build.light = vfx.spawn_dynamic_light({
        kind = "point", anchor = { world = table_of(ground + vec(0, 0, 120)) }, color = { r = 0.35, g = 0.7, b = 1 },
        intensity = 4000, radius = 500,
    })
    return "ok"
end

local function go_on_building(dt)
    build.left -= dt
    if build.left > 0 then
        local done = 1 - build.left / BUILD_TIME
        local size = 0.05 + 0.95 * math.min(1, done * 1.25) ^ 0.5
        local flicker = 0.985 + 0.015 * math.sin(build.left * 70)
        if build.ghost then
            vfx.update_mesh_instance(build.ghost, { translation = table_of(build.ground), rotation = build.rot, scale = size * flicker }, true)
        end
        return
    end
    local b = build
    drop_build()
    if put(b.pos, b.rot, b.world, b.colour) then
        Weapons.fit(b.front, b.turret)
        vfx.burst_particles({
            anchor = { world = table_of(b.ground + vec(0, 0, 45)) }, burst_count = 60, lifetime = 0.7, size_start = 6, size_end = 1,
            velocity = { x = 0, y = 0, z = 90 }, spread_angle = 1.5, gravity = -200, emit_radius = 80, alpha = 0.9, additive = true,
            color_start = { r = 0.6, g = 0.9, b = 1 }, color_end = { r = 0.1, g = 0.3, b = 1 },
        })
    end
end

local function answer_station(_caller, name, payload)
    if name == "colours" or name == "patterns" or name == "wears" then
        station = true
        local names = {}
        for i, item in if paint then paint[name] else {} do
            names[i] = item.name
        end
        return table.concat(names, "|")
    elseif name == "fronts" or name == "turrets" then
        return Weapons.offers(if name == "fronts" then "front" else "turret")
    elseif name == "state" then
        return string.format("%d 0 %d", if car then car.colour else 0, if seated then 1 else 0)
    elseif name == "trunk_limit" then
        trunk.station = tonumber(payload) or 0
        return "ok"
    elseif name == "menu" then
        menu_open = payload == "1"
        return "ok"
    elseif name == "build" then
        local n = {}
        local words = string.split(tostring(payload), " ")
        for i = 1, 5 do
            table.insert(n, tonumber(words[i]))
        end
        if #n ~= 5 or not keys_of(n[5]) then
            return "bad request"
        end
        return start_build(n[1], n[2], n[3], n[4], n[5], words[6], words[7])
    elseif name == "remove" then
        if seated then
            return "driving"
        end
        drop_build()
        search = nil
        if car then
            remove()
            remember()
        end
        return "ok"
    end
    return nil, "no such function"
end

-- --- getting in and out --------------------------------------------------------------
local hud = {}

local function hud_text(name, text, spec)
    local shown = hud[name]
    if text == nil then
        if shown then
            release(shown.handle)
            hud[name] = nil
        end
    elseif not shown or shown.text ~= text then
        spec.text, spec.shadow, spec.z_order = text, true, 12
        if shown then
            hud_overlay.update_text(shown.handle, spec)
            shown.text = text
        else
            hud[name] = { handle = hud_overlay.draw_text(spec), text = text }
        end
    end
end

--- What is left of the boost, from 0 to 1; nil takes the bar away.
local function hud_bar(value)
    local shown = hud.boost
    if value == nil then
        if shown then
            release(shown.handle)
            hud.boost = nil
        end
        return
    end
    value = math.floor(value * 40 + 0.5) / 40
    if shown and shown.value == value then
        return
    end
    local spec = {
        x = 0.86, y = 0.815, w = 0.08, h = 0.008, value = value, z_order = 12,
        fill = { r = 1, g = 0.76, b = 0.3, a = 1 }, bg = { r = 0, g = 0, b = 0, a = 0.5 },
    }
    if shown then
        hud_overlay.update_bar(shown.handle, spec)
        shown.value = value
    else
        hud.boost = { handle = hud_overlay.draw_bar(spec), value = value }
    end
end

--- Where to start a line of text to centre it (0.10.1 draws every `align` from the left).
local function middle(text): number
    return 0.5 - 0.004 * #(text or "")
end

local AMBER = { r = 1, g = 0.76, b = 0.3, a = 1 }

-- Vehicles do not know of each other, so with two in reach both would answer the same button, and one that is parked would
-- talk over the one you drive. They settle it through another global that nothing in the game uses: the closest writes how far
-- off it is, 0 with you in it, and a count that goes on, so that a number left over from a save means nothing.
local TURN_SIGNAL = forms.resolve("FalloutNV.esm", 0x035C51) -- CG04WeaponCount
local turn = { rank = 0, beat = 0, wrote = -1, seen = -1, rival = 0, heard = -10 }
for i = 1, #CAR.id do
    turn.rank = (turn.rank * 7 + string.byte(CAR.id, i)) % 97
end

--- Whether it is this one's turn, `far` units away from the player.
local function my_turn(far): boolean
    local now = globals.get(TURN_SIGNAL)
    if now ~= turn.wrote and now ~= turn.seen then
        turn.seen, turn.rival, turn.heard = now, math.floor(now / 1000), clock
    end
    local claim = math.floor(math.min(far, 99)) * 100 + turn.rank
    if far > 0 and clock - turn.heard < 0.25 and turn.rival < claim then
        return false
    end
    turn.beat = (turn.beat + 1) % 1000
    turn.wrote = claim * 1000 + turn.beat
    globals.set(TURN_SIGNAL, turn.wrote)
    return true
end

--- How far the player is from its side, or nil when that is out of reach.
local function distance()
    if menu_open or not car or not car.shown or car.astray > 0 or seated then
        return nil
    end
    local right, ahead, up = Physics.axes(car.home_turn)
    local from = player.feet - (car.home - up * origin_height)
    local x, y, z = dot(from, right), dot(from, ahead), dot(from, up)
    local lo, hi = CAR.hull_min, CAR.hull_max
    local far = length(vec(x - clamp(x, lo.x, hi.x), y - clamp(y, lo.y, hi.y), 0))
    return if far < REACH and math.abs(z) < 150 then far else nil
end

local function near(): boolean
    local far = distance()
    return far ~= nil and my_turn(1 + far * 98 / REACH)
end

local engine_sound, boost_sound = nil, nil
local view = { yaw = 0, pitch = 0, turned = 0, distance = 0, room = 1, boost = 0 }

local function set_seated(now)
    seated = now
    car.controls.throttle, car.controls.steer = 0, 0
    if now then
        my_turn(0)
        car.mode, car.still, car.spot = "loose", 0, nil
        car.hint_until = clock + 10
        local _, ahead = Physics.axes(car.home_turn)
        view.yaw, view.pitch, view.turned, view.room = math.atan2(ahead.x, ahead.y), 0, 0, 1
        Driver.sit(car.handle, 1)
        engine_sound = audio.attach_sound_to_ref({ asset = "assets/audio/engine.wav" }, PLAYER, 0.4, 0.7, 200, 3000, true)
    else
        demo, boost.on, boost.try = nil, false, 0
        if boost_sound then
            audio.stop_sound_fade(boost_sound, 200)
            boost_sound = nil
        end
        Gunner.leave()
        Driver.leave()
        car.controls.brake, car.controls.handbrake = 1, true
        camera.clear_layer("drive")
        if engine_sound then
            audio.stop_sound_fade(engine_sound, 350)
            engine_sound = nil
        end
        for _, name in { "speed", "hint" } do
            hud_text(name, nil)
        end
        hud_bar(nil)
    end
    remember()
end

local function enter(from_anywhere): boolean
    if seated or not car or not car.shown or car.astray > 0 or not (from_anywhere or near()) then
        return false
    end
    car.place = Together.seat()
    if not vehicles.mount_actor(car.handle, car.place, PLAYER) then
        return false
    end
    set_seated(true)
    log.info(CAR.id .. ": got in")
    return true
end

local function leave(): boolean
    if not car or not seated then
        return false
    end
    if car.speed and math.abs(car.speed) > 350 then
        tell("Slow down first.")
        return false
    end
    vehicles.dismount_actor(car.handle, PLAYER)
    set_seated(false)
    log.info(CAR.id .. ": got out")
    return true
end

local function open_trunk(): boolean
    if not car or not (seated or near()) or math.abs(car.speed or 0) > 60 then
        return false
    end
    if car.old_trunk then -- it was filled while every vehicle still had its own
        car.old_trunk = false
        remember()
        tell("This is the old trunk, open for the last time. Take everything out: all vehicles share a new one.")
        return vehicles.open_vehicle_trunk(car.handle) == true
    end
    if trunk.opening == 0 then
        globals.set(BOX_SIGNAL, -1)
        trunk.asked, trunk.opening = false, 3 -- the frames it takes the HUD mod to put a name on it
    end
    return true
end

-- --- every frame ----------------------------------------------------------------------
--- Hold the key for as long as the boost should last. Holding a stick in while steering with it
--- is awkward, so there a quick click also starts it, and it lasts until it is used up, the car
--- brakes or a second click.
local function mind_boost(dt)
    local b, c = boost, car.controls
    local stick = input.is_pressed(CAR.id .. ".pad.boost") or false
    local held = seated and (stick or input.is_pressed(CAR.id .. ".boost") or clock < b.try) or false
    if held and not b.held then
        b.began, b.stick = clock, stick
        b.on = not b.on and b.left >= BOOST_LEAST and not trunk.heavy
    elseif b.held and not held and not (b.stick and clock - b.began < 0.3) then
        b.on = false
    end
    b.held = held
    if b.on and (b.left <= 0 or not seated or car.mode ~= "loose" or c.brake > 0 or c.handbrake) then
        b.on = false
    end
    b.left = clamp(b.left + (if b.on then -dt / BOOST_TIME else dt / BOOST_REFILL), 0, 1)
    if b.on and not boost_sound then
        boost_sound = audio.attach_sound_to_ref({ asset = "assets/audio/boost.wav" }, PLAYER, 0.55, 1, 200, 4000, true)
        car.shake = math.max(car.shake or 0, 0.25)
    elseif boost_sound and not b.on then
        audio.stop_sound_fade(boost_sound, 250)
        boost_sound = nil
    end
end

local function read_controls(state)
    local c = car.controls
    if demo then
        demo.left -= state.dt
        c.throttle, c.steer, c.brake, c.handbrake = math.max(demo.throttle, 0), demo.steer, 0, demo.handbrake
        if demo.throttle < 0 then
            c.throttle, c.brake = demo.throttle, 0
        end
        if demo.left <= 0 then
            demo = nil
            c.throttle, c.steer, c.brake, c.handbrake = 0, 0, 1, false
        end
        return
    end
    local go = input.axis("move-y") or 0
    c.steer = clamp(input.axis("move-x") or 0, -1, 1)
    c.handbrake = input.is_pressed(CAR.id .. ".handbrake") or input.is_pressed(CAR.id .. ".pad.handbrake") or false
    if input.is_pressed(CAR.id .. ".pad.brake") then
        go = -1
    elseif input.is_pressed(CAR.id .. ".pad.throttle") then
        go = 1
    elseif on_pad and math.abs(go) < math.max(0.4, math.abs(c.steer)) then
        go = 0 -- the stick is steering; it drives only when pushed well forward or back
    end
    c.throttle, c.brake = 0, 0
    local speed = car.speed or 0
    if go > 0.05 then
        if speed < -40 then c.brake = go else c.throttle = go end
    elseif go < -0.05 then
        if speed > 40 then c.brake = -go else c.throttle = go end
    elseif math.abs(speed) < 25 then
        c.brake = 1 -- stand still when nothing is pressed
    end
end

--- Which weapons are being fired. With only one fitted, both buttons fire it.
local function triggers(dt)
    local id, test = CAR.id, firing_test
    local front = input.is_pressed(id .. ".front") or input.is_pressed(id .. ".pad.front") or false
    local turret = input.is_pressed(id .. ".turret") or input.is_pressed(id .. ".pad.turret") or false
    if test and clock < test.til then
        front, turret = front or test.front, turret or test.turret
    end
    local any = seated and not menu_open and (front or turret)
    if Gunner.at_gun() then -- both your buttons are for the front one
        return { front = any and Weapons.has("front"), turret = Weapons.gunner_fires(dt) }
    elseif not any then
        return {}
    elseif Weapons.has("front") and Weapons.has("turret") then
        return { front = front, turret = turret }
    end
    return { front = true, turret = true }
end

local stalled = 0 -- how many frames in a row went by with the game's clock standing still
local deaf = false -- not asking for movement-tick, during a loading screen

--- Set the car down where it last stood well.
local function rescue(why)
    log.info(CAR.id .. ": " .. why .. "; back to where it last stood")
    car.mode, car.anchor, car.anchor_turn, car.upset = "fly", car.good or car.home, car.good_turn or car.home_turn, 0
end

--- Make the car anew where it should be.
local function replace()
    local pos, turn, world, board, lights, colour = car.anchor, car.anchor_turn, car.world, seated, car.lights, car.colour
    log.info(CAR.id .. ": stuck below the ground; put back")
    if seated then
        vehicles.dismount_actor(car.handle, PLAYER)
        set_seated(false)
    end
    remove()
    if put(pos, turn, world, colour) then
        car.board, car.lights = board, lights
    end
end

local function drive_step(span)
    local pos = Physics.origin(car.body)
    if car.mode == "loose" then
        -- On a slow computer the engine's body cannot keep up with a fast car, and the player is
        -- where that is.
        car.frame = (car.frame or span) + (span - (car.frame or span)) * 0.1
        car.controls.limit = if car.lag > Physics.LAG
            then math.max(0.9 * Physics.keeps_up(car.body.v, car.frame), length(car.body.v) * (1 - span * (car.lag - Physics.LAG) / 200))
            else nil
        if trunk.heavy then
            car.controls.limit = math.min(car.controls.limit or CRAWL, CRAWL)
        end
        local out = Physics.drive(car.body, car.controls, span)
        pos = Physics.origin(car.body)
        car.speed, car.on, car.slip, car.upright = out.speed, out.on, out.slip, out.upright
        car.top = math.max(car.top, math.abs(out.speed))
        if out.knock > 170 then
            car.knocks += 1
            car.shake = math.min(1, out.knock / 700)
            vfx.burst_particles({
                anchor = { world = table_of(out.knock_at) }, burst_count = 14, lifetime = 0.5, size_start = 4, size_end = 1,
                velocity = table_of(out.knock_face * 130 + vec(0, 0, 70)), spread_angle = 0.8, gravity = -380,
                color_start = { r = 1, g = 0.8, b = 0.4 }, color_end = { r = 0.9, g = 0.3, b = 0.1 },
                alpha = 0.9, additive = true, emit_radius = 5,
            })
        end
        -- Still means not having left a small spot for a while: speeds are jumpy at low frame rates.
        if not car.spot or length(pos - car.spot) > 4 then
            car.spot, car.still = pos, 0
        end
        car.still += span
        if out.on >= 3 and out.upright > 0.6 then
            car.good, car.good_turn, car.upset = pos, car.body.q, 0
            if car.still > 0.8 and not seated then
                car.mode, car.anchor, car.anchor_turn = "parked", pos, car.body.q
                car.home, car.home_turn = pos, car.body.q
                remember()
            end
        else
            car.upset += span
            if car.upset > 2.5 and car.still > 1 then
                -- On its side or roof: lift it, turn it over and let it down.
                local _, ahead = Physics.axes(car.body.q)
                if math.abs(ahead.z) > 0.9 then
                    ahead = vec(1, 0, 0)
                end
                car.mode, car.upset = "righting", 0
                car.anchor, car.anchor_turn = Physics.rest_pose(car.body.x - vec(0, 0, 10), vec(0, 0, 1), ahead)
                log.info(CAR.id .. ": righting itself")
            elseif car.upset > 9 then
                rescue("in the air for too long")
            end
        end
    else
        local off = 0
        if car.mode == "parked" then
            car.body = Physics.stand(car.anchor, car.anchor_turn)
        else
            off = Physics.carry(car.body, car.anchor, car.anchor_turn, span)
        end
        car.speed, car.on, car.slip, car.upright = 0, 4, 0, 1
        if car.mode ~= "parked" then
            car.upset += span
            if (off < 4 and car.upset > 0.7) or car.upset > 6 then
                car.mode, car.upset = "loose", 0
            end
        end
    end
end

--- Pull the engine's body after the car. Returns whether the car had to be made anew.
local function mind_body(state, dt)
    local steps = Physics.count_steps(car.follow, state, dt)
    if not steps then
        return false
    end
    local change
    change, car.lag = Physics.follow(car.follow, state, Physics.origin(car.body), car.body.q, steps)
    Physics.apply(car.handle, change)
    -- It drops during a loading screen, and the ground that comes back above it is solid
    -- from below. With things still in an old trunk and nobody on board, leave that to the player.
    car.astray = if car.lag > 1200 and not car.away then car.astray + steps * Physics.STEP else 0
    if car.astray > 1.5 and (seated or not car.old_trunk) then
        car.anchor, car.anchor_turn = Physics.origin(car.body), car.body.q
        replace()
        return true
    end
    return false
end

--- Which world the player is in, twice a second.
local function mind_place()
    if clock < world_check then
        return
    end
    world_check = clock + 0.5
    local world = current_world()
    if world ~= player.world then
        player.world = world
        log.debug(CAR.id .. ": the player is in world " .. tostring(world))
    end
end

--- The car stays in its own world: elsewhere it waits, unseen, high above its place.
local function mind_worlds()
    local world = player.world
    local away = world ~= car.world
    if away and not car.away then
        if seated then
            vehicles.dismount_actor(car.handle, PLAYER)
            set_seated(false)
        end
        car.away = true
        car.mode, car.anchor, car.anchor_turn = "parked", car.home + vec(0, 0, 3000), car.home_turn
        drop_effects()
        show_model(false)
    elseif car.away and not away then
        car.anchor = car.home
        car.away = false
    end
end

local function tick(dt)
    clock += dt
    stalled = 0
    if deaf then
        deaf = false
        events_v02.subscribe("movement-tick")
    end
    if search then
        look_for_spot()
    end
    if build then
        go_on_building(dt)
    end
    Together.step(dt)
    mind_place()
    if not car then
        return
    end
    local state = vehicles.get_vehicle_state(car.handle)
    if not state then
        car.waited += 1
        if car.waited > 120 then
            log.warn(CAR.id .. ": the engine no longer has the car")
            if seated then
                set_seated(false)
            end
            drop_effects()
            car = nil
        end
        return
    end
    car.waited, state.dt = 0, dt
    mind_worlds()
    mind_boost(dt)
    mind_trunk()
    if not car.shown and not car.away then
        if length(car.anchor - vec(state.pos.x, state.pos.y, state.pos.z)) < 4 then
            show_model(true)
        end
    end

    if seated and car.place ~= Together.seat() then -- someone came, or the last one left
        car.place = Together.seat()
        vehicles.dismount_actor(car.handle, PLAYER)
        if not vehicles.mount_actor(car.handle, car.place, PLAYER) then
            set_seated(false)
        end
    end
    if seated then
        read_controls(state)
        local c = car.controls
        c.boost = boost.on and c.brake == 0 and not c.handbrake
        if c.boost then
            c.throttle = 1
        end
    end
    drive_step(dt)
    local want = triggers(dt)
    if want.front or (want.turret and not Gunner.at_gun()) then
        view.turned = clock + 2.5 -- keep looking where you shoot
    end
    Weapons.step(dt, want, car.speed or 0)
    local now = Physics.origin(car.body)
    if car.last then
        car.travelled += length(vec(now.x - car.last.x, now.y - car.last.y, 0))
    end
    car.last, car.centre = now, car.body.x
    if car.mode == "loose" then
        car.home, car.home_turn = now, car.body.q
    end
    if mind_body(state, dt) then
        return
    end

    -- How high it is over the ground, and how much room the camera has.
    local back = view.back
    local rays = { { car.centre, car.centre - vec(0, 0, 4000) } }
    if seated and back then
        rays[2] = { view.target, view.target + back }
        if view.eye then
            rays[3] = { view.eye, view.eye + view.way * 12000 }
        end
    end
    local hits = Physics.look(rays)
    if hits then
        if hits[1] then
            car.clearance = car.centre.z - hits[1][1].z - Physics.com_height()
            car.highest = math.max(car.highest, car.clearance)
        end
        if rays[2] then
            local free = if hits[2] then clamp(length(hits[2][1] - view.target) / length(back) - 0.08, 0.5, 1) else 1
            view.room = if free < view.room then free else math.min(free, view.room + dt * 0.8)
        end
        view.wall = if rays[3] and hits[3] then hits[3][1] else nil
    end
end

-- --- what the player sees and hears, just after the engine has moved the car ------------
local function spin(axis, angle)
    local s = math.sin(angle / 2)
    return { x = axis.x * s, y = axis.y * s, z = axis.z * s, w = math.cos(angle / 2) }
end

local function times(a, b)
    return {
        x = a.w * b.x + a.x * b.w + a.y * b.z - a.z * b.y,
        y = a.w * b.y - a.x * b.z + a.y * b.w + a.z * b.x,
        z = a.w * b.z + a.x * b.y - a.y * b.x + a.z * b.w,
        w = a.w * b.w - a.x * b.x - a.y * b.y - a.z * b.z,
    }
end

local AXLE, DOWN = vec(1, 0, 0), vec(0, 0, 1)

--- `v` turned about an axis.
local function about(v, axis, angle)
    local s, c = math.sin(angle), math.cos(angle)
    return v * c + vector.cross(axis, v) * s + axis * (dot(axis, v) * (1 - c))
end

--- A motorcycle's: the front wheel goes round the steering head with the fork.
local function pose_two_wheels(handle, all, angle, stand)
    local axis = CAR.steering_axis
    axis = vec(axis.x, axis.y, axis.z)
    local fork = spin(axis, -angle)
    vehicles.set_part_transform(handle, "steering_wheel", nil, fork)
    for i = 1, 3, 2 do
        local at, front = CAR.wheels[i], i == 1
        local turn = spin(AXLE, -(all[i].spin + all[i + 1].spin) / 2)
        local move = vec(0, 0, clamp((all[i].height + all[i + 1].height) / 2, -5, 7))
        if front then
            local hub = vec(0, at.y - CAR.steering.y, at.z - CAR.steering.z)
            move += about(hub, axis, -angle) - hub
            turn = times(fork, turn)
        end
        vehicles.set_part_transform(handle, at.name, table_of(move), turn)
    end
    vehicles.set_part_transform(handle, "stand", nil, spin(AXLE, -stand))
end

--- `stand` is how far a motorcycle's is folded.
local function pose_parts(handle, wheels, angle, stand)
    if CAR.two_wheels then
        pose_two_wheels(handle, wheels, angle, stand)
        return
    end
    for i, wheel in ipairs(wheels) do
        local turn = spin(AXLE, -wheel.spin)
        if wheel.front then
            turn = times(spin(DOWN, -angle), turn)
        end
        vehicles.set_part_transform(handle, CAR.wheels[i].name, { x = 0, y = 0, z = wheel.height }, turn)
    end
    if CAR.steering_axis then
        vehicles.set_part_transform(handle, "steering_wheel", nil, spin(CAR.steering_axis, -angle * 3))
    end
end

local function follow(centre, ahead, dt)
    local heading = math.atan2(ahead.x, ahead.y)
    local look_x, look_y = input.axis("look-x") or 0, input.axis("look-y") or 0
    if on_pad then
        -- How far the stick is pushed, not how far a mouse went since the last frame; and up is up.
        look_x, look_y = look_x * 700 * dt, look_y * -560 * dt
    end
    if math.abs(look_x) + math.abs(look_y) > 0.5 then
        view.turned = clock + 2.5
    end
    view.yaw += look_x * 0.004
    local armed = Weapons.armed()
    view.pitch = clamp(view.pitch + look_y * 0.003, if armed then -0.6 else -0.35, 0.9)
    if clock > view.turned then
        local off = (heading - view.yaw + math.pi) % (2 * math.pi) - math.pi
        local pull = 1 - math.exp(-dt * clamp(math.abs(car.speed or 0) / 220, 0.6, 3.2))
        view.yaw += off * pull
        view.pitch -= view.pitch * pull
    end
    if armed and clock < aim_test and view.eye then
        local at = Weapons.nearest(centre)
        if at then
            local d = vector.normalize(at - view.eye)
            view.yaw, view.pitch, view.turned = math.atan2(d.x, d.y), clamp(-math.asin(d.z) - 0.06, -0.6, 0.9), clock + 1
        end
    end
    local pitch, distance = 0.3 + view.pitch, settings.camera
    if view.held then
        view.yaw, pitch, distance = heading + view.held.yaw, view.held.tilt, view.held.distance
    end
    -- Unarmed, the camera looks down on the car. Armed, it looks past it, over the roof, so that the
    -- crosshair in the middle of the screen is on what you shoot at.
    if armed and not view.held then
        pitch = 0.06 + view.pitch
    end
    local flat = math.cos(pitch) * distance
    view.target = centre + vec(0, 0, if armed then CAR.hull_max.z - Physics.com_height() + 42 else 55)
    view.back = vec(-math.sin(view.yaw) * flat, -math.cos(view.yaw) * flat, math.sin(pitch) * distance)
    local sight = view.target + vec(math.sin(view.yaw), math.cos(view.yaw), 0) * 70
    view.eye, view.way = nil, nil
    if armed then
        view.eye, view.way = view.target + view.back * view.room, vector.normalize(-view.back)
        sight = view.eye + view.way * 1000
    end
    car.shake = (car.shake or 0) * math.exp(-dt * 6)
    view.boost += ((if boost.on then 1 else 0) - view.boost) * (1 - math.exp(-dt * 5))
    camera.set_layer_with_body(
        { name = "drive", priority = 50, weight = 1, mode = "override" },
        {
            override_pos = table_of(view.target + view.back * view.room),
            look_at = table_of(sight),
            fov_offset = 9 * clamp(math.abs(car.speed or 0) / settings.top_speed, 0, 1) + 9 * view.boost,
            trauma_shake = if car.shake > 0.03 then car.shake else nil,
        },
        "hide-all"
    )
end

local function raise_dust(centre, right, ahead, up)
    local speed = math.abs(car.speed or 0)
    local rate = if (car.on or 0) >= 2 and car.mode == "loose" then clamp((speed - 180) / 22, 0, 45) + clamp((car.slip or 0) / 9, 0, 45) else 0
    for i = 1, 2 do
        if rate > 0 or (car.dusty or 0) > 0 then
            local wheel = CAR.wheels[i + 2]
            local at = centre + right * wheel.x + ahead * (wheel.y - 15) + up * (6 - Physics.com_height())
            local spec = {
                anchor = { world = table_of(at) }, rate = rate, lifetime = 1, size_start = 16, size_end = 75,
                velocity = table_of(ahead * (0.5 * (car.speed or 0)) + vec(0, 0, 34)), spread_angle = 0.12, gravity = -8,
                color_start = { r = 0.66, g = 0.54, b = 0.38 }, color_end = { r = 0.58, g = 0.48, b = 0.35 },
                alpha = 0.4, additive = false, emit_radius = 14,
            }
            if car.dust[i] then
                vfx.update_particle_emitter(car.dust[i], spec)
            else
                car.dust[i] = vfx.spawn_particle_emitter(spec)
            end
        end
    end
    car.dusty = rate
end

--- Fire from the exhausts while the boost is on. The model has a flame in each, too small to see
--- until it is blown up a hundred times.
local function burn(centre, right, ahead, up)
    if not CAR.exhausts then
        return
    end
    if boost.on or car.burning then
        for i in CAR.exhausts do
            local flicker = 1 + 0.12 * math.sin(clock * 61 + i) + 0.1 * math.sin(clock * 97 + 2 * i)
            local size = if boost.on then 100 else 1
            local wide = size * (1 + 0.1 * math.sin(clock * 83 + i))
            vehicles.set_part_transform(car.handle, "flame_" .. i, nil, nil, { x = wide, y = wide, z = size * flicker * (0.4 + 0.9 * view.boost) })
        end
        car.burning = boost.on
    end
    if not boost.on then
        car.glow = release(car.glow)
        return
    end
    local middle = vec(0, 0, 0)
    for _, at in CAR.exhausts do
        middle += centre + right * at.x + ahead * at.y + up * (at.z - Physics.com_height())
    end
    local spec = {
        kind = "point", anchor = { world = table_of(middle / #CAR.exhausts - ahead * 30) }, color = { r = 1, g = 0.6, b = 0.3 },
        intensity = 1300 + 350 * math.sin(clock * 47), radius = 260,
    }
    if car.glow then
        vfx.update_light(car.glow, spec)
    else
        car.glow = vfx.spawn_dynamic_light(spec)
    end
end

--- The headlights: `lamp` is the light there is, or nil, and so is what it returns. The glass of the lamps is in the model
--- once more, glowing and too small to see until it is blown up. `of` is whose it is, this car or a copy.
local function shine(lamp, lit, centre, ahead, up, of, angle)
    local now = if lit then of.handle else false
    if CAR.lamps and of.handle and (of.shown_lit ~= now or (lit and CAR.two_wheels)) then
        of.shown_lit = now
        local size = if lit then 100 else 1
        local axis = CAR.steering_axis
        vehicles.set_part_transform(of.handle, "shine", nil, if CAR.two_wheels then spin(vec(axis.x, axis.y, axis.z), -angle) else nil, { x = size, y = size, z = size })
        if CAR.two_wheels then
            vehicles.set_part_transform(of.handle, "shine_tail", nil, nil, { x = size, y = size, z = size })
        end
    end
    if not lit then
        return release(lamp)
    end
    local spec = {
        kind = "spot", anchor = { world = table_of(centre + ahead * (CAR.hull_max.y + 6) + up * (if CAR.lamps then CAR.lamps.z - Physics.com_height() else 26)) },
        direction = table_of(ahead - up * 0.1), color = { r = 1, g = 0.93, b = 0.78 }, intensity = 4500, radius = 4000,
        inner_angle = 0.2, outer_angle = 0.6, casts_shadows = false,
    }
    if lamp then
        vfx.update_light(lamp, spec)
        return lamp
    end
    return (vfx.spawn_dynamic_light(spec))
end

local function dashboard()
    local unit, per = "mph", MPH
    if settings.metric then
        unit, per = "km/h", KMH
    end
    local speed = math.floor(math.abs(car.speed or 0) / per + 0.5)
    lines.speed = string.format("%d %s", speed, unit)
    if clock < (car.hint_until or 0) then
        local list = { { "drive", "Get Out" }, { "boost", "Boost" }, { "handbrake", "Handbrake" }, { "trunk", "Trunk" }, { "lights", "Lights" } }
        if on_pad and settings.pad.throttle and settings.pad.brake then
            table.insert(list, 1, { "throttle", "Go" })
            table.insert(list, 2, { "brake", "Brake" })
        end
        local front, turret = Weapons.signals()
        if front then
            table.insert(list, { "front", "Front Gun" })
        end
        if turret and not Gunner.at_gun() then
            table.insert(list, { "turret", "Turret" })
        end
        lines.hint = prompts(list)
    end
end

--- Hand the lines to the HUD mod, or draw them here when it does not answer.
local function draw_lines(dt)
    -- Every vehicle's mod shares the one global, so only the one you drive or stand at may speak,
    -- and once more after that, to clear the screen.
    local here = car ~= nil and (seated or near() or lines.speed ~= "")
    if not here and not spoke then
        return
    end
    spoke = here
    local answer = globals.get(SIGNAL)
    if answer < 0 then
        hud_answered, aiming = clock, answer < -1.5
    elseif clock - hud_answered > 1 then
        aiming = false
    end
    local what = 0
    if lines.prompt ~= "" then
        what = 1
    elseif lines.speed ~= "" then
        what = 3 -- the HUD mod keeps the buttons at the side for the whole drive
    end
    -- With other buttons than the usual ones it shows all but the lines that name them.
    local told = if usual then what elseif what > 1 then 2 else 0
    local say = 1000000 + told * 1000 + (if on_pad then 10000 else 0) + (if settings.metric then 20000 else 0)
    if what > 1 then
        say += math.min(999, tonumber(string.match(lines.speed, "%d+")) or 0) + 100000 * (1 + math.floor(boost.left * 20 + 0.5))
    end
    if CAR.mounts then
        local front, turret = Weapons.signals()
        globals.set(FRONT_SIGNAL, if what > 1 and front then front else NO_WEAPON)
        -- Less than 0 while a companion has it: the same number, but it is not yours to fire.
        globals.set(TURRET_SIGNAL, if what > 1 and turret then (if Gunner.at_gun() then -turret else turret) else NO_WEAPON)
    end
    if answer < 0 or answer ~= say then
        globals.set(SIGNAL, say)
    end
    hud_wait = if what ~= 0 and clock - hud_answered > 0.5 then hud_wait + dt else 0
    local own = hud_wait > 0.5
    local function mine(name)
        return if (own or (not usual and name ~= "speed")) and lines[name] ~= "" then lines[name] else nil
    end
    hud_text("speed", mine("speed"), { x = 0.86, y = 0.76, font_size = 34, color = AMBER })
    hud_bar(if mine("speed") then boost.left else nil)
    hud_text("hint", mine("hint"), { x = middle(lines.hint), y = 0.8, font_size = 18, color = AMBER })
    hud_text("prompt", mine("prompt"), { x = middle(lines.prompt), y = 0.72, font_size = 18, color = AMBER })
end

local HELD = { "Attack", "Block", "Jump", "CrouchSneak", "Vats", "Activate", "ReadyItem", "Grab", "Sprint", "Rest", "TogglePov" }
local HELD_ON_PAD = { "Hotkey1", "AmmoSwap", "Hotkey3", "Hotkey4" } -- the D-pad
-- What the game itself does with the buttons that work the car, so that it can be kept from
-- doing it as well while the car's prompt is up.
local GAME_USE = { a = "Activate", x = "ReadyItem", y = "Jump", lb = "TogglePov", rb = "Vats", l3 = "CrouchSneak", r3 = "Grab" }

local function show(dt)
    notice_device()
    lines.prompt, lines.hint, lines.speed = "", "", ""
    if seated then
        my_turn(0)
    end
    if near() and car.mode ~= "fly" and not aiming then
        lines.prompt = prompts({ { "drive", "Drive" }, { "trunk", "Trunk" } })
        for _, name in if on_pad then { "drive", "trunk" } else {} do
            local use = settings.pad[name] and GAME_USE[string.lower(button(settings.pad[name]))]
            if use then
                input.consume_control(use)
            end
        end
    end
    Together.show(dt, player.world or 0, player.feet, Driver.at_wheel())
    if not car or not car.shown then
        Together.tell(dt, nil)
        draw_lines(dt)
        return
    end
    local state = vehicles.get_vehicle_state(car.handle)
    if not state then
        return
    end
    -- The engine has placed this frame's camera already, from what it was told a frame ago. So
    -- the car is drawn where it was then too, or it would shake in the picture at speed.
    local pos, turn = Physics.origin(car.body), car.body.q
    local now = { pos = pos, turn = turn }
    if CAR.two_wheels then
        local _, f, u = Physics.axes(turn)
        car.up = Physics.lean(car.up, turn, car.speed or 0, car.body.w, seated, dt)
        local ground = pos - u * (LIFT + Physics.com_height())
        now.pos = ground + car.up * (LIFT + Physics.com_height() + 3 * math.sqrt(math.max(0, 1 - dot(car.up, u) ^ 2)))
        now.turn = Physics.turn(vector.cross(f, car.up), f, car.up)
    end
    local drawn = car.drawn or now
    car.drawn = now
    draw_at(state, drawn)
    Together.tell(dt, car, drawn.pos, drawn.turn, seated, Driver.at_wheel(), Gunner.who())
    local right, ahead, up = Physics.axes(drawn.turn)
    local centre = drawn.pos - up * LIFT
    if car.mode ~= "parked" or (car.stand or 0) > 0 then
        if CAR.two_wheels then
            car.stand = (car.stand or 0) + clamp((if seated then 1.4 else 0) - (car.stand or 0), -0.08, 0.08)
        end
        pose_parts(car.handle, Physics.wheels(), car.controls.angle or 0, car.stand or 0)
    end
    -- Guns are only there while you are near: they are things in the world, not part of the model.
    if car.away or length(player.feet - centre) > 9000 then
        Weapons.put_away()
    else
        local still = car.mode == "parked" and not seated
        if Weapons.missing() then -- you came back to it, or it got others where it stands
            car.guns_still = 0
        end
        if not still or (car.guns_still or 0) < 20 then
            car.guns_still = if still then (car.guns_still or 0) + 1 else 0
            Weapons.pose(dt, centre - up * Physics.com_height(), right, ahead, up, if seated and view.eye then Weapons.look(view.eye, view.way, view.wall) else nil,
                if Gunner.at_gun() then Weapons.hunt(centre - up * Physics.com_height(), right, ahead, up) or false else nil)
        end
    end
    raise_dust(centre, right, ahead, up)
    car.lamp = shine(car.lamp, car.lights, centre, ahead, up, car, car.controls.angle or 0)
    burn(centre, right, ahead, up)
    if seated then
        for _, name in HELD do
            input.consume_control(name)
        end
        for _, name in if on_pad then HELD_ON_PAD else {} do
            input.consume_control(name)
        end
        local _, next_ahead, next_up = Physics.axes(turn)
        follow(pos - next_up * LIFT, next_ahead, dt)
        Driver.pose(clock, CAR, centre, right, ahead, up, car.controls.angle or 0, math.abs(car.speed or 0) < 30)
        Gunner.call(clock, car.handle, 2, centre, math.abs(car.speed or 0))
        Gunner.pose(clock, dt, centre - up * Physics.com_height(), right, ahead, up)
        dashboard()
    end
    draw_lines(dt)
    if seated then
        if engine_sound then
            local revs = clamp(math.abs(car.speed or 0) / settings.top_speed, 0, 1)
            local gear = (revs * 4) % 1 -- the note climbs and drops as if changing up
            local throttle = math.abs(car.controls.throttle)
            local pitch = 0.62 + 0.55 * revs + (if revs > 0.02 then 0.45 * gear else 0) + 0.12 * throttle
            car.note = (car.note or pitch) + (pitch - (car.note or pitch)) * (1 - math.exp(-dt * 9))
            audio.update_sound(engine_sound, 0.32 + 0.28 * throttle, car.note + 0.15 * view.boost)
        end
    end
end

-- --- the engine's calls -----------------------------------------------------------------
--- After a load, the car is where the save left it (the engine puts it there itself).
local function load_car()
    Together.forget()
    drop_effects()
    drop_build()
    Driver.tidy()
    Gunner.tidy()
    Weapons.tidy()
    menu_open = false
    car, demo, search = nil, nil, nil
    if seated then
        seated = false
        camera.clear_layer("drive")
        engine_sound, boost_sound = nil, nil
    end
    boost.on, boost.held, boost.try = false, false, 0
    trunk.heavy, trunk.open, trunk.asked, trunk.opening, trunk.checked = false, false, false, 0, 0
    hud_bar(nil)
    for name in hud do
        hud_text(name, nil)
    end
    defined = {}
    define(1)
    local saved = storage.get("car")
    if not saved then
        return
    end
    local n = {}
    for word in string.gmatch(saved, "%S+") do
        table.insert(n, tonumber(word))
    end
    if #n < 10 then
        return
    end
    if put(vec(n[1], n[2], n[3]), { x = n[4], y = n[5], z = n[6], w = n[7] }, n[8], n[11]) then
        car.old_trunk = n[10] == 1
        car.board = n[9] == 1
        Weapons.load()
    end
end

local functions = {}

local function register(name, params, call)
    local list = {}
    for i, param in params do
        list[i] = { name = param, kind = "number", optional = true }
    end
    functions[script.register_function(CAR.prefix .. name, list, "int")] = call
end

function on_init()
    settings = {
        top_speed = (config.get_float("top_speed") or 55) * MPH,
        power = config.get_float("power") or 1,
        grip = config.get_float("grip") or 1,
        camera = config.get_float("camera_distance") or 330,
        trunk_limit = config.get_float("trunk_limit") or 0,
        metric = config.get_bool("metric") or false,
        call_anywhere = config.get_bool("call_anywhere") or false,
        keys = {
            call = key("key_call", "B"), drive = key("key_drive", "E"), trunk = key("key_trunk", "G"),
            front = key("key_front", "MouseLeft"), turret = key("key_turret", "MouseRight"),
            lights = key("key_lights", "L"), handbrake = key("key_handbrake", "Space"), boost = key("key_boost", "LShift"),
        },
        pad = {
            call = key("pad_call", "PadDpadDown"), drive = key("pad_drive", "PadY"), trunk = key("pad_trunk", "PadX"),
            front = key("pad_front", "PadLB"), turret = key("pad_turret", "PadRB"),
            lights = key("pad_lights", "PadDpadLeft"), handbrake = key("pad_handbrake", "PadA"),
            throttle = key("pad_throttle", "PadRT"), brake = key("pad_brake", "PadLT"), boost = key("pad_boost", "PadL3"),
        },
    }
    local keys, pad = settings.keys, settings.pad
    usual = string.lower(table.concat({ keys.drive, keys.trunk, keys.lights, keys.handbrake, keys.boost, keys.front, keys.turret }, " "))
        == "e g l space lshift mouseleft mouseright"
        and string.lower(table.concat({ pad.drive, pad.trunk, pad.lights, pad.handbrake, pad.throttle, pad.brake, pad.boost }, " "))
            == "pady padx paddpadleft pada padrt padlt padl3"
    Physics.setup(CAR, settings)
    origin_height = Physics.com_height() + LIFT
    define(1)
    Together.setup({
        define = define, kind_of = kind_of, keys_of = keys_of, pose_parts = pose_parts, shine = shine,
        height = function()
            return origin_height
        end,
    })
    events.subscribe("tick")
    events.subscribe("game-loaded")
    events.subscribe("before-save")
    events_v02.subscribe("movement-tick")
    events_v02.subscribe("input-action")
    if CAR.mounts then
        combat.subscribe_pre_damage()
        combat.on_pre_damage(function(event)
            return Gunner.judge(event) or Weapons.judge(event)
        end)
    end
    for name, bind in settings.keys do
        input.register_action(CAR.id .. "." .. name, bind)
    end
    -- A controller's buttons need their "Pad" in front: plain "A" or "Y" is a key. They are heard
    -- only while Input Device is Controller, and the keys only while it is not.
    for name, bind in settings.pad do
        if string.lower(string.sub(bind, 1, 3)) == "pad" then
            input.register_action(CAR.id .. ".pad." .. name, bind)
        else
            settings.pad[name] = nil
        end
    end
    for _, name in { "colours", "patterns", "wears", "state", "menu", "build", "remove", "trunk_limit", "fronts", "turrets" } do
        mod_interop.export_function(name)
    end
    mod_interop.on_interop_call(answer_station)
    register("Spawn", { "indoors" }, call_car) -- 1: also in an interior, for tests
    register("Enter", {}, function() -- from any distance, for tests
        return enter(true)
    end)
    register("Exit", {}, leave)
    register("Paint", { "look" }, function(look) -- another look on the car that is out, for tests
        if not car or seated or not look or not keys_of(look) then
            return false
        end
        local pos, turn, world = car.home, car.home_turn, car.world
        remove()
        return put(pos, turn, world, look)
    end)
    -- Dust_Arm front turret: weapons by their place in weapons.luau's lists, 1 for none, for tests.
    register("Arm", { "front", "turret" }, function(front, turret)
        local f, t = Weapons.FRONT[front or 1], Weapons.TURRET[turret or 1]
        Weapons.fit(f and f.key, t and t.key)
        return Weapons.armed()
    end)
    -- Dust_Friend id: someone of FalloutNV.esm beside you, as your companion, for tests.
    register("Friend", { "id" }, function(id)
        local made = script.call("PlaceAtMe", PLAYER, { { form = forms.resolve("FalloutNV.esm", id) }, 1 })
        if type(made) ~= "table" then
            return 0
        end
        script.call("SetPlayerTeammate", made.form, { 1 })
        return made.form
    end)
    -- Dust_Hurt points: harms the gunner, for tests.
    register("Hurt", { "points" }, function(points)
        return Gunner.hurt(points or 50)
    end)
    -- Dust_Foes id count far side: some of a person or creature of FalloutNV.esm, that far ahead and aside, for tests.
    register("Foes", { "id", "count", "far", "side" }, function(id, count, far, side)
        if not car then
            return false
        end
        local right, ahead = Physics.axes(car.body.q)
        Weapons.foes(forms.resolve("FalloutNV.esm", id), count or 1, Physics.origin(car.body), ahead * (far or 1500) + right * (side or 0))
        return true
    end)
    -- Dust_Aim seconds: keeps the camera on the nearest enemy, for tests.
    register("Aim", { "seconds" }, function(seconds)
        aim_test = clock + (seconds or 5)
        return seated
    end)
    -- Dust_Fire which seconds: 1 the front, 2 the turret, 3 both, as if their buttons were held, for tests.
    register("Fire", { "which", "seconds" }, function(which, seconds)
        firing_test = { front = which == 1 or which == 3, turret = which == 2 or which == 3, til = clock + (seconds or 1) }
        return seated
    end)
    register("Trunk", {}, open_trunk)
    register("Lights", {}, function()
        car.lights = not car.lights
        return true
    end)
    -- Dust_Drive throttle steer seconds [handbrake]: drive without the keys, for tests.
    register("Drive", { "throttle", "steer", "seconds", "handbrake" }, function(throttle, steer, seconds, handbrake)
        if not seated then
            return false
        end
        demo = {
            throttle = clamp(throttle or 1, -1, 1), steer = clamp(steer or 0, -1, 1),
            left = seconds or 5, handbrake = (handbrake or 0) ~= 0,
        }
        return true
    end)
    -- Dust_Boost seconds: as if its key were held, for tests.
    register("Boost", { "seconds" }, function(seconds)
        boost.try = clock + (seconds or BOOST_TIME)
        return seated
    end)
    -- Dust_Look degrees tilt distance: hold the camera there, measured from behind the car, for tests.
    register("Look", { "degrees", "tilt", "distance" }, function(degrees, tilt, distance)
        if not seated then
            return false
        end
        view.held = if degrees then { yaw = math.rad(degrees), tilt = math.rad(tilt or 0), distance = distance or settings.camera } else nil
        return true
    end)
    -- Dust_Status: one line in the log about the time since the last one, for tests.
    register("Status", {}, function()
        if not car then
            log.info(CAR.id .. ": others: " .. Together.report())
            log.info(CAR.id .. ": status none")
            return false
        end
        local p = car.last or { x = 0, y = 0, z = 0 }
        log.info(string.format(
            "%s: status %s seated=%d lag=%d boost=%d%% travelled=%dm speed=%dkmh top=%dkmh wheels=%d upright=%.2f clearance=%.0f highest=%.0f knocks=%d at=%.0f,%.0f,%.0f", CAR.id,
            car.mode, if seated then 1 else 0, math.floor(car.lag), math.floor(boost.left * 100 + 0.5), math.floor(car.travelled / 70), math.floor((car.speed or 0) / KMH + 0.5),
            math.floor(car.top / KMH + 0.5), car.on or 0, car.upright or 0, car.clearance, car.highest, car.knocks, p.x, p.y, p.z
        ))
        log.info(string.format("%s: trunk %.0f lbs, limit %.0f, heavy %s", CAR.id, trunk.weight, trunk_limit(), tostring(trunk.heavy)))
        log.info(CAR.id .. ": touching " .. Physics.touching())
        log.info(CAR.id .. ": weapons " .. Weapons.report() .. " gunner=" .. Gunner.report())
        log.info(CAR.id .. ": others: " .. Together.report())
        car.travelled, car.top, car.highest, car.knocks = 0, 0, 0, 0
        return true
    end)
    log.info(CAR.id .. ": ready")
end

function on_call(id, args, _context)
    local call = functions[id]
    return if call and call(table.unpack(args)) then 1 else 0
end

local ticked = false -- whether the game's clock has moved since the last movement-tick

function on_event(kind, data)
    if kind == "tick" then
        ticked = true
        tick(data.dt)
    elseif kind == "before-save" then
        if car and not car.away then
            remember() -- where it is now, on the road too
        end
        Together.put_away()
    elseif kind == "game-loaded" then
        load_car()
    end
end

-- Every mod hears of every mod's keys, by name alone, so the names carry the mod's id.
local ON_PAD = CAR.id .. ".pad." -- in front of the same names, for a controller's buttons
local ON_KEY = {
    [CAR.id .. ".call"] = function()
        if settings.call_anywhere or not station then
            call_car()
        end
    end,
    [CAR.id .. ".drive"] = function()
        return if seated then leave() else not aiming and enter(false)
    end,
    [CAR.id .. ".trunk"] = function()
        return (seated or not aiming) and open_trunk()
    end,
    [CAR.id .. ".lights"] = function()
        if seated then
            car.lights = not car.lights
        end
    end,
}

function on_event_v03(data)
    Together.hear(data)
end

function on_event_v02(kind, data)
    if kind == "movement-tick" then
        -- These keep coming on a loading screen, where the clock stands still and 0.10.1
        -- does not refill a script's budget. Just hearing some 400 of them uses it up and stops
        -- the mod, so it stops listening until the clock moves again.
        if data.actor ~= PLAYER then
            return
        elseif not ticked then
            stalled += 1
            if stalled > 30 and not deaf then
                deaf = true
                events_v02.unsubscribe("movement-tick")
            end
            return
        end
        ticked = false
        player.feet = vec(data.feet.x, data.feet.y, data.feet.z)
        if car and car.board and car.last then
            car.boarding = (car.boarding or 0) + 1
            if enter(true) or car.boarding > 300 then -- it may not have been put up yet
                car.board, car.boarding = nil, nil
            end
        end
        show(data.dt)
    elseif kind == "input-action" and data.pressed then
        local name = data.name
        if string.sub(name, 1, #ON_PAD) == ON_PAD then
            on_pad, name = true, CAR.id .. "." .. string.sub(name, #ON_PAD + 1)
        elseif ON_KEY[name] or name == CAR.id .. ".handbrake" or name == CAR.id .. ".boost" then
            on_pad = false
        end
        local press = ON_KEY[name]
        if press then
            press()
        end
    end
end
