-- Alt+n toggles a subdued countdown on the right, aligned with the subtitle row.
local mp = require "mp"
local utils = require "mp.utils"
local options = { font_size = 22, side_margin = 24, ffmpeg = "ffmpeg" }
require("mp.options").read_options(options, "next-subtitle")

local overlay = mp.create_osd_overlay("ass-events")
local enabled, loaded = false, false
local starts, generation = {}, 0
local request, track_key, last_data
local capture_limit = 16 * 1024 * 1024

local function hide()
    if last_data then overlay:remove(); last_data = nil end
end

local function cancel()
    generation = generation + 1
    if request then mp.abort_async_command(request); request, track_key = nil, nil end
end

local function render()
    local time = mp.get_property_number("time-pos")
    if not enabled or not loaded or #starts == 0 or not time then hide(); return end
    local scale = mp.get_property_number("sub-speed", 1)
    local sub_fps, video_fps = mp.get_property_number("sub-fps", 0), mp.get_property_number("container-fps", 0)
    if sub_fps > 0 and video_fps > 0 then scale = scale * sub_fps / video_fps end
    local delay = mp.get_property_number("sub-delay", 0)
    local lo, hi = 1, #starts + 1
    while lo < hi do
        local mid = math.floor((lo + hi) / 2)
        if starts[mid] <= (time - delay) / scale + 0.0001 then lo = mid + 1 else hi = mid end
    end
    if not starts[lo] then hide(); return end
    local width, height = mp.get_osd_size()
    if width <= 0 or height <= 0 then hide(); return end
    local seconds = math.ceil(starts[lo] * scale + delay - time - 0.000001)
    local canvas_width = width * 720 / height
    local sub_scale = mp.get_property_number("sub-scale", 1)
    local sub_size = mp.get_property_number("sub-font-size", 38) * sub_scale
    local sub_margin = mp.get_property_number("sub-margin-y", 34) * sub_scale
    local y = (720 - sub_margin) * mp.get_property_number("sub-pos", 100) / 100 - sub_size / 2
    local data = string.format(
        "{\\rOSD\\an6\\pos(%.3f,%.3f)\\fs%.3f\\b0\\1c&H909090&\\1a&H60&"
        .. "\\3c&H202020&\\3a&H80&\\bord0.5\\shad0}%d",
        canvas_width - options.side_margin, y, options.font_size, seconds)
    if data ~= last_data then
        overlay.res_x, overlay.res_y, overlay.data = canvas_width, 720, data
        overlay:update()
        last_data = data
    end
end

local function load_track()
    if not enabled or not loaded then return end
    local track = mp.get_property_native("current-tracks/sub")
    local filename = track and track.external and track["external-filename"]
    if not filename then
        cancel()
        starts, track_key = {}, nil
        hide()
        return
    end
    filename = mp.command_native({ "expand-path", filename }) or filename
    local info = utils.file_info(filename) or {}
    local stream = track["ff-index"] and ("0:" .. track["ff-index"]) or "0:s:0"
    local key = table.concat({ filename, stream, tostring(info.mtime), tostring(info.size) }, "\0")
    if key == track_key then render(); return end
    cancel()
    hide()
    starts, track_key = {}, key
    local ticket = generation
    request = mp.command_native_async({
        name = "subprocess", playback_only = true,
        capture_stdout = true, capture_stderr = true, capture_size = capture_limit,
        args = { options.ffmpeg, "-nostdin", "-v", "error", "-i", filename,
            "-map", stream, "-c:s", "srt", "-f", "srt", "pipe:1" },
    }, function(success, result)
        if ticket ~= generation or not enabled or not loaded then return end
        request = nil
        if not success or not result or result.status ~= 0 or #result.stdout >= capture_limit then
            track_key = nil
            mp.msg.warn("无法读取字幕倒计时，请检查 FFmpeg 和外挂字幕格式")
            return
        end
        local data = result.stdout:gsub("\r\n", "\n")
        for block in (data .. "\n\n"):gmatch("(.-)\n[ \t]*\n") do
            local h, m, s, ms = block:match("^%s*%d+\n(%d+):(%d%d):(%d%d),(%d%d%d) %-%->")
            if h then
                starts[#starts + 1] = tonumber(h) * 3600 + tonumber(m) * 60 + tonumber(s) + tonumber(ms) / 1000
            end
        end
        table.sort(starts)
        render()
    end)
end

local function clear_file()
    loaded = false
    cancel()
    starts, track_key = {}, nil
    hide()
end

mp.add_key_binding(nil, "toggle", function()
    enabled = not enabled
    if enabled then
        load_track()
        if not mp.get_property_native("current-tracks/sub/external-filename") then
            mp.osd_message("请先选择外挂文字字幕", 2)
        end
    else
        cancel()
        hide()
    end
end)
mp.register_event("start-file", clear_file)
mp.register_event("end-file", clear_file)
mp.register_event("shutdown", clear_file)
mp.register_event("file-loaded", function() loaded = true; load_track() end)
mp.observe_property("current-tracks/sub", "native", load_track)
for _, name in ipairs({ "time-pos", "sub-delay", "sub-speed", "sub-fps", "container-fps", "osd-dimensions",
    "sub-pos", "sub-margin-y", "sub-font-size", "sub-scale" }) do
    mp.observe_property(name, "native", render)
end
