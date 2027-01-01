-- NDTV LANKA EPG: read-only OBS/VLC diagnostic.
-- No network, credentials, scene switching, stream control or public writes.
local obs = obslua
local source_name = ""
local interval = 5
local last_key = ""

local function clean(value)
    return tostring(value or ""):gsub("[%c]", " "):sub(1, 300)
end

local function report(message)
    obs.script_log(obs.LOG_INFO, "[NDTV LANKA EPG] " .. message)
end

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
    return clean(value), "title detected"
end

local function get_scene()
    local scene = obs.obs_frontend_get_current_scene()
    if not scene then return "(none)" end
    local name = obs.obs_source_get_name(scene)
    obs.obs_source_release(scene)
    return clean(name)
end

local function state_string(state)
    if state == obs.OBS_MEDIA_STATE_PLAYING then return "playing" end
    if state == obs.OBS_MEDIA_STATE_PAUSED then return "paused" end
    if state == obs.OBS_MEDIA_STATE_STOPPED then return "stopped" end
    if state == obs.OBS_MEDIA_STATE_ENDED then return "ended" end
    return tostring(state)
end

local function observe(force)
    local scene = get_scene()
    local sources = obs.obs_enum_sources()
    local matches = {}
    if sources then
        for _, source in ipairs(sources) do
            if obs.obs_source_get_id(source) == "vlc_source"
                and obs.obs_source_active(source)
                and (source_name == "" or obs.obs_source_get_name(source) == source_name) then
                matches[#matches + 1] = source
            end
        end
    end
    local status, title, actual_name, state = "", "", "", ""
    local duration, cursor = 0, 0
    if #matches == 1 then
        local source = matches[1]
        actual_name = clean(obs.obs_source_get_name(source))
        state = state_string(obs.obs_source_media_get_state(source))
        duration = tonumber(obs.obs_source_media_get_duration(source)) or 0
        cursor = tonumber(obs.obs_source_media_get_time(source)) or 0
        if state == "playing" or state == "paused" then
            title, status = metadata_title(source)
        else
            status = "VLC not playing"
        end
    elseif #matches > 1 then
        status = "multiple active VLC sources; enter exact source name"
    else
        status = "no matching active VLC source (may be a live scene)"
    end
    if sources then obs.source_list_release(sources) end
    local key = table.concat({scene, actual_name, state, title, status}, "|")
    if force or key ~= last_key then
        last_key = key
        report("Scene=" .. scene .. " | VLC=" .. actual_name .. " | State=" .. state
            .. " | Title=" .. (title ~= "" and title or "(unavailable)")
            .. " | DurationMs=" .. tostring(duration) .. " | CursorMs=" .. tostring(cursor)
            .. " | " .. status)
    end
end

local function tick()
    local ok, err = pcall(observe, false)
    if not ok then
        obs.timer_remove(tick)
        report("Diagnostic stopped after API error: " .. clean(err))
    end
end

function script_description()
    return "NDTV LANKA EPG Read-Only Test. Detects the active programme scene and VLC media title/duration. Logs locally only. No network or stream changes."
end

function script_defaults(settings)
    obs.obs_data_set_default_string(settings, "source_name", "")
    obs.obs_data_set_default_int(settings, "interval", 5)
end

function script_properties()
    local props = obs.obs_properties_create()
    obs.obs_properties_add_text(props, "source_name", "Exact VLC source name (blank = auto-detect one active source)", obs.OBS_TEXT_DEFAULT)
    obs.obs_properties_add_int(props, "interval", "Check interval (seconds)", 3, 30, 1)
    obs.obs_properties_add_button(props, "capture", "Capture current programme details", function()
        local ok, err = pcall(observe, true)
        if not ok then report("Capture error: " .. clean(err)) end
        return false
    end)
    return props
end

function script_update(settings)
    source_name = obs.obs_data_get_string(settings, "source_name")
    interval = math.max(3, math.min(30, obs.obs_data_get_int(settings, "interval")))
    obs.timer_remove(tick)
    last_key = ""
    obs.timer_add(tick, interval * 1000)
end

function script_unload()
    obs.timer_remove(tick)
end
