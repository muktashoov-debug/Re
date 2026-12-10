-- RE2 Co-op: HUNK  install check (v1.6.1; keep the version below the same as re2coop_main.lua's)
-- Its own small script, so its warnings show even when the main script (re2coop_main.lua) can't run: an old
-- REFramework, a damaged or missing main script, a script error while it loads. REFramework runs each script in
-- reframework\autorun on its own, so this one keeps going when the main one stops.
-- Written for any REFramework, old ones included: only the basics, every call guarded.
-- What it checks (title screen; the list is also in the REFramework menu > RE2 Co-op: Install check):
--   the main script didn't load (missing, damaged, or stopped by an error) - REFramework too old - two copies of the mod -
--   the two scripts from different versions - a version of the game the mod isn't made for - REFramework's VR mode
--   loaded (openvr_api.dll / openxr_loader.dll) - old sound files (note) - and the main script's own deeper checks
--   (re2coop_main.lua hands them over: the controller helper plugin's version, Classic Cameras' settings, the menu font,
--   settings saved by a newer version).
-- The pop-up: with the main script running it's drawn in the co-op menus' look (the main script draws it from this
-- list, closes with B / Back, Esc or a click); without it, a plain window drawn here. Once per game start. Extras >
-- Install check on the title screen turns it off, except "the mod didn't start" and "REFramework is too old".
local CHECK = { version = "1.6.1", order = "1.6.1", list = nil, dismissed = false, first_title = nil, frames = 0, extra = {} }
-- (testing only, set from the dev bridge: CHECK.sim = { old_ref, no_main, copies, version, build = "<n>", vr, sfx, and the
-- main script's pads, cc, font, newer } makes each message come up through its own code path. nil for players.)
CHECK.sim = nil
_G.RE2COOP_CHECK = CHECK

local function S(f, ...) local ok, v = pcall(f, ...); if ok then return v end; return nil end
local function G(name) return rawget(_G, name) end
local function has(tname, key)
    local t = G(tname)
    if t == nil then return false end
    local ok, v = pcall(function() return t[key] end)
    return ok and v ~= nil
end
local function vnum(s)   -- "1.4.10" -> comparable number
    local a, b, c = tostring(s or ""):match("^(%d+)%.(%d+)%.?(%d*)")
    if not a then return nil end
    return tonumber(a) * 1000000 + tonumber(b) * 1000 + (tonumber(c) or 0)
end

-- the game's own build number: the two Steam versions the mod is made for (TDB -> build)
local GAME_BUILDS = { [66] = { n = "107814", name = "Non-RT" }, [70] = { n = "111759", name = "RT" } }
local function tdb() return S(function() return G("sdk").get_tdb_version() end) end
local function game_build()
    local sdk = G("sdk"); if not sdk then return nil end
    local t = S(function() return sdk.find_type_definition("via.version") end)
    local m = t and S(function() return t:get_method("getVersionString") end)
    local v = m and S(function() return m:call(nil) end)
    return v ~= nil and tostring(v) or nil
end
CHECK.game_build = game_build

-- what the main script needs from REFramework (the main script refuses to start without the first group)
local NEED = { { "thread", "get_id" }, { "thread", "get_hook_storage" }, { "sdk", "hook" }, { "sdk", "to_valuetype" },
    { "sdk", "create_instance" }, { "sdk", "get_tdb_version" }, { "re", "on_pre_application_entry" }, { "re", "on_application_entry" },
    { "fs", "read" }, { "fs", "write" }, { "json", "load_file" }, { "json", "dump_file" },
    { "draw", "filled_quad" }, { "imgui", "calc_text_size" }, { "imgui", "set_cursor_screen_pos" }, { "imgui", "text_colored" } }

local function main_loaded() return G("RE2COOP_LOADED") end

-- the setting (co-op menu > Extras > Install check on the title screen): from the running main script, else its file
local function enabled()
    local L = main_loaded()
    if L and L.enabled then local v = S(L.enabled); if v ~= nil then return v end end
    local json = G("json")
    local t = json and S(function() return json.load_file("re2coop_hunk_config.json") end)
    if type(t) == "table" and t.install_check == false then return false end
    return true
end

function CHECK.run()
    local sim = CHECK.sim or {}
    local out = {}
    local function add(sev, title, text, always) out[#out + 1] = { sev = sev, title = title, text = text, always = always } end
    -- REFramework too old
    local miss = {}
    for _, n in ipairs(NEED) do if not has(n[1], n[2]) then miss[#miss + 1] = n[1] .. "." .. n[2] end end
    if not (has("imgui", "push_font_size") or has("imgui", "load_font")) then miss[#miss + 1] = "imgui.push_font_size or load_font" end
    if sim.old_ref then miss[#miss + 1] = "thread.get_id (test)" end
    local old_ref = #miss > 0
    if old_ref then
        add("error", "REFramework is too old for this mod",
            "Update REFramework to the build for your version of the game, from its v1.5.9.1 release on GitHub: RE2.zip for the current Steam version, RE2_TDB66.zip for the Non-RT beta \"dx11_non-rt\" (see the README). Missing: " .. table.concat(miss, ", ") .. ".", true)
    end
    -- the main script didn't load
    local L = main_loaded()
    if sim.no_main then L = nil end
    if not L and not old_ref then
        add("error", "The co-op mod didn't start",
            "reframework\\autorun\\re2coop_main.lua didn't finish loading: it's missing, damaged, or stopped by an error. The REFramework menu (Insert) > ScriptRunner shows the error. Extract the mod's zip again; if it still happens, send us reframework\\data\\re2coop_crumbs.txt and re2_framework_log.txt (next to re2.exe). If you removed the mod on purpose, also delete reframework\\autorun\\re2coop_check.lua.", true)
    end
    -- two copies, or the two scripts from different versions
    if (G("RE2COOP_COPIES") or 1) > 1 or sim.copies then
        add("error", "Two copies of the mod are running",
            "There's more than one co-op script in reframework\\autorun (an older version kept under another name, or a copy). Keep only re2coop_main.lua and re2coop_check.lua there and restart the game.")
    end
    local lv = L and (sim.version and "1.5.1-Revised (test)" or L.version)
    if lv and lv ~= CHECK.version then
        add("warn", "The mod's files are from different versions",
            "re2coop_main.lua is " .. tostring(lv) .. " but re2coop_check.lua is " .. CHECK.version .. ". Extract the newest zip again so both come from the same version.")
    end
    -- a version of the game the mod isn't made for
    local gb, t = game_build(), tdb()
    if sim.build then gb = tostring(sim.build) end
    local want = t and GAME_BUILDS[t]
    if gb and not (want and want.n == gb) then
        local a, b = tonumber(gb), want and tonumber(want.n)
        if a and b and a > b then
            add("error", "Newer version of the game",
                "This game (build " .. gb .. ") is newer than the " .. want.name .. " version this mod was made for (build " .. want.n .. "). A game update can make the mod show errors or stop working. Check for a newer version of the mod.")
        else
            add("error", "Old or unsupported version of the game",
                "This copy of Resident Evil 2 (build " .. gb .. ") isn't a version this mod is made for: Steam's current version (RT, build " .. GAME_BUILDS[70].n .. ") or its Non-RT beta \"dx11_non-rt\" (build " .. GAME_BUILDS[66].n .. "). On an old or modified copy the mod can show errors, freeze the game or not work at all. Update the game through Steam (or switch to the Non-RT beta) and use the matching REFramework (see the README).")
        end
    end
    -- REFramework's VR mode loaded
    local vr = G("vrmod")
    local vr_on = vr and ((S(function() return vr:is_openvr_loaded() end) == true) or (S(function() return vr:is_openxr_loaded() end) == true))
    if vr_on or sim.vr then
        add("error", "VR files are installed: remove them",
            "REFramework found openvr_api.dll / openxr_loader.dll in the game folder and switched on its VR mode, which takes over the camera and rendering the co-op mod relies on: the mod may not work correctly. Delete those two files from the folder with re2.exe, and REFramework's VR scripts (re2_vr_*.lua, such as re2_vr_melee.lua and re2_vr_crosshair.lua) from reframework\\autorun.")
    end
    -- notes (list only): old files that do nothing
    local fs = G("fs")
    if sim.sfx or (fs and S(function() return fs.read("re2coop_sfx.txt") end)) then
        add("note", "Old sound files from 1.4.7 or earlier",
            "reframework\\plugins\\re2coop_sfx.dll and reframework\\data\\re2coop_sfx aren't used any more and can be deleted.")
    end
    -- the main script's own checks
    if L and L.deep then for _, e in ipairs(S(L.deep, sim) or {}) do out[#out + 1] = e end end
    for _, e in ipairs(CHECK.extra or {}) do out[#out + 1] = e end   -- (dev bridge: test entries)
    local RANK = { error = 1, warn = 2, note = 3 }
    for i = 2, #out do   -- (errors first; stable)
        local e, j = out[i], i - 1
        while j >= 1 and (RANK[out[j].sev] or 2) > (RANK[e.sev] or 2) do out[j + 1] = out[j]; j = j - 1 end
        out[j + 1] = e
    end
    CHECK.list = out
    return out
end

function CHECK.info()
    local rf = G("reframework")
    local tag = rf and S(function() return rf:get_tag() end) or "?"
    local cc = rf and S(function() return rf:get_commit_count() end)
    local hash = tostring(rf and S(function() return rf:get_commit_hash() end) or ""):sub(1, 8)
    local L, t = main_loaded(), tdb()
    return string.format("Mod %s   REFramework %s%s%s   %s game (TDB %s, build %s)", (L and L.version) or (CHECK.version .. ", not running"), tag,
        cc and (" #" .. cc) or "", hash ~= "" and (" " .. hash) or "", (type(t) == "number" and t < 70) and "Non-RT" or "RT", tostring(t), tostring(game_build() or "?"))
end

-- what the pop-up shows now: nothing once closed, off in Extras (except the always-shown ones), or not on the title screen
function CHECK.to_show()
    if CHECK.dismissed or CHECK.list == nil then return {} end
    local on, show = enabled(), {}
    for _, e in ipairs(CHECK.list) do if e.sev ~= "note" and (on or e.always) then show[#show + 1] = e end end
    return show
end

local function on_title()
    local sdk = G("sdk"); if not sdk then return nil end
    local mf = S(function() return sdk.get_managed_singleton("app.ropeway.gamemastering.MainFlowManager") end)
    if mf == nil then return nil end
    return S(function() return mf:call("get_IsInTitle") end) == true and S(function() return mf:call("get_IsInGame") end) ~= true
end
CHECK.on_title = on_title

-- keys and pads for the plain window (B / Back on any pad, Esc)
local function key_down(vk) local rf = G("reframework"); return rf ~= nil and S(function() return rf:is_key_down(vk) end) == true end
local function pad_bits()
    local sdk = G("sdk"); if not sdk then return 0 end
    local gp = S(function() return sdk.get_native_singleton("via.hid.GamePad") end)
    local td = S(function() return sdk.find_type_definition("via.hid.GamePad") end)
    local d = gp and td and S(function() return sdk.call_native_func(gp, td, "get_MergedDevice") end)
    return d and (S(function() return d:call("get_Button") end) or 0) or 0
end
-- a text in lines of at most n characters, broken at spaces
function CHECK.wrap(text, n)
    local out, line = {}, ""
    for word in tostring(text):gmatch("%S+") do
        if #line > 0 and #line + 1 + #word > n then out[#out + 1] = line; line = word
        else line = (#line > 0) and (line .. " " .. word) or word end
    end
    if #line > 0 then out[#out + 1] = line end
    return out
end
local SEVNAME = { error = "ERROR", warn = "WARNING", note = "NOTE" }
local SEVCOL = { error = 0xFF5A5AE6, warn = 0xFF4AB8E8, note = 0xFFA6A6A6 }
local prev_pad, prev_esc = 0, false

local re_ = G("re")
if re_ and re_.on_frame then
    re_.on_frame(function()
        CHECK.frames = CHECK.frames + 1
        local title = on_title()
        if title == false then CHECK.first_title = nil; CHECK.list = nil; return end
        -- (no flow manager to ask, e.g. a REFramework too old for sdk: go by time instead)
        if title == nil and CHECK.frames < 600 then return end
        CHECK.first_title = CHECK.first_title or CHECK.frames
        -- the main script loads before the title screen; 3 s in, a missing one is missing
        if CHECK.list == nil and (main_loaded() or CHECK.frames - CHECK.first_title > 180) then pcall(CHECK.run) end
        if CHECK.list == nil then return end
        local L = main_loaded()
        if L and L.draws and not (CHECK.sim and CHECK.sim.no_main) then return end   -- (the main script draws the pop-up in the menus' look)
        local show = CHECK.to_show()
        if #show == 0 then return end
        local imgui = G("imgui"); if not (imgui and imgui.begin_window) then return end
        local bits = pad_bits()
        local close = (bits & (128 | 16384)) ~= 0 and (prev_pad & (128 | 16384)) == 0
        prev_pad = bits
        local esc = key_down(0x1B)
        if esc and not prev_esc then close = true end
        prev_esc = esc
        if close then CHECK.dismissed = true; return end
        -- (centred near the top, sized to its text: AlwaysAutoResize; the text is broken into lines here, since
        -- an old REFramework may have no text_wrapped)
        local V2 = G("Vector2f")
        local ds = imgui.get_display_size and S(imgui.get_display_size)
        if V2 and ds and imgui.set_next_window_pos then
            local pos = V2.new(ds.x / 2, ds.y * 0.22)
            if not pcall(imgui.set_next_window_pos, pos, 1, V2.new(0.5, 0)) then pcall(imgui.set_next_window_pos, V2.new(ds.x / 2 - 400, ds.y * 0.22), 1) end
        end
        local ok, shown = pcall(imgui.begin_window, "RE2 Co-op: HUNK install check: " .. #show .. (#show == 1 and " problem" or " problems"), true, 64)
        if not ok then return end
        if shown == false then CHECK.dismissed = true end
        pcall(function()   -- (the body may fail on an old REFramework; the window is always ended below)
            for _, e in ipairs(show) do
                if imgui.text_colored then imgui.text_colored(SEVNAME[e.sev] or "?", SEVCOL[e.sev] or SEVCOL.warn) else imgui.text(SEVNAME[e.sev] or "?") end
                imgui.same_line()
                imgui.text(e.title)
                for _, l in ipairs(CHECK.wrap(e.text, 110)) do imgui.text("    " .. l) end
                imgui.text("")
            end
            imgui.text(CHECK.info())
            imgui.text("Close: B / Back, Esc, or the button.   Turn this off: co-op menu > Extras > Install check on the title screen.")
            if imgui.button("Close") then CHECK.dismissed = true end
        end)
        pcall(imgui.end_window)
    end)
end

-- the full list, notes included, in the REFramework menu
if re_ and re_.on_draw_ui then
    re_.on_draw_ui(function()
        local imgui = G("imgui"); if not imgui then return end
        local ok, open = pcall(imgui.tree_node, "RE2 Co-op: Install check")
        if not (ok and open) then return end
        pcall(function()   -- (the node is always popped below)
            local list = CHECK.list or CHECK.run()
            imgui.text(CHECK.info())
            if #list == 0 then imgui.text("Nothing wrong found.") end
            for _, e in ipairs(list) do
                imgui.text(SEVNAME[e.sev] or "?")
                imgui.same_line()
                imgui.text(e.title)
                for _, l in ipairs(CHECK.wrap(e.text, 110)) do imgui.text("    " .. l) end
            end
            if imgui.button("Check again") then pcall(CHECK.run) end
            imgui.same_line()
            if imgui.button("Show the pop-up again") then CHECK.dismissed, CHECK.list = false, nil end
        end)
        pcall(imgui.tree_pop)
    end)
end
