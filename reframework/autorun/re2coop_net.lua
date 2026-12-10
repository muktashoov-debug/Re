-- RE2 LAN Co-op bridge (prototype)
-- Requires re2coop_main.lua and the native re2coop_net.dll transport.

local NET = { frame = 0, seq = 0, last_remote_seq = -1, last_remote_at = 0,
    remote = nil, installed = false, mouse_x = 0, mouse_y = 0, sticks = {}, button_states = {}, note = "Waiting for RE2 Co-op HUNK..." }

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

local function local_packet(api)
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
        mx = NET.mouse_x, my = NET.mouse_y }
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
    if not api.p1_go() then NET.note = "Load a save first."; return end

    st.ai, st.split, st.pin = false, false, nil
    if not st.hunk and not st.pending and not st.unloading then safe(api.spawn) end
    if not st.hunk then NET.note = "Spawning remote HUNK..."; return end

    install_remote_input(api)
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
    end

    if NET.remote and NET.remote.room ~= "" and local_room ~= "" and NET.remote.room ~= local_room then
        NET.note = "Different rooms: " .. local_room .. " / " .. tostring(NET.remote.room)
        NET.remote = nil
    else NET.note = "Remote controls active" end

    -- Correct large simulation drift using the remote player's position.
    if NET.remote and NET.frame % 30 == 0 and NET.remote.room == local_room then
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
    imgui.text("Config: reframework/data/re2coop_net_config.ini")
    imgui.text("Use the same save, game build, HUNK mod version and room name on both PCs.")
    imgui.text("This prototype syncs controls. Enemy/world progression is not authoritative yet.")
    imgui.tree_pop()
end)
