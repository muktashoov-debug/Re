-- RE2 LAN world probe
-- Read-only REFramework diagnostics for identifying safe story, item, door and enemy hooks.
-- Writes reframework/data/re2coop_world_probe.txt once a player is loaded. It does not alter game state.

local function safe(fn, ...)
    local ok, value = pcall(fn, ...)
    if ok then return value end
    return nil
end

local lines = {}
local function add(s) lines[#lines + 1] = tostring(s) end
local function type_dump(name)
    local td = safe(sdk.find_type_definition, name)
    if not td then add("\nTYPE " .. name .. " [NOT FOUND]"); return end
    add("\nTYPE " .. name)
    local methods = safe(function() return td:get_methods() end) or {}
    local n = 0
    for _, m in ipairs(methods) do
        if n >= 180 then add("  ... method limit reached"); break end
        local params = {}
        local ptypes = safe(function() return m:get_param_types() end) or {}
        for _, p in ipairs(ptypes) do
            params[#params + 1] = safe(function() return p:get_full_name() end) or "?"
        end
        add(string.format("  M %s(%s)%s", safe(function() return m:get_name() end) or "?",
            table.concat(params, ", "), safe(function() return m:is_static() end) and " [static]" or ""))
        n = n + 1
    end
    local fields = safe(function() return td:get_fields() end) or {}
    n = 0
    for _, f in ipairs(fields) do
        if n >= 120 then add("  ... field limit reached"); break end
        add(string.format("  F %s : %s%s", safe(function() return f:get_name() end) or "?",
            safe(function() return f:get_type():get_full_name() end) or "?",
            safe(function() return f:is_static() end) and " [static]" or ""))
        n = n + 1
    end
end

local function scene_component_count(type_name)
    local scene = safe(function()
        return sdk.call_native_func(sdk.get_native_singleton("via.SceneManager"),
            sdk.find_type_definition("via.SceneManager"), "get_CurrentScene")
    end)
    local list = scene and safe(function() return scene:call("findComponents(System.Type)", sdk.typeof(type_name)) end)
    return list and (safe(function() return list:call("get_Count") end) or 0) or -1
end

local function runtime_dump()
    add("\n=== RUNTIME ===")
    local pm = safe(function() return sdk.get_managed_singleton("app.ropeway.PlayerManager") end)
    local p1 = pm and safe(function() return pm:call("get_CurrentPlayer") end)
    add("PlayerManager current=" .. tostring(p1 and safe(function() return p1:call("get_Name") end) or "nil"))
    local inv = p1 and safe(function() return p1:call("getComponent(System.Type)", sdk.typeof("app.ropeway.survivor.Inventory")) end)
    add("P1 Inventory=" .. tostring(inv ~= nil))
    local em = safe(function() return sdk.get_managed_singleton("app.ropeway.EnemyManager") end)
    local function guid_text(g)
        if not g then return "nil" end
        local a = safe(function() return g:get_field("mData1") end)
        local b = safe(function() return g:get_field("mData2") end)
        local d = safe(function() return g:get_field("mData3") end)
        if a == nil or b == nil or d == nil then return "unreadable" end
        local bytes = {}
        for j = 0, 7 do bytes[#bytes + 1] = safe(function() return g:get_field("mData4_" .. j) end) or 0 end
        return string.format("%08x-%04x-%04x-%02x%02x-%02x%02x-%02x%02x%02x%02x",
            a, b, d, bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7], bytes[8])
    end
    local registry = em and safe(function() return em:call("get_EnemyList") end)
    local registry_count = registry and (safe(function() return registry:call("get_Count") end) or -1) or -1
    add("EnemyList registry count=" .. tostring(registry_count))
    for i = 0, math.min(registry_count - 1, 15) do
        local rec = safe(function() return registry:call("get_Item(System.Int32)", i) end)
        local id = rec and safe(function() return rec:call("get_GUID") end)
        local kind = rec and safe(function() return rec:call("get_KindID") end)
        local ctrl = rec and safe(function() return rec:call("get_Controller") end)
        local hp = ctrl and safe(function()
            local h = ctrl:get_field("<HitPoint>k__BackingField")
            return h and h:call("get_CurrentHitPoint")
        end)
        local go = ctrl and safe(function() return ctrl:call("get_GameObject") end)
        local name = go and safe(function() return go:call("get_Name") end)
        local context = rec and safe(function() return rec:call("get_Context") end)
        local inherit = context and safe(function() return context:call("get_InheritID") end)
        local context_dead = context and safe(function() return context:call("get_IsEliminated") end)
        local context_status = context and safe(function() return context:call("get_Status") end)
        local stored = rec and safe(function() return rec:call("get_ContextData") end)
        local stored_hp = stored and safe(function() return stored:call("get_CurrentHitPoint") end)
        local stored_dead = stored and safe(function() return stored:call("get_Eliminated") end)
        add(string.format("RegistryEnemy[%d] guid=%s kind=%s inherit=%s controller=%s name=%s hp=%s live=%s context_dead=%s context_status=%s stored_hp=%s stored_dead=%s",
            i, guid_text(id), tostring(kind), tostring(inherit), tostring(ctrl ~= nil), tostring(name),
            tostring(hp), tostring(ctrl and safe(function() return ctrl:call("get_IsLive") end)),
            tostring(context_dead), tostring(context_status), tostring(stored_hp), tostring(stored_dead)))
    end
    local enemies = em and safe(function() return em:call("get_ActiveEnemyList") end)
    local count = enemies and (safe(function() return enemies:call("get_Count") end) or -1) or -1
    add("ActiveEnemyList count=" .. tostring(count))
    for i = 0, math.min(count - 1, 11) do
        local ctrl = safe(function() return enemies:call("get_Item", i) end)
        local go = ctrl and safe(function() return ctrl:call("get_GameObject") end)
        local point = ctrl and safe(function() return ctrl:get_field("<HitPoint>k__BackingField") end)
        local think = ctrl and safe(function() return ctrl:get_field("<Think>k__BackingField") end)
        local think_type = think and safe(function() return think:get_type_definition():get_full_name() end)
        local think_live = think and safe(function() return think:call("get_IsLive") end)
        local hp = point and safe(function() return point:call("get_CurrentHitPoint") end)
        local default_hp = point and safe(function() return point:call("get_DefaultHitPoint") end)
        local dead = point and safe(function() return point:call("get_IsDead") end)
        local id = ctrl and safe(function() return ctrl:get_field("<ContextGUID>k__BackingField") end)
        local name = go and safe(function() return go:call("get_Name") end)
        add(string.format("ActiveEnemy[%d] guid=%s name=%s kind=%s inherit=%s think=%s think_live=%s live=%s active=%s hp=%s/%s dead=%s",
            i, guid_text(id), tostring(name),
            tostring(ctrl and safe(function() return ctrl:call("get_KindID") end)),
            tostring(ctrl and safe(function() return ctrl:call("get_InheritID") end)), tostring(think_type), tostring(think_live),
            tostring(ctrl and safe(function() return ctrl:call("get_IsLive") end)),
            tostring(ctrl and safe(function() return ctrl:call("get_IsActiveEnemy") end)),
            tostring(hp), tostring(default_hp), tostring(dead)))
    end
    local scene = safe(function()
        return sdk.call_native_func(sdk.get_native_singleton("via.SceneManager"),
            sdk.find_type_definition("via.SceneManager"), "get_CurrentScene")
    end)
    local item_type = "app.ropeway.gimmick.action.SetItem"
    local items = scene and safe(function() return scene:call("findComponents(System.Type)", sdk.typeof(item_type)) end)
    local item_count = items and (safe(function() return items:call("get_Count") end) or -1) or -1
    add("SetItem components=" .. tostring(item_count))
    for i = 0, math.min(item_count - 1, 11) do
        local item = safe(function() return items:call("get_Item", i) end)
        local go = item and safe(function() return item:call("get_GameObject") end)
        local name = go and safe(function() return go:call("get_Name") end)
        local pos = item and safe(function() return item:call("get_Position") end)
        local save = item and safe(function() return item:call("get_SaveData") end)
        local guid = save and safe(function() return save:get_field("ItemPositionGuid") end)
        add(string.format("Item[%d] name=%s pos=%s guid=%s", i, tostring(name),
            pos and string.format("%.2f,%.2f,%.2f", pos.x, pos.y, pos.z) or "nil", guid_text(guid)))
    end
    local door_type = "app.ropeway.gimmick.action.GimmickDoorBase"
    local doors = scene and safe(function() return scene:call("findComponents(System.Type)", sdk.typeof(door_type)) end)
    local door_count = doors and (safe(function() return doors:call("get_Count") end) or -1) or -1
    add("Door components=" .. tostring(door_count))
    local body_td = safe(sdk.find_type_definition, "app.ropeway.gimmick.action.GimmickBody")
    local map_field = body_td and safe(function() return body_td:get_field("AssignMapID") end)
    local folder_method = body_td and safe(function() return body_td:get_method("get_FolderHash") end)
    for i = 0, math.min(door_count - 1, 7) do
        local door = safe(function() return doors:call("get_Item", i) end)
        local go = door and safe(function() return door:call("get_GameObject") end)
        local name = go and safe(function() return go:call("get_Name") end)
        local map = door and map_field and safe(function() return map_field:get_data(door) end)
        local folder = door and folder_method and safe(function() return folder_method:call(door) end)
        add(string.format("Door[%d] name=%s map=%s folder=%s opened=%s locked=%s",
            i, tostring(name), tostring(map), tostring(folder),
            tostring(door and safe(function() return door:call("get_IsOpened") end)),
            tostring(door and safe(function() return door:call("get_IsLocked") end))))
    end
    local flow = safe(function() return sdk.get_managed_singleton("app.ropeway.gamemastering.MainFlowManager") end)
    if flow then
        for _, method in ipairs({"get_IsInTitle", "get_IsInLoadGameData", "get_IsFinishedLoadScene",
            "get_CurrentScenarioType", "get_LoadLocation"}) do
            add("MainFlow." .. method .. "=" .. tostring(safe(function() return flow:call(method) end)))
        end
    end
    local timeline = safe(function() return sdk.get_managed_singleton("app.ropeway.gamemastering.TimelineEventManager") end)
    if timeline then
        for _, method in ipairs({"get_InCameraEvent", "get_CameraEventStandby", "get_CameraEventPlay",
            "get_CameraEventEnableSkip", "get_CameraEventSkiped", "get_CameraEventNoSubtitle",
            "get_CurrentFrameForWwise"}) do
            add("Timeline." .. method .. "=" .. tostring(safe(function() return timeline:call(method) end)))
        end
        local contents = safe(function() return timeline:call("get_ActivateContentsList") end)
        local n = contents and (safe(function() return contents:get_size() end) or 0) or 0
        add("Timeline active contents=" .. tostring(n))
        for i = 0, math.min(n - 1, 7) do
            local entry = safe(function() return contents:get_element(i) end)
            if entry then
                add(string.format("Timeline[%d] event=%s state=%s order=%s",
                    i, tostring(safe(function() return entry:call("get_EventID") end)),
                    tostring(safe(function() return entry:call("get_CurrentState") end)),
                    tostring(safe(function() return entry:call("get_CurrentOrder") end))))
            end
        end
    end
    local movies = safe(function() return sdk.get_managed_singleton("app.ropeway.gamemastering.MovieManager") end)
    add("MovieManager playing=" .. tostring(movies and safe(function() return movies:call("get_IsPlayingMovie") end)))
end

local function run()
    add("RE2 LAN read-only world probe")
    add("TDB=" .. tostring(safe(sdk.get_tdb_version)))
    local types = {
        "app.ropeway.EnemyManager",
        "app.ropeway.enemy.EmCommonContext",
        "app.ropeway.enemy.EnemyThinkBehavior",
        "app.ropeway.enemy.em0000.Em0000ThinkBase",
        "app.ropeway.enemy.em0000.Em0000Think",
        "app.ropeway.EnemyController",
        "app.ropeway.EnemyHitPointController",
        "app.Collision.HitController.DamageInfo",
        "app.ropeway.EnemyManager.RegisterEnemyInfo",
        "app.ropeway.enemy.savedata.EmSaveData",
        "app.ropeway.HitPointController",
        "app.ropeway.gimmick.action.SetItem",
        "app.ropeway.item.ItemPositions",
        "app.ropeway.gimmick.action.SetItem.SetItemSaveData",
        "app.ropeway.gamemastering.ItemManager.SetItems",
        "app.ropeway.gimmick.action.GimmickBody",
        "app.ropeway.gimmick.action.GimmickAction",
        "app.ropeway.gimmick.action.GimmickDoorBase.DoorSaveData",
        "app.ropeway.gimmick.action.TriggerKey",
        "app.ropeway.gimmick.action.GimmickDoorBase",
        "app.ropeway.survivor.Inventory",
        "app.ropeway.survivor.Equipment",
        "app.ropeway.gamemastering.ItemManager",
        "app.ropeway.gamemastering.MainFlowManager",
        "app.ropeway.gamemastering.TimelineEventManager",
        "app.ropeway.gamemastering.MovieManager",
        "app.ropeway.timeline.TimelineContents",
        "app.ropeway.timeline.TimelinePerformance",
        "app.ropeway.timeline.PerformanceInfo",
        "app.ropeway.gamemastering.GameDataManager",
        "app.ropeway.gamemastering.SaveDataManager",
        "app.ropeway.gamemastering.ScenarioManager",
        "app.ropeway.ScenarioManager",
        "app.ropeway.GameManager",
        "app.ropeway.gimmick.action.GimmickBase",
        "app.ropeway.gimmick.action.GimmickSwitchBase",
        "app.ropeway.gimmick.action.GimmickPuzzleBase",
        "app.ropeway.gimmick.action.GimmickLeverBase",
        "app.ropeway.gimmick.action.GimmickLadder",
        "app.ropeway.gui.GUIMaster",
        "app.ropeway.PlayerManager",
    }
    for _, name in ipairs(types) do type_dump(name) end
    runtime_dump()
    local content = table.concat(lines, "\n") .. "\n"
    local ok, err = pcall(fs.write, "re2coop_world_probe.txt", content)
    if not ok then
        safe(function() log.error("[re2coop] world probe write failed: " .. tostring(err)) end)
    else
        safe(function() log.info("[re2coop] world probe written: reframework/data/re2coop_world_probe.txt") end)
    end
end

local finished = false
re.on_frame(function()
    if finished then return end
    local pm = safe(function() return sdk.get_managed_singleton("app.ropeway.PlayerManager") end)
    local p1 = pm and safe(function() return pm:call("get_CurrentPlayer") end)
    if p1 == nil then return end
    finished = true
    local ok, err = pcall(run)
    if not ok then
        safe(function() fs.write("re2coop_world_probe.txt", "Probe error: " .. tostring(err) .. "\n") end)
    end
end)

re.on_draw_ui(function()
    if imgui.tree_node("RE2 LAN World Probe (read-only)") then
        imgui.text("Collects RE2 item, door, enemy, inventory and story API names.")
        imgui.text("Output: reframework/data/re2coop_world_probe.txt")
        imgui.text("No game state is changed.")
        imgui.tree_pop()
    end
end)
