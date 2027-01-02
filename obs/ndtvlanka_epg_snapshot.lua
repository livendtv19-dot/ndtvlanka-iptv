-- NDTV LANKA: local EPG snapshot bridge. No network or broadcast changes.
-- Writes only ndtvlanka_epg_snapshot.json and its temporary file in USERPROFILE.
local obs = obslua
local interval, last = 5, ""
local names = {"LOOP", "DRONE LIVE", "Stay Tuned", "LIVE"}
local function log(s) obs.script_log(obs.LOG_INFO, "[NDTV LANKA SNAPSHOT] " .. s) end
local function visible(item) return item ~= nil and obs.obs_sceneitem_visible(item) end

local function metadata_title(source)
    -- VLC's get_metadata procedure may be unavailable on some OBS builds.
    local cd = nil
    local ok, value = pcall(function()
        local handler = obs.obs_source_get_proc_handler(source)
        if not handler then return "" end
        cd = obs.calldata_create()
        obs.calldata_set_string(cd, "tag_id", "title")
        if not obs.proc_handler_call(handler, "get_metadata", cd) then return "" end
        return obs.calldata_string(cd, "tag_data") or ""
    end)
    if cd then
        pcall(obs.calldata_destroy, cd)
    end
    if not ok then return "", "metadata API unavailable" end
    if value == "" then return "", "title metadata missing" end
    return tostring(value):gsub("[%c]", " "), "title detected"
end

local function inspect(source, data)
    data.scene = obs.obs_source_get_name(source)
    if data.scene ~= "Scene" then data.status = "unexpected scene"; return end
    local scene = obs.obs_scene_from_source(source)
    if not scene then data.status = "no scene context"; return end
    local group = obs.obs_scene_find_source(scene, "ONAIR")
    local inner = group and obs.obs_sceneitem_group_get_scene(group)
    local movies = obs.obs_scene_find_source(scene, "Movies")
    local ad = obs.obs_scene_find_source(scene, "ND Creations Video Ad")
    if not inner or not movies or not ad then data.status = "required items missing"; return end
    local active = {}
    data.onair_visible = visible(group)
    for _, name in ipairs(names) do
        local item = obs.obs_scene_find_source(inner, name)
        if not item then data.status = "missing ONAIR item: " .. name; return end
        if data.onair_visible and visible(item) then active[#active+1] = name end
    end
    data.active_onair = table.concat(active, " | ")
    data.movies_visible, data.video_ad_visible = visible(movies), visible(ad)
    local movie = obs.obs_sceneitem_get_source(movies)
    local state = obs.obs_source_media_get_state(movie)
    local playing = state == obs.OBS_MEDIA_STATE_PLAYING
    local paused = state == obs.OBS_MEDIA_STATE_PAUSED
    data.movie_state = playing and "playing" or (paused and "paused" or tostring(state))
    if playing or paused then
        data.movie_title, data.metadata_status = metadata_title(movie)
        data.duration_ms = math.max(0, math.floor(tonumber(obs.obs_source_media_get_duration(movie)) or 0))
        data.cursor_ms = math.max(0, math.floor(tonumber(obs.obs_source_media_get_time(movie)) or 0))
    end
    -- Announcements can overlay Movies/Live. Report transition explicitly when
    -- the known group and both expected children are found.
    local announcements = obs.obs_scene_find_source(scene, "02 - BROADCAST ANNOUNCEMENTS")
    local announcement_scene = announcements and obs.obs_sceneitem_group_get_scene(announcements)
    local start_item = announcement_scene and obs.obs_scene_find_source(announcement_scene, "LIVE Start Announcement")
    local end_item = announcement_scene and obs.obs_scene_find_source(announcement_scene, "End Announcement")
    data.announcement_detection = start_item and end_item and "available" or "unverified"
    if start_item and end_item and visible(announcements) then
        data.announcement_visible = visible(start_item) or visible(end_item)
    end
    if #active > 1 or (data.video_ad_visible and #active > 0) then
        data.mode = "CONFLICT"
    elseif data.video_ad_visible then
        data.mode = "AD_BREAK"
    elseif data.announcement_visible then
        data.mode = "TRANSITION"
    elseif #active == 1 then
        data.mode = active[1]
    elseif data.movies_visible and playing then
        data.mode = "MOVIES"
    elseif data.movies_visible and paused then
        data.mode = "MOVIES_PAUSED"
    end
    data.status = "observed"
end
-- Flat JSON: only strings, finite integers and booleans, no source paths.
local function quote(s)
    local v = tostring(s):gsub('[%z\1-\31\\"]', function(c)
        if c == '"' then return '\\"' end
        if c == '\\' then return '\\\\' end
        return string.format('\\u%04x', string.byte(c))
    end)
    return '"' .. v .. '"'
end
local function encode(data)
    local keys, fields = {}, {}
    for k in pairs(data) do keys[#keys+1] = k end
    table.sort(keys)
    for _, k in ipairs(keys) do
        local v = data[k]
        local t = type(v)
        local value = t == "string" and quote(v) or tostring(v)
        fields[#fields+1] = "  " .. quote(k) .. ": " .. value
    end
    return "{\n" .. table.concat(fields, ",\n") .. "\n}\n"
end
local function path()
    local home = os.getenv("USERPROFILE")
    if not home or home == "" then error("USERPROFILE unavailable") end
    return home .. package.config:sub(1,1) .. "ndtvlanka_epg_snapshot.json"
end
local function write_snapshot(data)
    local dest = path()
    local tmp = dest .. ".tmp"
    local file, err = io.open(tmp, "wb")
    if not file then error(err) end
    local ok, why = file:write(encode(data))
    local closed, close_err = file:close()
    if not ok or not closed then error(why or close_err or "write failed") end
    local renamed, rename_err = os.rename(tmp, dest)
    if not renamed then
        -- Windows rename may not replace an existing file. Readers must retry
        -- if the destination is briefly absent. Never publish partial JSON.
        local removed = os.remove(dest)
        if not removed then error(rename_err or "snapshot replacement failed") end
        renamed, rename_err = os.rename(tmp, dest)
        if not renamed then error(rename_err or "snapshot rename failed") end
    end
end
local function capture(force)
    local epoch = os.time()
    local data = {
        schema_version=1, channel_id="NDTVLANKA.lk", observed_epoch=epoch,
        observed_utc=os.date("!%Y-%m-%dT%H:%M:%SZ", epoch),
        scene="", mode="UNKNOWN", status="no active scene", movie_title="",
        movie_state="", metadata_status="", duration_ms=0, cursor_ms=0,
        active_onair="", onair_visible=false, movies_visible=false, video_ad_visible=false,
        announcement_detection="unverified", announcement_visible=false
    }
    local source = obs.obs_frontend_get_current_scene()
    if source then
        local ok, err = pcall(inspect, source, data)
        obs.obs_source_release(source)
        if not ok then error(err) end
    end
    write_snapshot(data)
    local key = data.mode .. "|" .. data.movie_title .. "|" .. data.status
    if force or key ~= last then
        last = key
        log("Mode=" .. data.mode .. " | Title=" .. data.movie_title
            .. " | Status=" .. data.status .. " | Local snapshot updated")
    end
end
local function tick()
    local ok, err = pcall(capture, false)
    if not ok then
        obs.timer_remove(tick)
        log("Snapshot stopped after error: " .. tostring(err))
    end
end
function script_description()
    return "NDTV LANKA local EPG JSON bridge. Writes a timestamped snapshot in USERPROFILE. No credentials, network calls, scene changes or public EPG updates."
end
function script_defaults(settings)
    obs.obs_data_set_default_int(settings, "interval", 5)
end
function script_properties()
    local p = obs.obs_properties_create()
    obs.obs_properties_add_int(p, "interval", "Snapshot interval (seconds)", 3, 30, 1)
    obs.obs_properties_add_button(p, "capture", "Write current EPG snapshot", function()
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
