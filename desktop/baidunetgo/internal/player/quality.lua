-- BaiduNetGo's quality switcher for mpv.
--
-- The app starts mpv with this script and --script-opt=baidunetgo-config=<the
-- per-playback JSON config>, which names the title, the stream address of
-- each quality and the one already playing. The addresses are the app's
-- loopback server, so this script never sees a netdisk link or cookie, and
-- it logs none of them: only labels reach the screen.
--
-- Ctrl+1…9 switch quality at the current position, Ctrl+Q opens a menu. On
-- mpv old enough to lack the mp.input module (before 0.38), the menu becomes
-- an on-screen list and the plain digits choose from it.
--
-- A switch opens the new stream at the position being watched, and the
-- stream that was playing is remembered until the new one has loaded: a
-- quality whose stream fails (the transcoder has not prepared it, say) puts
-- the previous one back at the same position instead of ending the player,
-- which is what a failed loadfile does to an mpv whose playlist is then
-- empty. The app passes --idle=yes for that reason, and this script ends
-- the player itself when the film ends or the very first stream fails.

local mp = require 'mp'
local utils = require 'mp.utils'

-- The console menu lives in the mp.input module (mpv 0.38 and later); older
-- builds have neither the module nor a global. Kept optional so the script
-- still works there, with the on-screen list below.
local input
do
    local ok, mod = pcall(require, "mp.input")
    if ok and type(mod) == "table" then
        input = mod
    elseif type(mp.input) == "table" then
        input = mp.input
    end
end

-- Read a file without assuming which mpv build this is: some have
-- utils.read_file, the Lua API of 0.42 does not, and the standard io library
-- is there in both. The app writes plain text, so either reads it.
local function read_file(path)
    if utils.read_file then
        local text = utils.read_file(path)
        if text then
            return text
        end
    end
    local f = io.open(path, "rb")
    if not f then
        return nil
    end
    local text = f:read("*a")
    f:close()
    return text
end

-- Read the config the app wrote beside this script. Without it there is
-- nothing to offer, so the script stays out of the way: the start quality is
-- already playing.
local config
do
    local path = mp.get_opt("baidunetgo-config")
    if path then
        local text = read_file(path)
        if text then
            local parsed = utils.parse_json(text)
            if type(parsed) == "table" then
                config = parsed
            end
        end
    end
end

local qualities = {}
if config and type(config.qualities) == "table" then
    qualities = config.qualities
end
if #qualities == 0 then
    mp.msg.info("BaiduNetGo: 没有画质配置，画质菜单不可用")
    return
end

-- n is how many qualities have a Ctrl+<digit> binding: the keyboard has only
-- nine, but the menu can still show every quality.
local n = math.min(#qualities, 9)

-- current is the quality playing now; the menu preselects it and choosing it
-- again does nothing.
local current = 1
if config.start then
    for i, q in ipairs(qualities) do
        if q.type == config.start then
            current = i
            break
        end
    end
end

local function label(i)
    local q = qualities[i]
    return q.label or q.type or ("画质 " .. i)
end

-- last_pos and duration say where playback got to, so a stream that ends
-- early or stalls can be resumed there instead of ending the player.
local last_pos, duration = 0, 0
mp.observe_property("time-pos", "number", function(_, v)
    if v then
        last_pos = v
    end
end)
mp.observe_property("duration", "number", function(_, v)
    if v then
        duration = v
    end
end)

-- pending is the state one switch must restore once the new stream has
-- loaded: the position, pause and speed of the stream being left, and the
-- quality to put back if the new one fails. It is kept for that switch only,
-- never across plays, and a switch already pending makes a second request a
-- no-op for a while, as its position belongs to neither file.
--
-- switch_grace is how long a pending switch blocks another: a stream that
-- takes longer than this to load is probably never going to, and the user
-- must still be able to try another quality.
local switch_grace = 20
local pending

-- last_good is the quality playing before the current load, the first one a
-- failed load or a stalled stream returns to. fallback_depth counts the
-- fallbacks of one playback so a broken source cannot bounce forever.
local last_good
local fallback_depth = 0
local resume_tries = 0

-- load_gen tells timers of an older load that a newer one has started.
local load_gen = 0
local load_watch, seek_watch

local function stop_timer(t)
    if t then
        pcall(function()
            t:kill()
        end)
    end
end

local function type_index(t)
    for i, q in ipairs(qualities) do
        if q.type == t then
            return i
        end
    end
end

local function original_quality()
    return type_index("original")
end

-- lower_quality is the quality to try when failed cannot play. The netdisk
-- delivers 1080P and 720P as fMP4 segments that this mpv stops on after the
-- first one (each segment is a whole MP4), while 480P and 360P are MPEG-TS
-- and play and seek normally, so a stall drops below the fMP4 ones.
local function lower_quality(failed)
    local t = qualities[failed] and qualities[failed].type or ""
    local order
    if t == "M3U8_AUTO_1080" or t == "M3U8_AUTO_720" then
        order = { "M3U8_AUTO_480", "M3U8_AUTO_360", "original" }
    elseif t == "M3U8_AUTO_480" then
        order = { "M3U8_AUTO_360", "original" }
    elseif t == "M3U8_AUTO_360" then
        order = { "original" }
    else
        order = { "M3U8_AUTO_480", "M3U8_AUTO_360" }
    end
    for _, want in ipairs(order) do
        local i = type_index(want)
        if i and i ~= failed and qualities[i].url then
            return i
        end
    end
end

local function current_pos()
    local p = mp.get_property_number("time-pos")
    if p == nil then
        return last_pos
    end
    return p
end

-- near_end tells the end of the film from a stream that died early. An
-- unknown duration is taken as the end, as it cannot be told apart.
local function near_end()
    return duration > 0 and last_pos >= duration - 5
end

-- mpv 0.38 added an insertion index before loadfile's per-file options, so
-- a position can be handed to the load itself: the stream then opens at the
-- watched spot instead of starting at the beginning and seeking afterwards,
-- which fetched the first segment and the target one. Older builds take no
-- options there, and the position is restored with a seek as before.
local load_at_position = (function()
    local v = mp.get_property_native("mpv-version")
    if type(v) ~= "string" then
        return false
    end
    local minor = v:match("%.%d+") and tonumber(v:match("%.(%d+)"))
    return (minor or 0) >= 38
end)()

-- load_at starts quality i, at pos when the position can be given to the
-- load. It returns whether that happened, as a seek is only needed when it
-- did not.
local function load_at(i, pos)
    local url = qualities[i].url
    if load_at_position and pos and pos > 1 then
        local _, err = mp.command_native({ "loadfile", url, "replace", -1, "start=" .. pos })
        if not err then
            return true
        end
    end
    mp.commandv("loadfile", url, "replace")
    return false
end

local function restore()
    local p = pending
    if not p then
        return
    end
    pending = nil
    -- The load usually opened the stream at the position already; seek only
    -- when it did not (an old mpv, or one that capped the start).
    if p.pos and p.pos > 1 then
        local at = mp.get_property_number("time-pos")
        if at == nil or at < p.pos - 2 then
            mp.commandv("seek", tostring(p.pos), "absolute")
        end
    end
    if p.speed then
        mp.set_property_number("speed", p.speed)
    end
    if p.pause ~= nil then
        mp.set_property_native("pause", p.pause)
    end
    if not p.fallback then
        mp.osd_message("画质：" .. p.label, 2)
    end
end

-- reload makes i play from pos, with the pause and speed to restore when it
-- has loaded. prev is the quality to fall back to if loading fails, and
-- tries counts how often this switch has fallen back already.
local function reload(i, pos, pause, speed, prev, tries)
    load_gen = load_gen + 1
    pending = {
        pos = pos,
        pause = pause,
        speed = speed,
        label = label(i),
        prev = prev,
        tries = tries,
        at = os.time(),
    }
    current = i
    mp.osd_message("正在切换到 " .. label(i) .. "…", 2)
    load_at(i, pos)
end

-- stalled runs once when a stream loaded but never started moving, or died
-- before the end of the film: it goes back to the quality that worked, else
-- drops below the fMP4 qualities, else keeps the player open so the user can
-- choose another quality instead of the window closing.
local stalled

local function arm_load_watch(gen, q, base)
    stop_timer(load_watch)
    -- 原画 is a progressive file that may legitimately take a while to start
    -- on a slow link; the transcoded streams start at once or not at all.
    local wait = 8
    if qualities[q] and qualities[q].type == "original" then
        wait = 25
    end
    load_watch = mp.add_timeout(wait, function()
        load_watch = nil
        if gen ~= load_gen or current ~= q then
            return
        end
        if mp.get_property_native("pause") then
            return
        end
        -- A stream that is playing has moved well past where it loaded;
        -- the fMP4 qualities stop after the first segment's ~2 seconds.
        if current_pos() > base + 5 then
            fallback_depth = 0
            return
        end
        if near_end() then
            return
        end
        stalled(q)
    end)
end

stalled = function(failed)
    stop_timer(load_watch)
    stop_timer(seek_watch)
    if failed == nil or qualities[failed] == nil then
        failed = current
    end
    if #qualities < 2 then
        -- One stream and it cannot play: there is nothing to choose, so
        -- leave as a failed load did before rather than an idle window.
        mp.osd_message("播放失败，请稍后重试", 3)
        mp.add_timeout(2, function()
            mp.commandv("quit")
        end)
        return
    end
    if fallback_depth >= 3 then
        pending = nil
        mp.osd_message("播放中断，按 Ctrl+1…" .. n .. " 选择其它画质", 6)
        return
    end
    local target
    if last_good and last_good ~= failed and qualities[last_good] and fallback_depth == 0 then
        target = last_good
    else
        target = lower_quality(failed)
    end
    if not target then
        target = original_quality()
    end
    if not target or target == failed then
        pending = nil
        mp.osd_message("播放中断，按 Ctrl+1…" .. n .. " 选择其它画质", 6)
        return
    end
    fallback_depth = fallback_depth + 1
    reload(target, math.max(last_pos, 0), mp.get_property_native("pause"),
        mp.get_property_number("speed"), failed, fallback_depth)
    if pending then
        pending.fallback = true
    end
    mp.osd_message("画质 " .. label(failed) .. " 无法播放，已切到 " .. label(target), 5)
end

local function switch_to(i)
    local q = qualities[i]
    if not q or not q.url then
        return
    end
    if i == current then
        return
    end
    if pending and os.time() - pending.at < switch_grace then
        return
    end
    pending = nil
    last_good = current
    fallback_depth = 0
    resume_tries = 0
    reload(i, current_pos(), mp.get_property_native("pause"),
        mp.get_property_number("speed"), current, 0)
end

-- menu_open keeps a second Ctrl+Q from opening a second console while the
-- first is up; a selection or Escape clears it.
local menu_open = false

local function menu()
    if #qualities < 2 or menu_open then
        return
    end
    if input and input.select then
        local items = {}
        for i = 1, #qualities do
            items[i] = label(i)
        end
        input.select({
            prompt = "画质",
            items = items,
            default_item = current,
            opened = function()
                menu_open = true
            end,
            closed = function()
                menu_open = false
            end,
            submit = function(id)
                menu_open = false
                if id and id ~= current then
                    switch_to(id)
                end
            end,
        })
        return
    end
    -- Old mpv: list the qualities on screen; the plain digits bound below
    -- pick one.
    local lines = { "画质（按数字切换）" }
    for i = 1, #qualities do
        lines[#lines + 1] = i .. "  " .. label(i)
    end
    mp.osd_message(table.concat(lines, "\n"), 4)
end

-- The hint names the keys this playback really has. A video with one quality
-- has no menu and no hint: there is nothing to choose.
local hinted = false
mp.register_event("file-loaded", function()
    if not hinted and #qualities > 1 then
        hinted = true
        mp.osd_message("Ctrl+1…" .. n .. " 切换画质 · Ctrl+Q 画质菜单", 3)
    end
    if pending then
        restore()
    end
    -- Watch this load: a stream that never starts moving (the fMP4
    -- qualities do that with this player) falls back instead of sitting on
    -- the first frame forever.
    arm_load_watch(load_gen, current, current_pos())
end)

-- A seek that does not move the stream is what dragging the progress bar
-- looked like: reload the same quality at the position once; if that load
-- stalls too, the load timer drops a quality.
mp.register_event("seek", function()
    if pending then
        return
    end
    stop_timer(seek_watch)
    local base = last_pos
    local gen = load_gen
    local wait = 12
    if qualities[current] and qualities[current].type == "original" then
        wait = 20
    end
    seek_watch = mp.add_timeout(wait, function()
        seek_watch = nil
        if gen ~= load_gen or pending then
            return
        end
        if mp.get_property_native("pause") then
            return
        end
        if near_end() then
            return
        end
        if last_pos > base + 2 then
            return
        end
        if fallback_depth >= 3 then
            return
        end
        fallback_depth = fallback_depth + 1
        reload(current, base, mp.get_property_native("pause"),
            mp.get_property_number("speed"), last_good, fallback_depth)
        if pending then
            pending.fallback = true
        end
        mp.osd_message("跳转没有响应，正在重新载入…", 4)
    end)
end)

-- A stream that ends or errors is not the end of the film. Only an end at
-- the film's end closes the player; anything else is resumed, retried or
-- recovered from, and the window stays open for another quality.
mp.register_event("end-file", function(e)
    if e.reason == "stop" or e.reason == "quit" then
        return
    end
    local p = pending
    if e.reason == "eof" and not p and (duration == 0 or near_end()) then
        stop_timer(load_watch)
        stop_timer(seek_watch)
        mp.commandv("quit")
        return
    end
    if p then
        local prev = p.prev
        pending = nil
        if prev and prev ~= current and p.tries < 2 then
            reload(prev, p.pos, p.pause, p.speed, prev, p.tries + 1)
            if pending then
                pending.fallback = true
            end
            mp.osd_message("画质 " .. p.label .. " 加载失败，已回到 " .. label(prev), 5)
            return
        end
        stalled(current)
        return
    end
    -- Playback had started and then ended early or errored (a failed seek,
    -- say): resume it where it was, once; the load timer takes over if the
    -- reload stalls too.
    if resume_tries < 1 and last_pos > 2 then
        resume_tries = resume_tries + 1
        reload(current, last_pos, mp.get_property_native("pause"),
            mp.get_property_number("speed"), last_good, fallback_depth)
        if pending then
            pending.fallback = true
        end
        mp.osd_message("播放中断，正在从 " .. string.format("%d", last_pos) .. " 秒继续…", 4)
        return
    end
    stalled(current)
end)

if #qualities > 1 then
    -- Forced bindings so the app's keys work even where a user's input.conf
    -- binds them; digits alone are added only when there is no console menu
    -- to fall back on, as they would take mpv's contrast and brightness keys.
    for i = 1, n do
        mp.add_forced_key_binding("Ctrl+" .. i, "baidunetgo-quality-" .. i, function()
            switch_to(i)
        end)
    end
    mp.add_forced_key_binding("Ctrl+q", "baidunetgo-quality-menu", menu)
    if not (input and input.select) then
        for i = 1, n do
            mp.add_forced_key_binding(tostring(i), "baidunetgo-quality-key-" .. i, function()
                switch_to(i)
            end)
        end
    end
end
