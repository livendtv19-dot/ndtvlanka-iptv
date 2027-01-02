-- NDTV LANKA: read-only ONAIR mode diagnostic, separate from the VLC probe.
-- Logs local state only; does not change OBS, files, or network settings.
local obs = obslua
local interval, last = 5, ""
local names = {"LOOP", "DRONE LIVE", "Stay Tuned", "LIVE"}
local function log(s)
    obs.script_log(obs.LOG_INFO, "[NDTV LANKA MODE] " .. s)
end
local function visible(item)
    return item ~= nil and obs.obs_sceneitem_visible(item)
end
local function read_mode(source)
    local scene_name = obs.obs_source_get_name(source)
    if scene_name ~= "Scene" then return "Mode=UNKNOWN | unexpected scene=" .. scene_name end
    local scene = obs.obs_scene_from_source(source)
    if not scene then return "Mode=UNKNOWN | no programme scene context" end
    local group = obs.obs_scene_find_source(scene, "ONAIR")
    if not group then return "Mode=UNKNOWN | ONAIR missing" end
    local inner = obs.obs_sceneitem_group_get_scene(group)
    if not inner then return "Mode=UNKNOWN | ONAIR not a group" end
    local movies = obs.obs_scene_find_source(scene, "Movies")
    local ad = obs.obs_scene_find_source(scene, "ND Creations Video Ad")
    if not movies or not ad then return "Mode=UNKNOWN | Movies or Video Ad missing" end
    local group_on = visible(group)
    local active, flags = {}, {}
    for _, name in ipairs(names) do
        local item = obs.obs_scene_find_source(inner, name)
        if not item then return "Mode=UNKNOWN | missing ONAIR item=" .. name end
        local on = group_on and visible(item)
        flags[#flags+1] = name .. "=" .. tostring(on)
        if on then active[#active+1] = name end
    end
    local movie_on, ad_on = visible(movies), visible(ad)
    local state = obs.obs_source_media_get_state(obs.obs_sceneitem_get_source(movies))
    local playing = state == obs.OBS_MEDIA_STATE_PLAYING
    local paused = state == obs.OBS_MEDIA_STATE_PAUSED
    local movie_state = playing and "playing" or (paused and "paused" or tostring(state))
    local mode
    if #active > 1 or (ad_on and #active > 0) then
        mode = "CONFLICT"
    elseif ad_on then
        mode = "AD_BREAK"
    elseif #active == 1 then
        mode = active[1]
    elseif movie_on and playing then
        mode = "MOVIES"
    elseif movie_on and paused then
        mode = "MOVIES_PAUSED"
    else
        mode = "UNKNOWN"
    end
    return "Mode=" .. mode .. " | Scene=" .. scene_name
        .. " | ONAIR=" .. tostring(group_on) .. " | " .. table.concat(flags, " | ")
        .. " | MoviesVisible=" .. tostring(movie_on) .. " | MoviesState=" .. movie_state
        .. " | VideoAd=" .. tostring(ad_on)
end
local function capture(force)
    local source = obs.obs_frontend_get_current_scene()
    if not source then
        local msg = "Mode=UNKNOWN | no active scene"
        if force or last ~= msg then last = msg; log(msg) end
        return
    end
    local ok, result = pcall(read_mode, source)
    obs.obs_source_release(source)
    if not ok then error(result) end
    if force or last ~= result then last = result; log(result) end
end
local function tick()
    local ok, err = pcall(capture, false)
    if not ok then
        obs.timer_remove(tick)
        log("Diagnostic stopped after API error: " .. tostring(err))
    end
end
function script_description()
    return "NDTV LANKA read-only ONAIR visibility and Movies state diagnostic. Local logs only. Not an EPG publisher; cannot verify actual upstream video or announcement transitions."
end
function script_defaults(settings)
    obs.obs_data_set_default_int(settings, "interval", 5)
end
function script_properties()
    local p = obs.obs_properties_create()
    obs.obs_properties_add_int(p, "interval", "Check interval (seconds)", 3, 30, 1)
    obs.obs_properties_add_button(p, "capture", "Capture current broadcast mode", function()
        local ok, err = pcall(capture, true)
        if not ok then log("Capture error: " .. tostring(err)) end
        return false
    end)
    return p
end
function script_update(settings)
    interval = math.max(3, math.min(30, obs.obs_data_get_int(settings, "interval")))
    obs.timer_remove(tick)
    last = ""
    obs.timer_add(tick, interval * 1000)
end
function script_unload()
    obs.timer_remove(tick)
end
