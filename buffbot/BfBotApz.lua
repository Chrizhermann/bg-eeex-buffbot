-- Auto-pause suppression for buff runs. The engine's own "Auto-Pause: Spell
-- Cast" option pauses the game the moment a party member starts casting. Every
-- step of a run is an action -- SpellRES followed by the EEex_LuaAction that
-- advances the queue -- and an action queue does not advance while the game is
-- paused, so the run freezes at every cast until the player presses space.
-- Clearing that one option for the duration of a run removes the pause without
-- changing the cast path, and every other auto-pause (enemy sighted, trap,
-- injured, character hit, ...) keeps working.
--
-- The option is a player-visible, persisted preference, so ownership is
-- explicit: Start suppresses, every way a run can end restores, and a failed
-- restore is retried on the next world tick. A crash that never reaches a
-- restore leaves an ini marker behind, which the next session turns back into
-- a restore. Only the local client's option is touched: m_options is per
-- client, so nothing crosses to the other players in a multiplayer game.
BfBot.Apz = BfBot.Apz or {}
local A = BfBot.Apz

-- "SPELL_CAST_LABEL" in the table the game's own UI.MENU declares for the
-- auto-pause screen, which applies its toggles with
-- Infinity_ChangeOption(var[3], var[5], 10): option 31, panel 10. Every engine
-- branch (bg1 / sod / bg2 / iwd) reads the same option id out of its own copy
-- of that table.
local PANEL = 10
local OPTION = 31

-- [BuffBot] ini marker holding the value to put back after an interrupted run,
-- or -1 when nothing is pending. The option itself cannot be the marker: it is
-- the engine's value, and "0" is also the normal "off" state.
local MARKER_KEY = "AutoPauseRestore"
local NO_MARKER = -1

-- How often a failed read/write is retried, in wall-clock milliseconds.
local RETRY_MS = 1000

--- The option API on this build, or nil.
-- Older or other-engine installs may not bind it; a run then carries on with
-- the engine's pause instead of failing inside Start.
local function optionApi()
    if type(Infinity_GetOption) ~= "function"
        or type(Infinity_ChangeOption) ~= "function" then
        return nil
    end
    return Infinity_GetOption
end

--- Current option value, or nil when it cannot be read.
local function readOption()
    local get = optionApi()
    if not get then return nil end
    local ok, value = pcall(get, OPTION, PANEL)
    if not ok or type(value) ~= "number" or value ~= value then return nil end
    return value
end

--- Write the option. Returns whether the call itself succeeded; callers read
--- the value back rather than trust a binding that may silently ignore it.
local function writeOption(value)
    if not optionApi() then return false end
    return (pcall(Infinity_ChangeOption, OPTION, value, PANEL))
end

--- Engine auto-pause options return their bitmask bit (e.g. 512 for option 31
--- on 2.7.3.0) rather than 1, even when enabled via Infinity_ChangeOption(31, 1, 10).
local function matchesState(actual, wanted)
    if type(actual) ~= "number" or actual ~= actual then return false end
    if wanted == 0 then return actual == 0 end
    return actual ~= 0
end

--- Pending restore value from the ini, or nil when there is none.
local function readMarker()
    if type(Infinity_GetINIValue) ~= "function" then return nil end
    local ok, value = pcall(Infinity_GetINIValue, "BuffBot", MARKER_KEY, NO_MARKER)
    if not ok or type(value) ~= "number" or value ~= value or value < 0 then
        return nil
    end
    return value
end

local function writeMarker(value)
    if type(Infinity_SetINIValue) ~= "function" then return false end
    return (pcall(Infinity_SetINIValue, "BuffBot", MARKER_KEY, value))
end

local function clearMarker()
    if type(Infinity_RemoveINIEntry) == "function" then
        local ok = pcall(Infinity_RemoveINIEntry, "BuffBot", MARKER_KEY)
        if ok and readMarker() == nil then return true end
    end
    return writeMarker(NO_MARKER)
end

--- Run-log line, same channel the executor's own INFO entries use. Falls back
--- to the plain console print when the executor is not loaded (module tests).
local function info(message)
    if BfBot.Exec and type(BfBot.Exec._LogEntry) == "function" then
        BfBot.Exec._LogEntry("INFO", message)
    elseif type(BfBot._Print) == "function" then
        BfBot._Print("[BuffBot] " .. message)
    end
end

local function warn(message)
    if type(BfBot._Warn) == "function" then BfBot._Warn(message) end
end

--- Ownership record: the player's value and what this module wrote in its
-- place. `retry` is set only by a failed Restore, so a healthy run is never
-- undone by the retry tick.
A.record = nil
A._lastTry = nil
A._recoverWarned = false

--- Put back a value an interrupted run left behind.
-- Called before a new suppression and from the retry tick. Deliberately not
-- called from the game-teardown listener or at load: the ini is readable then,
-- but the option API belongs to the live session.
-- @return boolean: true when nothing is pending any more
function A.Recover()
    local original = readMarker()
    if not original then
        A._recoverWarned = false
        return true
    end
    local current = readOption()
    if current == nil then return false end
    if current == 0 then
        -- Only a value equal to what we wrote counts as ours: if the player has
        -- turned the option back on already, or another mod set something else,
        -- that choice stands and the marker is simply dropped.
        if not writeOption(original) or not matchesState(readOption(), original) then
            if not A._recoverWarned then
                A._recoverWarned = true
                warn("Auto-pause: could not restore the spell-cast option after an"
                    .. " interrupted run; retrying")
            end
            return false
        end
        warn("Auto-pause: spell-cast pause restored after an interrupted run")
    end
    A._recoverWarned = false
    clearMarker()
    return true
end

--- Clear the spell-cast auto-pause for the duration of a run.
-- Never blocks the run: an unreadable or unwritable option only costs the
-- suppression and one WARN.
-- @return boolean: true when the option is suppressed (or already off)
function A.Suppress()
    if not optionApi() then return false end
    local record = A.record
    if record then
        -- Another run cannot start while this one is alive, so a record here
        -- means the option is already ours; a stale retry flag would undo it.
        record.retry = nil
        return true
    end
    if not A.Recover() then
        -- An unresolved marker means the option may still hold a crashed
        -- run's 0; suppressing on top of that would lose the player's value.
        warn("Auto-pause: a pending spell-cast restore is unresolved; not"
            .. " suppressing for this run")
        return false
    end
    local original = readOption()
    if original == nil then
        warn("Auto-pause: the spell-cast option is unreadable; a run may pause"
            .. " at every cast")
        return false
    end
    if original == 0 then
        -- Nothing to suppress, and restoring must never turn the option on.
        return true
    end
    -- Marker before the write: from here on a crash has to be recoverable.
    if not writeMarker(original) then
        warn("Auto-pause: could not record the spell-cast option for crash"
            .. " recovery; the game setting may stay off if the process dies")
    end
    if not writeOption(0) or readOption() ~= 0 then
        -- The build ignored the write (menu-only binding, another panel id).
        -- Give the player's value back and let the run keep the engine's pause.
        writeOption(original)
        clearMarker()
        warn("Auto-pause: the engine did not accept the spell-cast option change;"
            .. " a run will pause at every cast")
        return false
    end
    A.record = { original = original, applied = 0 }
    info("Auto-pause: spell cast suppressed for this run")
    return true
end

--- Put the player's value back.
-- Restores only while the option still holds what this module wrote: a player
-- (or another mod) who changed it mid-run keeps that choice, and ownership is
-- dropped without overwriting it.
-- A failed read or write keeps the record and schedules a retry; the marker
-- stays until a restore succeeds, so a crash cannot lose the value either.
-- @param reason string: which exit path ended the run, for the log
-- @return boolean: true when this module owns nothing any more
function A.Restore(reason)
    local record = A.record
    if not record then return true end
    local current = readOption()
    if current == nil then
        record.retry = true
        if not record.warnedRestore then
            record.warnedRestore = true
            warn("Auto-pause: the spell-cast option is unreadable; restore pending")
        end
        return false
    end
    local restored = false
    if current == record.applied then
        if not writeOption(record.original) or not matchesState(readOption(), record.original) then
            record.retry = true
            if not record.warnedRestore then
                record.warnedRestore = true
                warn("Auto-pause: could not restore the spell-cast option; retrying")
            end
            return false
        end
        restored = true
    end
    A.record = nil
    clearMarker()
    if restored then
        info("Auto-pause: spell cast restored (" .. tostring(reason) .. ")")
    else
        info("Auto-pause: spell-cast option was changed outside BuffBot;"
            .. " leaving it alone")
    end
    return true
end

--- Retry a failed restore, and finish an interrupted run's restore.
-- Called from _SafetyTick before its two-second maintenance throttle. Does
-- nothing while a healthy run owns the option: the retry flag is the only thing
-- that may end a suppression early.
function A.Tick()
    local record = A.record
    if record then
        if not record.retry then return end
    elseif not readMarker() then
        return
    end
    local ok, now = pcall(function() return Infinity_GetClockTicks() end)
    if ok and type(now) == "number" then
        if A._lastTry and now - A._lastTry >= 0 and now - A._lastTry < RETRY_MS then
            return
        end
        A._lastTry = now
    else
        A._lastTry = nil
    end
    if record then A.Restore("retry") else A.Recover() end
end

--- Listen for game teardown so a loaded save never inherits the previous
--- session's record. The option is not touched here on purpose: this listener
--- runs after the engine has cleaned the session up, so the value crosses the
--- gap in the ini marker, and the next world tick writes it back.
function A.Init()
    if BfBot._apzListenerRegistered then return true end
    if type(EEex_GameState_AddDestroyedListener) ~= "function" then return false end
    EEex_GameState_AddDestroyedListener(function()
        -- The next session has its own CGameOptions, read from the ini; the
        -- marker is what says whether that value still has to be put back.
        BfBot.Apz.record = nil
        BfBot.Apz._lastTry = nil
        BfBot.Apz._recoverWarned = false
    end)
    BfBot._apzListenerRegistered = true
    return true
end
