-- RE2 LAN Co-op bridge (prototype)
-- Requires re2coop_main.lua and the native re2coop_net.dll transport.

local NET = { frame = 0, seq = 0, session_id = tostring(os.time()) .. "-" .. string.format("%.6f", os.clock()), last_remote_seq = -1, last_remote_at = 0,
    remote = nil, installed = false, mouse_x = 0, mouse_y = 0, sticks = {}, button_states = {}, note = "Waiting for RE2 Co-op HUNK...", door_events = {}, door_event_seq = 0, seen_door_events = {}, door_hooked = false, door_list = {}, door_refresh_frame = -1, local_role = "peer", applying_remote_door = false, item_events = {}, item_event_seq = 0, seen_item_events = {}, item_hooked = false, item_list = {}, item_refresh_frame = -1, applying_remote_item = false, local_inventory = nil, local_inventory_sig = "", last_inventory_capture_frame = -1, remote_inventory_sig = "", last_hunk_addr = nil, local_story = nil, local_story_sig = "", remote_story = nil, remote_story_sig = "", last_story_capture_frame = -1, local_save_guid = "", remote_save_guid = "", local_enemies = {}, last_enemy_capture_frame = -1, enemy_hp_applied = 0, remote_enemy_count = 0 }

local CONFIG, OUT, IN, STATUS = "re2coop_net_config.ini", "re2coop_net_out.json",
    "re2coop_net_in.json", "re2coop_net_status.txt"

local DEFAULT_CONFIG = [[# Host: enabled=1, role=host, host_ip=, port=27020, room=RE2LAN
# Client: enabled=1, role=client, host_ip=HOST_LAN_IPV4, port=27020, room=RE2LAN
enabled=0
role=host
host_ip=
port=27020
room=RE2LAN
]]

local function safe(f, ...)
    local ok, v = pcall(f, ...)
    if ok then return v end
    return nil
end

local function read_config()
    local raw = safe(fs.read, CONFIG)
    if type(raw) ~= "string" then
        safe(fs.write, CONFIG, DEFAULT_CONFIG)
        raw = DEFAULT_CONFIG
    end
    local function get(k, default)
        local v = raw:match("[\r\n]%s*" .. k .. "%s*=%s*([^\r\n#;]+)")
        if not v then v = raw:match("^%s*" .. k .. "%s*=%s*([^\r\n#;]+)") end
        return v and v:match("^%s*(.-)%s*$") or default
    end
    return { enabled = get("enabled", "0") == "1", role = get("role", "host"),
        host_ip = get("host_ip", ""), port = tonumber(get("port", "27020")) or 27020,
        room = get("room", "RE2LAN") }
end

local function axis(unit, index)
    local stick = unit and safe(function()
        return unit:call("getStick(app.ropeway.InputDefine.AnalogStick.Kind)", index)
    end)
    local a = stick and safe(function() return stick:call("get_Axis") end)
    return a and a.x or 0, a and a.y or 0
end

local function inventory_signature(rec)
    if type(rec) ~= "table" then return "" end
    local out = { tostring(rec.size or ""), tostring(rec.main or ""), tostring(rec.sub or "") }
    for _, slot in ipairs(rec.slots or {}) do
        out[#out + 1] = table.concat({ tostring(slot.i or -1), tostring(slot.item or 0),
            tostring(slot.wt or -1), tostring(slot.parts or 0), tostring(slot.bullet or 0),
            tostring(slot.num or 0) }, ":")
    end
    for sc = 0, 3 do
        out[#out + 1] = "s" .. tostring(sc) .. ":" ..
            tostring(rec.shortcuts and rec.shortcuts[tostring(sc)] or -1)
    end
    return table.concat(out, "|")
end

local function update_local_inventory(api)
    if NET.frame - NET.last_inventory_capture_frame < 30 then return end
    NET.last_inventory_capture_frame = NET.frame
    local inv_api = api.st.p2inv
    if type(inv_api) ~= "table" or type(inv_api.capture) ~= "function" then return end
    local p1 = api.p1_go()
    local inv = p1 and safe(function() return api.comp(p1, "app.ropeway.survivor.Inventory") end)
    if not inv then return end
    local rec = safe(function() return inv_api.capture(inv) end)
    if type(rec) ~= "table" then return end
    local clean = { slots = rec.slots or {}, shortcuts = rec.shortcuts or {},
        size = rec.size, main = rec.main, sub = rec.sub }
    local sig = inventory_signature(clean)
    if sig ~= "" and sig ~= NET.local_inventory_sig then
        NET.local_inventory, NET.local_inventory_sig = clean, sig
    end
end

local function story_int(value)
    if type(value) == "number" then return value end
    return value and safe(function() return sdk.to_int64(value) end) or nil
end

local function story_signature(state)
    if type(state) ~= "table" then return "" end
    local out = { tostring(state.save_guid or ""), tostring(state.scenario or ""), tostring(state.in_load),
        tostring(state.scene_ready), tostring(state.movie) }
    for _, e in ipairs(state.events or {}) do
        out[#out + 1] = table.concat({ tostring(e.id or ""), tostring(e.state or ""),
            tostring(e.order or ""), tostring(e.flow or ""), tostring(e.event_state or ""),
            tostring(e.play_state or ""), tostring(e.skipped) }, ":")
    end
    return table.concat(out, "|")
end

local function update_local_story()
    if NET.frame - NET.last_story_capture_frame < 15 then return end
    NET.last_story_capture_frame = NET.frame
    local state = safe(function()
        local flow = sdk.get_managed_singleton("app.ropeway.gamemastering.MainFlowManager")
        local timeline = sdk.get_managed_singleton("app.ropeway.gamemastering.TimelineEventManager")
        local movies = sdk.get_managed_singleton("app.ropeway.gamemastering.MovieManager")
        if not flow then return nil end
        local save_guid = safe(function()
            local g = flow:call("get_SaveGUID")
            if not g then return "" end
            local a, b, d = g:get_field("mData1"), g:get_field("mData2"), g:get_field("mData3")
            if a == nil or b == nil or d == nil then return "" end
            local base = tostring(a) .. "-" .. tostring(b) .. "-" .. tostring(d)
            local bytes = {}
            for i = 0, 7 do
                local v = safe(function() return g:get_field("mData4_" .. i) end)
                if type(v) ~= "number" then return base end
                bytes[#bytes + 1] = v
            end
            if type(a) == "number" and type(b) == "number" and type(d) == "number" then
                return string.format("%08x-%04x-%04x-%02x%02x-%02x%02x-%02x%02x%02x%02x",
                    a, b, d, bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7], bytes[8])
            end
            return base
        end) or ""
        local result = {
            save_guid = save_guid,
            scenario = story_int(safe(function() return flow:call("get_CurrentScenarioType") end)),
            in_load = safe(function() return flow:call("get_IsInLoadGameData") end) == true,
            scene_ready = safe(function() return flow:call("get_IsFinishedLoadScene") end) == true,
            movie = movies and safe(function() return movies:call("get_IsPlayingMovie") end) == true,
            events = {}
        }
        if timeline then
            local list = safe(function() return timeline:call("get_ActivateContentsList") end)
            local count = list and (safe(function() return list:get_size() end) or 0) or 0
            for i = 0, math.min(count - 1, 7) do
                local item = safe(function() return list:get_element(i) end)
                if item then
                    local event = {
                        id = story_int(safe(function() return item:call("get_EventID") end)),
                        state = story_int(safe(function() return item:call("get_CurrentState") end)),
                        order = story_int(safe(function() return item:call("get_CurrentOrder") end))
                    }
                    local performance = safe(function() return item:call("get_Performance") end)
                    local info = performance and safe(function() return performance:call("get_CurrentEventInfo") end)
                    if info then
                        event.flow = safe(function() return info:call("get_FlowID") end)
                        event.event_state = story_int(safe(function() return info:call("get_State") end))
                        event.skipped = safe(function() return info:call("get_Skiped") end) == true
                        local ref = safe(function() return info:call("get_RefTimeline") end)
                        if ref then
                            event.frame = safe(function() return ref:call("get_Frame") end)
                            event.play_state = story_int(safe(function() return ref:call("get_PlayState") end))
                        end
                    end
                    result.events[#result.events + 1] = event
                end
            end
        end
        return result
    end)
    if type(state) ~= "table" then
        NET.local_story, NET.local_story_sig = nil, ""
        return
    end
    if type(state) == "table" then
        local save_guid = state.save_guid or ""
        if save_guid ~= "" and save_guid ~= NET.local_save_guid then
            NET.local_save_guid = save_guid
            NET.door_events, NET.item_events = {}, {}
            NET.seen_door_events, NET.seen_item_events = {}, {}
            NET.local_inventory, NET.local_inventory_sig = nil, ""
            NET.last_inventory_capture_frame = -1
            NET.local_enemies, NET.last_enemy_capture_frame = {}, -1
            NET.remote_enemy_count, NET.enemy_hp_applied = 0, 0
            NET.remote_inventory_sig, NET.remote_story, NET.remote_story_sig = "", nil, ""
            NET.remote = nil
        end
        local sig = story_signature(state)
        if sig ~= "" then NET.local_story, NET.local_story_sig = state, sig end
    end
end

local function enemy_guid_text(value)
    if not value then return "" end
    local a = safe(function() return value:get_field("mData1") end)
    local b = safe(function() return value:get_field("mData2") end)
    local d = safe(function() return value:get_field("mData3") end)
    if type(a) ~= "number" or type(b) ~= "number" or type(d) ~= "number" then return "" end
    local bytes = {}
    for i = 0, 7 do
        local v = safe(function() return value:get_field("mData4_" .. i) end)
        if type(v) ~= "number" then return "" end
        bytes[#bytes + 1] = v
    end
    if a == 0 and b == 0 and d == 0 then
        local zero = true
        for _, byte in ipairs(bytes) do if byte ~= 0 then zero = false; break end end
        if zero then return "" end
    end
    return string.format("%08x-%04x-%04x-%02x%02x-%02x%02x-%02x%02x%02x%02x",
        a, b, d, bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7], bytes[8])
end

local function update_local_enemies()
    if safe(sdk.get_tdb_version) ~= 70 then NET.local_enemies = {}; return end
    if NET.frame - NET.last_enemy_capture_frame < 15 then return end
    NET.last_enemy_capture_frame = NET.frame
    local snapshot = {}
    local scan_ok = pcall(function()
        local manager = sdk.get_managed_singleton("app.ropeway.EnemyManager")
        local list = manager and manager:call("get_ActiveEnemyList")
        local count = list and list:call("get_Count") or 0
        local seen = {}
        for i = 0, math.min(count - 1, 23) do
            local ctrl = list:call("get_Item", i)
            local id = ctrl and enemy_guid_text(ctrl:get_field("<ContextGUID>k__BackingField"))
            local point = ctrl and ctrl:get_field("<HitPoint>k__BackingField")
            if id ~= "" and point then
                if seen[id] then snapshot = {}; break end
                seen[id] = true
                local hp = safe(function() return point:call("get_CurrentHitPoint") end)
                local default_hp = safe(function() return point:call("get_DefaultHitPoint") end)
                local live = safe(function() return ctrl:call("get_IsLive") end) == true
                local active = safe(function() return ctrl:call("get_IsActiveEnemy") end) == true
                local dead = safe(function() return point:call("get_IsDead") end) == true
                local no_damage = safe(function() return ctrl:call("get_NoDamage") end) == true
                if type(hp) == "number" and type(default_hp) == "number" and default_hp > 0
                    and hp > 0 and hp <= default_hp and live and active and not dead and not no_damage then
                    snapshot[#snapshot + 1] = {
                        id = id, kind = story_int(safe(function() return ctrl:call("get_KindID") end)),
                        inherit = story_int(safe(function() return ctrl:call("get_InheritID") end)),
                        hp = hp, default_hp = default_hp, live = true, active = true,
                        dead = false, no_damage = false
                    }
                end
            end
        end
        if list and list:call("get_Count") ~= count then snapshot = {} end
    end)
    if not scan_ok then snapshot = {} end
    NET.local_enemies = snapshot
end

local function apply_remote_enemies(packet, local_room)
    if safe(sdk.get_tdb_version) ~= 70 then return end
    if type(packet.enemies) ~= "table" or tostring(packet.room or "") ~= tostring(local_room or "") then return end
    local function integer_number(v) return type(v) == "number" and v % 1 == 0 end
    NET.remote_enemy_count = #packet.enemies
    NET.enemy_hp_applied = 0
    local manager = safe(function() return sdk.get_managed_singleton("app.ropeway.EnemyManager") end)
    local list = manager and safe(function() return manager:call("get_ActiveEnemyList") end)
    if not list then return end
    local local_map, duplicates = {}, {}
    local count = safe(function() return list:call("get_Count") end)
    if type(count) ~= "number" or count < 0 or count > 512 then return end
    local scan_ok = pcall(function()
        for i = 0, count - 1 do
            local ctrl = list:call("get_Item", i)
            local id = ctrl and enemy_guid_text(ctrl:get_field("<ContextGUID>k__BackingField"))
            if id ~= "" then
                if local_map[id] then duplicates[id] = true else local_map[id] = ctrl end
            end
        end
    end)
    if not scan_ok or safe(function() return list:call("get_Count") end) ~= count then return end
    for id in pairs(duplicates) do local_map[id] = nil end
    for _, remote in ipairs(packet.enemies) do
        if type(remote) == "table" and type(remote.id) == "string" and remote.id ~= ""
            and remote.live == true and remote.active == true and remote.dead == false
            and remote.no_damage == false and integer_number(remote.hp)
            and integer_number(remote.default_hp) and remote.hp > 0
            and remote.hp <= remote.default_hp then
            local ctrl = local_map[remote.id]
            local target_hp = math.floor(remote.hp)
            if ctrl then
                pcall(function()
                    if ctrl:call("get_IsLive") ~= true or ctrl:call("get_IsActiveEnemy") ~= true
                        or ctrl:call("get_NoDamage") ~= false
                        or ctrl:call("get_KindID") ~= remote.kind
                        or ctrl:call("get_InheritID") ~= remote.inherit then return end
                    local point = ctrl:get_field("<HitPoint>k__BackingField")
                    if not point or point:call("get_IsDead") ~= false
                        or point:call("get_DefaultHitPoint") ~= remote.default_hp then return end
                    local current = point:call("get_CurrentHitPoint")
                    if type(current) == "number" and current > target_hp and current <= remote.default_hp then
                        point:call("set_CurrentHitPoint(System.Int32)", target_hp)
                        if point:call("get_CurrentHitPoint") == target_hp then
                            NET.enemy_hp_applied = NET.enemy_hp_applied + 1
                        end
                    end
                end)
            end
        end
    end
end

local function local_packet(api)
    update_local_inventory(api)
    update_local_story()
    update_local_enemies()
    local st = api.st
    local input = sdk.get_managed_singleton("app.ropeway.InputSystem")
    local unit = input and safe(function() return input:call("getActiveUserInputUnit") end)
    local buttons = {}
    if input and st.kbm2 and st.kbm2.PLAY then
        for _, kind in ipairs(st.kbm2.PLAY) do
            if safe(function() return input:call("isOn(app.ropeway.InputDefine.Kind)", kind) end) == true then
                buttons[#buttons + 1] = kind
            end
        end
    end
    local lx, ly = axis(unit, 1)
    local rx, ry = axis(unit, 2)
    local p1 = api.p1_go()
    local pos, rot
    if p1 then
        local xf = safe(function() return p1:call("get_Transform") end)
        pos = xf and safe(function() return xf:call("get_Position") end)
        rot = xf and safe(function() return xf:call("get_Rotation") end)
    end
    local rooms = safe(st.player_rooms)
    local room = type(rooms) == "table" and tostring(rooms[1] or "") or ""
    return { seq = NET.seq, room = room, buttons = buttons, lx = lx, ly = ly, rx = rx, ry = ry,
        px = pos and pos.x or 0, py = pos and pos.y or 0, pz = pos and pos.z or 0,
        qw = rot and rot.w or 1, qx = rot and rot.x or 0, qy = rot and rot.y or 0, qz = rot and rot.z or 0,
        mx = NET.mouse_x, my = NET.mouse_y, doors = NET.door_events, items = NET.item_events, inventory = NET.local_inventory, story = NET.local_story, enemies = NET.local_enemies }
end

local function neutral_fill(V)
    V.lx, V.ly, V.rx, V.ry, V.lt, V.rt, V.b = 0, 0, 0, 0, 0, 0, 0
end

local function install_remote_input(api)
    if NET.installed then return end
    local st = api.st
    -- Use the HUNK mod's existing virtual-pad path, without hijacking local P1 input.
    st.kbm2_on = function() return false end
    st.p2_dev = st.pad and st.pad.vpad or st.p2_dev
    st.kbm2_stick = function(kind)
        local x, y = 0, 0
        local R = NET.remote
        if kind == 1 and R and os.clock() - NET.last_remote_at <= 0.5 then
            x, y = R.lx or 0, R.ly or 0
        end
        local stick = st.live_stick(NET.sticks, tostring(kind))
        local v = Vector2f.new(x, y)
        pcall(stick.call, stick, "update", v, v)
        return sdk.to_ptr(stick)
    end
    st.kbm2_route = function(short, kind)
        if st.force_on[kind] and short ~= "isUp" then return sdk.to_ptr(1) end
        local pressed = false
        local R = NET.remote
        if R and os.clock() - NET.last_remote_at <= 0.5 then
            for _, k in ipairs(R.buttons or {}) do
                if k == kind then pressed = true; break end
            end
        end
        local state = NET.button_states[kind]
        if not state then state = { frame = -1, on = false, prev = false }; NET.button_states[kind] = state end
        if state.frame ~= st.frame then
            state.frame, state.prev, state.on = st.frame, state.on, pressed
        end
        if short == "isOn" then return sdk.to_ptr(state.on and 1 or 0) end
        if short == "isDown" then return sdk.to_ptr((state.on and not state.prev) and 1 or 0) end
        return sdk.to_ptr((state.prev and not state.on) and 1 or 0)
    end
    st.kbm2_fill = function(V)
        local R = NET.remote
        if not R or os.clock() - NET.last_remote_at > 0.5 then neutral_fill(V); return end
        local pressed = {}
        for _, kind in ipairs(R.buttons or {}) do pressed[kind] = true end
        if pressed[256] and pressed[8192] then
            if pressed[64] then pressed[8192] = nil else pressed[256] = nil end
        end
        pressed[524288] = nil
        local bits = 0
        if pressed[131072] then pressed[131072] = nil; bits = bits | 16384 end
        for kind in pairs(pressed) do
            if st.kbm2 and st.kbm2.mask then bits = bits | (st.kbm2.mask(kind) or 0) end
        end
        V.lx, V.ly, V.rx, V.ry = R.lx or 0, R.ly or 0, 0, 0
        V.b = bits
        V.lt = (bits & 512) ~= 0 and 1 or 0
        V.rt = (bits & 2048) ~= 0 and 1 or 0
    end
    -- Feed remote mouse / right-stick movement into the mod's direct aim path.
    st.kbm2_turn = function()
        local R = NET.remote
        if not R or os.clock() - NET.last_remote_at > 0.5 then return 0, 0, false end
        local dx = (R.mx or 0) + (R.rx or 0) * 8
        local dy = (R.my or 0) + (R.ry or 0) * 8
        R.mx, R.my = 0, 0
        if st.invert_x then dx = -dx end
        if st.invert_y then dy = -dy end
        local k = 0.0022 * (st.kbm_sens or 1)
        return -dx * k, -dy * k, dx ~= 0 or dy ~= 0
    end
    NET.installed = true
end

-- Door replication milestone: observe native door-open calls, then replay them by
-- stable scene GameObject name on the peer. This does not alter local door behavior.
local door_body_td = safe(sdk.find_type_definition, "app.ropeway.gimmick.action.GimmickBody")
local door_folder_method = door_body_td and safe(function() return door_body_td:get_method("get_FolderHash") end)
local door_map_field = door_body_td and safe(function() return door_body_td:get_field("AssignMapID") end)
local function replicated_door_key(door, name)
    local map = door_map_field and safe(function() return door_map_field:get_data(door) end)
    local folder = door_folder_method and safe(function() return door_folder_method:call(door) end)
    if type(map) == "number" and type(folder) == "number" then
        return string.format("%08x:%08x:%s", map, folder, name)
    end
    return ""
end

local function install_door_sync(api)
    if NET.door_hooked then return end
    local td = safe(sdk.find_type_definition, "app.ropeway.gimmick.action.GimmickDoorBase")
    if not td then return end
    local function capture(args, method_name)
        pcall(function()
            if NET.applying_remote_door then return end
            if method_name == "setPeeked" and sdk.to_int64(args[3]) == 0 then return end
            local door = args and sdk.to_managed_object(args[2])
            if not door then return end
            local go = door:call("get_GameObject")
            local name = go and go:call("get_Name")
            if type(name) ~= "string" or name == "" then return end
            local key = replicated_door_key(door, name)
            local side_arg = method_name == "setPeeked" and args[4] or args[3]
            local side = side_arg and sdk.to_int64(side_arg) or -1
            if side ~= 0 and side ~= 1 then side = -1 end
            local center = door:call("get_Center")
            local p1 = api.p1_go()
            local hunk = api.st.hunk
            local function player_pos(go)
                return go and safe(function() return go:call("get_Transform"):call("get_Position") end)
            end
            local a, b = player_pos(p1), player_pos(hunk)
            local function dist2(p)
                if not p or not center then return math.huge end
                local dx, dy, dz = p.x - center.x, p.y - center.y, p.z - center.z
                return dx * dx + dy * dy + dz * dz
            end
            local pos = dist2(a) <= dist2(b) and a or b
            if not pos then return end
            NET.door_event_seq = NET.door_event_seq + 1
            NET.door_events[#NET.door_events + 1] = {
                id = tostring(NET.local_role) .. ":" .. NET.session_id .. ":" .. tostring(NET.door_event_seq), key = key, name = name, side = side,
                x = pos.x, y = pos.y, z = pos.z
            }
            while #NET.door_events > 8 do table.remove(NET.door_events, 1) end
        end)
    end
    local hooked = false
    for _, method in ipairs({"requestOpenByLever", "setPeeked"}) do
        local m = safe(function() return td:get_method(method) end)
        if m then
            local ok = pcall(sdk.hook, m, function(args) capture(args, method) end, function(ret) return ret end)
            if ok then hooked = true end
        end
    end
    NET.door_hooked = hooked
end

local function apply_remote_doors(api, packet)
    if type(packet.doors) ~= "table" then return end
    local st = api.st
    if NET.frame - NET.door_refresh_frame >= 60 then
        NET.door_refresh_frame = NET.frame
        NET.door_list = {}
        pcall(function()
            local scene = sdk.call_native_func(sdk.get_native_singleton("via.SceneManager"),
                sdk.find_type_definition("via.SceneManager"), "get_CurrentScene")
            local list = scene:call("findComponents(System.Type)",
                sdk.typeof("app.ropeway.gimmick.action.GimmickDoorBase"))
            for i = 0, list:call("get_Count") - 1 do
                local d = list:call("get_Item", i)
                local go = d:call("get_GameObject")
                local name = go and go:call("get_Name")
                if type(name) == "string" and name ~= "" then
                    local key = replicated_door_key(d, name)
                    if key ~= "" then
                        if not NET.door_list[key] then NET.door_list[key] = d:add_ref() end
                        if not NET.door_list[name] then NET.door_list[name] = d:add_ref() end
                    elseif not NET.door_list[name] then
                        NET.door_list[name] = d:add_ref()
                    end
                end
            end
        end)
    end
    for _, event in ipairs(packet.doors) do
        local id = tostring(event.id or "")
        if id ~= "" and not NET.seen_door_events[id] then
            local door
            if event.key and event.key ~= "" then door = NET.door_list[event.key]
            else door = NET.door_list[event.name] end
            if door then
                local remote_pos = Vector3f.new(event.x or 0, event.y or 0, event.z or 0)
                local side = tonumber(event.side)
                if side ~= 0 and side ~= 1 then
                    side = safe(function() return door:call("calcSide", remote_pos) end) or 0
                end
                side = side == 1 and 1 or 0
                NET.applying_remote_door = true
                local ok = pcall(function()
                    local rooms = door:call("get_MyRooms")
                    local ids = {}
                    for i = 0, rooms:call("get_Length") - 1 do
                        local b = rooms:call("GetValue", i)
                        ids[#ids + 1] = type(b) == "number" and b or b:get_field("value__")
                    end
                    if st.area_ready then st.area_ready(ids) end
                    if door:call("requestOpenByLever", side) == true then
                        door:call("setOpenSpeed", 1.0)
                        door:set_field("_TimerContactPl", 1.0)
                    end
                end)
                NET.applying_remote_door = false
                if ok then NET.seen_door_events[id] = true end
            end
        end
    end
    -- Bound the dedupe table; event IDs are monotonic within each sender session.
    local count = 0
    for _ in pairs(NET.seen_door_events) do count = count + 1 end
    if count > 512 then NET.seen_door_events = {} end
end

local function guid_text(value)
    if not value then return "" end
    local a = safe(function() return value:get_field("mData1") end)
    local b = safe(function() return value:get_field("mData2") end)
    local d = safe(function() return value:get_field("mData3") end)
    if a == nil or b == nil or d == nil then return "" end
    local bytes = {}
    for i = 0, 7 do bytes[#bytes + 1] = safe(function() return value:get_field("mData4_" .. i) end) or 0 end
    if a == 0 and b == 0 and d == 0 then
        local zero = true
        for _, byte in ipairs(bytes) do if byte ~= 0 then zero = false; break end end
        if zero then return "" end
    end
    return string.format("%08x-%04x-%04x-%02x%02x-%02x%02x-%02x%02x%02x%02x",
        a, b, d, bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7], bytes[8])
end

-- World-item phase: observe SetItem.setVanish near a player, then remove the
-- matching item on the peer by persistent ItemPositionGuid (name/position fallback).
local function item_near_player(api, pos)
    if not pos then return false end
    local function close(go)
        local p = go and safe(function() return go:call("get_Transform"):call("get_Position") end)
        if not p then return false end
        local dx, dy, dz = p.x - pos.x, p.y - pos.y, p.z - pos.z
        return dx * dx + dy * dy + dz * dz < 12.25
    end
    return close(api.p1_go()) or close(api.st.hunk)
end

local function install_item_sync(api)
    if NET.item_hooked then return end
    local td = safe(sdk.find_type_definition, "app.ropeway.gimmick.action.SetItem")
    local method = td and safe(function() return td:get_method("setVanish") end)
    if not method then return end
    local ok = pcall(sdk.hook, method, function(args)
        pcall(function()
            if NET.applying_remote_item then return end
            local item = args and sdk.to_managed_object(args[2])
            if not item then return end
            local go = item:call("get_GameObject")
            if not go then return end
            local pos = item:call("get_Position")
            if not pos or not item_near_player(api, pos) then return end
            local name = go:call("get_Name")
            if type(name) ~= "string" or name == "" then return end
            local save = safe(function() return item:call("get_SaveData") end)
            local guid = guid_text(save and safe(function() return save:get_field("ItemPositionGuid") end))
            NET.item_event_seq = NET.item_event_seq + 1
            NET.item_events[#NET.item_events + 1] = {
                id = tostring(NET.local_role) .. ":" .. NET.session_id .. ":" .. tostring(NET.item_event_seq),
                guid = guid, name = name, x = pos.x, y = pos.y, z = pos.z
            }
            while #NET.item_events > 12 do table.remove(NET.item_events, 1) end
        end)
    end, function(ret) return ret end)
    NET.item_hooked = ok
end

local function apply_remote_items(packet)
    if type(packet.items) ~= "table" then return end
    if NET.frame - NET.item_refresh_frame >= 30 then
        NET.item_refresh_frame = NET.frame
        NET.item_list = {}
        pcall(function()
            local scene = sdk.call_native_func(sdk.get_native_singleton("via.SceneManager"),
                sdk.find_type_definition("via.SceneManager"), "get_CurrentScene")
            local list = scene:call("findComponents(System.Type)", sdk.typeof("app.ropeway.gimmick.action.SetItem"))
            for i = 0, list:call("get_Count") - 1 do
                local item = list:call("get_Item", i)
                local go = item:call("get_GameObject")
                local name = go and go:call("get_Name")
                local pos = item:call("get_Position")
                local save = safe(function() return item:call("get_SaveData") end)
                local guid = guid_text(save and safe(function() return save:get_field("ItemPositionGuid") end))
                if type(name) == "string" and name ~= "" and pos then
                    NET.item_list[#NET.item_list + 1] = { guid = guid, name = name, x = pos.x, y = pos.y, z = pos.z, ref = item:add_ref() }
                end
            end
        end)
    end
    for _, event in ipairs(packet.items) do
        local id = tostring(event.id or "")
        if id ~= "" and not NET.seen_item_events[id] then
            local best, best_d
            for _, item in ipairs(NET.item_list) do
                local same_guid = type(event.guid) == "string" and event.guid ~= "" and item.guid == event.guid
                local fallback = (not event.guid or event.guid == "") and item.name == event.name
                if same_guid or fallback then
                    local dx, dy, dz = item.x - (event.x or 0), item.y - (event.y or 0), item.z - (event.z or 0)
                    local d = dx * dx + dy * dy + dz * dz
                    if same_guid or not best_d or d < best_d then best, best_d = item, d end
                end
            end
            if best and (best.guid == event.guid and event.guid ~= "" or best_d < 2.25) then
                NET.applying_remote_item = true
                local ok = pcall(best.ref.call, best.ref, "setVanish")
                NET.applying_remote_item = false
                if ok then NET.seen_item_events[id] = true end
            end
        end
    end
    local count = 0
    for _ in pairs(NET.seen_item_events) do count = count + 1 end
    if count > 512 then NET.seen_item_events = {} end
end

local function apply_remote_inventory(api, packet)
    local rec = packet and packet.inventory
    if type(rec) ~= "table" then return end
    local sig = inventory_signature(rec)
    if sig == "" or sig == NET.remote_inventory_sig then return end
    local inv_api = api.st.p2inv
    if type(inv_api) ~= "table" or type(inv_api.apply) ~= "function" or type(inv_api.hunk_inv) ~= "function" then return end
    local hinv = safe(inv_api.hunk_inv)
    if not hinv then return end
    local ok, applied = pcall(inv_api.apply, hinv, rec)
    if ok and applied == true then NET.remote_inventory_sig = sig end
end

local function tick()
    NET.frame = NET.frame + 1
    if NET.frame % 3 ~= 0 then return end

    local api = rawget(_G, "re2coop")
    if type(api) ~= "table" or type(api.st) ~= "table" or type(api.p1_go) ~= "function" then
        NET.note = "HUNK API missing; check re2coop_main.lua."
        return
    end

    local cfg = read_config()
    local status = safe(fs.read, STATUS)
    NET.status = type(status) == "string" and status:gsub("[%s\r\n]+$", "") or "Transport DLL not loaded"
    if not cfg.enabled then NET.note = "Disabled. Set enabled=1 in re2coop_net_config.ini."; return end

    local st = api.st
    NET.local_role = cfg.role or "peer"
    if not api.p1_go() then NET.note = "Load a save first."; return end

    st.ai, st.split, st.pin = false, false, nil
    if not st.hunk and not st.pending and not st.unloading then safe(api.spawn) end
    if not st.hunk then NET.note = "Spawning remote HUNK..."; return end
    local hunk_addr = safe(function() return st.hunk:get_address() end)
    if hunk_addr ~= NET.last_hunk_addr then
        NET.last_hunk_addr = hunk_addr
        NET.remote_inventory_sig = ""
        NET.remote_story = nil
        NET.remote_story_sig = ""
    end

    install_remote_input(api)
    install_door_sync(api)
    install_item_sync(api)
    if not st.p2_src or st.p2_src.uid ~= "re2net" then
        st.p2_src = { kind = "kbm", uid = "re2net", name = "Network player" }
        st.p2_pick, st.p2_uid = "re2net", "re2net"
    end
    st.p2_dev = st.pad and st.pad.vpad or st.p2_dev

    local local_room = ""
    local rooms = safe(st.player_rooms)
    if type(rooms) == "table" then local_room = tostring(rooms[1] or "") end

    local incoming = safe(json.load_file, IN)
    if type(incoming) == "table" and type(incoming.seq) == "number" and incoming.seq ~= NET.last_remote_seq then
        NET.last_remote_seq, NET.last_remote_at, NET.remote = incoming.seq, os.clock(), incoming
        NET.remote_story = type(incoming.story) == "table" and incoming.story or nil
        NET.remote_story_sig = NET.remote_story and story_signature(NET.remote_story) or ""
        local incoming_save = NET.remote_story and NET.remote_story.save_guid or ""
        if incoming_save ~= "" and incoming_save ~= NET.remote_save_guid then
            NET.remote_save_guid = incoming_save
            NET.seen_door_events, NET.seen_item_events = {}, {}
            NET.remote_inventory_sig = ""
        end
        local local_save = NET.local_story and NET.local_story.save_guid or ""
        local remote_save = NET.remote_story and NET.remote_story.save_guid or ""
        local same_save = local_save ~= "" and remote_save ~= "" and local_save == remote_save
        if same_save then
            apply_remote_doors(api, incoming)
            apply_remote_items(incoming)
            apply_remote_inventory(api, incoming)
            apply_remote_enemies(incoming, local_room)
        end
    end

    if os.clock() - NET.last_remote_at > 0.5 then
        NET.remote = nil
        NET.remote_inventory_sig = ""
        NET.remote_story = nil
        NET.remote_story_sig = ""
    end
    local local_save = NET.local_story and NET.local_story.save_guid or ""
    local remote_save = NET.remote_story and NET.remote_story.save_guid or ""
    if NET.remote and (local_save == "" or remote_save == "") then
        NET.note = "Waiting for save identity"
        NET.remote = nil
    elseif NET.remote and local_save ~= remote_save then
        NET.note = "Different saves"
        NET.remote = nil
    elseif NET.remote and NET.remote.room ~= "" and local_room ~= "" and NET.remote.room ~= local_room then
        NET.note = "Different rooms: " .. local_room .. " / " .. tostring(NET.remote.room)
        NET.remote = nil
    elseif NET.remote then
        NET.note = "Remote controls active"
    else
        NET.note = "Waiting for peer data"
    end

    -- Correct large simulation drift using the remote player's position.
    if NET.remote and os.clock() - NET.last_remote_at <= 0.5 and NET.frame % 30 == 0 and NET.remote.room == local_room then
        safe(function()
            local xf = st.hunk:call("get_Transform")
            local p = xf:call("get_Position")
            local dx, dy, dz = p.x - NET.remote.px, p.y - NET.remote.py, p.z - NET.remote.pz
            if dx * dx + dy * dy + dz * dz > 4.0 then
                st.pin = nil
                st.warp_go(st.hunk,
                    Vector3f.new(NET.remote.px, NET.remote.py, NET.remote.pz),
                    Quaternion.new(NET.remote.qw or 1, NET.remote.qx or 0, NET.remote.qy or 0, NET.remote.qz or 0))
            end
        end)
    end

    NET.seq = NET.seq + 1
    local packet = local_packet(api)
    -- Keep a short rolling event window so a lost UDP snapshot does not lose a door opening.
    local newest = NET.door_events[#NET.door_events]
    if newest and NET.seq % 120 == 0 then NET.door_events = { newest } end
    local newest_item = NET.item_events[#NET.item_events]
    if newest_item and NET.seq % 120 == 0 then NET.item_events = { newest_item } end
    NET.mouse_x, NET.mouse_y = 0, 0
    safe(json.dump_file, OUT, packet)
end

local function accumulate_mouse()
    local td = NET.mouse_td
    if not td then td = sdk.find_type_definition("via.hid.MouseDevice"); NET.mouse_td = td end
    local method = td and td:get_method("get_MergedDevice")
    local mouse = method and method:call(nil)
    local delta = mouse and mouse:call("get_DeltaPosition")
    if delta then
        NET.mouse_x = math.max(-400, math.min(400, NET.mouse_x + delta.x))
        NET.mouse_y = math.max(-400, math.min(400, NET.mouse_y + delta.y))
    end
end

re.on_frame(function()
    safe(accumulate_mouse)
    local ok, err = pcall(tick)
    if not ok then NET.note = "Bridge error: " .. tostring(err) end
end)

re.on_draw_ui(function()
    if not imgui.tree_node("RE2 LAN Co-op (prototype)") then return end
    imgui.text("Transport: " .. tostring(NET.status or "waiting"))
    imgui.text("Bridge: " .. tostring(NET.note))
    imgui.text("Hooks: doors=" .. tostring(NET.door_hooked) .. " items=" .. tostring(NET.item_hooked))
    imgui.text("Queued events: doors=" .. tostring(#NET.door_events) .. " items=" .. tostring(#NET.item_events))
    imgui.text("Config: reframework/data/re2coop_net_config.ini")
    imgui.text("Use the same save, game build, HUNK mod version and room name on both PCs.")
    imgui.text("Experimental: door, world-item removal and inventory snapshots; enemy/story sync is not implemented.")
    imgui.text("Inventory: local=" .. tostring(NET.local_inventory_sig ~= "") .. " remote=" .. tostring(NET.remote_inventory_sig ~= ""))
    local story_status = "waiting"
    if NET.local_story_sig ~= "" and NET.remote_story_sig ~= "" then
        story_status = NET.local_story_sig == NET.remote_story_sig and "matched" or "different"
    end
    imgui.text("Story observation: " .. story_status)
    imgui.text("Enemy HP: local=" .. tostring(#NET.local_enemies) .. " remote=" .. tostring(NET.remote_enemy_count) .. " reconciled=" .. tostring(NET.enemy_hp_applied))
    imgui.tree_pop()
end)
