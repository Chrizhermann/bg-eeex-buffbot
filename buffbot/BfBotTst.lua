-- ============================================================
-- BfBotTst.lua — BuffBot In-Game Test Suite
-- Run from the in-game console: BfBot.Test.RunAll()
-- ============================================================

BfBot = BfBot or {}
BfBot.Test = {}

-- ============================================================
-- Test Utilities
-- Use BfBot._Print (Infinity_DisplayString) for in-game output
-- ============================================================

local P = function(msg) BfBot._Print(msg) end

local _pass = 0
local _fail = 0
local _warn = 0

local function _reset()
    _pass = 0
    _fail = 0
    _warn = 0
end

local function _ok(msg)
    _pass = _pass + 1
    P("  PASS: " .. msg)
end

local function _nok(msg)
    _fail = _fail + 1
    P("  FAIL: " .. msg)
end

local function _warning(msg)
    _warn = _warn + 1
    P("  WARN: " .. msg)
end

local function _check(cond, msg)
    if cond then _ok(msg) else _nok(msg) end
end

local function _summary(section)
    P(string.format("  --- %s: %d pass, %d fail, %d warn ---",
        section, _pass, _fail, _warn))
    return _fail == 0
end

--- Try to read a field on a userdata. Returns value, fieldName on success.
local function _tryField(ud, names, expectedType)
    if type(names) == "string" then names = { names } end
    for _, name in ipairs(names) do
        local ok, val = pcall(function() return ud[name] end)
        if ok and val ~= nil then
            if expectedType == nil or type(val) == expectedType then
                return val, name
            end
        end
    end
    return nil, nil
end

--- Resolve a SPELL.IDS symbol to its spell resref (1xxx SPPR, 2xxx SPWI,
--- 3xxx SPIN, 4xxx SPCL). The symbol is a spell's identity across games and
--- mod layouts, where one resref can name different spells: Prayer is SPPR316
--- in IWD:EE, whose SPPR327 is Storm Shell. Nil when the symbol is absent.
local function _spellResrefForSymbol(symbol)
    local found
    local ok = pcall(function()
        local list = EEex_Resource_LoadIDS("SPELL")
        EEex_Resource_IterateUnpackedIDSEntries(list, function(id, line, start)
            local name = type(start) == "string" and start or line
            if type(id) == "number" and type(name) == "string"
                and name:match("^%s*(.-)%s*$"):upper() == symbol then
                found = id
                return true
            end
        end)
    end)
    if not ok or not found then return nil end
    local prefix = ({ "SPPR", "SPWI", "SPIN", "SPCL" })[math.floor(found / 1000)]
    return prefix and string.format("%s%03d", prefix, found % 1000) or nil
end

--- True when the SPL's ability 0 carries an opcode-214 (variant selection)
--- feature block that names a variant 2DA, the form _DetectVariants reads.
--- Read directly, so the result does not depend on the code under test.
local function _hasVariantTable(hdr)
    local ability = hdr and hdr:getAbility(0)
    if not ability then return false end
    local found = false
    BfBot.Class._IterateFeatureBlocks(hdr, ability, function(fb)
        if fb[BfBot._fields.fb_opcode] ~= 214 then return end
        local value = fb[BfBot._fields.fb_res]
        local ok, res = pcall(function()
            return type(value) == "string" and value or value:get()
        end)
        if ok and type(res) == "string" and res ~= "" then
            found = true
            return true
        end
    end)
    return found
end

-- ============================================================
-- Player state guard
-- Players run the suite on their own saves, and it drives the real
-- persistence API on the loaded party. A phase that writes player state
-- runs inside _GuardPhase, and RunAll() runs inside _WithPlayerState as a
-- whole: every party member's config and item-swap journal and the
-- classifier overrides are swapped for deep copies first, and the player's
-- own tables go back by reference afterwards -- outside the pcall around
-- the phase, so neither a failed check nor a raise can skip it. BuffBot's
-- baldur.ini keys, the font size and the panel geometry return to their
-- exact earlier values, an absent key included.
-- ============================================================

local _INI_SECTION = "BuffBot"
local _INI_ABSENT = "\1BuffBot-absent\1"
-- [BuffBot] keys outside _INI_DEFAULTS: the suite's own probe key, the
-- debug-log toggle, and the non-LuaJIT MP guest persistence fallback.
local _EXTRA_INI_KEYS = { "BB_TestKey", "Debug", "MpGuestStore", "AutoPauseRestore" }

--- Copy a value; subtables shared in the source stay shared in the copy.
local function _DeepCopy(value, seen)
    if type(value) ~= "table" then return value end
    seen = seen or {}
    if seen[value] then return seen[value] end
    local copy = {}
    seen[value] = copy
    for k, v in pairs(value) do
        copy[_DeepCopy(k, seen)] = _DeepCopy(v, seen)
    end
    return copy
end

--- Raw stored text of a [BuffBot] key, or false when it is absent.
local function _ReadPref(key)
    local raw = Infinity_GetINIString(_INI_SECTION, key, _INI_ABSENT)
    if raw == _INI_ABSENT then return false end
    return tostring(raw)
end

--- Every [BuffBot] key as stored. Without Infinity_GetINIString an absent
--- key cannot be told from its default, so the values go through GetPref.
local function _SavePrefs()
    local saved = { exact = type(Infinity_GetINIString) == "function", values = {} }
    local keys = {}
    for key in pairs(BfBot.Persist._INI_DEFAULTS) do keys[#keys + 1] = key end
    for _, key in ipairs(_EXTRA_INI_KEYS) do keys[#keys + 1] = key end
    for _, key in ipairs(keys) do
        if saved.exact then
            saved.values[key] = _ReadPref(key)
        else
            saved.values[key] = BfBot.Persist.GetPref(key)
        end
    end
    return saved
end

--- Write back every key that changed, removing keys that were absent.
local function _RestorePrefs(saved, problems)
    for key, value in pairs(saved.values) do
        if saved.exact then
            if _ReadPref(key) ~= value then
                if value == false then
                    if type(Infinity_RemoveINIEntry) == "function" then
                        Infinity_RemoveINIEntry(_INI_SECTION, key)
                    end
                else
                    BfBot.Persist.SetPref(key, value)
                end
                if _ReadPref(key) ~= value then
                    problems[#problems + 1] = "baldur.ini [BuffBot] " .. key
                        .. " (was " .. (value or "absent") .. ")"
                end
            end
        elseif BfBot.Persist.GetPref(key) ~= value then
            BfBot.Persist.SetPref(key, value)
        end
    end
end

--- What each path holds: its bytes, or false when there is no such file.
-- @return list, or nil + the path that exists but cannot be read
local function _SaveFiles(paths)
    local saved = {}
    if type(io) ~= "table" then return saved end  -- no io: nothing is written
    for _, path in ipairs(paths) do
        local f, err, code = io.open(path, "rb")
        if f then
            saved[#saved + 1] = { path = path, bytes = f:read("*a") }
            f:close()
        elseif code == 2 then  -- ENOENT
            saved[#saved + 1] = { path = path, bytes = false }
        else
            return nil, path .. " (" .. tostring(err) .. ")"
        end
    end
    return saved
end

local function _ReadBytes(path)
    if type(io) ~= "table" or type(io.open) ~= "function" then return false end
    local f = io.open(path, "rb")
    if not f then return false end
    local bytes = f:read("*a")
    f:close()
    return bytes
end

--- Put every path back as _SaveFiles found it. Returns what failed.
local function _RestoreFiles(saved)
    local problems = {}
    for _, file in ipairs(saved) do
        if _ReadBytes(file.path) ~= file.bytes then
            local err
            if file.bytes then
                local out
                out, err = io.open(file.path, "wb")
                if out then
                    out:write(file.bytes)
                    out:close()
                end
            else
                err = select(2, os.remove(file.path))
            end
            if _ReadBytes(file.path) ~= file.bytes then
                problems[#problems + 1] = file.path .. " (" .. tostring(err) .. ")"
            end
        end
    end
    return problems
end

--- Snapshot the player's state together with the scratch copies to use.
--- Reads only, so a raise here leaves nothing swapped.
local function _TakePlayerState()
    local saved = { members = {}, prefs = _SavePrefs() }
    if type(EEex_GetUDAux) == "function" then
        for slot = 0, 5 do
            local sprite = EEex_Sprite_GetInPortrait(slot)
            if sprite then
                local aux = EEex_GetUDAux(sprite)
                local config, itemSwap = aux[BfBot.Persist._KEY], aux.BBItemSwap
                saved.members[#saved.members + 1] = {
                    aux = aux, config = config, itemSwap = itemSwap,
                    mpGuestHydrated = aux.BBMpGuestHydrated,
                    mpGuestSummonsHydrated = aux.BBMpGuestSummonsHydrated,
                    scratchConfig = _DeepCopy(config),
                    scratchItemSwap = _DeepCopy(itemSwap),
                }
            end
        end
    end
    saved.overrides = BfBot._overrides
    saved.scratchOverrides = _DeepCopy(saved.overrides)
    saved.persist = BfBot.Persist
    if saved.persist then
        saved.mpGuestStore = saved.persist._mpGuestStore
        saved.scratchMpGuestStore = _DeepCopy(saved.mpGuestStore)
        saved.mpGuestLoaded = saved.persist._mpGuestLoaded
        saved.mpGuestSummonIdentities = saved.persist._mpGuestSummonIdentities
        saved.scratchMpGuestSummonIdentities = _DeepCopy(saved.mpGuestSummonIdentities)
        saved.inMpGuestSync = saved.persist._inMpGuestSync
        saved.mpGuestBatchDepth = saved.persist._mpGuestBatchDepth
        saved.mpGuestBatchDirty = saved.persist._mpGuestBatchDirty
        saved.mpGuestBatchHint = saved.persist._mpGuestBatchHint
        saved.mpGuestWarned = saved.persist._mpGuestWarned
        saved.scratchMpGuestWarned = _DeepCopy(saved.mpGuestWarned)
        if not BfBot._noIO and saved.persist._MP_GUEST_FILE then
            local guestFiles, guestErr = _SaveFiles({ saved.persist._MP_GUEST_FILE })
            if not guestFiles then
                error("could not back up " .. saved.persist._MP_GUEST_FILE
                    .. ": " .. tostring(guestErr))
            end
            saved.mpGuestFiles = guestFiles
        end
    end
    saved.theme = BfBot.Theme
    saved.fontSize = saved.theme and saved.theme._fontSize
    saved.ui = BfBot.UI
    if saved.ui then
        saved.panel = { x = saved.ui._panelX, y = saved.ui._panelY,
            w = saved.ui._panelW, h = saved.ui._panelH }
        saved.mpGuestInitialSlotChosen = saved.ui._mpGuestInitialSlotChosen
        saved.currentCasterEditable = saved.ui._currentCasterEditable
        saved.anyLocalPartyControlled = saved.ui._anyLocalPartyControlled
        saved.headerSlot = saved.ui._headerSlot
    end
    saved.remoteLockText = buffbot_remoteLockText
    saved.charControlled = _DeepCopy(buffbot_charControlled)
    saved.charRemoteTooltips = _DeepCopy(buffbot_charRemoteTooltips)
    saved.summonControlled = _DeepCopy(buffbot_summonControlled)
    saved.summonRemoteTooltips = _DeepCopy(buffbot_summonRemoteTooltips)
    if type(Infinity_GetOption) == "function" then
        local optOk, optVal = pcall(Infinity_GetOption, 31, 10)
        if optOk and type(optVal) == "number" and optVal == optVal then
            saved.autoPauseSpellCast = optVal
        end
    end
    saved.apz = BfBot.Apz
    if saved.apz then
        saved.apzRecord = _DeepCopy(saved.apz.record)
        saved.apzLastTry = saved.apz._lastTry
        saved.apzRecoverWarned = saved.apz._recoverWarned
    end
    return saved
end

local function _UseScratchState(saved)
    for _, member in ipairs(saved.members) do
        member.aux[BfBot.Persist._KEY] = member.scratchConfig
        member.aux.BBItemSwap = member.scratchItemSwap
    end
    BfBot._overrides = saved.scratchOverrides
    if saved.persist then
        saved.persist._mpGuestStore = saved.scratchMpGuestStore
        saved.persist._mpGuestSummonIdentities = saved.scratchMpGuestSummonIdentities or {}
        saved.persist._mpGuestWarned = saved.scratchMpGuestWarned or {}
    end
    if saved.apz then
        saved.apz.record = _DeepCopy(saved.apzRecord)
    end
end

--- Put the player's own state back. Returns what could not be restored.
local function _RestorePlayerState(saved)
    -- The assignments come first: they cannot fail and they are what counts.
    for _, member in ipairs(saved.members) do
        member.aux[BfBot.Persist._KEY] = member.config
        member.aux.BBItemSwap = member.itemSwap
        member.aux.BBMpGuestHydrated = member.mpGuestHydrated
        member.aux.BBMpGuestSummonsHydrated = member.mpGuestSummonsHydrated
    end
    local scratchOverrides = BfBot._overrides
    BfBot._overrides = saved.overrides
    if saved.persist then
        saved.persist._mpGuestStore = saved.mpGuestStore
        saved.persist._mpGuestLoaded = saved.mpGuestLoaded
        saved.persist._mpGuestSummonIdentities = saved.mpGuestSummonIdentities or {}
        saved.persist._inMpGuestSync = saved.inMpGuestSync
        saved.persist._mpGuestBatchDepth = saved.mpGuestBatchDepth or 0
        saved.persist._mpGuestBatchDirty = saved.mpGuestBatchDirty or false
        saved.persist._mpGuestBatchHint = saved.mpGuestBatchHint
        saved.persist._mpGuestWarned = saved.mpGuestWarned or {}
    end
    if saved.ui then
        saved.ui._mpGuestInitialSlotChosen = saved.mpGuestInitialSlotChosen
        saved.ui._currentCasterEditable = saved.currentCasterEditable
        saved.ui._anyLocalPartyControlled = saved.anyLocalPartyControlled
        saved.ui._headerSlot = saved.headerSlot
    end
    buffbot_remoteLockText = saved.remoteLockText
    buffbot_charControlled = saved.charControlled or {}
    buffbot_charRemoteTooltips = saved.charRemoteTooltips or {}
    buffbot_summonControlled = saved.summonControlled or {}
    buffbot_summonRemoteTooltips = saved.summonRemoteTooltips or {}
    if saved.apz then
        saved.apz.record = saved.apzRecord
        saved.apz._lastTry = saved.apzLastTry
        saved.apz._recoverWarned = saved.apzRecoverWarned
    end

    local problems = {}
    local function step(what, fn)
        local ok, err = pcall(fn)
        if not ok then problems[#problems + 1] = what .. ": " .. tostring(err) end
    end
    if saved.mpGuestFiles then
        step("mp guest file", function()
            for _, p in ipairs(_RestoreFiles(saved.mpGuestFiles)) do
                problems[#problems + 1] = p
            end
        end)
    end
    step("the classifier caches", function()
        -- A classification made under a scratch override must not outlive it.
        local before = type(saved.overrides) == "table" and saved.overrides or {}
        local after = type(scratchOverrides) == "table" and scratchOverrides or {}
        for _, set in ipairs({ before, after }) do
            for identity in pairs(set) do
                if before[identity] ~= after[identity] then
                    BfBot._cache.class[identity] = nil
                    BfBot._cache.class["itm:" .. tostring(identity)] = nil
                end
            end
        end
        BfBot.Scan.InvalidateAll()
        BfBot.Scan.InvalidateSummons()
    end)
    step("baldur.ini", function() _RestorePrefs(saved.prefs, problems) end)
    step("the spell-cast auto-pause option", function()
        if saved.autoPauseSpellCast ~= nil
            and type(Infinity_GetOption) == "function"
            and type(Infinity_ChangeOption) == "function" then
            local okRead, cur = pcall(Infinity_GetOption, 31, 10)
            if not okRead or cur ~= saved.autoPauseSpellCast then
                pcall(Infinity_ChangeOption, 31, saved.autoPauseSpellCast, 10)
                local okVerify, after = pcall(Infinity_GetOption, 31, 10)
                local sameState = okVerify and type(after) == "number"
                    and ((saved.autoPauseSpellCast == 0 and after == 0)
                        or (saved.autoPauseSpellCast ~= 0 and after ~= 0))
                if not sameState then
                    problems[#problems + 1] = "auto-pause option (31, 10) (was "
                        .. tostring(saved.autoPauseSpellCast) .. ")"
                end
            end
        end
    end)
    step("the font size", function()
        local theme = saved.theme
        if theme and theme._fontSize ~= saved.fontSize then
            if type(saved.fontSize) == "number" then
                theme._SetFontSize(saved.fontSize)
            else
                theme._fontSize = saved.fontSize
            end
        end
    end)
    step("the panel geometry", function()
        local ui, panel = saved.ui, saved.panel
        if ui and (ui._panelX ~= panel.x or ui._panelY ~= panel.y
            or ui._panelW ~= panel.w or ui._panelH ~= panel.h) then
            ui._panelX, ui._panelY = panel.x, panel.y
            ui._panelW, ui._panelH = panel.w, panel.h
            ui._Layout()
        end
    end)
    step("the open panel", function()
        -- An open panel may show rows built from a scratch config.
        if buffbot_isOpen and saved.ui then saved.ui._Refresh() end
    end)
    return problems
end

--- Run body() against scratch player state, then restore the player's own.
-- @return ok, result or error, list of restore problems
local function _WithPlayerState(body)
    local tookOk, saved = pcall(_TakePlayerState)
    if not tookOk then
        return false, "could not isolate the player's state, nothing was run: "
            .. tostring(saved), {}
    end
    _UseScratchState(saved)
    local ok, result = pcall(body)
    return ok, result, _RestorePlayerState(saved)
end

--- A phase that writes player state. A raise fails it once the state is
--- back, and so does any state that could not be put back.
local function _GuardPhase(section, body)
    _reset()
    local ok, result, problems = _WithPlayerState(body)
    for _, problem in ipairs(problems) do
        _nok(section .. ": could not restore " .. problem)
    end
    if not ok then
        _nok(section .. " raised: " .. tostring(result))
        return _summary(section)
    end
    return result and #problems == 0
end

-- ============================================================
-- BfBot.Test.CheckFields — Field Name Verification
-- MUST run first. Verifies all assumed field names.
-- ============================================================

function BfBot.Test.CheckFields()
    P("=== CheckFields: Verifying EEex field names ===")
    _reset()

    -- 1. Load a known spell (Haste — SPWI305)
    local header = EEex_Resource_Demand("SPWI305", "SPL")
    if not header then
        _nok("Cannot load SPWI305 (Haste). Is the game running with EEex?")
        return _summary("CheckFields")
    end
    _ok("EEex_Resource_Demand('SPWI305', 'SPL') loaded")

    -- 2. Verify Spell_Header_st fields
    local headerChecks = {
        { "itemType",          "number",  "spell type" },
        { "spellLevel",        "number",  "spell level" },
        { "genericName",       "number",  "name strref" },
        { "secondaryType",     "number",  "MSECTYPE" },
        { "abilityCount",      "number",  "ability count" },
        { "abilityOffset",     "number",  "ability offset" },
        { "effectsOffset",     "number",  "effects offset" },
    }

    for _, check in ipairs(headerChecks) do
        local val, name = _tryField(header, check[1], check[2])
        if val ~= nil then
            _ok("Header." .. check[1] .. " = " .. tostring(val)
                .. " (" .. check[3] .. ")")
        else
            _nok("Header." .. check[1] .. " not accessible ("
                .. check[3] .. ")")
        end
    end

    -- Verify spell name fetch
    local spellName = Infinity_FetchString(header.genericName)
    if spellName and spellName ~= "" then
        _ok("FetchString(genericName) = \"" .. spellName .. "\"")
    else
        _warning("FetchString(genericName) returned empty")
    end

    -- 3. Get ability for Haste at caster level 10
    local ability = header:getAbilityForLevel(10)
    if not ability then
        ability = header:getAbility(0)
    end
    if not ability then
        _nok("Cannot get ability for SPWI305")
        return _summary("CheckFields")
    end
    _ok("getAbilityForLevel(10) succeeded")

    -- 4. Verify confirmed Spell_ability_st fields
    local abilChecks = {
        { "actionType",     "number",  "target type" },
        { "actionCount",    "number",  "target count" },
        { "minCasterLevel", "number",  "min caster level" },
    }
    for _, check in ipairs(abilChecks) do
        local val, name = _tryField(ability, check[1], check[2])
        if val ~= nil then
            _ok("Ability." .. check[1] .. " = " .. tostring(val)
                .. " (" .. check[3] .. ")")
        else
            _nok("Ability." .. check[1] .. " not accessible ("
                .. check[3] .. ")")
        end
    end

    -- Verify quickSlotIcon
    local iconOk, iconVal = pcall(function()
        return ability.quickSlotIcon:get()
    end)
    if iconOk and iconVal then
        _ok("quickSlotIcon:get() = \"" .. iconVal .. "\"")
    else
        _warning("quickSlotIcon:get() failed: " .. tostring(iconVal))
    end

    -- 5. Verify UNCERTAIN fields with fallbacks
    -- Feature block count
    local fbCount, fbCountName = _tryField(ability,
        { "effectCount", "featureBlockCount" }, "number")
    if fbCount ~= nil then
        _ok("Ability." .. fbCountName .. " = " .. tostring(fbCount)
            .. " (fb count)")
        BfBot._fields.fb_count = fbCountName
    else
        _nok("FB count field not found (tried: effectCount, featureBlockCount)")
    end

    -- Feature block start index
    local fbStart, fbStartName = _tryField(ability,
        { "startingEffect", "featureBlockOffset" }, "number")
    if fbStart ~= nil then
        _ok("Ability." .. fbStartName .. " = " .. tostring(fbStart)
            .. " (fb start)")
        BfBot._fields.fb_start = fbStartName
    else
        _nok("FB start field not found (tried: startingEffect, featureBlockOffset)")
    end

    -- Friendly flags field
    local flagsVal, flagsName = _tryField(ability, { "type", "flags" }, "number")
    if flagsVal ~= nil then
        _ok("Ability." .. flagsName .. " = " .. tostring(flagsVal)
            .. " (flags)")
        BfBot._fields.friendly_flags = flagsName
        local friendly = BfBot._BAnd(flagsVal, 0x0400) ~= 0
        P("       -> Friendly bit10: " .. tostring(friendly))
        local friendlyByte = BfBot._BAnd(flagsVal, 0x04) ~= 0
        P("       -> Friendly bit2:  " .. tostring(friendlyByte))
    else
        _warning("Flags field not found (tried: type, flags)")
    end

    -- 6. Verify feature block access via pointer arithmetic
    if fbCount and fbCount > 0 and fbStart then
        P("  Attempting feature block pointer arithmetic...")

        local fbOk, fb = pcall(function()
            return BfBot.Class._GetFeatureBlock(header, ability, 0)
        end)

        if fbOk and fb then
            _ok("Feature block pointer arithmetic works")

            local fbChecks = {
                { { "effectID" },       "number",  "opcode" },
                { { "durationType" },   "number",  "timing" },
                { { "duration" },       "number",  "duration" },
                { { "targetType" },     "number",  "target" },
                { { "effectAmount" },   "number",  "param1" },
                { { "dwFlags" },        "number",  "param2" },
                { { "special" },        "number",  "special" },
            }
            for _, check in ipairs(fbChecks) do
                local val, name = _tryField(fb, check[1], check[2])
                if val ~= nil then
                    _ok("FB." .. name .. " = " .. tostring(val)
                        .. " (" .. check[3] .. ")")
                else
                    _nok("FB." .. check[1][1] .. " not accessible ("
                        .. check[3] .. ")")
                end
            end

            -- Verify res field
            local resOk, resVal = pcall(function()
                return fb[BfBot._fields.fb_res]:get()
            end)
            if resOk then
                _ok("FB." .. BfBot._fields.fb_res
                    .. ":get() = \"" .. tostring(resVal) .. "\"")
            else
                local res2Ok, res2Val = pcall(function()
                    return fb.resource:get()
                end)
                if res2Ok then
                    _ok("FB.resource:get() = \"" .. tostring(res2Val)
                        .. "\" (fallback)")
                    BfBot._fields.fb_res = "resource"
                else
                    _warning("FB resource field not accessible")
                end
            end
        else
            _nok("Feature block pointer arithmetic FAILED: " .. tostring(fb))
        end
    else
        _warning("Cannot test FBs (count or start field missing)")
    end

    -- 7. Verify GetQuickButtons
    P("  Verifying GetQuickButtons...")
    local sprite = EEex_Sprite_GetSelected()
    if sprite then
        local gqbOk, buttonList = pcall(function()
            return sprite:GetQuickButtons(2, false)
        end)
        if gqbOk and buttonList then
            local btnCount = 0
            local firstResref = nil
            EEex_Utility_IterateCPtrList(buttonList, function(bd)
                btnCount = btnCount + 1
                if not firstResref then
                    pcall(function()
                        firstResref = bd.m_abilityId.m_res:get()
                    end)
                end
            end)
            EEex_Utility_FreeCPtrList(buttonList)
            _ok("GetQuickButtons(2): " .. btnCount .. " entries"
                .. (firstResref and " (first: " .. firstResref .. ")" or ""))

            -- Check CButtonData fields
            local list2 = sprite:GetQuickButtons(2, false)
            EEex_Utility_IterateCPtrList(list2, function(bd)
                local fields = { "m_count", "m_bDisabled", "m_name" }
                for _, f in ipairs(fields) do
                    local fOk, fVal = pcall(function() return bd[f] end)
                    if fOk and fVal ~= nil then
                        _ok("BtnData." .. f .. " = " .. tostring(fVal))
                    else
                        _warning("BtnData." .. f .. " not accessible")
                    end
                end

                local iOk, iVal = pcall(function() return bd.m_icon:get() end)
                if iOk and iVal then
                    _ok("BtnData.m_icon:get() = \"" .. tostring(iVal) .. "\"")
                else
                    _warning("BtnData.m_icon:get() failed")
                end

                return true -- only check first entry
            end)
            EEex_Utility_FreeCPtrList(list2)
        else
            _nok("GetQuickButtons(2) failed: " .. tostring(buttonList))
        end
    else
        _warning("No sprite selected — cannot test GetQuickButtons")
    end

    BfBot._fields._resolved = true
    P("")
    return _summary("CheckFields")
end

-- ============================================================
-- BfBot.Test.ScanAll — Party-wide spell scan
-- ============================================================

function BfBot.Test.ScanAll()
    P("=== ScanAll: Scanning party spells ===")
    _reset()

    BfBot.Scan.InvalidateAll()

    local party = BfBot.Scan.ScanParty()
    if not party or not next(party) then
        _nok("No party members found. Is a game loaded?")
        return _summary("ScanAll")
    end

    for slot = 0, 5 do
        local data = party[slot]
        if data then
            P(string.format("  [Slot %d] %s - %d spells",
                slot, data.name, data.count))

            local sorted = {}
            for _, entry in pairs(data.spells) do
                table.insert(sorted, entry)
            end
            table.sort(sorted, function(a, b)
                if a.level ~= b.level then return a.level < b.level end
                return a.name < b.name
            end)

            local wizCount, priCount, innCount = 0, 0, 0
            for _, entry in ipairs(sorted) do
                local typeStr = "???"
                if entry.spellType == 1 then
                    typeStr = "WIZ"
                    wizCount = wizCount + 1
                elseif entry.spellType == 2 then
                    typeStr = "PRI"
                    priCount = priCount + 1
                elseif entry.spellType == 4 then
                    typeStr = "INN"
                    innCount = innCount + 1
                end

                local classStr = "???"
                if entry.class then
                    if entry.class.isBuff then
                        classStr = "BUFF"
                    elseif entry.class.isAmbiguous then
                        classStr = "AMB?"
                    else
                        classStr = "----"
                    end
                end

                local durStr = entry.durCat or ""
                if entry.duration and entry.duration > 0 then
                    durStr = durStr .. "(" .. entry.duration .. "s)"
                elseif entry.duration == -1 then
                    durStr = durStr .. "(perm)"
                end

                P(string.format("    L%d %s x%d %s %s %s %s%s",
                    entry.level,
                    typeStr,
                    entry.count,
                    classStr,
                    entry.resref,
                    entry.name,
                    durStr,
                    entry.class and entry.class.isAoE and " [AoE]" or ""
                ))
            end

            P(string.format("    Summary: %d wiz, %d pri, %d inn",
                wizCount, priCount, innCount))

            if data.count > 0 then
                _ok(data.name .. ": " .. data.count .. " spells scanned")
            end
        end
    end

    P("")
    return _summary("ScanAll")
end

-- ============================================================
-- BfBot.Test.Classify — Single spell classification detail
-- ============================================================

function BfBot.Test.Classify(resref)
    if not resref then
        P("Usage: BfBot.Test.Classify('SPWI305')")
        return
    end

    P("=== Classify: " .. resref .. " ===")

    BfBot._cache.class[resref] = nil

    local header = EEex_Resource_Demand(resref, "SPL")
    if not header then
        P("  ERROR: Cannot load " .. resref)
        return
    end

    local ability = header:getAbilityForLevel(10)
    if not ability then
        ability = header:getAbility(0)
    end
    if not ability then
        P("  ERROR: No ability found for " .. resref)
        return
    end

    local name = Infinity_FetchString(header.genericName) or resref
    local typeNames = { [1]="Wizard", [2]="Priest", [4]="Innate" }

    P("  Name: " .. name)
    P("  Level: " .. tostring(header.spellLevel))
    P("  Type: " .. tostring(header.itemType)
        .. " (" .. (typeNames[header.itemType or 0] or "Unknown") .. ")")
    P("  MSECTYPE: " .. tostring(header.secondaryType))
    P("  Target type: " .. tostring(ability.actionType))
    P("  Target count: " .. tostring(ability.actionCount))

    local flagsField = BfBot._fields.friendly_flags
    local flagsVal = ability[flagsField]
    if flagsVal then
        P("  Flags (" .. flagsField .. "): " .. tostring(flagsVal)
            .. " -> friendly=" .. tostring(BfBot._BAnd(flagsVal, 0x0400) ~= 0))
    end

    local fbCount = ability[BfBot._fields.fb_count]
    P("  Feature blocks: " .. tostring(fbCount))

    local result = BfBot.Class.Classify(resref, header, ability)

    P("  --- Scoring ---")
    P("  Step 1 (targeting): " .. tostring(result.targetScore)
        .. " (friendly=" .. tostring(result.friendlyFlag) .. ")")
    P("  Step 2 (MSECTYPE): " .. tostring(result.msecScore))
    P("  Step 3 (opcodes):  " .. tostring(result.opcodeScore))
    P("  TOTAL SCORE: " .. tostring(result.score)
        .. (result.selfReplacePenalty and result.selfReplacePenalty ~= 0
            and (" (incl selfReplace " .. result.selfReplacePenalty .. ")")
            or ""))
    P("  --- Result ---")
    P("  isBuff: " .. tostring(result.isBuff))
    P("  isAmbiguous: " .. tostring(result.isAmbiguous))
    -- Duration (computed from ability, not from classification result)
    local testDur = BfBot.Class.GetDuration(header, ability)
    local testDurCat = BfBot.Class.GetDurationCategory(testDur)
    P("  duration: " .. tostring(testDur) .. "s"
        .. " (" .. tostring(testDurCat) .. ")")
    P("  isAoE: " .. tostring(result.isAoE))
    P("  defaultTarget: " .. tostring(result.defaultTarget))
    if result.splstates and #result.splstates > 0 then
        P("  SPLSTATEs: " .. table.concat(result.splstates, ", "))
    end
    P("  selfReplace: " .. tostring(result.selfReplace))
    P("  hasSubstantive: " .. tostring(result.hasSubstantive))
    P("  noSubstance: " .. tostring(result.noSubstance))
    if result.selfReplacePenalty and result.selfReplacePenalty ~= 0 then
        P("  selfReplacePenalty: " .. tostring(result.selfReplacePenalty))
    end

    return result
end

-- ============================================================
-- BfBot.Test.DumpFeatureBlocks — Diagnostic dump
-- ============================================================

function BfBot.Test.DumpFeatureBlocks(resref)
    if not resref then
        P("Usage: BfBot.Test.DumpFeatureBlocks('SPWI305')")
        return
    end

    P("=== DumpFeatureBlocks: " .. resref .. " ===")

    local header = EEex_Resource_Demand(resref, "SPL")
    if not header then
        P("  ERROR: Cannot load " .. resref)
        return
    end

    local ability = header:getAbilityForLevel(10)
    if not ability then
        ability = header:getAbility(0)
    end
    if not ability then
        P("  ERROR: No ability found")
        return
    end

    local fbCount = ability[BfBot._fields.fb_count] or 0
    P("  FB count: " .. fbCount)
    P("  effectsOffset: " .. tostring(header.effectsOffset))
    P("  " .. BfBot._fields.fb_start .. ": "
        .. tostring(ability[BfBot._fields.fb_start]))

    BfBot.Class._IterateFeatureBlocks(header, ability, function(fb, i)
        local opcode = fb[BfBot._fields.fb_opcode] or -1
        local rawTiming = fb[BfBot._fields.fb_timing] or -1
        local timing = rawTiming >= 0 and BfBot._BAnd(rawTiming, 0xFF) or -1
        local duration = fb[BfBot._fields.fb_duration] or 0
        local target = fb[BfBot._fields.fb_target] or -1
        local param1 = fb[BfBot._fields.fb_param1] or 0
        local param2 = fb[BfBot._fields.fb_param2] or 0

        local resVal = ""
        pcall(function()
            resVal = fb[BfBot._fields.fb_res]:get()
        end)

        local score = BfBot.Class._OPCODE_SCORES[opcode] or 0
        local scoreStr = ""
        -- Detect self-referencing 318/324 for annotation
        local isSelfRef = false
        if (opcode == 318 or opcode == 324) and resref then
            local selfUpper = resref:upper()
            if resVal and resVal:upper() == selfUpper then
                isSelfRef = true
            end
        end
        if isSelfRef then
            scoreStr = " [+" .. score .. " SELF-REF->0]"
        elseif score > 0 then
            scoreStr = " [+" .. score .. "]"
        elseif score < 0 then
            scoreStr = " [" .. score .. "]"
        end

        P(string.format("  [%2d] op=%-3d t=%d d=%-5d tgt=%d p1=%-5d p2=%-5d r=%-8s%s",
            i, opcode, timing, duration, target, param1, param2, resVal, scoreStr))
    end)
end

-- ============================================================
-- BfBot.Test.VerifyKnownSpells — Self-test against known results
-- ============================================================

function BfBot.Test.VerifyKnownSpells()
    P("=== VerifyKnownSpells: Classification self-test ===")
    _reset()

    BfBot._cache.class = {}

    local expectations = {
        -- Definite buffs
        { "SPWI305", true,  "Haste" },
        { "SPWI408", true,  "Stoneskin" },
        { "SPPR101", true,  "Bless" },
        { "SPPR107", true,  "Protection from Evil" },
        { "SPWI114", true,  "Shield" },
        { "SPWI212", true,  "Mirror Image" },
        { "SPPR409", true,  "Death Ward" },
        { "SPPR508", true,  "Chaotic Commands" },
        { "SPWI613", true,  "Improved Haste" },
        { "SPWI108", true,  "Armor" },
        { "SPPR201", true,  "Aid" },
        { "SPPR207", nil,   "Barkskin" },  -- SR sub-spell edge case (effects via op146)
        -- Definite non-buffs
        { "SPWI304", false, "Fireball" },
        { "SPWI211", false, "Stinking Cloud" },
        { "SPWI112", false, "Magic Missile" },
        { "SPWI509", false, "Animate Dead" },
        { "SPWI503", false, "Cloudkill" },
        { "SPWI116", false, "Chromatic Orb" },
        -- Former false positives: traps (no substantive opcodes)
        { "SPCL412", false, "Set Snare" },
        { "SPCL910", false, "Set Spike Trap" },
        -- Former false positives: setup spells (no substantive opcodes)
        { "SPIN141", false, "Contingency" },
        { "SPIN142", false, "Chain Contingency" },
        -- Former false positives: pure heals (only op=17 soft)
        { "SPIN101", false, "Cure Light Wounds" },
        { "SPPR212", false, "Slow Poison" },
        -- Former false positives: offensive (324 self-ref discount)
        { "SPCL311", false, "Charm Animal" },
        -- Former false positives: stances (318 self-ref -> selfReplace)
        -- These are mod-specific; will be skipped if SPL not found:
        { "C0FIG01", false, "Power Attack (stance)" },
        { "SPCL922", false, "Tracking" },
        -- Edge cases (no expectation — just log the result)
        { "SPWI317", nil,   "Remove Magic" },
        { "SPCL908", nil,   "War Cry" },
        { "SPWI523", nil,   "Fireburst" },
    }

    for _, test in ipairs(expectations) do
        local resref = test[1]
        local expected = test[2]
        local displayName = test[3]

        local header = EEex_Resource_Demand(resref, "SPL")
        if not header then
            _warning(resref .. " (" .. displayName .. ") - SPL not found")
            goto nextTest
        end

        local ability = header:getAbilityForLevel(10)
        if not ability then
            ability = header:getAbility(0)
        end
        if not ability then
            _warning(resref .. " (" .. displayName .. ") - no ability")
            goto nextTest
        end

        local result = BfBot.Class.Classify(resref, header, ability)

        if expected == true then
            if result.isBuff then
                _ok(string.format("%s %s BUFF (%+d)", resref, displayName, result.score))
            else
                _nok(string.format("%s %s expected BUFF got %s (%+d: t=%+d m=%+d o=%+d)",
                    resref, displayName,
                    result.isAmbiguous and "AMB" or "NOT",
                    result.score, result.targetScore, result.msecScore, result.opcodeScore))
            end
        elseif expected == false then
            if not result.isBuff then
                _ok(string.format("%s %s NOT BUFF (%+d)", resref, displayName, result.score))
            else
                _nok(string.format("%s %s expected NOT BUFF got BUFF (%+d: t=%+d m=%+d o=%+d)",
                    resref, displayName,
                    result.score, result.targetScore, result.msecScore, result.opcodeScore))
            end
        else
            if result then
                _ok(string.format("%s %s %s (%+d)",
                    resref, displayName,
                    result.isBuff and "BUFF" or (result.isAmbiguous and "AMB" or "NOT"),
                    result.score))
            end
        end

        ::nextTest::
    end

    P("")
    return _summary("VerifyKnownSpells")
end

-- ============================================================
-- BfBot.Test.Override — Manual classification override tests
-- ============================================================

function BfBot.Test.Override()
    return _GuardPhase("Override", function()
    P("=== Override: Manual spell include/exclude ===")
    _reset()

    local sprite = EEex_Sprite_GetInPortrait(0)
    if not sprite then
        _nok("No sprite in slot 0")
        return _summary("Override")
    end

    -- Ensure config exists
    local config = BfBot.Persist.GetConfig(sprite)
    if not config then
        _nok("No config for slot 0")
        return _summary("Override")
    end

    -- Test 1: Include override changes classification
    local testResref = nil
    local castable = BfBot.Scan.GetCastableSpells(sprite)
    for resref, scan in pairs(castable) do
        if scan.class and not scan.class.isBuff and not scan.class.overridden then
            testResref = resref
            break
        end
    end

    if testResref then
        BfBot.Persist.SetOverride(sprite, testResref, 1)
        BfBot._cache.class[testResref] = nil
        BfBot.Scan.Invalidate(sprite)
        local castable2 = BfBot.Scan.GetCastableSpells(sprite)
        local scan2 = castable2[testResref]
        if scan2 and scan2.class and scan2.class.isBuff then
            _ok("Include override: " .. testResref .. " now classified as buff")
        else
            _nok("Include override failed for " .. testResref)
        end

        -- Test 2: Clear override restores auto-classification
        BfBot.Persist.SetOverride(sprite, testResref, nil)
        BfBot._cache.class[testResref] = nil
        BfBot.Scan.Invalidate(sprite)
        local castable3 = BfBot.Scan.GetCastableSpells(sprite)
        local scan3 = castable3[testResref]
        if scan3 and scan3.class and not scan3.class.isBuff then
            _ok("Clear override restores auto-classification for " .. testResref)
        else
            _nok("Clear override did not restore auto-classification for " .. testResref)
        end
    else
        _warning("No non-buff castable spell found for include test")
    end

    -- Test 3: Exclude override changes classification
    local buffResref = nil
    for resref, scan in pairs(castable) do
        if scan.class and scan.class.isBuff and not scan.class.overridden then
            buffResref = resref
            break
        end
    end

    if buffResref then
        BfBot.Persist.SetOverride(sprite, buffResref, -1)
        BfBot._cache.class[buffResref] = nil
        BfBot.Scan.Invalidate(sprite)
        local castable4 = BfBot.Scan.GetCastableSpells(sprite)
        local scan4 = castable4[buffResref]
        if scan4 and scan4.class and not scan4.class.isBuff then
            _ok("Exclude override: " .. buffResref .. " no longer classified as buff")
        else
            _nok("Exclude override failed for " .. buffResref)
        end

        -- Cleanup
        BfBot.Persist.SetOverride(sprite, buffResref, nil)
        BfBot._cache.class[buffResref] = nil
        BfBot.Scan.Invalidate(sprite)
    else
        _warning("No buff castable spell found for exclude test")
    end

    -- Test 4: Override persists in config
    BfBot.Persist.SetOverride(sprite, "TESTSPELL", 1)
    local ovr = BfBot.Persist.GetOverrides(sprite)
    if ovr and ovr["TESTSPELL"] == 1 then
        _ok("Override stored in config.ovr")
    else
        _nok("Override not found in config.ovr")
    end
    BfBot.Persist.SetOverride(sprite, "TESTSPELL", nil)

    return _summary("Override")
    end)
end

-- ============================================================
-- BfBot.Test.SpellLockPersist — Spell lock persistence
-- ============================================================

function BfBot.Test.SpellLockPersist()
    return _GuardPhase("SpellLockPersist", function()
    P("=== SpellLockPersist: persistence layer ===")
    _reset()

    local sprite = EEex_Sprite_GetInPortrait(0)
    if not sprite then
        _nok("No sprite in slot 0")
        return _summary("SpellLockPersist")
    end

    local config = BfBot.Persist.GetConfig(sprite)
    if not config then
        _nok("No config for slot 0")
        return _summary("SpellLockPersist")
    end

    -- Pick any real spell resref in preset 1
    local testResref = nil
    for resref, _ in pairs(config.presets[1].spells) do
        testResref = resref
        break
    end
    if not testResref then
        _warning("Preset 1 has no spells; skipping lock API test")
        return _summary("SpellLockPersist")
    end

    -- Test 1: Default lock = 0
    local initial = BfBot.Persist.GetSpellLock(sprite, 1, testResref)
    _check(initial == 0, "Default lock is 0 for " .. testResref)

    -- Test 2: SetSpellLock(1) persists
    BfBot.Persist.SetSpellLock(sprite, 1, testResref, 1)
    local afterSet = BfBot.Persist.GetSpellLock(sprite, 1, testResref)
    _check(afterSet == 1, "Lock set to 1 reads back as 1")

    -- Test 3: SetSpellLock(0) resets
    BfBot.Persist.SetSpellLock(sprite, 1, testResref, 0)
    local afterReset = BfBot.Persist.GetSpellLock(sprite, 1, testResref)
    _check(afterReset == 0, "Lock reset to 0 reads back as 0")

    -- Test 4: Validator defaults missing lock to 0
    local dirty = {
        v = 6, ap = 1,
        presets = {
            [1] = {
                name = "Test", cat = "custom",
                spells = {
                    ["TSTABC"] = { on = 1, tgt = "s", pri = 1 }, -- no lock field
                },
            },
            [2] = { name = "Two", cat = "custom", spells = {} },
        },
    }
    local repaired = BfBot.Persist._ValidateConfig(dirty)
    _check(repaired.presets[1].spells["TSTABC"].lock == 0,
           "Validator defaults missing lock to 0")

    -- Test 5: Validator rejects non-0/1 lock
    local weird = {
        v = 6, ap = 1,
        presets = {
            [1] = {
                name = "Test", cat = "custom",
                spells = {
                    ["TSTABC"] = { on = 1, tgt = "s", pri = 1, lock = 42 },
                    ["TSTDEF"] = { on = 1, tgt = "s", pri = 2, lock = "yes" },
                },
            },
            [2] = { name = "Two", cat = "custom", spells = {} },
        },
    }
    local cleaned = BfBot.Persist._ValidateConfig(weird)
    _check(cleaned.presets[1].spells["TSTABC"].lock == 0,
           "Validator zeroes non-0/1 numeric lock")
    _check(cleaned.presets[1].spells["TSTDEF"].lock == 0,
           "Validator zeroes string lock")

    -- Test 6: v5→v6 migration preserves existing fields and adds lock=0
    local v5 = {
        v = 5, ap = 1,
        presets = {
            [1] = {
                name = "Legacy", cat = "long", qc = 0,
                spells = {
                    ["TSTLEG"] = { on = 1, tgt = "s", pri = 3 },
                },
            },
            [2] = { name = "Two", cat = "short", qc = 0, spells = {} },
        },
        opts = { skip = 1 }, ovr = {},
    }
    local migrated = BfBot.Persist._MigrateConfig(v5, v5.v)
    _check(migrated.v == BfBot.Persist._SCHEMA_VERSION,
           "Migration bumps version to " .. BfBot.Persist._SCHEMA_VERSION)
    _check(migrated.presets[1].spells["TSTLEG"].lock == 0,
           "Migration adds lock=0 to legacy entries")
    _check(migrated.presets[1].spells["TSTLEG"].on == 1,
           "Migration preserves 'on' field")
    _check(migrated.presets[1].spells["TSTLEG"].pri == 3,
           "Migration preserves 'pri' field")

    return _summary("SpellLockPersist")
    end)
end

-- ============================================================
-- BfBot.Test.NameStrip — cdtweaks "Colorize NPC Names" escape stripping
-- ============================================================

function BfBot.Test.NameStrip()
    P("=== NameStrip: ^0xAABBGGRR<name>^- escape stripping ===")
    _reset()

    -- ---- Direct _StripColorEscape behavior ----
    _check(BfBot._StripColorEscape("^0xFF8E23FFIMOEN^-") == "IMOEN",
           "Strips full prefix+suffix wrap")
    _check(BfBot._StripColorEscape("^0xff406798KHALID") == "KHALID",
           "Strips lowercase-hex prefix without suffix")
    _check(BfBot._StripColorEscape("ABDEL") == "ABDEL",
           "Leaves uncolored names unchanged")
    _check(BfBot._StripColorEscape("") == "",
           "Empty string passes through")
    _check(BfBot._StripColorEscape("^0xFFAA00FFBranwen^- the Cleric") == "Branwen the Cleric",
           "Strips mid-string + multi-word name")
    _check(BfBot._StripColorEscape(nil) == nil,
           "nil passes through (typeguard)")
    _check(BfBot._StripColorEscape(42) == 42,
           "non-string passes through (typeguard)")

    -- ---- v6→v7 migration ----
    local v6 = {
        v = 6, ap = 1,
        presets = {
            [1] = {
                name = "Test", cat = "custom",
                spells = {
                    ["TSTSTR"] = { on = 1, tgt = "^0xFF8E23FFIMOEN^-", pri = 1, lock = 0 },
                    ["TSTTAB"] = { on = 1, tgt = {"^0xFF2763ADJAHEIRA^-", "ABDEL"}, pri = 2, lock = 0 },
                    ["TSTCLR"] = { on = 1, tgt = "BRANWEN", pri = 3, lock = 0 },
                    ["TSTSP"]  = { on = 1, tgt = "s", pri = 4, lock = 0 },
                    ["TSTPA"]  = { on = 1, tgt = "p", pri = 5, lock = 0 },
                },
            },
        },
    }
    local migrated = BfBot.Persist._MigrateConfig(v6, v6.v)
    _check(migrated.v == BfBot.Persist._SCHEMA_VERSION,
           "Migration bumps to current version")
    _check(migrated.presets[1].spells["TSTSTR"].tgt == "IMOEN",
           "Strips escape from single-name tgt string")
    _check(type(migrated.presets[1].spells["TSTTAB"].tgt) == "table"
           and migrated.presets[1].spells["TSTTAB"].tgt[1] == "JAHEIRA"
           and migrated.presets[1].spells["TSTTAB"].tgt[2] == "ABDEL",
           "Strips escapes from table-of-names tgt entries")
    _check(migrated.presets[1].spells["TSTCLR"].tgt == "BRANWEN",
           "Leaves clean names unchanged")
    _check(migrated.presets[1].spells["TSTSP"].tgt == "s",
           "Leaves 's' sentinel unchanged")
    _check(migrated.presets[1].spells["TSTPA"].tgt == "p",
           "Leaves 'p' sentinel unchanged")

    return _summary("NameStrip")
end

-- ============================================================
-- BfBot.Test.SpellLockOrder — Sort and move semantics with locks
-- ============================================================

function BfBot.Test.SpellLockOrder()
    P("=== SpellLockOrder: sort + move with locks ===")
    _reset()

    -- Stub buffbot_spellTable directly; these algorithms are pure data ops.
    local saved = buffbot_spellTable
    local savedRow = buffbot_selectedRow
    local savedHasVariants = buffbot_selectedHasVariants
    local savedIsOpen = buffbot_isOpen
    local savedSpellSel = BfBot.UI._spellSel
    local savedPending = BfBot.UI._pendingSpellSelectionSync
    local savedTargetAnchor = BfBot.UI._targetSpellAnchor
    local savedVariantAnchor = BfBot.UI._variantSpellAnchor
    local savedSearch = {
        text = buffbot_searchText,
        rows = buffbot_visibleSpells,
        selected = buffbot_visibleSelectedRow,
        applied = BfBot.UI._appliedSearchText,
        indices = BfBot.UI._visibleSpellIndices,
        context = BfBot.UI._visibleSpellContext,
    }
    local savedRenum = BfBot.UI._RenumberPriorities
    local fixtureOk, fixtureError = pcall(function()
    -- These synthetic rows must not inherit the player's active search.
    buffbot_searchText, buffbot_visibleSpells, buffbot_visibleSelectedRow = "", {}, 0
    BfBot.UI._appliedSearchText, BfBot.UI._visibleSpellIndices = "", {}
    BfBot.UI._visibleSpellContext = nil
    buffbot_isOpen = true
    BfBot.UI._ClearSpellSelection()

    -- We stub _RenumberPriorities to a no-op since it needs a real sprite
    BfBot.UI._RenumberPriorities = function() end

    -- Test 1: Sort pins locked rows
    buffbot_spellTable = {
        { resref = "A", dur = 10, lock = 0 },
        { resref = "B", dur = 20, lock = 1 },
        { resref = "C", dur = 30, lock = 0 },
        { resref = "D", dur = 15, lock = 0 },
    }
    BfBot.UI.SortByDuration()
    local order = table.concat({
        buffbot_spellTable[1].resref,
        buffbot_spellTable[2].resref,
        buffbot_spellTable[3].resref,
        buffbot_spellTable[4].resref,
    }, ",")
    _check(order == "C,B,D,A",
           "Sort pins B@2, unlocked sort desc: expected C,B,D,A; got " .. order)

    -- Test 2: Sort with all locked = no change
    buffbot_spellTable = {
        { resref = "A", dur = 10, lock = 1 },
        { resref = "B", dur = 20, lock = 1 },
    }
    BfBot.UI.SortByDuration()
    _check(buffbot_spellTable[1].resref == "A" and buffbot_spellTable[2].resref == "B",
           "Sort with all locked preserves order")

    -- Test 3: Sort with all unlocked = normal sort
    buffbot_spellTable = {
        { resref = "A", dur = 10, lock = 0 },
        { resref = "B", dur = 30, lock = 0 },
        { resref = "C", dur = 20, lock = 0 },
    }
    BfBot.UI.SortByDuration()
    _check(buffbot_spellTable[1].resref == "B" and
           buffbot_spellTable[2].resref == "C" and
           buffbot_spellTable[3].resref == "A",
           "Sort all unlocked sorts desc by dur")

    -- Test 4: _FindNextUnlocked skips locked rows
    buffbot_spellTable = {
        { resref = "A", lock = 0 },
        { resref = "B", lock = 1 },
        { resref = "C", lock = 1 },
        { resref = "D", lock = 0 },
    }
    _check(BfBot.UI._FindNextUnlocked(1, 1) == 4,
           "_FindNextUnlocked skips two locked rows going down")
    _check(BfBot.UI._FindNextUnlocked(4, -1) == 1,
           "_FindNextUnlocked skips two locked rows going up")
    _check(BfBot.UI._FindNextUnlocked(4, 1) == nil,
           "_FindNextUnlocked returns nil past end")
    _check(BfBot.UI._FindNextUnlocked(1, -1) == nil,
           "_FindNextUnlocked returns nil before start")

    -- Test 5: _CanMoveUp/Down false for locked selected
    buffbot_spellTable = {
        { resref = "A", lock = 0 },
        { resref = "B", lock = 1 },
        { resref = "C", lock = 0 },
    }
    buffbot_selectedRow = 2
    _check(not BfBot.UI._CanMoveUp(),   "_CanMoveUp false for locked selected")
    _check(not BfBot.UI._CanMoveDown(), "_CanMoveDown false for locked selected")

    -- Test 6: MoveSpellDown skips locked row
    buffbot_spellTable = {
        { resref = "A", lock = 0 },
        { resref = "B", lock = 1 },
        { resref = "C", lock = 0 },
    }
    buffbot_selectedRow = 1
    BfBot.UI.MoveSpellDown()
    _check(buffbot_spellTable[1].resref == "C" and
           buffbot_spellTable[2].resref == "B" and
           buffbot_spellTable[3].resref == "A",
           "MoveSpellDown skips locked: A->3, C->1, B stays at 2")
    _check(buffbot_selectedRow == 3, "Selection follows moved spell")

    -- Test 7: MoveSpellUp past locked
    buffbot_spellTable = {
        { resref = "A", lock = 0 },
        { resref = "B", lock = 1 },
        { resref = "C", lock = 0 },
    }
    buffbot_selectedRow = 3
    BfBot.UI.MoveSpellUp()
    _check(buffbot_spellTable[1].resref == "C" and
           buffbot_spellTable[2].resref == "B" and
           buffbot_spellTable[3].resref == "A",
           "MoveSpellUp skips locked: C->1, A->3")
    end)

    -- Restore globals even if a fixture operation raises.
    buffbot_spellTable = saved
    buffbot_selectedRow = savedRow
    buffbot_selectedHasVariants = savedHasVariants
    buffbot_isOpen = savedIsOpen
    BfBot.UI._spellSel = savedSpellSel
    BfBot.UI._pendingSpellSelectionSync = savedPending
    BfBot.UI._targetSpellAnchor = savedTargetAnchor
    BfBot.UI._variantSpellAnchor = savedVariantAnchor
    BfBot.UI._RenumberPriorities = savedRenum
    buffbot_searchText = savedSearch.text
    buffbot_visibleSpells = savedSearch.rows
    buffbot_visibleSelectedRow = savedSearch.selected
    BfBot.UI._appliedSearchText = savedSearch.applied
    BfBot.UI._visibleSpellIndices = savedSearch.indices
    BfBot.UI._visibleSpellContext = savedSearch.context

    if not fixtureOk then
        _nok("SpellLockOrder fixture errored: " .. tostring(fixtureError))
    end

    return _summary("SpellLockOrder")
end

-- ============================================================
-- BfBot.Test.SpellPickerSort — Add Spell picker ordering (#63)
-- ============================================================

function BfBot.Test.SpellPickerSort()
    P("=== SpellPickerSort: excluded, available count, name, resref ===")
    _reset()

    local less = BfBot.UI and BfBot.UI._SpellPickerLess
    if type(less) ~= "function" then
        _nok("_SpellPickerLess comparator exists")
        return _summary("SpellPickerSort")
    end
    _ok("_SpellPickerLess comparator exists")

    local rows = {
        { resref = "SAMEB", name = "Same",         count = 2, excluded = 0 },
        { resref = "ZERO",  name = "Zero",         count = 0, excluded = 0 },
        { resref = "EXZERO",name = "Removed Zero", count = 0, excluded = 1 },
        { resref = "TWO_B", name = "Beta",         count = 2, excluded = 0 },
        { resref = "NIL",   name = "Nil",                     excluded = 0 },
        { resref = "FOUR",  name = "Top",          count = 4, excluded = 0 },
        { resref = "SAMEA", name = "Same",         count = 2, excluded = 0 },
        { resref = "EXFOUR",name = "Removed Four", count = 4, excluded = 1 },
        { resref = "TWO_A", name = "Alpha",        count = 2, excluded = 0 },
    }
    table.sort(rows, less)

    local refs = {}
    for i, row in ipairs(rows) do refs[i] = row.resref end
    local order = table.concat(refs, ",")
    local expected = "EXFOUR,EXZERO,FOUR,TWO_A,TWO_B,SAMEA,SAMEB,NIL,ZERO"
    _check(order == expected,
        "Sort order expected " .. expected .. "; got " .. order)

    _check(less(
            { resref = "REM", name = "Removed", count = 0, excluded = 1 },
            { resref = "TOP", name = "Top",     count = 4, excluded = 0 }),
        "Excluded recovery group precedes higher-count normal rows")

    _check(less(
            { resref = "NILA", name = "Alpha", count = nil, excluded = 0 },
            { resref = "ZEROB", name = "Beta", count = 0, excluded = 0 }),
        "Nil count is treated as zero and falls through to name")

    _check(less(
            { resref = "SAMEA", name = "Same", count = 2, excluded = 0 },
            { resref = "SAMEB", name = "Same", count = 2, excluded = 0 }),
        "Equal count and name break ties by resref")

    local tieA = { resref = "TIE", name = "Tie", count = 2, excluded = 0 }
    local tieB = { resref = "TIE", name = "Tie", count = 2, excluded = 0 }
    _check(not less(tieA, tieB) and not less(tieB, tieA),
        "Exact ties compare false in both directions")

    return _summary("SpellPickerSort")
end

-- ============================================================
-- BfBot.Test.ExportImport — Config export/import tests
-- ============================================================

function BfBot.Test.ExportImport()
    return _GuardPhase("ExportImport", function()
    P("=== ExportImport: Config file export/import ===")
    _reset()

    local sprite0 = EEex_Sprite_GetInPortrait(0)
    if not sprite0 then
        _nok("No sprite in slot 0")
        return _summary("ExportImport")
    end

    -- Test 1: Serializer round-trip
    local testTable = {v=5, presets={[1]={name="Test", spells={["ABC"]={on=1,tgt="s",pri=1}}}}}
    local serialized = BfBot.Persist._Serialize(testTable)
    if serialized and #serialized > 10 then
        _ok("Serializer produced output (" .. #serialized .. " chars)")
    else
        _nok("Serializer failed")
        return _summary("ExportImport")
    end

    -- Verify it parses back
    local fn = loadstring("BfBot._import = " .. serialized)
    if fn then
        BfBot._import = nil
        pcall(fn)
        if BfBot._import and BfBot._import.v == 5 then
            _ok("Serialized output parses back correctly")
        else
            _nok("Parsed data incorrect")
        end
        BfBot._import = nil
    else
        _nok("Serialized output doesn't parse")
    end

    -- Tests 2-6 write into the player's own presets folder: the export
    -- lands on the leader's export name, and the kind filter adds a file of
    -- its own. Keep what both paths hold and put it back afterwards,
    -- whether the tests pass, fail or raise.
    local fakeName = "BFBT_TEST_KIND"
    local fakePath = BfBot.Persist._PRESETS_DIR .. "/" .. fakeName .. ".lua"
    local leaderExport = BfBot.Persist._ExportFileName(sprite0)
    local savedFiles, unreadable = _SaveFiles({
        BfBot.Persist._PRESETS_DIR .. "/" .. leaderExport .. ".lua", fakePath })
    if not savedFiles then
        _nok("Cannot keep " .. unreadable .. " for its restore; file tests not run")
        return _summary("ExportImport")
    end

    local filesOk, filesErr = pcall(function()
    -- Test 2: Export writes a file
    local exportOk, exportName = BfBot.Persist.ExportConfig(sprite0)
    if exportOk then
        _ok("ExportConfig succeeded: " .. tostring(exportName))
    else
        _nok("ExportConfig failed: " .. tostring(exportName))
        return
    end
    _check(exportName == leaderExport,
        "Export wrote the file kept for restore (" .. tostring(exportName) .. ")")

    -- Test 3: ListExports finds the file
    local exports = BfBot.Persist.ListExports()
    local found = false
    for _, e in ipairs(exports) do
        if e.name == exportName then found = true; break end
    end
    if found then
        _ok("ListExports found '" .. exportName .. "'")
    else
        _nok("ListExports didn't find '" .. exportName .. "' (found " .. #exports .. " files)")
    end

    -- Test 4: Import onto another character (or same if only 1 party member)
    local targetSlot = 0
    for s = 1, 5 do
        if EEex_Sprite_GetInPortrait(s) then targetSlot = s; break end
    end
    local targetSprite = EEex_Sprite_GetInPortrait(targetSlot)
    if targetSprite then
        local importOk, presetCount, skipped = BfBot.Persist.ImportConfig(
            targetSprite, exportName .. ".lua")
        if importOk then
            _ok("ImportConfig succeeded: " .. presetCount .. " presets, " .. skipped .. " spells skipped")

            -- Verify config was applied
            local config = BfBot.Persist.GetConfig(targetSprite)
            if config and config.presets then
                local pCount = 0
                for _ in pairs(config.presets) do pCount = pCount + 1 end
                if pCount == presetCount then
                    _ok("Imported config has correct preset count")
                else
                    _nok("Preset count mismatch: got " .. pCount .. " expected " .. presetCount)
                end
            else
                _nok("Config nil after import")
            end
        else
            _nok("ImportConfig failed: " .. tostring(presetCount))
        end
    else
        _warning("No second party member for cross-character import test")
    end

    -- Test 5: Import non-existent file
    local badOk, badErr = BfBot.Persist.ImportConfig(sprite0, "NONEXISTENT_FILE.lua")
    if not badOk then
        _ok("ImportConfig correctly rejects missing file")
    else
        _nok("ImportConfig should have failed for missing file")
    end

    -- Test 6: Items kept even if not in inventory; spells stripped if not castable
    local fakeConfig = {
        v = 10, ap = 1,
        presets = { [1] = { name = "T", cat = "custom", qc = 0, spells = {
            ["POTN99"]  = { kind = "itm", on = 1, tgt = "s", pri = 1, lock = 0 },
            ["SPWI999"] = { kind = "spl", on = 1, tgt = "s", pri = 2, lock = 0 },
        }}},
        opts = { skip = 1 }, ovr = {},
    }
    -- Without the LuaJIT loader there is no `io` at all, so this case has
    -- nothing to import from and is reported rather than raised (#106).
    local ff = type(io) == "table" and type(io.open) == "function"
        and io.open(fakePath, "w") or nil
    if ff then
        ff:write("BfBot._import = " .. BfBot.Persist._Serialize(fakeConfig) .. "\n")
        ff:close()

        -- Preserve the character's real config; the fake import replaces it
        local savedCfg = nil
        pcall(function() savedCfg = EEex_GetUDAux(sprite0)[BfBot.Persist._KEY] end)

        local kindOk, kindPresets, kindSkipped = BfBot.Persist.ImportConfig(
            sprite0, fakeName .. ".lua")
        if kindOk then
            local cfg = BfBot.Persist.GetConfig(sprite0)
            local spells = cfg and cfg.presets and cfg.presets[1] and cfg.presets[1].spells
            if spells and spells["POTN99"] and spells["POTN99"].kind == "itm" then
                _ok("Item entry POTN99 kept despite not being in inventory")
            else
                _nok("Item entry POTN99 was stripped (items must survive the castable filter)")
            end
            if spells and spells["SPWI999"] == nil then
                _ok("Uncastable spell entry SPWI999 stripped")
            else
                _nok("Uncastable spell entry SPWI999 survived the filter")
            end
            if kindSkipped == 1 then
                _ok("Skip count is 1 (spell only, item not counted)")
            else
                _nok("Skip count expected 1, got " .. tostring(kindSkipped))
            end
        else
            _nok("Kind-filter import failed: " .. tostring(kindPresets))
        end

        -- Restore the character's original config
        pcall(function() EEex_GetUDAux(sprite0)[BfBot.Persist._KEY] = savedCfg end)
    else
        _nok("Could not write kind-filter test file: " .. tostring(fakePath))
    end
    end)

    -- Cleanup: both files exactly as they were, or gone if they did not exist.
    for _, problem in ipairs(_RestoreFiles(savedFiles)) do
        _nok("Could not restore " .. problem)
    end
    if not filesOk then
        _nok("ExportImport file tests raised: " .. tostring(filesErr))
    end

    return _summary("ExportImport")
    end)
end

-- ============================================================
-- BfBot.Test.ScannerRefactor — Iterator-based scanner tests
-- ============================================================

--- Test: Scanner refactor — iterator-based catalog, isAoE/isSelfOnly flags.
function BfBot.Test.ScannerRefactor()
    P("=== Scanner: Iterator-based catalog ===")
    _reset()

    local sprite = EEex_Sprite_GetInPortrait(0)
    if not sprite then
        _nok("No sprite in slot 0")
        return _summary("ScannerRefactor")
    end

    -- Test 1: Scan returns spells
    BfBot.Scan.Invalidate(sprite)
    local spells, count = BfBot.Scan.GetCastableSpells(sprite)
    _check(count > 0, "Scan returned " .. count .. " known spells")

    -- Test 2: Entries have isAoE and isSelfOnly fields (0/1 integers)
    local hasFlags = true
    for resref, entry in pairs(spells) do
        if type(entry.isAoE) ~= "number" or type(entry.isSelfOnly) ~= "number" then
            hasFlags = false
            _nok("Missing isAoE/isSelfOnly on " .. resref
                 .. " (isAoE=" .. type(entry.isAoE)
                 .. " isSelfOnly=" .. type(entry.isSelfOnly) .. ")")
            break
        end
    end
    if hasFlags then _ok("All entries have isAoE/isSelfOnly (integer)") end

    -- Test 3: Self-only spells have isSelfOnly=1 and isAoE=0
    local foundSelf = false
    for resref, entry in pairs(spells) do
        if entry.isSelfOnly == 1 then
            foundSelf = true
            _check(entry.isAoE == 0,
                   "Self-only spell " .. entry.name .. " has isAoE=0")
            break
        end
    end
    if not foundSelf then _warning("No self-only spell found for validation") end

    -- Test 4: Exhausted spells (count=0) still have name and icon
    local foundExhausted = false
    for resref, entry in pairs(spells) do
        if entry.count == 0 and entry.class and entry.class.isBuff then
            foundExhausted = true
            _check(entry.name ~= resref,
                   "Exhausted " .. resref .. " has name: " .. entry.name)
            _check(entry.icon ~= "",
                   "Exhausted " .. resref .. " has icon: " .. entry.icon)
            break
        end
    end
    if not foundExhausted then
        _warning("No exhausted buff spell found (all have slots? cast some first)")
    end

    -- Test 5: Classification result has isSelfOnly field
    for resref, entry in pairs(spells) do
        if entry.class then
            _check(entry.class.isSelfOnly ~= nil,
                   "Classification has isSelfOnly for " .. resref)
            break
        end
    end

    -- Test 6: No 'disabled' field on entries (removed in refactor)
    local hasDisabled = false
    for resref, entry in pairs(spells) do
        if entry.disabled ~= nil then
            hasDisabled = true
            _nok("Entry " .. resref .. " still has 'disabled' field")
            break
        end
    end
    if not hasDisabled then _ok("No entries have 'disabled' field (removed)") end

    return _summary("ScannerRefactor")
end

-- ============================================================
-- BfBot.Test.TargetPicker — Target picker redesign tests
-- ============================================================

--- Test: Target picker redesign — name resolution, dual-format, lock gating.
function BfBot.Test.TargetPicker()
    return _GuardPhase("TargetPicker", function()
    _reset()
    P("")
    P("========================================")
    P("  Target Picker Redesign Tests")
    P("========================================")
    P("")

    local sprite = EEex_Sprite_GetInPortrait(0)
    if not sprite then
        _nok("No party member in slot 0")
        return _summary("TargetPicker")
    end
    local charName = BfBot._GetName(sprite)
    _ok("Slot 0: " .. charName)

    -- Test 1: _ResolveNameToSlot finds slot 0 by name
    P("")
    P("  [1] _ResolveNameToSlot")
    local resolved = BfBot.Persist._ResolveNameToSlot(charName)
    _check(resolved == 0,
        "Resolve '" .. charName .. "' → slot " .. tostring(resolved) .. " (expected 0)")

    -- Test 1b: absent name returns nil
    local absent = BfBot.Persist._ResolveNameToSlot("ZZZZZ_NOBODY")
    _check(absent == nil,
        "Resolve absent name → nil (got " .. tostring(absent) .. ")")

    -- Test 1c: nil/empty returns nil
    _check(BfBot.Persist._ResolveNameToSlot(nil) == nil, "nil → nil")
    _check(BfBot.Persist._ResolveNameToSlot("") == nil, "empty → nil")

    -- Test 1d: stable death-variable fallback. Use a case variant that is
    -- not any member's exact display name, which forces the fallback path
    -- even when the current display name still equals the DV semantically.
    local displayNames = {}
    for slot = 0, 5 do
        local sp = EEex_Sprite_GetInPortrait(slot)
        if sp then displayNames[BfBot._GetName(sp)] = 1 end
    end
    local dvPick = nil
    for slot = 0, 5 do
        local sp = EEex_Sprite_GetInPortrait(slot)
        if sp then
            local deathVar = BfBot._GetDeathVar(sp)
            if type(deathVar) == "string" and deathVar ~= ""
                and deathVar:lower() ~= "none" then
                local lower = deathVar:lower()
                local upper = deathVar:upper()
                local probe = not displayNames[lower] and lower
                    or (not displayNames[upper] and upper or nil)
                if probe then
                    dvPick = { slot = slot, sprite = sp, dv = deathVar,
                        probe = probe }
                    break
                end
            end
        end
    end
    if dvPick then
        _check(BfBot._GetDeathVar(dvPick.sprite) == dvPick.dv,
            "_GetDeathVar reads live DV '" .. dvPick.dv .. "'")
        _check(BfBot.Persist._ResolveNameToSlot(dvPick.probe) == dvPick.slot,
            "Case-insensitive DV fallback '" .. dvPick.probe .. "' → slot "
                .. tostring(dvPick.slot))
    else
        _warning("No party member with a usable DV fallback probe — skipping live DV case")
    end
    if displayNames["none"] then
        _warning("A party member is literally named 'none' — skipping reserved-DV check")
    else
        _check(BfBot.Persist._ResolveNameToSlot("none") == nil,
            "Reserved protagonist DV 'None' is ignored")
    end

    -- Test 2: _ResolveConfigTarget dual-format
    P("")
    P("  [2] _ResolveConfigTarget dual-format")

    -- 2a: "s" → self
    local r = BfBot.Persist._ResolveConfigTarget("s", 0, "TEST", 1)
    _check(#r == 1 and r[1].target == "self",
        "tgt='s' → target='self'")

    -- 2b: "p" → all
    r = BfBot.Persist._ResolveConfigTarget("p", 0, "TEST", 1)
    _check(#r == 1 and r[1].target == "all",
        "tgt='p' → target='all'")

    -- 2c: legacy slot string "1" → target=1
    r = BfBot.Persist._ResolveConfigTarget("1", 0, "TEST", 1)
    _check(#r == 1 and r[1].target == 1,
        "tgt='1' (legacy) → target=1")

    -- 2d: name string → resolved slot + 1
    r = BfBot.Persist._ResolveConfigTarget(charName, 0, "TEST", 1)
    _check(#r == 1 and r[1].target == 1,
        "tgt='" .. charName .. "' → target=1")

    -- 2e: table of names preserves order. The second member must have a
    -- DIFFERENT display name: two party members can share one, and a
    -- name-based target then resolves both to the same slot, which is the
    -- known ambiguity of name targets rather than an ordering bug.
    local name2 = nil
    local name2Slot = nil
    for slot = 1, 5 do
        local sp = EEex_Sprite_GetInPortrait(slot)
        if sp then
            local candidate = BfBot._GetName(sp)
            if candidate and candidate ~= charName then
                name2 = candidate
                name2Slot = slot
                break
            end
        end
    end
    if name2 then
        r = BfBot.Persist._ResolveConfigTarget({name2, charName}, 0, "TEST", 1)
        _check(#r == 2, "Table of 2 names → 2 entries (got " .. #r .. ")")
        if #r == 2 then
            _check(r[1].target == name2Slot + 1,
                "First entry is '" .. name2 .. "' (target=" .. tostring(r[1].target) .. ")")
            _check(r[2].target == 1,
                "Second entry is '" .. charName .. "' (target=" .. tostring(r[2].target) .. ")")
        end
    else
        _warning("No second party member with a distinct name — "
            .. "skipping ordered table test")
    end

    -- 2f: unresolved name in table → skipped
    r = BfBot.Persist._ResolveConfigTarget({"NOBODY", charName}, 0, "TEST", 1)
    _check(#r == 1,
        "Unresolved name skipped: " .. #r .. " entries (expected 1)")

    -- 2g: unresolved single name must also be skipped. Historically this
    -- became target='all', turning a stale NPC target into a party-wide cast.
    r = BfBot.Persist._ResolveConfigTarget("ZZZZZ_NOBODY", 0, "TEST", 1)
    _check(#r == 0,
        "Unresolved single name → 0 entries (never party-wide fallback)")

    -- 2h: legacy slot table {"1"} still works
    r = BfBot.Persist._ResolveConfigTarget({"1"}, 0, "TEST", 1)
    _check(#r == 1 and r[1].target == 1,
        "Legacy table {'1'} → target=1")

    -- Test 3: tgtUnlock accessor
    P("")
    P("  [3] tgtUnlock accessor")
    local config = BfBot.Persist.GetConfig(sprite)
    if config and config.presets and config.presets[1] then
        -- Find any spell in preset 1
        local testResref = nil
        for resref, _ in pairs(config.presets[1].spells) do
            testResref = resref
            break
        end
        if testResref then
            -- Default should be 0
            local val = BfBot.Persist.GetTgtUnlock(sprite, 1, testResref)
            _check(val == 0, "Default tgtUnlock = 0 (got " .. tostring(val) .. ")")

            -- Set to 1
            BfBot.Persist.SetTgtUnlock(sprite, 1, testResref, 1)
            val = BfBot.Persist.GetTgtUnlock(sprite, 1, testResref)
            _check(val == 1, "After SetTgtUnlock(1) → 1 (got " .. tostring(val) .. ")")

            -- Set back to 0
            BfBot.Persist.SetTgtUnlock(sprite, 1, testResref, 0)
            val = BfBot.Persist.GetTgtUnlock(sprite, 1, testResref)
            _check(val == 0, "After SetTgtUnlock(0) → 0 (got " .. tostring(val) .. ")")
        else
            _warning("No spells in preset 1 — skip tgtUnlock test")
        end
    else
        _warning("No config/preset 1 — skip tgtUnlock test")
    end

    -- Test 4: _TargetToText with name-based targets
    P("")
    P("  [4] _TargetToText name format")
    _check(BfBot.UI._TargetToText("s") == "Self", "'s' → Self")
    _check(BfBot.UI._TargetToText("p") == "Party", "'p' → Party")
    _check(BfBot.UI._TargetToText({}) == "None", "{} → None")
    _check(BfBot.UI._TargetToText({"Branwen"}) == "Branwen",
        "{'Branwen'} → Branwen")
    _check(BfBot.UI._TargetToText({"Branwen", "Ajantis"}) == "Branwen +1",
        "{'Branwen','Ajantis'} → Branwen +1")
    _check(BfBot.UI._TargetToText({"Branwen", "Ajantis", "Neera"}) == "Branwen +2",
        "3 names → Branwen +2")
    -- Legacy slot string still resolves
    local slot1Name = buffbot_charNames[1] or "Player 1"
    _check(BfBot.UI._TargetToText("1") == slot1Name,
        "'1' → '" .. slot1Name .. "'")

    -- Test 5: Boolean safety — tgtUnlock must be number not boolean
    P("")
    P("  [5] Boolean safety")
    if config and config.presets then
        local hasBool = false
        for _, preset in pairs(config.presets) do
            for _, spell in pairs(preset.spells or {}) do
                if type(spell.tgtUnlock) == "boolean" then
                    hasBool = true
                end
            end
        end
        _check(not hasBool, "No boolean tgtUnlock values in config")
    end

    return _summary("TargetPicker")
    end)
end

-- ============================================================
-- Combat Safety Tests
-- ============================================================

function BfBot.Test.CombatSafety()
    return _GuardPhase("Combat Safety", function()
    _reset()
    P("")
    P("========================================")
    P("  Combat Safety Tests")
    P("========================================")
    P("")

    local sprite = EEex_Sprite_GetInPortrait(0)
    if not sprite then
        _nok("No party member in slot 0")
        return _summary("Combat Safety")
    end

    -- ---- Test 1: CombatInterrupt INI pref default ----
    P("  [1] CombatInterrupt INI pref")

    local pref = BfBot.Persist.GetPref("CombatInterrupt")
    if pref == 1 or pref == 0 then
        _ok("CombatInterrupt pref readable: " .. tostring(pref))
    else
        _nok("CombatInterrupt pref unexpected: " .. tostring(pref))
    end

    -- ---- Test 2: _DetectCombat exists and is callable ----
    P("")
    P("  [2] _DetectCombat function")

    if type(BfBot.Exec._DetectCombat) == "function" then
        _ok("_DetectCombat is a function")
    else
        _nok("_DetectCombat missing or not a function")
        return _summary("Combat Safety")
    end

    -- Call it — should return boolean (no crash)
    local ok, result = pcall(BfBot.Exec._DetectCombat)
    if ok then
        _ok("_DetectCombat callable, returned: " .. tostring(result))
    else
        _nok("_DetectCombat threw: " .. tostring(result))
    end

    -- ---- Test 3: _DetectCombat respects pref=0 ----
    P("")
    P("  [3] _DetectCombat respects CombatInterrupt=0")

    local origPref = BfBot.Persist.GetPref("CombatInterrupt")
    BfBot.Persist.SetPref("CombatInterrupt", 0)
    local ok2, result2 = pcall(BfBot.Exec._DetectCombat)
    if ok2 and result2 == false then
        _ok("_DetectCombat returns false when pref=0")
    else
        _nok("_DetectCombat with pref=0: ok=" .. tostring(ok2)
            .. " result=" .. tostring(result2))
    end
    BfBot.Persist.SetPref("CombatInterrupt", origPref)

    -- ---- Test 4: _SafetyTick exists and is callable ----
    P("")
    P("  [4] _SafetyTick function")

    if type(BfBot.Exec._SafetyTick) == "function" then
        _ok("_SafetyTick is a function")
    else
        _nok("_SafetyTick missing or not a function")
        return _summary("Combat Safety")
    end

    -- Call it — should not crash (rate-limited, so no-op if called twice fast)
    local ok3, err3 = pcall(BfBot.Exec._SafetyTick)
    if ok3 then
        _ok("_SafetyTick callable (no crash)")
    else
        _nok("_SafetyTick threw: " .. tostring(err3))
    end

    -- ---- Test 5: _SafetyTick rate limiting ----
    P("")
    P("  [5] _SafetyTick rate limiting")

    -- Reset tick timer to force a fresh check
    BfBot.Exec._lastSafetyTick = 0
    local before = Infinity_GetClockTicks()
    pcall(BfBot.Exec._SafetyTick)
    local afterTick = BfBot.Exec._lastSafetyTick
    if afterTick >= before then
        _ok("_lastSafetyTick updated after reset: " .. tostring(afterTick))
    else
        _nok("_lastSafetyTick not updated: " .. tostring(afterTick))
    end

    -- Immediate second call should be rate-limited (no update)
    local savedTick = BfBot.Exec._lastSafetyTick
    pcall(BfBot.Exec._SafetyTick)
    if BfBot.Exec._lastSafetyTick == savedTick then
        _ok("Rate-limited: second call did not update tick")
    else
        _nok("Rate limit failed: tick changed from " .. tostring(savedTick)
            .. " to " .. tostring(BfBot.Exec._lastSafetyTick))
    end

    -- ---- Test 6: _SafetyTick skips when running ----
    P("")
    P("  [6] _SafetyTick skips when exec running")

    -- Isolate ALL watchdog inputs, not just _state: leftover _casters and a
    -- stale _lastProgressGameTime from a real earlier run would make the
    -- watchdog legitimately trip _ForceComplete here — which also closes the
    -- suite's log handle mid-run, silently dropping every later phase's
    -- output from buffbot_test.log (observed live 2026-07-11).
    local origState    = BfBot.Exec._state
    local origCasters  = BfBot.Exec._casters
    local origActive   = BfBot.Exec._activeCasters
    local origProgress = BfBot.Exec._lastProgressGameTime
    BfBot.Exec._state = "running"
    BfBot.Exec._casters = {}
    BfBot.Exec._activeCasters = 0
    -- Fresh progress → the synthetic run is "healthy"; the watchdog must
    -- leave it alone (the trip case is covered by the Watchdog phase).
    BfBot.Exec._lastProgressGameTime = BfBot.Exec._GetGameTime()
    BfBot.Exec._lastSafetyTick = 0  -- reset to allow tick
    local srOk = pcall(BfBot.Exec._SafetyTick)
    -- When running, _SafetyTick should update the tick counter
    -- (rate limit runs first) but should NOT remove any effects
    local stillRunning = BfBot.Exec._state == "running"
    BfBot.Exec._state                = origState
    BfBot.Exec._casters              = origCasters
    BfBot.Exec._activeCasters        = origActive
    BfBot.Exec._lastProgressGameTime = origProgress
    _check(srOk and stillRunning,
        "_SafetyTick left healthy running state alone (no crash, still running)")

    -- ---- Test 7: combat-stop notice reaches the engine (#76) ----
    -- Queues the real overhead message, so the notice also appears over the
    -- leader. A fallback to the message log means the binding path broke.
    P("")
    P("  [7] Combat-stop notice over the party leader")

    local savedError = BfBot._Error
    local savedReported = BfBot._reportedErrors
    local diagnostics = {}
    BfBot._Error = function(message) diagnostics[#diagnostics + 1] = message end
    BfBot._reportedErrors = {}
    local noticeOk, queued = pcall(BfBot._DisplayOverhead, sprite,
        BfBot.L10N.Get("feedback.combat_stopped"))
    BfBot._Error = savedError
    BfBot._reportedErrors = savedReported
    _check(noticeOk and queued == true and #diagnostics == 0,
        "Overhead notice queued without fallback (ok=" .. tostring(noticeOk)
        .. " queued=" .. tostring(queued) .. " "
        .. tostring(diagnostics[1] or "no diagnostics") .. ")")

    -- ---- Summary ----
    P("")
    return _summary("Combat Safety")
    end)
end

-- ============================================================
-- BfBot.Test.SubwindowDetection — Opcode 214 Variant Detection
-- ============================================================

function BfBot.Test.SubwindowDetection()
    return _GuardPhase("Subwindow Detection", function()
    _reset()
    P("")
    P("========================================")
    P("  Subwindow Detection Tests (Op 214)")
    P("========================================")
    P("")

    -- ---- Test 1: _DetectVariants function exists ----
    P("  [1] _DetectVariants function exists")

    if type(BfBot.Class._DetectVariants) == "function" then
        _ok("_DetectVariants is a function")
    else
        _nok("_DetectVariants missing or not a function")
        return _summary("Subwindow Detection")
    end

    -- ---- Test 2: Normal spell returns nil (no variants) ----
    P("")
    P("  [2] Normal spell (SPWI305 Haste) returns nil")

    local hdrOk, hasteHdr = pcall(EEex_Resource_Demand, "SPWI305", "SPL")
    if hdrOk and hasteHdr then
        local hasteAbil = hasteHdr:getAbility(0)
        if hasteAbil then
            local ok, result = pcall(BfBot.Class._DetectVariants, hasteHdr, hasteAbil)
            if ok and result == nil then
                _ok("SPWI305 (Haste) returns nil — no opcode 214")
            elseif ok then
                _nok("SPWI305 returned non-nil: " .. type(result))
            else
                _nok("_DetectVariants threw on SPWI305: " .. tostring(result))
            end
        else
            _warning("Cannot get ability 0 for SPWI305")
        end
    else
        _warning("Cannot load SPWI305 — skipping normal spell test")
    end

    -- ---- Test 3: Variant spell ----
    -- The reference layout's SPWI422 (Protection from Energy) names other
    -- spells elsewhere (IWD:EE: Beltyn's Burning Blood), so the subject is the
    -- first candidate with a variant table. Spell Immunity has one in BG:EE,
    -- BG2:EE and IWD:EE alike.
    P("")
    local varRef, varHdrOk, varHdr = nil, false, nil
    for _, candidate in ipairs({ "SPWI422", _spellResrefForSymbol("WIZARD_SPELL_IMMUNITY") }) do
        local ok, hdr = pcall(EEex_Resource_Demand, candidate, "SPL")
        if ok and hdr and _hasVariantTable(hdr) then
            varRef, varHdrOk, varHdr = candidate, true, hdr
            break
        end
    end
    P("  [3] Variant spell (" .. tostring(varRef) .. ")")

    if varHdrOk and varHdr then
        local varAbil = varHdr:getAbility(0)
        if varAbil then
            local ok, variants = pcall(BfBot.Class._DetectVariants, varHdr, varAbil)
            if ok and variants and type(variants) == "table" and #variants > 0 then
                _ok(varRef .. " returned " .. #variants .. " variant(s)")

                -- ---- Test 3a: Each entry has required fields ----
                P("")
                P("  [3a] Variant entry structure")
                local firstEntry = variants[1]
                local hasResref = type(firstEntry.resref) == "string" and firstEntry.resref ~= ""
                local hasName = type(firstEntry.name) == "string" and firstEntry.name ~= ""
                local hasLabel = type(firstEntry.label) == "string"
                local hasIcon = type(firstEntry.icon) == "string"

                if hasResref then
                    _ok("variant[1].resref = " .. firstEntry.resref)
                else
                    _nok("variant[1].resref missing or empty")
                end

                if hasName then
                    _ok("variant[1].name = " .. firstEntry.name)
                else
                    _nok("variant[1].name missing or empty")
                end

                if hasLabel then
                    _ok("variant[1].label = " .. tostring(firstEntry.label))
                else
                    _nok("variant[1].label missing")
                end

                if hasIcon then
                    _ok("variant[1].icon present ('" .. firstEntry.icon .. "')")
                else
                    _nok("variant[1].icon missing")
                end

                -- Log all variants for inspection
                P("")
                P("  [3b] All variants:")
                for i, v in ipairs(variants) do
                    P("    " .. i .. ": " .. v.resref .. " — " .. v.name
                        .. " (label=" .. tostring(v.label)
                        .. " icon=" .. v.icon .. ")")
                end
            elseif ok and variants == nil then
                _nok(varRef .. " has a variant table but _DetectVariants returned nil")
            elseif ok then
                _nok(varRef .. " returned unexpected: " .. type(variants))
            else
                _nok("_DetectVariants threw on " .. varRef .. ": " .. tostring(variants))
            end
        else
            _warning("Cannot get ability 0 for " .. varRef)
        end
    else
        _warning("No variant spell with a variant table in this install")
    end

    -- ---- Test 4: Classify result includes hasVariants ----
    P("")
    P("  [4] Classify result includes hasVariants field")

    -- Clear classification cache to ensure fresh classification
    BfBot._cache.class["SPWI305"] = nil
    if hdrOk and hasteHdr then
        local hasteAbil = hasteHdr:getAbility(0)
        if hasteAbil then
            local ok, classResult = pcall(BfBot.Class.Classify, "SPWI305", hasteHdr, hasteAbil)
            if ok and classResult then
                if classResult.hasVariants == false then
                    _ok("SPWI305 classify: hasVariants = false")
                elseif classResult.hasVariants == true then
                    _nok("SPWI305 classify: hasVariants should be false, got true")
                else
                    _nok("SPWI305 classify: hasVariants = " .. tostring(classResult.hasVariants))
                end
            else
                _nok("Classify SPWI305 failed: " .. tostring(classResult))
            end
        end
    else
        _warning("Skipping classify test — SPWI305 not loaded")
    end

    -- Test 4b: Classify variant spell
    if varHdrOk and varHdr then
        BfBot._cache.class[varRef] = nil
        local varAbil = varHdr:getAbility(0)
        if varAbil then
            local ok, classResult = pcall(BfBot.Class.Classify, varRef, varHdr, varAbil)
            if ok and classResult then
                if classResult.hasVariants == true then
                    _ok(varRef .. " classify: hasVariants = true")
                    if classResult.variants and #classResult.variants > 0 then
                        _ok(varRef .. " classify: variants array has "
                            .. #classResult.variants .. " entries")
                    else
                        _nok(varRef .. " classify: variants array missing or empty")
                    end
                    -- Variant spells should be classified as buffs
                    if classResult.isBuff then
                        _ok(varRef .. " classify: isBuff = true (inherited from variants)")
                    else
                        _nok(varRef .. " classify: isBuff should be true, got false")
                    end
                else
                    _nok(varRef .. " classify: hasVariants = false despite its variant table")
                end
            else
                _nok("Classify " .. varRef .. " failed: " .. tostring(classResult))
            end
        end
    else
        _warning("Skipping variant classify test — no variant spell in this install")
    end

    -- ---- Test 5: Scan entry propagates hasVariants ----
    P("")
    P("  [5] Scan entry propagates hasVariants")

    local sprite = EEex_Sprite_GetInPortrait(0)
    if sprite then
        BfBot.Scan.Invalidate(sprite)
        BfBot._cache.class = {}  -- clear classify cache for fresh results
        local spells, count = BfBot.Scan.GetCastableSpells(sprite)
        if spells and count > 0 then
            local foundVariant = false
            local foundNonVariant = false
            for resref, entry in pairs(spells) do
                if entry.hasVariants == 1 then
                    foundVariant = true
                    _ok("Scan entry " .. resref .. ": hasVariants = 1 ("
                        .. (entry.variants and #entry.variants or 0) .. " variants)")
                elseif entry.hasVariants == 0 then
                    foundNonVariant = true
                end
            end
            if foundNonVariant then
                _ok("Non-variant scan entries have hasVariants = 0")
            else
                _warning("No non-variant spells found in scan (unexpected)")
            end
            if not foundVariant then
                _warning("No variant spells in slot 0 spellbook — structural test OK")
            end
        else
            _warning("No castable spells for slot 0 — cannot verify scan entry")
        end
    else
        _warning("No party member in slot 0 — skipping scan entry test")
    end

    -- ---- Test 6: hasVariants uses 0/1 integers (not booleans) ----
    P("")
    P("  [6] hasVariants in scan entries uses 0/1 integers")

    if sprite then
        local spells = BfBot.Scan.GetCastableSpells(sprite)
        if spells then
            local allIntegers = true
            local checked = 0
            for resref, entry in pairs(spells) do
                if type(entry.hasVariants) ~= "number" then
                    allIntegers = false
                    _nok("Scan entry " .. resref .. ": hasVariants is "
                        .. type(entry.hasVariants) .. " (expected number)")
                    break
                end
                checked = checked + 1
                if checked >= 10 then break end  -- spot check
            end
            if allIntegers and checked > 0 then
                _ok("hasVariants is integer type in all " .. checked .. " checked entries")
            elseif checked == 0 then
                _warning("No entries to check")
            end
        end
    end

    -- ---- Test 7: GetSpellVariant / SetSpellVariant existence ----
    P("")
    P("  [7] GetSpellVariant / SetSpellVariant API exists")

    if type(BfBot.Persist.GetSpellVariant) == "function" then
        _ok("GetSpellVariant is a function")
    else
        _nok("GetSpellVariant missing or not a function")
    end
    if type(BfBot.Persist.SetSpellVariant) == "function" then
        _ok("SetSpellVariant is a function")
    else
        _nok("SetSpellVariant missing or not a function")
    end

    -- ---- Test 8: Set and get variant resref ----
    P("")
    P("  [8] Set variant, get it back")

    if sprite then
        local cfg = BfBot.Persist.GetConfig(sprite)
        if cfg and cfg.presets and cfg.presets[1] then
            -- Find any spell in preset 1 to test with
            local testResref = nil
            for resref, _ in pairs(cfg.presets[1].spells or {}) do
                testResref = resref
                break
            end
            if testResref then
                -- Set variant
                BfBot.Persist.SetSpellVariant(sprite, 1, testResref, "SPWI319")
                local got = BfBot.Persist.GetSpellVariant(sprite, 1, testResref)
                if got == "SPWI319" then
                    _ok("SetSpellVariant/GetSpellVariant round-trip: " .. tostring(got))
                else
                    _nok("Expected 'SPWI319', got: " .. tostring(got))
                end

                -- ---- Test 9: Clear variant (set to nil) ----
                P("")
                P("  [9] Clear variant (set to nil)")
                BfBot.Persist.SetSpellVariant(sprite, 1, testResref, nil)
                local cleared = BfBot.Persist.GetSpellVariant(sprite, 1, testResref)
                if cleared == nil then
                    _ok("Variant cleared — GetSpellVariant returns nil")
                else
                    _nok("Expected nil after clear, got: " .. tostring(cleared))
                end

                -- ---- Test 10: GetSpellVariant on spell without var field ----
                P("")
                P("  [10] GetSpellVariant on spell without var field")
                -- After clearing, var field is nil — confirm clean read
                local noVar = BfBot.Persist.GetSpellVariant(sprite, 1, testResref)
                if noVar == nil then
                    _ok("No var field returns nil")
                else
                    _nok("Expected nil, got: " .. tostring(noVar))
                end

                -- ---- Test 11: var field survives config round-trip ----
                P("")
                P("  [11] var field survives config round-trip")
                BfBot.Persist.SetSpellVariant(sprite, 1, testResref, "SPWI319")
                -- Re-read config from UDAux
                local cfg2 = BfBot.Persist.GetConfig(sprite)
                local spellEntry = cfg2 and cfg2.presets
                    and cfg2.presets[1] and cfg2.presets[1].spells
                    and cfg2.presets[1].spells[testResref]
                if spellEntry and spellEntry.var == "SPWI319" then
                    _ok("var field persists in config: " .. spellEntry.var)
                else
                    _nok("var field lost in config round-trip, got: "
                        .. tostring(spellEntry and spellEntry.var))
                end

                -- Clean up: remove test variant
                BfBot.Persist.SetSpellVariant(sprite, 1, testResref, nil)
            else
                _warning("No spells in preset 1 — cannot test variant API")
            end
        else
            _warning("No config/preset 1 — cannot test variant API")
        end
    else
        _warning("No party member in slot 0 — skipping variant API tests")
    end

    -- ---- Test 12: _ConsumeSpellSlot function exists ----
    P("")
    P("  [12] _ConsumeSpellSlot function exists")

    if type(BfBot.Exec._ConsumeSpellSlot) == "function" then
        _ok("_ConsumeSpellSlot is a function")
    else
        _nok("_ConsumeSpellSlot missing or not a function")
    end

    -- ---- Test 13: Variant execution path exists in engine ----
    P("")
    P("  [13] Variant execution path exists in engine")

    if type(BfBot.Exec._ProcessCasterEntry) == "function" then
        _ok("_ProcessCasterEntry is a function")
    else
        _nok("_ProcessCasterEntry missing or not a function")
    end
    if type(BfBot.Exec._CheckEntry) == "function" then
        _ok("_CheckEntry is a function")
    else
        _nok("_CheckEntry missing or not a function")
    end

    -- ---- Test 14: OpenVariantsForSelected function exists ----
    P("")
    P("  [14] OpenVariantsForSelected function exists")

    if type(BfBot.UI.OpenVariantsForSelected) == "function" then
        _ok("OpenVariantsForSelected is a function")
    else
        _nok("OpenVariantsForSelected missing or not a function")
    end

    -- ---- Test 15: SelectVariant function exists ----
    P("")
    P("  [15] SelectVariant function exists")

    if type(BfBot.UI.SelectVariant) == "function" then
        _ok("SelectVariant is a function")
    else
        _nok("SelectVariant missing or not a function")
    end

    -- ---- Test 16: _VariantBtnText function exists and returns string ----
    P("")
    P("  [16] _VariantBtnText function exists and returns string")

    if type(BfBot.UI._VariantBtnText) == "function" then
        local ok, result = pcall(BfBot.UI._VariantBtnText)
        if ok and type(result) == "string" then
            _ok("_VariantBtnText returns string: '" .. result .. "'")
        elseif ok then
            _nok("_VariantBtnText returned " .. type(result) .. " (expected string)")
        else
            _nok("_VariantBtnText threw: " .. tostring(result))
        end
    else
        _nok("_VariantBtnText missing or not a function")
    end

    -- ---- Test 17: buffbot_selectedHasVariants global exists and is number ----
    P("")
    P("  [17] buffbot_selectedHasVariants global exists and is number")

    if type(buffbot_selectedHasVariants) == "number" then
        _ok("buffbot_selectedHasVariants = " .. buffbot_selectedHasVariants .. " (number)")
    else
        _nok("buffbot_selectedHasVariants is " .. type(buffbot_selectedHasVariants)
            .. " (expected number)")
    end

    -- ---- Test 18: buffbot_variantTable global is table ----
    P("")
    P("  [18] buffbot_variantTable global is table")

    if type(buffbot_variantTable) == "table" then
        _ok("buffbot_variantTable is table (len=" .. #buffbot_variantTable .. ")")
    else
        _nok("buffbot_variantTable is " .. type(buffbot_variantTable)
            .. " (expected table)")
    end

    -- ---- Test 19: buffbot_variantHeader global is string ----
    P("")
    P("  [19] buffbot_variantHeader global is string")

    if type(buffbot_variantHeader) == "string" then
        _ok("buffbot_variantHeader = '" .. buffbot_variantHeader .. "'")
    else
        _nok("buffbot_variantHeader is " .. type(buffbot_variantHeader)
            .. " (expected string)")
    end

    -- ---- Test 20: buffbot_variantSelected global is number ----
    P("")
    P("  [20] buffbot_variantSelected global is number")

    if type(buffbot_variantSelected) == "number" then
        _ok("buffbot_variantSelected = " .. buffbot_variantSelected)
    else
        _nok("buffbot_variantSelected is " .. type(buffbot_variantSelected)
            .. " (expected number)")
    end

    -- ---- Summary ----
    P("")
    return _summary("Subwindow Detection")
    end)
end

-- ============================================================
-- BfBot.Test.DurationRecursion
-- Issue #33: hierarchical spells (op=146 -> sub-spell) reporting
-- Inst/Perm when the real timed effects live in the sub-spell.
-- ============================================================

function BfBot.Test.DurationRecursion()
    P("=== DurationRecursion: op=146 sub-spell duration (issue #33) ===")
    _reset()

    local function testSpell(resref, minDur, label)
        local ok, hdr = pcall(EEex_Resource_Demand, resref, "SPL")
        if not ok or not hdr then
            _warning(label .. " (" .. resref .. "): SPL not loadable - skipping")
            return
        end
        local ability = hdr:getAbility(0)
        if not ability then
            _warning(label .. " (" .. resref .. "): no ability 0 - skipping")
            return
        end
        local dur = BfBot.Class.GetDuration(hdr, ability)
        _check(type(dur) == "number" and dur >= minDur,
            string.format("%s (%s): duration=%s (want >=%d)",
                label, resref, tostring(dur), minDur))
    end

    -- Test the installed parent/child relationship, not an old mod layout's
    -- resrefs or durations. A mod may replace the children and their lifetimes.
    -- Each positive child duration must survive composition into the parent,
    -- and the parent's leaf metadata must include the actual linked resource.
    local function testLinkedSpell(resref, label)
        local ok, hdr = pcall(EEex_Resource_Demand, resref, "SPL")
        local ability = ok and hdr and hdr:getAbility(0) or nil
        if not ability then
            _warning(label .. " (" .. resref .. "): SPL/ability not loadable")
            return
        end
        local dur, durationType, leafs = BfBot.Class.GetDuration(hdr, ability)
        _check(type(dur) == "number" and type(leafs) == "table",
            label .. ": installed duration and leaf metadata are available")
        local function covers(childDur, childType)
            if type(dur) ~= "number" or type(childDur) ~= "number" then
                return false
            end
            if childDur > 0 then return dur >= childDur end
            if childType == "permanent" then
                return dur > 0 or durationType == "permanent"
            end
            return childDur == 0
        end
        -- Depth 2 suppresses child traversal, isolating any parent-owned
        -- effects. This also checks a mod that replaced the wrapper entirely.
        local directDur, directType = BfBot.Class.GetDuration(hdr, ability, 2)
        _check(covers(directDur, directType),
            label .. ": parent-owned duration is preserved")
        BfBot.Class._IterateFeatureBlocks(hdr, ability, function(fb)
            if fb[BfBot._fields.fb_opcode] ~= 146 then return end
            local value = fb[BfBot._fields.fb_res]
            local refOk, child = pcall(function()
                return type(value) == "string" and value or value:get()
            end)
            local childOk, childHdr = false, nil
            if refOk and type(child) == "string" and child ~= "" then
                childOk, childHdr = pcall(EEex_Resource_Demand, child, "SPL")
            end
            _check(childOk and childHdr ~= nil,
                label .. ": actual child " .. tostring(child) .. " loads")
            if not childOk or not childHdr then return end
            local fixedLevel = fb[BfBot._fields.fb_param1]
            if not fixedLevel or fixedLevel <= 0 then fixedLevel = nil end
            local childAbility = fixedLevel and childHdr:getAbilityForLevel(fixedLevel)
                or childHdr:getAbility(0)
            _check(childAbility ~= nil,
                label .. ": actual child " .. child .. " has an ability")
            if not childAbility then return end
            local childDur, childType = BfBot.Class.GetDuration(
                childHdr, childAbility, 1, nil, nil, fixedLevel)
            local found = false
            for _, leaf in ipairs(type(leafs) == "table" and leafs or {}) do
                if leaf:upper() == child:upper() then found = true; break end
            end
            _check(covers(childDur, childType) and found,
                string.format("%s: parent %ss includes actual child %s (%ss)",
                    label, tostring(dur), child, tostring(childDur)))
        end)
    end

    -- Main fix: hierarchical spells that deliver effects via op=146 sub-spells.
    -- Parent SPLs contain only op=146 "Cast Spell" references; real timed
    -- effects live in the sub-spells. Classifier must recurse.
    -- Prayer is found by its SPELL.IDS symbol (IWD:EE: SPPR316, while its
    -- SPPR327 is Storm Shell); a SPELL.IDS without the symbol keeps the
    -- reference layout's SPPR327.
    local prayer = _spellResrefForSymbol("CLERIC_PRAYER") or "SPPR327"
    testSpell(prayer, 30, "Prayer (op=146 -> #PRAYERG 30s)")
    testLinkedSpell("OHTMPS2", "Chaos of Battle")

    -- Regression: Chant's parent SPL has a direct op=176 sibling at 60s.
    -- Must still report >= 60 after the fix (parent-own timed opcodes keep working).
    testSpell("SPPR203", 60, "Chant (parent op=176 regression)")

    -- Regression: Aid is non-hierarchical, direct timed opcodes only.
    -- Ability 0 reads the SPL's stored Duration field directly (12 in vanilla
    -- BG2EE — the per-effect base; engine scales by caster level at cast time
    -- but GetDuration does not). Threshold guards against the recursion fix
    -- silently zeroing out non-hierarchical durations.
    testSpell("SPPR201", 12, "Aid (non-hierarchical regression)")

    -- Leaf collection (items-and-potions Task 7): GetDuration's third
    -- return value lists the op=146 sub-spell resrefs met during recursion.
    local function loadSpell(resref, label)
        local ok, hdr = pcall(EEex_Resource_Demand, resref, "SPL")
        if not ok or not hdr then
            _warning(label .. " (" .. resref .. "): SPL not loadable - skipping")
            return nil
        end
        local ability = hdr:getAbility(0)
        if not ability then
            _warning(label .. " (" .. resref .. "): no ability 0 - skipping")
            return nil
        end
        return hdr, ability
    end

    -- Wrapper spell: Prayer delivers via op=146 -> #PRAYERG/#PRAYERB.
    -- Leafs must be a non-empty table and must not contain the parent.
    do
        local hdr, ability = loadSpell(prayer, "Prayer leafs")
        if hdr then
            local _, _, leafs = BfBot.Class.GetDuration(hdr, ability)
            if type(leafs) ~= "table" then
                _nok("Prayer (" .. prayer .. "): third return is " .. type(leafs)
                    .. " (want table)")
            else
                _check(#leafs >= 1, string.format(
                    "Prayer (%s): %d leaf resref(s) collected [%s] (want >=1)",
                    prayer, #leafs, table.concat(leafs, ",")))
                local hasParent = false
                for _, r in ipairs(leafs) do
                    if r:upper() == prayer:upper() then
                        hasParent = true
                        break
                    end
                end
                _check(not hasParent,
                    "Prayer (" .. prayer .. "): leafs exclude the parent resref")
            end
        end
    end

    -- Direct-effect spell: Aid has no op=146 chain, so leafs must be EMPTY.
    -- (The `or {resref}` self-fallback is the CALLER's job, not GetDuration's.)
    do
        local hdr, ability = loadSpell("SPPR201", "Aid leafs")
        if hdr then
            local _, _, leafs = BfBot.Class.GetDuration(hdr, ability)
            _check(type(leafs) == "table" and #leafs == 0, string.format(
                "Aid (SPPR201): empty leafs for direct-effect spell (got %s len=%s)",
                type(leafs),
                type(leafs) == "table" and tostring(#leafs) or "n/a"))
        end
    end

    -- Classify smoke: result carries leafResrefs as a table (may be empty
    -- for direct spells; non-empty for Prayer). Clear the cache entry first
    -- so a stale pre-upgrade cached result (hot-reload of BfBotCls only —
    -- the cache lives in BfBotCor) cannot mask the new field.
    do
        local hdr, ability = loadSpell(prayer, "Classify leafResrefs")
        if hdr then
            BfBot._cache.class[prayer] = nil
            local cls = BfBot.Class.Classify(prayer, hdr, ability)
            if type(cls.leafResrefs) == "table" then
                _ok("Classify(" .. prayer .. ").leafResrefs is a table (len="
                    .. #cls.leafResrefs .. ")")
            else
                _nok("Classify(" .. prayer .. ").leafResrefs is "
                    .. type(cls.leafResrefs) .. " (want table)")
            end
        end
    end

    return _summary("DurationRecursion")
end

-- ============================================================
-- Leftover F12 innates (BuffBot no longer grants them; old saves can)
-- ============================================================

function BfBot.Test.LegacyInnateCleanup()
    _reset()
    P("== LegacyInnateCleanup ==")

    local sprite, slotIdx
    for s = 0, 5 do
        local sp = EEex_Sprite_GetInPortrait(s)
        if sp then sprite, slotIdx = sp, s; break end
    end
    if not sprite then
        _warning("No party slot found — skipping (need at least one party member)")
        return _summary("LegacyInnateCleanup")
    end
    local name = BfBot._GetName(sprite)

    local function _knownCount(resref)
        local n = 0
        for _, _, known in EEex_Sprite_GetKnownInnateSpellsIterator(sprite) do
            if type(known) == "string" and known:upper() == resref then n = n + 1 end
        end
        return n
    end

    local counts = BfBot.Innate._LegacyCopies(sprite)
    _check(type(counts) == "table", "known-innate walk works on " .. name)
    if type(counts) ~= "table" then return _summary("LegacyInnateCleanup") end

    -- A leftover innate as earlier versions granted it. INSTANT.IDS does not
    -- list AddSpecialAbility, yet the instant call grants it synchronously on
    -- 2.7.3.0; the phase skips where it does not. It never adds a second copy
    -- (v1.3.9's stacks came from opcode 171), so duplicate counts are covered
    -- by the offline tests.
    local legacyResref = string.format("BFBT%d1", slotIdx)
    local function _grant()
        EEex_Action_ExecuteResponseStringOnAIBaseInstantly(
            'AddSpecialAbility("' .. legacyResref .. '")', sprite)
    end
    -- A copy from an earlier version that the safety tick has not removed
    -- yet: a grant would add nothing, and the tick takes the copy shortly.
    if _knownCount(legacyResref) > 0 then
        _warning(name .. " still knows " .. legacyResref
            .. " from an earlier version — skipping until the safety tick removes it")
        return _summary("LegacyInnateCleanup")
    end
    _grant()
    local granted = _knownCount(legacyResref)
    if granted == 0 then
        _warning("instant AddSpecialAbility didn't take effect — skipping")
        return _summary("LegacyInnateCleanup")
    end

    -- From here the sprite carries the test's grant. The cases run in a
    -- pcall so the removal after them runs whether they pass, fail or raise.
    local casesOk, casesErr = pcall(function()

    P(string.format("  the grant left %d known cop%s of %s",
        granted, granted == 1 and "y" or "ies", legacyResref))
    local _, total = BfBot.Innate._LegacyCopies(sprite)
    _check(type(total) == "number" and total >= granted,
        "every known copy of " .. legacyResref .. " is counted")

    -- The safety tick's pass on the live party. It handles every member not
    -- handled yet in this game, so the record is cleared first and left as the
    -- pass sets it. Opcode 172 resolves inside EEex_GameObject_ApplyEffect, so
    -- the removal shows on the next line.
    BfBot.Innate._cleaned = {}
    local ok, err = pcall(BfBot.Innate._RemoveLegacy)
    _check(ok, "_RemoveLegacy runs on the live party"
        .. (ok and "" or (": " .. tostring(err))))
    _check(_knownCount(legacyResref) == 0,
        "every copy of " .. legacyResref .. " removed end-to-end")
    for s = 0, 5 do
        local member = EEex_Sprite_GetInPortrait(s)
        if member then
            local _, left = BfBot.Innate._LegacyCopies(member)
            _check(left == 0, "no leftover F12 innate on "
                .. BfBot._GetName(member) .. " (" .. tostring(left) .. " left)")
        end
    end
    _check(BfBot.Innate._cleaned[sprite.m_id] == true,
        name .. " is recorded as handled in this game")

    -- Handled once per game: a later grant stays until the next load.
    _grant()
    BfBot.Innate._RemoveLegacy()
    _check(_knownCount(legacyResref) >= 1,
        "a handled member is not walked again in this game")

    -- Remove the test's own grant.
    local removed, left = BfBot.Innate._RemoveFrom(sprite)
    _check(type(removed) == "number" and removed >= 1 and left == 0,
        string.format("_RemoveFrom removed the test's grant (%s removed, %s left)",
            tostring(removed), tostring(left)))
    _check(_knownCount(legacyResref) == 0, legacyResref .. " is gone again")
    end)

    -- The test's grant must not outlive the phase. When a case raised before
    -- removing it, it is removed here instead.
    if _knownCount(legacyResref) > 0 then
        local removeOk, removeErr = pcall(BfBot.Innate._RemoveFrom, sprite)
        _check(removeOk and _knownCount(legacyResref) == 0,
            "cleanup: the test's " .. legacyResref .. " removed after an interrupted case"
            .. (removeOk and "" or (" (" .. tostring(removeErr) .. ")")))
    end
    if not casesOk then
        _nok("LegacyInnateCleanup cases raised: " .. tostring(casesErr))
    end

    -- A click on a leftover innate before its removal runs must do nothing.
    _check(pcall(BFBOTGO, { m_effectAmount = slotIdx, m_dWFlags = 1 }),
        "BFBOTGO ignores a leftover innate click")
    _check(pcall(BFBOTGO, nil), "BFBOTGO survives a missing effect")

    return _summary("LegacyInnateCleanup")
end

-- ============================================================
-- Movable Panel tests
-- ============================================================

function BfBot.Test.MovablePanel()
    return _GuardPhase("MovablePanel", function()
    _reset()
    P("== MovablePanel ==")

    -- Test 1: Default layout (no stored values)
    BfBot.UI._panelX = nil
    BfBot.UI._panelY = nil
    BfBot.UI._panelW = nil
    BfBot.UI._panelH = nil
    local sw, sh = Infinity_GetScreenSize()
    local defW = math.floor(sw * 0.8)
    local defH = math.floor(sh * 0.8)
    local defX = math.floor((sw - defW) / 2)
    local defY = math.floor((sh - defH) / 2)
    BfBot.UI._Layout()
    local bx, by, bw, bh = Infinity_GetArea("bbBg")
    _check(bx == defX, "default X = centered (" .. tostring(bx) .. " == " .. tostring(defX) .. ")")
    _check(by == defY, "default Y = centered (" .. tostring(by) .. " == " .. tostring(defY) .. ")")
    _check(bw == defW, "default W = 80% screen (" .. tostring(bw) .. " == " .. tostring(defW) .. ")")
    _check(bh == defH, "default H = 80% screen (" .. tostring(bh) .. " == " .. tostring(defH) .. ")")

    -- Test 2: Stored position used
    BfBot.UI._panelX = 100
    BfBot.UI._panelY = 50
    BfBot.UI._panelW = 800
    BfBot.UI._panelH = 600
    BfBot.UI._Layout()
    bx, by, bw, bh = Infinity_GetArea("bbBg")
    _check(bx == 100, "stored X applied (" .. tostring(bx) .. ")")
    _check(by == 50,  "stored Y applied (" .. tostring(by) .. ")")
    _check(bw == 800, "stored W applied (" .. tostring(bw) .. ")")
    _check(bh == 600, "stored H applied (" .. tostring(bh) .. ")")

    -- Test 3: Drag handle positioned on title bar
    local hx, hy, hw, hh = Infinity_GetArea("bbDragHandle")
    _check(hx == 100, "drag handle X = panel X (" .. tostring(hx) .. ")")
    _check(hy == 50,  "drag handle Y = panel Y (" .. tostring(hy) .. ")")
    _check(hw == 800, "drag handle W = panel W (" .. tostring(hw) .. ")")

    -- Test 4: Resize handle at bottom-right.
    -- BfBotUI.lua:534 positions the handle at (px + pw - 80, py + ph - 48, 80, 48)
    -- to give a generous grab target. .menu reserves a 80x48 box.
    local rx, ry, rw, rh = Infinity_GetArea("bbResizeHandle")
    _check(rx == 100 + 800 - 80, "resize handle X = bottom-right (" .. tostring(rx) .. ")")
    _check(ry == 50 + 600 - 48,  "resize handle Y = bottom-right (" .. tostring(ry) .. ")")
    _check(rw == 80, "resize handle W = 80 (" .. tostring(rw) .. ")")
    _check(rh == 48, "resize handle H = 48 (" .. tostring(rh) .. ")")

    -- Test 5: Reset clears stored values
    BfBot.UI._ResetLayout()
    _check(BfBot.UI._panelX == nil, "reset clears X")
    _check(BfBot.UI._panelY == nil, "reset clears Y")
    _check(BfBot.UI._panelW == nil, "reset clears W")
    _check(BfBot.UI._panelH == nil, "reset clears H")
    bx, by, bw, bh = Infinity_GetArea("bbBg")
    _check(bx == defX, "reset restores default X (" .. tostring(bx) .. ")")
    _check(bw == defW, "reset restores default W (" .. tostring(bw) .. ")")

    -- Test 6: _OnResize enforces minimum width
    BfBot.UI._panelX = 100
    BfBot.UI._panelY = 50
    BfBot.UI._panelW = 600
    BfBot.UI._panelH = 400
    motionX = -200  -- shrink by 200px -> 400 < MIN_W(550)
    motionY = 0
    BfBot.UI._OnResize()
    _check(BfBot.UI._panelW >= BfBot.UI._MIN_W,
        "resize enforces min W (" .. tostring(BfBot.UI._panelW) .. " >= " .. tostring(BfBot.UI._MIN_W) .. ")")

    -- Test 7: _OnResize enforces minimum height
    BfBot.UI._panelW = 600
    BfBot.UI._panelH = 400
    motionX = 0
    motionY = -200  -- shrink by 200px -> 200 < MIN_H(350)
    BfBot.UI._OnResize()
    _check(BfBot.UI._panelH >= BfBot.UI._MIN_H,
        "resize enforces min H (" .. tostring(BfBot.UI._panelH) .. " >= " .. tostring(BfBot.UI._MIN_H) .. ")")

    -- Test 8: _OnDrag clamps to screen
    BfBot.UI._panelW = 800
    BfBot.UI._panelH = 600
    BfBot.UI._panelX = sw - 100  -- near right edge
    BfBot.UI._panelY = 50
    motionX = 200  -- try to push off screen
    motionY = 0
    BfBot.UI._OnDrag()
    _check(BfBot.UI._panelX + 800 <= sw,
        "drag clamps X to screen (" .. tostring(BfBot.UI._panelX) .. " + 800 <= " .. tostring(sw) .. ")")

    -- Test 9: _OnDrag clamps Y to >= 0
    BfBot.UI._panelX = 100
    BfBot.UI._panelY = 10
    motionX = 0
    motionY = -50  -- try to push above screen
    BfBot.UI._OnDrag()
    _check(BfBot.UI._panelY >= 0,
        "drag clamps Y >= 0 (" .. tostring(BfBot.UI._panelY) .. ")")

    -- Clean up: _GuardPhase then puts the player's own layout back, in
    -- memory and in baldur.ini.
    motionX = nil
    motionY = nil
    BfBot.UI._ResetLayout()

    return _summary("MovablePanel")
    end)
end

-- ============================================================
-- BfBot.Test.Theming — Theme module unit tests (issue #32)
-- ============================================================
function BfBot.Test.Theming()
    return _GuardPhase("Theming", function()
    P("==== Test: Theming ====")
    local pass = 0
    local fail = 0

    local function check(label, cond)
        if cond then pass = pass + 1; P("  PASS: " .. label)
        else fail = fail + 1; P("  FAIL: " .. label) end
    end

    -- _T hands the engine a packed number, not the palette's own string
    check("_T('title') returns a packed number", type(BfBot.UI._T("title")) == "number")

    -- The packing checks assert the warm parchment's own title, {50, 30, 10},
    -- so they have to run on the palette that carries it -- not on whatever
    -- theme the player (or a lab run) last chose. That is bg1_light since
    -- #102: the colour bodies kept their art and the names moved to the game
    -- each one looks like, so the warm title travelled from bg2_light to
    -- bg1_light. _active is swapped directly and put back: Theme.Apply would
    -- write the player's theme to the INI as a side effect of a test.
    do
        local wasActive = BfBot.Theme._active
        BfBot.Theme._active = BfBot.Theme._palettes.bg1_light
        -- packed as alpha<<24 | blue<<16 | green<<8 | red
        check("_T('title') packs blue and red the engine's way round",
            BfBot.UI._T("title") == (10 * 0x10000) + (30 * 0x100) + 50)
        -- The raw accessor still exposes the authored string
        check("_TRaw('title') returns the palette string",
            BfBot.UI._TRaw("title") == "{50, 30, 10}")
        BfBot.Theme._active = wasActive
    end

    -- Unknown key returns magenta sentinel
    check("_T(unknown) returns packed magenta",
        BfBot.UI._T("nonexistent") == 0xFF00FF)

    -- Every palette carries exactly the keys the default one does. Read off
    -- bg2_light rather than listed here: a hand-kept list goes stale in both
    -- directions -- it kept demanding `reset` long after that key was dropped,
    -- and never learned about the ones the chrome work added.
    local reference = BfBot.Theme._palettes.bg2_light
    for paletteName, palette in pairs(BfBot.Theme._palettes) do
        for key in pairs(reference) do
            check(paletteName .. " has " .. key, palette[key] ~= nil)
        end
        local extra = nil
        for key in pairs(palette) do
            if reference[key] == nil then extra = key end
        end
        check(paletteName .. " has no key bg2_light lacks", extra == nil)
    end

    -- Font size setter/getter round-trip with clamping. _GuardPhase puts
    -- the player's own size back afterwards.
    BfBot.Theme._SetFontSize(1)
    check("SetFontSize(1) stores small", BfBot.Theme._GetFontSize() == 1)
    BfBot.Theme._SetFontSize(3)
    check("SetFontSize(3) stores large", BfBot.Theme._GetFontSize() == 3)
    BfBot.Theme._SetFontSize(99)
    check("SetFontSize(99) clamps to the largest",
        BfBot.Theme._GetFontSize() == BfBot.Theme.MAX_FONT_SIZE)
    BfBot.Theme._SetFontSize(0)
    check("SetFontSize(0) clamps to 1", BfBot.Theme._GetFontSize() == 1)
    -- The two steps added later keep their own multipliers, and 1-3 keep the
    -- meanings every existing install already stores.
    for size, mult in pairs({ [1] = 0.85, [2] = 1.0, [3] = 1.20,
                              [4] = 0.70, [5] = 1.40 }) do
        BfBot.Theme._SetFontSize(size)
        check("size " .. size .. " scales by " .. mult,
            BfBot.Theme._GetFontSize() == size
                and BfBot.Theme._SIZE_MULT[size] == mult)
    end
    BfBot.Theme._SetFontSize(2)  -- restore default

    -- bb_* style point size reflects font size setting
    if styles and styles.bb_normal then
        check("bb_normal.point = 12 at default size", styles.bb_normal.point == 12)
        BfBot.Theme._SetFontSize(3)
        check("bb_normal.point = 14 at large", styles.bb_normal.point == math.floor(12 * 1.20))
        BfBot.Theme._SetFontSize(1)
        check("bb_normal.point = 10 at small", styles.bb_normal.point == math.floor(12 * 0.85))
        BfBot.Theme._SetFontSize(2)  -- restore default
    end

    -- Live items rescale by font, which differs per game (IWD:EE: POSTANTI,
    -- SHERWOOD). Each bb_* style's font must map to its base point unless
    -- two styles share that font at different sizes.
    if styles then
        local _, ambiguous = BfBot.Theme._DeriveFontBasePoints()
        local shared = {}
        for _, font in ipairs(ambiguous) do shared[font] = true end
        for bbName, basePt in pairs(BfBot.Theme._BASE_POINTS) do
            local style = styles[bbName]
            if type(style) == "table" and type(style.font) == "string" then
                local font = style.font:upper()
                check(bbName .. " font " .. font .. " rescales from " .. basePt
                        .. (shared[font] and " (shared: keeps load size)" or ""),
                    shared[font] or BfBot.Theme._FONT_TO_BASE_POINT[font] == basePt)
            end
        end
    end

    -- Plain panel buttons draw the running game's own button BAM.
    if type(EEex_Resource_Fetch) == "function" then
        local resref = BfBot.Theme.ButtonBam()
        local ok, found = pcall(EEex_Resource_Fetch, resref, "BAM")
        check("engine button BAM " .. resref .. " exists", ok and found ~= nil)
    end

    P(string.format("  %d pass / %d fail", pass, fail))
    return fail == 0
    end)
end

-- ============================================================
-- BfBot.Test.StaleState — Save-reload mid-cast recovery (issue #38)
-- ============================================================
function BfBot.Test.StaleState()
    -- Stop() and _SafetyTick recover item swaps: they tag each party
    -- member's unfinished swap journal, which the save stores.
    return _GuardPhase("Stale State", function()
    _reset()
    P("")
    P("========================================")
    P("  Stale State Recovery Tests (issue #38)")
    P("========================================")
    P("")

    -- Precondition: don't run if exec is currently active
    if BfBot.Exec.GetState() == "running" then
        _warning("Skipping: exec currently running")
        return _summary("Stale State")
    end

    -- Save state to restore on exit
    local savedState        = BfBot.Exec._state
    local savedCasters      = BfBot.Exec._casters
    local savedActive       = BfBot.Exec._activeCasters
    local savedLastTick     = BfBot.Exec._lastSafetyTick

    local function _restore()
        BfBot.Exec._state           = savedState
        BfBot.Exec._casters         = savedCasters
        BfBot.Exec._activeCasters   = savedActive
        BfBot.Exec._lastSafetyTick  = savedLastTick
    end

    -- A non-userdata sentinel for the "freed pointer" simulation. Caster
    -- records no longer carry a sprite field at all (exec resolves fresh
    -- from caster.ref every step); planting the sentinel as a stray field
    -- guards against any regression that reintroduces a caster.sprite read.
    -- The "stale-test" name is what _IsStateStale compares against the live
    -- portrait sprite's name — guaranteed not to match a real character.
    local STALE = "STALE_TEST_SENTINEL"

    local function _poison(cheatApplied)
        BfBot.Exec._state = "running"
        BfBot.Exec._casters = {
            ["p0"] = {
                ref = { kind = "party", slot = 0 },
                sprite = STALE,  -- stray field: nothing may ever read it
                cheatApplied = cheatApplied and true or false,
                queue = {},
                index = 0,
                done = false,
                name = "stale-test",
                cheatBoundary = 0,
            },
        }
        BfBot.Exec._activeCasters = 1
    end

    -- Re-open the log between subtests because Stop()/_Complete()'s stale
    -- branch closes the log handle (correct production behavior — caller
    -- of Stop owned the log via Start). The test runner needs the log open
    -- to capture _summary() output after those subtests run.
    local function _reopenLog()
        if BfBot._OpenLogAppend then BfBot._OpenLogAppend(BfBot._logFile) end
    end

    -- ---- Test 1: _HardReset exists and clears state ----
    P("  [1] _HardReset clears state without dereferencing cached sprites")
    if type(BfBot.Exec._HardReset) ~= "function" then
        _nok("_HardReset is not a function")
        _restore()
        return _summary("Stale State")
    end

    _poison(true)
    local hrOk, hrErr = pcall(BfBot.Exec._HardReset)
    if hrOk
        and BfBot.Exec._state == "idle"
        and next(BfBot.Exec._casters) == nil
        and BfBot.Exec._activeCasters == 0
    then
        _ok("_HardReset cleared state to idle and emptied _casters")
    else
        _nok(string.format("_HardReset incomplete: ok=%s err=%s state=%s casters_empty=%s active=%s",
            tostring(hrOk), tostring(hrErr), tostring(BfBot.Exec._state),
            tostring(next(BfBot.Exec._casters) == nil), tostring(BfBot.Exec._activeCasters)))
    end

    -- ---- Test 2: _IsStateStale ----
    P("")
    P("  [2] _IsStateStale detection")
    if type(BfBot.Exec._IsStateStale) ~= "function" then
        _nok("_IsStateStale is not a function")
        _restore()
        return _summary("Stale State")
    end

    -- 2a: idle state is never stale (regardless of _casters)
    BfBot.Exec._state = "idle"
    BfBot.Exec._casters = {}
    _check(BfBot.Exec._IsStateStale() == false, "idle state is not stale")

    -- 2b: running with cached name matching current portrait name → not stale
    local sprite = EEex_Sprite_GetInPortrait(0)
    if sprite then
        local realName = BfBot._GetName(sprite)
        BfBot.Exec._state = "running"
        BfBot.Exec._casters = { ["p0"] = {
            ref = { kind = "party", slot = 0 }, name = realName, cheatApplied = false } }
        BfBot.Exec._activeCasters = 1
        _check(BfBot.Exec._IsStateStale() == false,
            "running with cached name matching portrait[0] is not stale")
    else
        _warning("No sprite in portrait 0; skipping fresh-name match case")
    end

    -- 2c: running with cached name that does not match portrait → stale
    _poison(false)
    _check(BfBot.Exec._IsStateStale() == true,
        "running with cached name 'stale-test' does not match portrait → stale")

    -- ---- Test 3: Stop() with stale state hard-resets without engine call ----
    P("")
    P("  [3] Stop() recovers from stale state")
    _poison(true)  -- cheatApplied=true would trigger BFBTCR cleanup loop in buggy code
    local stopOk, stopErr = pcall(BfBot.Exec.Stop)
    _reopenLog()  -- Stop's stale branch closed the log
    if stopOk
        and BfBot.Exec._state == "idle"
        and next(BfBot.Exec._casters) == nil
    then
        _ok("Stop() with stale state hard-reset to idle (no engine call attempted)")
    else
        _nok(string.format("Stop() with stale state: ok=%s err=%s state=%s casters_empty=%s",
            tostring(stopOk), tostring(stopErr), tostring(BfBot.Exec._state),
            tostring(next(BfBot.Exec._casters) == nil)))
    end

    -- ---- Test 4: _Complete() with stale state hard-resets ----
    P("")
    P("  [4] _Complete() recovers from stale state")
    _poison(true)
    BfBot.Exec._activeCasters = 0  -- _Complete is only called when all casters finished
    local cmpOk, cmpErr = pcall(BfBot.Exec._Complete)
    _reopenLog()  -- _Complete's stale branch closed the log
    if cmpOk
        and BfBot.Exec._state == "idle"
        and next(BfBot.Exec._casters) == nil
    then
        _ok("_Complete() with stale state hard-reset to idle")
    else
        _nok(string.format("_Complete() with stale state: ok=%s err=%s state=%s casters_empty=%s",
            tostring(cmpOk), tostring(cmpErr), tostring(BfBot.Exec._state),
            tostring(next(BfBot.Exec._casters) == nil)))
    end

    -- ---- Test 5: _SafetyTick proactively resets stale state ----
    P("")
    P("  [5] _SafetyTick proactively resets stale state")
    _poison(false)
    BfBot.Exec._lastSafetyTick = 0  -- force tick to run past rate limit
    local stOk, stErr = pcall(BfBot.Exec._SafetyTick)
    if stOk
        and BfBot.Exec._state == "idle"
        and next(BfBot.Exec._casters) == nil
    then
        _ok("_SafetyTick reset stale running state to idle")
    else
        _nok(string.format("_SafetyTick stale reset: ok=%s err=%s state=%s casters_empty=%s",
            tostring(stOk), tostring(stErr), tostring(BfBot.Exec._state),
            tostring(next(BfBot.Exec._casters) == nil)))
    end

    -- ---- Test 6: Stop() with name-match (same-save reload) resolves the
    --      sprite fresh from the ref instead of any cached pointer.
    -- This is the critical safety property: even when _IsStateStale misses
    -- the case (party composition unchanged), Stop must never pass cached
    -- sprite userdata to engine functions. Records carry no sprite field;
    -- we plant a stray sentinel one and set caster.name to match the
    -- current portrait; _IsStateStale returns false, the cleanup loop runs,
    -- and it must resolve via _ResolveCaster(ref) without crashing.
    P("")
    P("  [6] Stop() with same-party reload resolves sprite fresh from ref")
    if sprite then  -- captured in Test 2b
        local realName = BfBot._GetName(sprite)
        BfBot.Exec._state = "running"
        BfBot.Exec._casters = {
            ["p0"] = {
                ref = { kind = "party", slot = 0 },
                sprite = STALE,         -- stray field simulating a freed pointer
                name = realName,        -- matches portrait → not detected as stale
                cheatApplied = true,    -- forces cleanup loop to engage
                queue = {}, index = 0, done = false, cheatBoundary = 0,
            },
        }
        BfBot.Exec._activeCasters = 1
        local rrOk, rrErr = pcall(BfBot.Exec.Stop)
        _reopenLog()  -- Stop's normal exit closed the log
        local entry = BfBot.Exec._casters["p0"]
        if rrOk
            and BfBot.Exec._state == "stopped"
            and entry and entry.cheatApplied == false
        then
            _ok("Stop() did not deref STALE sentinel; cleanup ran on fresh portrait sprite")
        else
            _nok(string.format("Stop() with cached sentinel + name match: ok=%s err=%s state=%s cheatApplied=%s",
                tostring(rrOk), tostring(rrErr), tostring(BfBot.Exec._state),
                tostring(entry and entry.cheatApplied)))
        end
    else
        _warning("No sprite in portrait 0; skipping re-resolve safety case")
    end

    -- ---- Cleanup ----
    _restore()

    P("")
    return _summary("Stale State")
    end)
end

-- ============================================================
-- BfBot.Test.Items — Items + potions support (Task 16)
-- ============================================================
function BfBot.Test.Items()
    _reset()
    P("=== Items + potions support ===")

    -- ---- [1] Inventory slot layout constants ----
    -- Live equipment indices: equipment 0-14, quickitem 15-17, backpack
    -- 18-33, weapons 35-38. Fist 10 and magical weapon 34 are not sources.
    P("  [1] Inventory slot layout constants")
    local slotChecks = {
        { "_SLOT_EQUIP_MAX",  14 },
        { "_SLOT_QUICK_MIN",  15 },
        { "_SLOT_QUICK_MAX",  17 },
        { "_SLOT_PACK_MIN",   18 },
        { "_SLOT_PACK_MAX",   33 },
        { "_SLOT_WEAPON_MIN", 35 },
        { "_SLOT_WEAPON_MAX", 38 },
    }
    for _, sc in ipairs(slotChecks) do
        _check(BfBot.Scan[sc[1]] == sc[2],
            "Scan." .. sc[1] .. " == " .. sc[2]
            .. " (got " .. tostring(BfBot.Scan[sc[1]]) .. ")")
    end

    -- ---- [2] _GetItemAbility manual stride ----
    -- Item_Header_st:getAbility(i) is BUGGED in EEex (stride uses header
    -- sizeof, garbage for i >= 1); _GetItemAbility walks pointers manually.
    -- Multi-ability staves: BG2:EE's STAF11 and IWD:EE's STAFHMG (Staff of
    -- the Hanged Man). The first one present with >= 2 abilities is used.
    P("")
    P("  [2] _GetItemAbility on a multi-ability ITM")
    local itmRef, itmHdr, nAbil = nil, nil, 0
    for _, candidate in ipairs({ "STAF11", "STAFHMG" }) do
        local ok, hdr = pcall(EEex_Resource_Demand, candidate, "ITM")
        if ok and hdr and (hdr.abilityCount or 0) >= 2 then
            itmRef, itmHdr, nAbil = candidate, hdr, hdr.abilityCount
            break
        end
    end
    if not itmHdr then
        _warning("No multi-ability staff (STAF11, STAFHMG) on this install - skipping")
    else
        local aOk, a0 = pcall(BfBot.Scan._GetItemAbility, itmHdr, 0)
        local bOk, aN = pcall(BfBot.Scan._GetItemAbility, itmHdr, nAbil - 1)
        _check(aOk and a0 ~= nil and bOk and aN ~= nil, string.format(
            "_GetItemAbility returns %s abilities 0 and %d (of %d)",
            itmRef, nAbil - 1, nAbil))
        if aOk and a0 and bOk and aN then
            local stride = EEex_UDToPtr(aN) - EEex_UDToPtr(a0)
            _check(stride == Item_ability_st.sizeof * (nAbil - 1),
                "ability stride uses Item_ability_st.sizeof"
                .. " (EEex getAbility bug workaround)")
        end
    end

    -- ---- [3] Persistence: item kind ----
    P("")
    P("  [3] Persistence handles kind=\"itm\"")
    -- Validator round-trip: a valid v10 item entry passes through unchanged.
    -- (Repair of invalid kinds is covered in Persist [11].)
    local cfg = {
        v = 10, ap = 1,
        presets = { [1] = { name = "T", cat = "custom", qc = 0, spells = {
            ["POTN15"] = { kind = "itm", on = 1, tgt = "s", pri = 1, lock = 0 },
        } } },
        opts = { skip = 1 }, ovr = {},
    }
    local validated = BfBot.Persist._ValidateConfig(cfg)
    local vEntry = validated and validated.presets and validated.presets[1]
                   and validated.presets[1].spells
                   and validated.presets[1].spells["POTN15"]
    _check(vEntry ~= nil and vEntry.kind == "itm",
        "_ValidateConfig preserves kind=\"itm\" (v10 round-trip)")

    -- One focused defaults assertion for phase self-containment;
    -- full _MakeDefaultEntry coverage lives in Persist [12].
    local defEntry = BfBot.Persist._MakeDefaultEntry(nil, nil, "itm")
    _check(defEntry.kind == "itm" and defEntry.tgt == "s",
        "_MakeDefaultEntry(nil, nil, \"itm\") -> kind=\"itm\", tgt=\"s\"")

    -- Everything below needs a live party sprite.
    local sprite = EEex_Sprite_GetInPortrait(0)
    if not sprite then
        _warning("no party member in slot 0 - skipping catalog/queue checks")
        return _summary("Items")
    end

    -- ---- [4] _BuildItemCatalog entry invariants ----
    -- Runs against whatever the leader carries: every admitted entry must
    -- honor the catalog contract. An empty inventory passes vacuously.
    P("")
    P("  [4] _BuildItemCatalog entry invariants (leader)")
    local catOk, itemCat = pcall(BfBot.Scan._BuildItemCatalog, sprite)
    if not (catOk and type(itemCat) == "table") then
        _nok("_BuildItemCatalog failed: " .. tostring(itemCat))
    else
        _ok("_BuildItemCatalog returned a table")
        local nItems, bad = 0, {}
        for r, e in pairs(itemCat) do
            nItems = nItems + 1
            if e.kind ~= "itm" then
                table.insert(bad, r .. " kind=" .. tostring(e.kind))
            end
            if type(e.itemResref) ~= "string" or e.itemResref == "" then
                table.insert(bad, r .. " itemResref=" .. tostring(e.itemResref))
            end
            if type(e.abilityIdx) ~= "number" or e.abilityIdx < 0
                or e.abilityIdx ~= math.floor(e.abilityIdx) then
                table.insert(bad, r .. " abilityIdx=" .. tostring(e.abilityIdx))
            end
            if type(e.leafResrefs) ~= "table" or #e.leafResrefs == 0 then
                table.insert(bad, r .. " leafResrefs empty")
            end
            if type(e.count) ~= "number" or e.count < 0 then
                table.insert(bad, r .. " count=" .. tostring(e.count))
            end
            if type(e.sources) ~= "table" then
                table.insert(bad, r .. " sources missing")
            else
                local sourceCount = 0
                for _, source in ipairs(e.sources) do
                    if type(source.slot) ~= "number" or source.slot < 0
                        or source.slot > 38 or source.slot == 10 or source.slot == 34
                        or source.slot ~= math.floor(source.slot) then
                        table.insert(bad, r .. " invalid source slot=" .. tostring(source.slot))
                    end
                    if type(source.count) ~= "number" or source.count <= 0 then
                        table.insert(bad, r .. " invalid source count=" .. tostring(source.count))
                    else
                        sourceCount = sourceCount + source.count
                    end
                end
                if sourceCount ~= e.count then
                    table.insert(bad, r .. " source counts do not match available uses")
                end
            end
            if e.hasVariants ~= 0 then
                table.insert(bad, r .. " hasVariants=" .. tostring(e.hasVariants))
            end
            if not (e.class and (e.class.isBuff or e.class.overridden)) then
                table.insert(bad, r .. " neither buff nor excluded override")
            end
        end
        if nItems == 0 then
            _warning("no items in inventory - catalog invariants vacuously true")
        elseif #bad == 0 then
            _ok(nItems .. " item entr"
                .. (nItems == 1 and "y satisfies" or "ies satisfy")
                .. " all invariants"
                .. " (kind/itemResref/abilityIdx/sources/leafResrefs/count/variants/class)")
        else
            _nok("catalog invariant violations: " .. table.concat(bad, "; "))
        end
    end

    -- ---- [5] Catalog merge rule ----
    -- GetCastableSpells merges the item catalog under the spell catalog
    -- (spells win on a legacy ability-0 resref collision; higher item
    -- abilities have their own source-qualified keys).
    -- Every merged entry carries a valid kind; itm entries never carry
    -- variants (hasVariants stays 0 by construction).
    P("")
    P("  [5] Catalog merge (spells win on resref collision)")
    BfBot.Scan.Invalidate(sprite)
    local merged = BfBot.Scan.GetCastableSpells(sprite)
    local nSpl, nItm, mergeBad = 0, 0, {}
    local sampleItem = nil
    for r, e in pairs(merged) do
        if e.kind == "spl" then
            nSpl = nSpl + 1
        elseif e.kind == "itm" then
            nItm = nItm + 1
            -- Deterministic pick for [6]: lowest available item-power key.
            if type(e.count) == "number" and e.count > 0
                and (sampleItem == nil or r < sampleItem) then sampleItem = r end
            if e.variants ~= nil then
                table.insert(mergeBad, r .. " itm entry carries variants")
            end
        else
            table.insert(mergeBad, r .. " kind=" .. tostring(e.kind))
        end
    end
    local mergeMsg = string.format(
        "merged catalog: %d spl + %d itm, every kind valid, no itm variants",
        nSpl, nItm)
    if #mergeBad > 0 then
        mergeMsg = mergeMsg .. " [" .. table.concat(mergeBad, "; ") .. "]"
    end
    _check(#mergeBad == 0, mergeMsg)

    -- ---- [6] _BuildQueue item plumbing (fixture-guarded) ----
    P("")
    P("  [6] _BuildQueue item entry (fixture-guarded)")
    if not sampleItem then
        _warning("no available item powers in merged catalog - skipping queue check"
            .. " (put a buff potion in the leader's pack to exercise it)")
        return _summary("Items")
    end
    -- _BuildQueue only appends to Exec._log on error paths; swap in a
    -- scratch log so test noise never lands in the real exec log
    -- (cf. StaleState's save/restore discipline).
    local savedLog = BfBot.Exec._log
    BfBot.Exec._log = {}
    local qOk, byCaster, totalOrErr = pcall(BfBot.Exec._BuildQueue,
        { { caster = 0, spell = sampleItem, target = "self", rep = 2 } }, 2)
    BfBot.Exec._log = savedLog
    if not qOk then
        _nok("_BuildQueue errored: " .. tostring(byCaster))
    elseif not byCaster then
        _nok("_BuildQueue rejected the item entry: " .. tostring(totalOrErr))
    else
        local entries = byCaster.p0
        local entry = entries and entries[1]
        if not entry then
            _nok("_BuildQueue returned no entry for caster key p0")
        else
            _check(#entries == 2 and entries[1] ~= entries[2],
                sampleItem .. ": rep=2 creates two distinct attempts")
            _check(entry.kind == "itm",
                sampleItem .. ": queue entry kind == \"itm\"")
            _check(entry.itemResref == merged[sampleItem].itemResref
                and entry.abilityIdx == merged[sampleItem].abilityIdx,
                sampleItem .. ": queue retains the exact item resource and ability")
            _check(entry.cheat == false, sampleItem
                .. ": cheat == false under qcMode=2 (Quick Cast bypasses items)")
            _check(type(entry.leafResrefs) == "table" and #entry.leafResrefs > 0,
                sampleItem .. ": non-empty leafResrefs on queue entry")
            _check(entry.casterRef and entry.casterRef.kind == "party"
                and entry.casterRef.slot == 0 and entry.casterSprite == nil,
                sampleItem .. ": party casterRef retained without cached sprite")
            _check(entry.targetObj == "Myself",
                sampleItem .. ": target \"self\" -> targetObj \"Myself\"")
        end
    end

    return _summary("Items")
end

-- ============================================================
-- BfBot.Test.Watchdog — Stuck-caster recovery (multiplayer hang)
-- ============================================================
-- In multiplayer a caster controlled by another player never fires its
-- _Advance callback, so _activeCasters never reaches 0 and the UI would stay
-- stuck on "casting" forever. _SafetyTick's watchdog force-completes a run that
-- has made no forward progress for _WATCHDOG_TIMEOUT_GAMETICKS of GAME time
-- (frozen while paused, so a paused-but-healthy run is never killed). These tests
-- verify the watchdog trips on a stall, leaves a healthy run alone, and never
-- dereferences cached sprite userdata (records hold plain caster refs only).
function BfBot.Test.Watchdog()
    -- A force-complete recovers item swaps: it tags each party member's
    -- unfinished swap journal, which the save stores.
    return _GuardPhase("Watchdog", function()
    _reset()
    P("")
    P("========================================")
    P("  Watchdog / Stuck-Caster Recovery")
    P("========================================")
    P("")

    if BfBot.Exec.GetState() == "running" then
        _warning("Skipping: exec currently running")
        return _summary("Watchdog")
    end

    -- Save state to restore on exit
    local saved = {
        state        = BfBot.Exec._state,
        casters      = BfBot.Exec._casters,
        active       = BfBot.Exec._activeCasters,
        lastSafety   = BfBot.Exec._lastSafetyTick,
        lastProgress = BfBot.Exec._lastProgressGameTime,
        castCount    = BfBot.Exec._castCount,
        skipCount    = BfBot.Exec._skipCount,
    }
    local function _restore()
        BfBot.Exec._state                = saved.state
        BfBot.Exec._casters              = saved.casters
        BfBot.Exec._activeCasters        = saved.active
        BfBot.Exec._lastSafetyTick       = saved.lastSafety
        BfBot.Exec._lastProgressGameTime = saved.lastProgress
        BfBot.Exec._castCount            = saved.castCount
        BfBot.Exec._skipCount            = saved.skipCount
    end
    -- _ForceComplete closes the exec log; reopen so the runner can keep logging.
    local function _reopenLog()
        if BfBot._OpenLogAppend then BfBot._OpenLogAppend(BfBot._logFile) end
    end

    local TIMEOUT = BfBot.Exec._WATCHDOG_TIMEOUT_GAMETICKS or 450
    local gt0 = BfBot.Exec._GetGameTime()  -- nil if game-time reflection unavailable

    -- ---- Test 1: watchdog state + helpers present ----
    P("  [1] watchdog state + helpers present")
    _check(BfBot.Exec._lastProgressGameTime == nil or type(BfBot.Exec._lastProgressGameTime) == "number",
        "_lastProgressGameTime is nil or a number")
    _check(type(BfBot.Exec._WATCHDOG_TIMEOUT_GAMETICKS) == "number" and BfBot.Exec._WATCHDOG_TIMEOUT_GAMETICKS > 0,
        "_WATCHDOG_TIMEOUT_GAMETICKS is a positive number (" .. tostring(BfBot.Exec._WATCHDOG_TIMEOUT_GAMETICKS) .. ")")
    _check(type(BfBot.Exec._NoteProgress) == "function", "_NoteProgress is a function")
    _check(type(BfBot.Exec._GetGameTime) == "function", "_GetGameTime is a function")
    _check(type(BfBot.Exec._ForceComplete) == "function", "_ForceComplete is a function")
    _check(type(BfBot.Exec._StripCheatBuffs) == "function", "_StripCheatBuffs is a function")

    -- ---- Test 2: _NoteProgress records game-time ----
    P("")
    P("  [2] _NoteProgress records game-time")
    if gt0 == nil then
        _warning("game-time unavailable (reflection); skipping progress-record test")
    else
        BfBot.Exec._lastProgressGameTime = nil
        pcall(BfBot.Exec._NoteProgress)
        _check(type(BfBot.Exec._lastProgressGameTime) == "number",
            "_NoteProgress set _lastProgressGameTime to a number ("
            .. tostring(BfBot.Exec._lastProgressGameTime) .. ")")
    end

    -- A real portrait sprite + name so _IsStateStale returns false and the
    -- WATCHDOG path (not the stale-reset path) is what we actually exercise.
    local sprite = EEex_Sprite_GetInPortrait(0)
    local realName = sprite and BfBot._GetName(sprite) or nil

    -- ---- Test 3: _ForceComplete terminates a run without dereferencing sprites ----
    -- Records carry no sprite field; plant a stray sentinel one anyway. With
    -- cheatApplied=true the cleanup loop MUST resolve the sprite fresh via
    -- _ResolveCaster(ref) (never a cached field) — same safety property as
    -- Stop()/_Complete (issue #38).
    P("")
    P("  [3] _ForceComplete terminates run + resolves sprite fresh from ref")
    BfBot.Exec._state = "running"
    BfBot.Exec._casters = {
        ["p0"] = { ref = { kind = "party", slot = 0 },
                sprite = "STALE_SENTINEL",  -- stray field: nothing may ever read it
                name = realName or "wd-test",
                cheatApplied = (sprite ~= nil),  -- engage cleanup loop when a real sprite exists
                queue = {}, index = 0, done = false, cheatBoundary = 0 },
    }
    BfBot.Exec._activeCasters = 1
    local fcOk, fcErr = pcall(function() BfBot.Exec._ForceComplete("test force-complete") end)
    _reopenLog()
    local entry3 = BfBot.Exec._casters["p0"]
    _check(fcOk and BfBot.Exec._state == "done" and entry3 and entry3.cheatApplied == false,
        string.format("_ForceComplete -> done, cleanup ran on fresh portrait sprite (ok=%s err=%s state=%s cheatApplied=%s)",
            tostring(fcOk), tostring(fcErr), tostring(BfBot.Exec._state),
            tostring(entry3 and entry3.cheatApplied)))

    -- ---- Test 4: _SafetyTick force-completes a stalled run ----
    P("")
    P("  [4] _SafetyTick force-completes a stalled run")
    if not sprite then
        _warning("No sprite in portrait 0; skipping live watchdog trip test")
    elseif gt0 == nil then
        _warning("game-time unavailable; skipping watchdog trip test")
    else
        BfBot.Exec._state = "running"
        BfBot.Exec._casters = {
            ["p0"] = { ref = { kind = "party", slot = 0 }, name = realName,
                    cheatApplied = false,
                    queue = {}, index = 0, done = false, cheatBoundary = 0 },
        }
        BfBot.Exec._activeCasters = 1
        -- Progress "made" TIMEOUT+100 game-ticks ago → stalled (pure game-tick math).
        BfBot.Exec._lastProgressGameTime = BfBot.Exec._GetGameTime() - (TIMEOUT + 100)
        BfBot.Exec._lastSafetyTick = 0  -- bypass 2s rate limit
        local stOk, stErr = pcall(BfBot.Exec._SafetyTick)
        _reopenLog()
        _check(stOk and BfBot.Exec._state ~= "running",
            string.format("stalled run no longer 'running' after _SafetyTick (state=%s ok=%s err=%s)",
                tostring(BfBot.Exec._state), tostring(stOk), tostring(stErr)))
    end

    -- ---- Test 5: _SafetyTick leaves a healthy run alone ----
    P("")
    P("  [5] _SafetyTick leaves a healthy (recently-progressing) run alone")
    if not sprite then
        _warning("No sprite in portrait 0; skipping healthy-run test")
    elseif gt0 == nil then
        _warning("game-time unavailable; skipping healthy-run test")
    else
        BfBot.Exec._state = "running"
        BfBot.Exec._casters = {
            ["p0"] = { ref = { kind = "party", slot = 0 }, name = realName,
                    cheatApplied = false,
                    queue = {}, index = 0, done = false, cheatBoundary = 0 },
        }
        BfBot.Exec._activeCasters = 1
        BfBot.Exec._lastProgressGameTime = BfBot.Exec._GetGameTime()  -- fresh progress
        BfBot.Exec._lastSafetyTick = 0
        local stOk2 = pcall(BfBot.Exec._SafetyTick)
        _check(stOk2 and BfBot.Exec._state == "running",
            "healthy run still 'running' after _SafetyTick (state=" .. tostring(BfBot.Exec._state) .. ")")
        -- Leave exec clean for restore
        BfBot.Exec._state = "idle"
        BfBot.Exec._casters = {}
        BfBot.Exec._activeCasters = 0
    end

    _restore()
    P("")
    return _summary("Watchdog")
    end)
end

-- ============================================================
-- BfBot.Test.Mp — Multiplayer caster filter
-- ============================================================
-- BfBot.Mp.IsLocallyControlled gates which casters BuffBot may queue casts on.
-- In single-player (and MP host over its own party) everyone is controllable;
-- in MP a character owned by another player must be excluded. These tests cover
-- the contract (boolean, nil-safe), the SP/host live result, the control-mode
-- switch, and that the queue builder actually drops filtered casters.
function BfBot.Test.Mp()
    return _GuardPhase("Multiplayer", function()
    _reset()
    P("")
    P("========================================")
    P("  Multiplayer Caster Filter")
    P("========================================")
    P("")

    -- ---- Test 1: contract ----
    P("  [1] BfBot.Mp.IsLocallyControlled present + returns boolean")
    _check(type(BfBot.Mp) == "table", "BfBot.Mp namespace exists")
    _check(type(BfBot.Mp.IsLocallyControlled) == "function", "IsLocallyControlled is a function")

    local sprite = EEex_Sprite_GetInPortrait(0)
    if sprite then
        local ok, res = pcall(BfBot.Mp.IsLocallyControlled, sprite)
        _check(ok and type(res) == "boolean",
            "IsLocallyControlled(portrait[0]) returned a boolean (" .. tostring(res) .. ")")
        -- SP, or host over its own party → local player controls portrait[0].
        _check(ok and res == true, "local player controls portrait[0] (SP/host) → true")
    else
        _warning("No sprite in portrait 0; skipping live control check")
    end

    -- ---- Test 2: nil-safe ----
    P("")
    P("  [2] nil sprite → false")
    _check(BfBot.Mp.IsLocallyControlled(nil) == false, "nil sprite is not controllable")

    -- ---- Test 3: 'all' mode disables filtering ----
    P("")
    P("  [3] MpControlMode='all' → everyone controllable")
    if sprite then
        local savedMode = BfBot.Persist.GetPref("MpControlMode")
        BfBot.Persist.SetPref("MpControlMode", "all")
        local resAll = BfBot.Mp.IsLocallyControlled(sprite)
        BfBot.Persist.SetPref("MpControlMode", savedMode or "auto")
        _check(resAll == true, "'all' mode returns controllable")
    else
        _warning("No sprite; skipping 'all' mode test")
    end

    -- ---- Test 4: filter integration — non-controlled casters are dropped ----
    P("")
    P("  [4] BuildQueueFromPreset excludes non-controlled casters")
    local realFn = BfBot.Mp.IsLocallyControlled
    BfBot.Mp.IsLocallyControlled = function() return false end
    local presetIdx = (BfBot.UI and BfBot.UI._presetIdx) or 1
    local okq, q = pcall(BfBot.Persist.BuildQueueFromPreset, presetIdx)
    BfBot.Mp.IsLocallyControlled = realFn  -- restore before asserting
    _check(okq and (q == nil or #q == 0),
        "all casters filtered → empty queue (ok=" .. tostring(okq)
        .. " n=" .. tostring(q and #q or "nil") .. ")")

    -- ---- Test 5: IsMpHost / IsMpGuest contract ----
    P("")
    P("  [5] IsMpHost / IsMpGuest contract")
    _check(type(BfBot.Mp.IsMpHost) == "function", "IsMpHost is a function")
    _check(type(BfBot.Mp.IsMpGuest) == "function", "IsMpGuest is a function")
    local isHost = BfBot.Mp.IsMpHost()
    local isGuest = BfBot.Mp.IsMpGuest()
    _check(type(isHost) == "boolean" and type(isGuest) == "boolean",
        "IsMpHost/IsMpGuest return booleans")
    _check(not (isHost and isGuest), "IsMpHost and IsMpGuest are mutually exclusive")

    -- ---- Test 6: MP guest persistence survives host _Import overwrite ----
    P("")
    P("  [6] MP guest persistence round-trip across host _Import overwrite")
    local prot = BfBot.Persist._FindSeatedProtagonist and BfBot.Persist._FindSeatedProtagonist()
    local guestSprite = EEex_Sprite_GetInPortrait(1) or prot
    if prot and guestSprite and type(EEex_GetUDAux) == "function" then
        local realIsGuest = BfBot.Mp.IsMpGuest
        local realCtrl = BfBot.Mp.IsLocallyControlled
        local guestSlot = EEex_Sprite_GetPortraitIndex(guestSprite)
        local okRt, rtErr = pcall(function()
            BfBot.Mp.IsMpGuest = function() return true end
            BfBot.Mp.IsLocallyControlled = function(s)
                return s and EEex_Sprite_GetPortraitIndex(s) == guestSlot
            end
            BfBot.Persist._mpGuestStore = { v = 1, campaigns = {} }
            BfBot.Persist._mpGuestLoaded = true
            BfBot.Persist._mpGuestSummonIdentities = {}
            for slot = 0, 5 do
                local s = EEex_Sprite_GetInPortrait(slot)
                if s then
                    local aux = EEex_GetUDAux(s)
                    aux.BBMpGuestHydrated = nil
                    aux.BBMpGuestSummonsHydrated = nil
                end
            end

            BfBot.Persist.SyncMpGuestRestore()
            local customIdx = BfBot.Persist.CreatePresetAll("GuestMpTest")
            local cfg = BfBot.Persist.GetConfig(guestSprite)
            cfg.presets[1].spells["MP_TEST_SPL"] = {
                kind = "spl", on = 1, tgt = "s", pri = 1, rep = 3, lock = 0
            }
            BfBot.Persist.SetSpellRepeat(guestSprite, 1, "MP_TEST_SPL", 3, "spl")
            local sumPreset = BfBot.Persist.GetSummonPreset("clone:" .. BfBot._GetName(guestSprite), 1)
            if sumPreset and sumPreset.spells then
                sumPreset.spells["MP_SUM_SPL"] = { on = 1, tgt = "s", pri = 1, rep = 2 }
                BfBot.Persist.NotifyMpGuestSummonEdited("clone:" .. BfBot._GetName(guestSprite))
            end

            -- Simulate host save overwriting every slot on reload
            for slot = 0, 5 do
                local s = EEex_Sprite_GetInPortrait(slot)
                if s then
                    local aux = EEex_GetUDAux(s)
                    aux.BBMpGuestHydrated = nil
                    aux.BBMpGuestSummonsHydrated = nil
                    BfBot.Persist._Import(s, { cfg = BfBot.Persist.GetDefaultConfig() })
                end
            end
            BfBot.Persist._mpGuestSummonIdentities = {}

            -- Force disk reload path if io is available
            if not BfBot._noIO then
                BfBot.Persist._mpGuestStore = nil
                BfBot.Persist._mpGuestLoaded = false
            end

            BfBot.Persist.SyncMpGuestRestore()
            local restored = BfBot.Persist.GetConfig(guestSprite)
            local restoredSpell = restored and restored.presets[1]
                and restored.presets[1].spells["MP_TEST_SPL"]
            _check(restoredSpell ~= nil and restoredSpell.on == 1 and restoredSpell.rep == 3,
                "guest spell survives host _Import overwrite")
            if customIdx then
                local protCfg = BfBot.Persist.GetConfig(prot)
                _check(protCfg and protCfg.presets[customIdx]
                    and protCfg.presets[customIdx].name == "GuestMpTest",
                    "protagonist preset header aligned for Quick Menu")
            end
            local restoredSum = BfBot.Persist.PeekSummonPreset(
                "clone:" .. BfBot._GetName(guestSprite), 1)
            _check(restoredSum and restoredSum.spells["MP_SUM_SPL"]
                and restoredSum.spells["MP_SUM_SPL"].rep == 2,
                "guest clone summon preset survives host _Import overwrite")
        end)
        BfBot.Mp.IsMpGuest = realIsGuest
        BfBot.Mp.IsLocallyControlled = realCtrl
        _check(okRt, "MP guest round-trip ran without error"
            .. (okRt and "" or (": " .. tostring(rtErr))))
    else
        _warning("Party sprites unavailable; skipping MP guest round-trip")
    end

    -- ---- Test 7: MP unassigned-caster UI & plan read-only lock ----
    P("")
    P("  [7] MP unassigned-caster UI & plan read-only lock")
    local remoteSprite, remoteSlot = nil, nil
    if sprite then
        local hostName = BfBot._GetName(sprite)
        for slot = 1, 5 do
            local sp = EEex_Sprite_GetInPortrait(slot)
            if sp and BfBot._GetName(sp) ~= hostName then
                remoteSprite, remoteSlot = sp, slot
                break
            end
        end
        if not remoteSprite then
            remoteSprite = EEex_Sprite_GetInPortrait(1)
            remoteSlot = remoteSprite and 1 or nil
        end
    end
    if sprite and remoteSprite and remoteSlot and type(EEex_GetUDAux) == "function"
        and BfBot.UI and BfBot.Plan then
        local realCtrl = BfBot.Mp.IsLocallyControlled
        local realDisplay = BfBot._Display
        local savedUi = {
            charSlot = BfBot.UI._charSlot,
            view = BfBot.UI._view,
            perspective = BfBot.UI._perspective,
            presetIdx = BfBot.UI._presetIdx,
            isOpen = buffbot_isOpen,
            spellTable = buffbot_spellTable,
            visibleSpells = buffbot_visibleSpells,
            charNames = buffbot_charNames,
            presetNames = buffbot_presetNames,
            presetCount = buffbot_presetCount,
            title = buffbot_title,
            castLabel = buffbot_castLabel,
            castCharLabel = buffbot_castCharLabel,
            status = buffbot_status,
            appliedSearch = BfBot.UI._appliedSearchText,
            visibleIndices = BfBot.UI._visibleSpellIndices,
            visibleCtx = BfBot.UI._visibleSpellContext,
        }
        local okLock, lockErr = pcall(function()
            local displayed = {}
            BfBot._Display = function(m) displayed[#displayed + 1] = tostring(m) end
            BfBot.Mp.IsLocallyControlled = function(s)
                return s and EEex_Sprite_GetPortraitIndex(s) == 0
            end

            local remoteAux = EEex_GetUDAux(remoteSprite)
            local savedRemoteCfg = remoteAux[BfBot.Persist._KEY]
            remoteAux[BfBot.Persist._KEY] = nil

            buffbot_isOpen = true
            BfBot.UI._view = "party"
            BfBot.UI._perspective = "caster"
            BfBot.UI._charSlot = remoteSlot
            BfBot.UI._presetIdx = 1
            BfBot.UI._RefreshState()

            _check(#buffbot_spellTable == 0,
                "remote-controlled character tab shows no spell rows")
            _check(BfBot.UI._currentCasterEditable == false
                and BfBot.UI._IsRemoteCasterLocked() == true,
                "remote-controlled character tab shows read-only lock banner")
            _check(type(buffbot_remoteLockText) == "string" and buffbot_remoteLockText ~= "",
                "remote lock banner carries localized explanation")
            _check(remoteAux[BfBot.Persist._KEY] == nil,
                "viewing unconfigured remote slot does not create UDAux config")

            -- Guarded mutation refusal on remote slot (even with a synthetic row)
            buffbot_spellTable = { { resref = "SPWI305", on = 0, rep = 1, kind = "spl" } }
            BfBot.UI.ToggleSpell(1)
            BfBot.UI.OpenSpellPicker()
            _check(remoteAux[BfBot.Persist._KEY] == nil and #displayed >= 1,
                "ToggleSpell/OpenSpellPicker refuse to write remote slot")

            -- Plan ImportLegacy skips remote-controlled actors' requests while keeping
            -- them as valid recipients for locally controlled casters.
            local remoteName = BfBot._GetName(remoteSprite)
            local tgtValue = (remoteName ~= BfBot._GetName(sprite))
                and remoteName or tostring(remoteSlot + 1)
            local hostCfg = BfBot.Persist.GetConfig(sprite)
            if hostCfg and hostCfg.presets[1] then
                hostCfg.presets[1].spells["MP_PLAN_LOCAL"] = {
                    kind = "spl", on = 1, tgt = tgtValue, pri = 1, rep = 1,
                }
            end
            remoteAux[BfBot.Persist._KEY] = {
                v = 10, ap = 1,
                presets = { [1] = { name = "Long Buffs", cat = "long", qc = 0,
                    spells = { MP_PLAN_REMOTE_GONE = { kind = "spl", on = 1, tgt = "s", pri = 1, rep = 1 } } } },
                opts = { skip = 1 }, ovr = {}, summons = {},
            }
            local snap = {
                actors = {}, order = {}, groups = {}, pools = {},
                casterActors = {}, casters = {},
            }
            local a0 = { key = "protagonist", name = BfBot._GetName(sprite),
                slot = 0, alive = true, controlled = true, sprite = sprite,
                rows = { MP_PLAN_LOCAL = { kind = "spl", resref = "MP_PLAN_LOCAL", isAoE = 0 } } }
            local a1 = { key = "remote1", name = remoteName,
                slot = remoteSlot, alive = true, controlled = false, sprite = remoteSprite,
                rows = {} }
            snap.actors[a0.key] = a0
            snap.actors[a1.key] = a1
            snap.order = { a0, a1 }
            local reqs, reqReason = BfBot.Plan.ImportLegacy(snap, 1)
            _check(type(reqs) == "table" and reqReason == nil,
                "ImportLegacy skips remote actor's stale spells cleanly")
            local sawLocalTargetRemote, sawRemoteSource = false, false
            for _, r in ipairs(reqs or {}) do
                if r.source == "protagonist" and r.target == "remote1" then
                    sawLocalTargetRemote = true
                end
                if r.source == "remote1" then sawRemoteSource = true end
            end
            _check(sawLocalTargetRemote and not sawRemoteSource,
                "local caster targets remote ally while remote caster requests stay excluded")

            remoteAux[BfBot.Persist._KEY] = savedRemoteCfg
        end)
        BfBot.Mp.IsLocallyControlled = realCtrl
        BfBot._Display = realDisplay
        BfBot.UI._charSlot = savedUi.charSlot
        BfBot.UI._view = savedUi.view
        BfBot.UI._perspective = savedUi.perspective
        BfBot.UI._presetIdx = savedUi.presetIdx
        buffbot_isOpen = savedUi.isOpen
        buffbot_spellTable = savedUi.spellTable
        buffbot_visibleSpells = savedUi.visibleSpells
        buffbot_charNames = savedUi.charNames
        buffbot_presetNames = savedUi.presetNames
        buffbot_presetCount = savedUi.presetCount
        buffbot_title = savedUi.title
        buffbot_castLabel = savedUi.castLabel
        buffbot_castCharLabel = savedUi.castCharLabel
        buffbot_status = savedUi.status
        BfBot.UI._appliedSearchText = savedUi.appliedSearch
        BfBot.UI._visibleSpellIndices = savedUi.visibleIndices
        BfBot.UI._visibleSpellContext = savedUi.visibleCtx
        _check(okLock, "MP unassigned-caster lock test ran without error"
            .. (okLock and "" or (": " .. tostring(lockErr))))
    else
        _warning("Two party sprites unavailable; skipping MP UI read-only lock test")
    end

    P("")
    return _summary("Multiplayer")
    end)
end

-- ============================================================
-- BfBot.Test.SummonCasters — Caster keys + live-sprite resolver (issue #19)
-- ============================================================

function BfBot.Test.SummonCasters()
    return _GuardPhase("SummonCasters", function()
    P("=== SummonCasters: caster keys + live-sprite resolver ===")
    _reset()

    -- Caster key round-trip
    _check(BfBot.Exec._CasterKey({ kind = "party", slot = 3 }) == "p3", "party key")
    _check(BfBot.Exec._CasterKey({ kind = "summon", oid = 4711 }) == "s4711", "summon key")
    local r = BfBot.Exec._ParseCasterKey("p3")
    _check(r and r.kind == "party" and r.slot == 3, "parse party")
    r = BfBot.Exec._ParseCasterKey("s4711")
    _check(r and r.kind == "summon" and r.oid == 4711, "parse summon")
    _check(BfBot.Exec._ParseCasterKey("x9") == nil, "parse invalid")

    -- Malformed keys all parse to nil
    _check(BfBot.Exec._ParseCasterKey("p") == nil, "parse bare p")
    _check(BfBot.Exec._ParseCasterKey("p12") == nil, "parse p12 (slot is one digit)")
    _check(BfBot.Exec._ParseCasterKey("s") == nil, "parse bare s")
    _check(BfBot.Exec._ParseCasterKey("") == nil, "parse empty string")
    _check(BfBot.Exec._ParseCasterKey(nil) == nil, "parse nil")

    -- Resolver: party slot 0 resolves to the leader sprite
    local s = BfBot.Exec._ResolveCaster({ kind = "party", slot = 0 })
    _check(s ~= nil and EEex_Sprite_GetPortraitIndex(s) == 0, "resolve party leader")

    -- Resolver: bogus summon oid resolves nil, never errors
    _check(BfBot.Exec._ResolveCaster({ kind = "summon", oid = 999999999, name = "ZZZ" }) == nil,
        "resolve dead oid nil")

    -- Resolver: summon-branch positive — a party sprite is a valid game object,
    -- so resolving it via a summon ref exercises Get -> IsSprite -> CastUserType
    -- plus the anti-recycle name guard (accept on match, reject on mismatch).
    local leader = EEex_Sprite_GetInPortrait(0)
    if leader then
        local rs = BfBot.Exec._ResolveCaster({
            kind = "summon", oid = leader.m_id, name = BfBot._GetName(leader) })
        _check(rs ~= nil and EEex_Sprite_GetPortraitIndex(rs) == 0,
            "resolve summon branch positive (leader oid)")
        _check(BfBot.Exec._ResolveCaster({
            kind = "summon", oid = leader.m_id, name = "ZZZ" }) == nil,
            "summon name mismatch rejected")
    else
        _nok("no leader sprite in slot 0 for summon-branch tests")
    end

    -- ---- Task 4: _BuildQueue keyed by caster refs (synthetic queue — no
    --      preset config assumed) ----
    if leader then
        local spells = BfBot.Scan.GetCastableSpells(leader)
        local anyRes
        if spells then
            for resref, data in pairs(spells) do
                if type(data) == "table" and data.count and data.count > 0 then
                    anyRes = resref
                    break
                end
            end
        end
        if not anyRes then
            _warning("leader has no castable spell; skipping _BuildQueue re-key checks")
        else
            -- Party-slot input: the Persist builders' entry contract, unchanged
            local byCaster, total = BfBot.Exec._BuildQueue(
                { { caster = 0, spell = anyRes, target = "self" } }, 0)
            _check(byCaster ~= nil,
                "_BuildQueue non-nil for party entry (total=" .. tostring(total) .. ")")
            local keyCount, keysOk, refsOk = 0, true, true
            if byCaster then
                for key, entries in pairs(byCaster) do
                    keyCount = keyCount + 1
                    if not (type(key) == "string" and key:match("^p%d$")) then
                        keysOk = false
                    end
                    for _, e in ipairs(entries) do
                        if not (e.casterRef and e.casterRef.kind == "party"
                                and ("p" .. e.casterRef.slot) == key) then
                            refsOk = false
                        end
                    end
                end
            end
            _check(byCaster ~= nil and keyCount > 0 and keysOk,
                "party queue keys all match ^p%d$")
            _check(byCaster ~= nil and refsOk,
                "entries carry casterRef {kind=party, slot} matching their key")

            local repeated, repeatedTotal = BfBot.Exec._BuildQueue(
                { { caster = 0, spell = anyRes, target = "self", rep = 2 } }, 0)
            _check(repeated ~= nil and repeatedTotal == 2
                and repeated.p0 ~= nil and #repeated.p0 == 2,
                "rep=2 expands to two per-attempt entries")
            _check(repeated ~= nil and repeated.p0 ~= nil
                and repeated.p0[1] ~= repeated.p0[2],
                "repeat expansion emits distinct entry tables")

            -- Forward-compat seam (Task 7): an entry with a pre-built summon
            -- ref and NO caster slot groups under "s<oid>". The leader's own
            -- oid doubles as the summon — a party sprite is a valid game
            -- object for the resolver and scan checks.
            local sQueue = { { casterRef = { kind = "summon", oid = leader.m_id,
                                             name = BfBot._GetName(leader) },
                               spell = anyRes, target = "self" } }
            local sByCaster = BfBot.Exec._BuildQueue(sQueue, 0)
            local sKey = "s" .. leader.m_id
            _check(sByCaster ~= nil and sByCaster[sKey] ~= nil
                and sByCaster[sKey][1].casterRef.kind == "summon",
                "summon-ref entry groups under " .. sKey)

            -- Malformed casterRef is rejected, not crashed on
            local badBy, badErr = BfBot.Exec._BuildQueue(
                { { casterRef = { kind = "summon" }, spell = anyRes, target = "self" } }, 0)
            _check(badBy == nil,
                "malformed casterRef rejected (" .. tostring(badErr) .. ")")

            -- A summon ref WITHOUT a name is malformed too: the name is the
            -- resolver's anti-recycle guard — a name-less ref would resolve
            -- ANY sprite occupying a recycled object ID.
            local nnBy = BfBot.Exec._BuildQueue(
                { { casterRef = { kind = "summon", oid = leader.m_id },
                    spell = anyRes, target = "self" } }, 0)
            _check(nnBy == nil, "name-less summon casterRef rejected")
        end
    else
        _nok("no leader sprite in slot 0 for _BuildQueue re-key checks")
    end

    -- ---- Task 4: _IsStateStale ignores summon refs ----
    -- A summon that stops resolving finishes its OWN chain per-step
    -- (_FinishGoneCaster); it must never flag the whole run stale.
    do
        local savedState   = BfBot.Exec._state
        local savedCasters = BfBot.Exec._casters
        local savedActive  = BfBot.Exec._activeCasters
        BfBot.Exec._state = "running"
        BfBot.Exec._casters = {
            ["s999999999"] = {
                ref = { kind = "summon", oid = 999999999, name = "ZZZ" },
                name = "ZZZ", cheatApplied = false,
                queue = {}, index = 0, done = false, cheatBoundary = 0,
            },
        }
        BfBot.Exec._activeCasters = 1
        local stale = BfBot.Exec._IsStateStale()
        BfBot.Exec._state         = savedState
        BfBot.Exec._casters       = savedCasters
        BfBot.Exec._activeCasters = savedActive
        _check(stale == false,
            "_IsStateStale ignores summon refs (gone summon is per-step, not whole-run)")
    end

    -- ---- Task 4 review: gone-caster path (_Advance on a dead summon) ----
    -- A summon whose oid no longer resolves must finish ITS chain: record
    -- marked done, _activeCasters decremented exactly once (idempotent on
    -- repeat advances), run continues for the others; when it was the last
    -- active caster the run completes.
    if leader then
        local savedState   = BfBot.Exec._state
        local savedCasters = BfBot.Exec._casters
        local savedActive  = BfBot.Exec._activeCasters
        local function _restoreExec()
            BfBot.Exec._state         = savedState
            BfBot.Exec._casters       = savedCasters
            BfBot.Exec._activeCasters = savedActive
        end
        -- _Complete (last-caster case) closes the suite's log — reopen after
        -- (same pattern as the StaleState/Watchdog phases).
        local function _reopenLog()
            if BfBot._OpenLogAppend then BfBot._OpenLogAppend(BfBot._logFile) end
        end

        -- Real portrait-0 name on the party record keeps _IsStateStale quiet.
        local leaderName = BfBot._GetName(leader)
        local goneRef = { kind = "summon", oid = 999999999, name = "ZZZ" }
        BfBot.Exec._state = "running"
        BfBot.Exec._casters = {
            ["p0"] = { ref = { kind = "party", slot = 0 }, name = leaderName,
                       cheatApplied = false,
                       queue = {}, index = 0, done = false, cheatBoundary = 0 },
            ["s999999999"] = { ref = goneRef, name = "ZZZ", cheatApplied = false, advanceToken = 1,
                               queue = {}, index = 0, done = false, cheatBoundary = 0 },
        }
        BfBot.Exec._activeCasters = 2

        local advOk = pcall(BfBot.Exec._Advance, "s999999999", 1)
        local rec = BfBot.Exec._casters["s999999999"]
        _check(advOk and rec ~= nil and rec.done == true,
            "gone summon: _Advance marks the record done")
        _check(BfBot.Exec._activeCasters == 1,
            "gone summon: _activeCasters decremented to 1")
        _check(BfBot.Exec._state == "running",
            "gone summon: run continues for the remaining caster")

        -- Idempotent: advancing the already-done caster must not decrement again
        local advOk2 = pcall(BfBot.Exec._Advance, "s999999999", 1)
        _check(advOk2 and BfBot.Exec._activeCasters == 1,
            "gone summon: repeat _Advance does not double-decrement")

        -- Last-caster variant: the sole active caster is the gone summon →
        -- the run must complete (summon-only _casters keeps _IsStateStale
        -- out of the way; landing in _Complete's stale branch would equally
        -- leave "running" — assert only that it did).
        BfBot.Exec._state = "running"
        BfBot.Exec._casters = {
            ["s999999999"] = { ref = goneRef, name = "ZZZ", cheatApplied = false, advanceToken = 1,
                               queue = {}, index = 0, done = false, cheatBoundary = 0 },
        }
        BfBot.Exec._activeCasters = 1
        local advOk3 = pcall(BfBot.Exec._Advance, "s999999999", 1)
        _reopenLog()  -- _Complete closed the suite's log
        _check(advOk3 and BfBot.Exec._state ~= "running",
            "gone summon as last caster completes the run (state="
            .. tostring(BfBot.Exec._state) .. ")")

        _restoreExec()
    else
        _nok("no leader sprite in slot 0 for gone-caster path checks")
    end

    -- ---- Task 5: _SummonIdentity — pure derivation, no live summons needed ----
    _check(BfBot.Scan._SummonIdentity({ kind = "clone", ownerName = "Edwin",
            scriptName = "COPY" }) == "clone:Edwin",
        "identity: clone prefix wins over scriptname COPY")
    _check(BfBot.Scan._SummonIdentity({ kind = "summon", scriptName = "PLANGOOD" })
        == "plangood", "identity: scriptname lowered")
    _check(BfBot.Scan._SummonIdentity({ kind = "summon", scriptName = "",
            creResref = "DEVAGO" }) == "cre:devago", "identity: cre resref fallback")
    _check(BfBot.Scan._SummonIdentity({ kind = "summon", scriptName = "",
            creResref = "*MOEN1", name = "Imoen" }) == "name:imoen",
        "identity: star-prefixed save-instance resref rejected -> name")
    -- Ownerless clone: scriptname "COPY" is useless for clones and the CRE
    -- resref of a save-baked clone is star-prefixed — falls through to name.
    _check(BfBot.Scan._SummonIdentity({ kind = "clone", scriptName = "COPY",
            creResref = "*MOEN1", name = "Imoen" }) == "name:imoen",
        "identity: ownerless clone falls through to name (never scriptname)")

    -- ---- Task 5: GetAlliedSummons shape + party exclusion + cache ----
    local summons = BfBot.Scan.GetAlliedSummons()
    _check(type(summons) == "table",
        "GetAlliedSummons returns a table (n=" .. tostring(type(summons) == "table" and #summons or "?") .. ")")
    local shapeOk = true
    if type(summons) == "table" then
        for _, e in ipairs(summons) do
            if not (type(e.oid) == "number" and type(e.identity) == "string"
                    and type(e.name) == "string"
                    and (e.kind == "clone" or e.kind == "summon")) then
                shapeOk = false
            end
        end
    end
    _check(shapeOk, "every summon entry has numeric oid, string identity/name, valid kind")
    _check(BfBot._cache.summons ~= nil, "sweep result was cached")

    if leader then
        _check(BfBot.Scan.ClassifySummonSprite(leader) == nil,
            "ClassifySummonSprite(party leader) == nil (party excluded)")
        -- #101: the allied EA band also holds friendly NPCs and charmed
        -- creatures, so the filter asks the engine who conjured a sprite.
        -- Offline tests cover the logic with stubs; only a live sprite can
        -- show that the linkage fields are READABLE on this engine build.
        -- A PC was conjured by nobody, so the expected verdict is "none" —
        -- an "unknown" here means the build hides the fields and the filter
        -- is running permissive, which is worth failing loudly for.
        local origin, originWhy = BfBot.Scan._ReadSummonOrigin(leader)
        _check(origin == nil and originWhy == "none",
            "_ReadSummonOrigin(party leader): no summoner, fields readable"
                .. " (why=" .. tostring(originWhy) .. ")")
        local okLid, leaderId = pcall(function() return leader.m_id end)
        if okLid and type(leaderId) == "number" then
            _check(BfBot.Scan._OwnerChainReachesParty(leaderId) == true,
                "_OwnerChainReachesParty(leader object id) == true")
        else
            _nok("no leader object id for the owner-chain check")
        end
    else
        _nok("no leader sprite in slot 0 for ClassifySummonSprite exclusion check")
    end

    -- Cache behavior: a second call within the TTL (hit path: re-resolve by
    -- oid+name, drop gone) and a post-invalidate fresh sweep must both agree
    -- with the first result — nothing spawns/dies inside one synchronous run.
    local function _sameOids(a, b)
        if type(a) ~= "table" or type(b) ~= "table" or #a ~= #b then return false end
        local set = {}
        for _, e in ipairs(b) do set[e.oid] = true end
        for _, e in ipairs(a) do
            if not set[e.oid] then return false end
        end
        return true
    end
    local again = BfBot.Scan.GetAlliedSummons()
    _check(_sameOids(summons, again), "cache hit returns consistent oid set")
    BfBot.Scan.InvalidateSummons()
    _check(BfBot._cache.summons == nil, "InvalidateSummons clears the cache")
    local fresh = BfBot.Scan.GetAlliedSummons()
    _check(_sameOids(again, fresh), "post-invalidate fresh sweep still consistent")

    -- Hit-path eviction: a warm-cached entry whose oid no longer resolves is
    -- dropped from the result AND its (dead) spellbook scan-cache entry is
    -- evicted immediately — not left leaking until the next panel open.
    do
        local deadOid = 999999999
        BfBot._cache.scan[deadOid] = { spells = {}, count = 0 }
        BfBot._cache.summons = {
            at = Infinity_GetClockTicks(),
            list = { { oid = deadOid, name = "ZZZ", kind = "summon",
                       identity = "name:zzz" } },
        }
        local swept = BfBot.Scan.GetAlliedSummons()
        local deadReturned = false
        for _, e in ipairs(swept) do
            if e.oid == deadOid then deadReturned = true end
        end
        _check(deadReturned == false and BfBot._cache.scan[deadOid] == nil,
            "gone cached summon: dropped from result + scan cache evicted")
        BfBot.Scan.InvalidateSummons()  -- leave no synthetic cache behind
    end

    -- ---- Task 6: summon config accessors + clone seeding ----
    -- Migration: mid-session configs are lazily migrated on read (GetConfig),
    -- so the leader reports the current schema without a save/load cycle.
    if leader then
        local cfg = BfBot.Persist.GetConfig(leader)
        _check(cfg ~= nil and cfg.v == BfBot.Persist._SCHEMA_VERSION,
            "current schema (leader cfg.v=" .. tostring(cfg and cfg.v) .. ")")
    else
        _nok("no leader sprite in slot 0 for schema version check")
    end

    -- v7→current migration contract (direct, mirrors the v5/v6 migration
    -- tests): summons table and repeat defaults added, version bumped,
    -- unrelated fields preserved.
    local v7cfg = {
        v = 7, ap = 1,
        presets = {
            [1] = { name = "Legacy", cat = "long", qc = 0,
                    spells = { TSTMIG = { on = 1, tgt = "s", pri = 3, lock = 0 } } },
        },
        opts = { skip = 1 }, ovr = {},
    }
    local mig = BfBot.Persist._MigrateConfig(v7cfg, v7cfg.v)
    _check(mig.v == BfBot.Persist._SCHEMA_VERSION
        and type(mig.summons) == "table" and next(mig.summons) == nil,
        "v7→current migration adds empty summons table and bumps version")
    _check(mig.presets[1].spells.TSTMIG.on == 1
        and mig.presets[1].spells.TSTMIG.pri == 3
        and mig.presets[1].spells.TSTMIG.rep == 1,
        "v7→current migration preserves fields and adds rep=1")

    -- Protagonist: join-order character index 0, NOT portrait slot 0.
    local protSprite = BfBot.Persist._GetProtagonist()
    _check(protSprite ~= nil
        and EEex_Sprite_GetCharacterIndex(protSprite) == 0,
        "_GetProtagonist returns the character-index-0 sprite")
    local protCfg = BfBot.Persist._GetProtagonistConfig()
    _check(protCfg ~= nil and type(protCfg.summons) == "table",
        "protagonist config carries a summons table")

    -- Accessor validation: invalid args → nil + warn, and NO entry created.
    _check(BfBot.Persist.GetSummonPreset("", 1) == nil, "empty identity rejected")
    _check(BfBot.Persist.GetSummonPreset("x", 0) == nil, "preset index 0 rejected")
    _check(BfBot.Persist.GetSummonPreset("x", 99) == nil, "preset index 99 rejected")
    _check(BfBot.Persist.GetSummonPreset("x", 1.5) == nil,
        "fractional preset index rejected")
    -- (summons-table indexing below is type-guarded so a broken invariant
    --  shows as the FAIL above, not an error abort mid-phase)
    local protSummons = protCfg and type(protCfg.summons) == "table"
        and protCfg.summons or nil
    _check(protSummons == nil or protSummons["x"] == nil,
        "rejected calls never created a summons entry")

    -- Lazy create (no seedCtx): fresh empty preset, stored on the protagonist.
    local sp = BfBot.Persist.GetSummonPreset("test:fake", 1)
    _check(sp ~= nil and sp.qc == 0 and type(sp.spells) == "table"
        and next(sp.spells) == nil, "lazy-create yields {qc=0, spells={}}")
    _check(protSummons ~= nil and protSummons["test:fake"] ~= nil
        and protSummons["test:fake"].presets[1] == sp,
        "created preset stored under protagonist summons[identity].presets[1]")
    -- Second read: the SAME stored table — no re-create, no re-seed.
    if sp then sp.spells["SPWI999X"] = { on = 1, tgt = "s", pri = 1 } end
    local sp2 = BfBot.Persist.GetSummonPreset("test:fake", 1)
    _check(sp2 ~= nil and sp2 == sp and sp2.spells["SPWI999X"] ~= nil
        and sp2.spells["SPWI999X"].rep == 1,
        "second read returns stored table, repairs rep=1 (no re-seed)")
    -- seedCtx on an EXISTING preset must NOT re-seed (create-only contract):
    -- a re-seed would replace the spells table and wipe the marker.
    if leader then
        local pre2 = BfBot.Persist.GetSummonPreset("test:fake", 2)  -- fresh, empty
        if pre2 then pre2.spells["MARKER01"] = { on = 1, tgt = "s", pri = 7 } end
        local re = BfBot.Persist.GetSummonPreset("test:fake", 2,
            { ownerSprite = leader, cloneSprite = leader })
        local cnt = 0
        if re then for _ in pairs(re.spells) do cnt = cnt + 1 end end
        _check(re ~= nil and re == pre2 and re.spells.MARKER01 ~= nil and cnt == 1,
            "seedCtx on existing preset does not re-seed")
    else
        _nok("no leader sprite for re-seed guard check")
    end

    -- _SeedCloneSpells is PURE: filter owner's preset to the clone's castable set.
    local ownerPre = { spells = {
        SPWI305 = { on = 1, tgt = "p", pri = 1, rep = 4 },
        SPWI999 = { on = 1, tgt = "s", pri = 2 },
    } }
    local seeded = BfBot.Persist._SeedCloneSpells(ownerPre, { SPWI305 = { count = 1 } })
    _check(seeded.SPWI305 ~= nil and seeded.SPWI305.on == 1
        and seeded.SPWI305.tgt == "p" and seeded.SPWI305.pri == 1
        and seeded.SPWI305.rep == 4
        and seeded.SPWI999 == nil,
        "seed filters to castable and copies rep: SPWI305 kept, SPWI999 dropped")
    _check(seeded.SPWI305 ~= ownerPre.spells.SPWI305,
        "seeded entry is a fresh table, not the owner's")

    -- Deep copy: a tgt TABLE (ordered names) must be duplicated, never aliased.
    local ownerTbl = { spells = { SPWI305 = { on = 1, pri = 1,
        tgt = { "Imoen", "Minsc" } } } }
    local seeded2 = BfBot.Persist._SeedCloneSpells(ownerTbl, { SPWI305 = { count = 2 } })
    local st = seeded2.SPWI305 and seeded2.SPWI305.tgt
    _check(type(st) == "table" and st[1] == "Imoen" and st[2] == "Minsc",
        "tgt name table copied in order")
    if type(st) == "table" then
        st[1] = "MUTATED"
        st[3] = "EXTRA"
    end
    local ot = ownerTbl.spells.SPWI305.tgt
    _check(ot[1] == "Imoen" and ot[2] == "Minsc" and ot[3] == nil,
        "mutating the seeded tgt leaves the owner's table untouched")

    -- Nil-safety: garbage in → fresh empty table out.
    local emptySeed = BfBot.Persist._SeedCloneSpells(nil, nil)
    _check(type(emptySeed) == "table" and next(emptySeed) == nil,
        "_SeedCloneSpells(nil, nil) returns {}")

    -- Export serializer: identity keys contain ':' (not a Lua identifier) —
    -- must serialize in bracketed-quoted form at summons nesting depth.
    local frag = BfBot.Persist._Serialize({ summons = { ["test:fake"] = {
        presets = { [1] = { qc = 0, spells = { SPWI305 = { on = 1 } } } } } } })
    _check(type(frag) == "string" and frag:find('["test:fake"]', 1, true) ~= nil,
        "serializer emits bracketed-quoted identity key")
    local loadfn = loadstring or load
    local rtOk, rt = pcall(function()
        local chunk = loadfn("return " .. frag)
        return chunk and chunk() or nil
    end)
    _check(rtOk and type(rt) == "table" and rt.summons
        and rt.summons["test:fake"]
        and rt.summons["test:fake"].presets[1].spells.SPWI305.on == 1,
        "serialized summons fragment parses back (export round-trip)")

    -- Serializer: Lua keyword keys must be bracket-quoted — identity "end" is
    -- reachable (a summon scriptname "END" lowers to "end"), and a bare
    -- `end = {...}` makes the export unparseable.
    local kwFrag = BfBot.Persist._Serialize({ ["end"] = { qc = 0 }, ["while"] = 1 })
    _check(kwFrag:find('["end"]', 1, true) ~= nil
        and kwFrag:find('["while"]', 1, true) ~= nil,
        "serializer bracket-quotes Lua keyword keys")
    local kwOk, kwT = pcall(function()
        local c = loadfn("return " .. kwFrag)
        return c and c() or nil
    end)
    _check(kwOk and type(kwT) == "table" and kwT["end"] ~= nil
        and kwT["end"].qc == 0 and kwT["while"] == 1,
        "keyword-keyed table parses back")

    -- Validator descends into summons (crash-on-save class): marshal-unsafe
    -- and unknown values are scrubbed at import time (_ValidateConfig is the
    -- exact function both ImportConfig and the marshal importer call),
    -- not left for the runtime accessor.
    local vc = BfBot.Persist._ValidateConfig({ v = 8, summons = {
        ["a:b"] = { presets = { [1] = { qc = true, junk = true, spells = {
            GOOD1 = { on = 1, tgt = "p", pri = 1, bogus = true },
            BAD1  = "corrupt",
        } } } },
        ["c:d"] = "not a table",
        ["e:f"] = { presets = {
            [1] = { qc = 7, spells = {
                T1 = { on = 1, tgt = { 42, "Imoen" }, pri = "z", var = 9 },
                T2 = { on = 1, tgt = "Imoen", pri = 1, tgtUnlock = 1 },
                T3 = { on = 1, tgt = "s", pri = 2, tgtUnlock = "yes" },
            } },
            [99] = { qc = 0, spells = {} },
        } },
    } })
    local ab = vc.summons["a:b"] and vc.summons["a:b"].presets[1]
    _check(ab ~= nil and ab.qc == 0 and ab.junk == nil,
        "validator: boolean qc reset, unknown preset key dropped")
    _check(ab ~= nil and ab.spells.GOOD1 ~= nil and ab.spells.GOOD1.bogus == nil
        and ab.spells.GOOD1.rep == 1 and ab.spells.BAD1 == nil,
        "validator: spell whitelist/default rep, non-table entry dropped")
    _check(vc.summons["c:d"] == nil, "validator: non-table identity dropped")
    local ef = vc.summons["e:f"] and vc.summons["e:f"].presets[1]
    _check(ef ~= nil and ef.qc == 0 and ef.spells.T1.pri == 999
        and ef.spells.T1.var == nil and type(ef.spells.T1.tgt) == "table"
        and #ef.spells.T1.tgt == 1 and ef.spells.T1.tgt[1] == "Imoen"
        and vc.summons["e:f"].presets[99] == nil,
        "validator: qc range, pri/var/tgt scrub, out-of-range preset index dropped")
    -- tgtUnlock is optional in summon entries too (#82): a valid 1 survives,
    -- garbage normalizes to 0, and an untouched entry stays field-free.
    _check(ef ~= nil and ef.spells.T2.tgtUnlock == 1
        and ef.spells.T3.tgtUnlock == 0
        and ef.spells.T1.tgtUnlock == nil,
        "validator: summon tgtUnlock kept, normalized, and optional")

    -- Read-path repair warns (external corruption must be diagnosable, never
    -- silently discarded) + out-of-range qc clamped on read too.
    do
        local pc2 = BfBot.Persist._GetProtagonistConfig()
        local pc2s = pc2 and type(pc2.summons) == "table" and pc2.summons or nil
        if pc2s then
            pc2s["test:corrupt"] = { presets = { [1] = { qc = "x", spells = 5 } } }
            local savedWarn = BfBot._Warn
            local warns = 0
            BfBot._Warn = function(msg) warns = warns + 1 return savedWarn(msg) end
            local rpOk, rp = pcall(BfBot.Persist.GetSummonPreset, "test:corrupt", 1)
            BfBot._Warn = savedWarn
            _check(rpOk and rp ~= nil and rp.qc == 0 and type(rp.spells) == "table"
                and next(rp.spells) == nil,
                "corrupt qc/spells repaired on read")
            _check(warns >= 2, "read-path repairs warned (n=" .. tostring(warns) .. ")")
            -- Out-of-range numeric qc: clamped to 0 with a warn.
            if rp then rp.qc = 7 end
            local warns2 = 0
            BfBot._Warn = function(msg) warns2 = warns2 + 1 return savedWarn(msg) end
            local rp2Ok, rp2 = pcall(BfBot.Persist.GetSummonPreset, "test:corrupt", 1)
            BfBot._Warn = savedWarn
            _check(rp2Ok and rp2 ~= nil and rp2.qc == 0 and warns2 >= 1,
                "out-of-range qc reset to 0 on read (warned)")
            -- Malformed identity ENTRY (non-table): warned and replaced.
            pc2s["test:corrupt"] = "junk"
            local warns3 = 0
            BfBot._Warn = function(msg) warns3 = warns3 + 1 return savedWarn(msg) end
            local rp3Ok, rp3 = pcall(BfBot.Persist.GetSummonPreset, "test:corrupt", 1)
            BfBot._Warn = savedWarn
            _check(rp3Ok and rp3 ~= nil and rp3.qc == 0
                and next(rp3.spells) == nil and warns3 >= 1,
                "malformed identity entry warned and replaced")
        else
            _nok("no protagonist summons table for read-repair checks")
        end
    end

    -- Live seeding (owner = clone = leader; a party sprite is a valid scan
    -- target): expected = preset-1 entries the leader can still cast.
    if leader and protCfg then
        local ownPre1 = BfBot.Persist.GetPreset(leader, 1)
        local okScan, castable = pcall(BfBot.Scan.GetCastableSpells, leader)
        local expect = 0
        if ownPre1 and type(ownPre1.spells) == "table" and okScan and castable then
            for resref in pairs(ownPre1.spells) do
                local sd = castable[resref]
                if type(sd) == "table" and sd.kind ~= "itm"
                    and (sd.count or 0) > 0 then
                    expect = expect + 1
                end
            end
        end
        if expect > 0 then
            local live = BfBot.Persist.GetSummonPreset("test:live", 1,
                { ownerSprite = leader, cloneSprite = leader })
            local n = 0
            if live then for _ in pairs(live.spells) do n = n + 1 end end
            _check(live ~= nil and n == expect,
                "live seed copies castable preset-1 spells (" .. tostring(n)
                .. "/" .. tostring(expect) .. ")")
        else
            _warning("leader preset 1 has no castable spells; live seeding check skipped")
        end
    else
        _warning("no leader/protagonist config; live seeding check skipped")
    end

    -- Cleanup: leave no synthetic identities in the protagonist's save data.
    do
        local pc = BfBot.Persist._GetProtagonistConfig()
        local pcSummons = pc and type(pc.summons) == "table" and pc.summons or nil
        if pcSummons then
            pcSummons["test:fake"] = nil
            pcSummons["test:live"] = nil
            pcSummons["test:corrupt"] = nil
        end
        _check(pcSummons ~= nil and pcSummons["test:fake"] == nil
            and pcSummons["test:live"] == nil and pcSummons["test:corrupt"] == nil,
            "cleanup: synthetic summon identities removed")
    end

    -- ============================================================
    -- ---- Task 7: summon queue building, preset sweep, guards ----
    -- ============================================================
    -- Each sub-block runs under pcall so a missing function (fail-first
    -- stage) yields FAIL lines instead of aborting the whole phase.

    -- [7.1] PeekSummonPreset — read-only contract: queue building is a read
    -- path and must never create config (only UI/seed flows may, via
    -- GetSummonPreset).
    do
        local ok7, err7 = pcall(function()
            _check(type(BfBot.Persist.PeekSummonPreset) == "function",
                "PeekSummonPreset is a function")
            local pc = BfBot.Persist._GetProtagonistConfig()
            local pcs = pc and type(pc.summons) == "table" and pc.summons or nil
            _check(BfBot.Persist.PeekSummonPreset("test:peek", 1) == nil,
                "Peek on unknown identity returns nil")
            _check(pcs ~= nil and pcs["test:peek"] == nil,
                "Peek never created the identity (read-only)")
            _check(BfBot.Persist.PeekSummonPreset("", 1) == nil,
                "Peek: empty identity rejected")
            _check(BfBot.Persist.PeekSummonPreset("test:peek", 0) == nil,
                "Peek: preset index 0 rejected")
            _check(BfBot.Persist.PeekSummonPreset("test:peek", 1.5) == nil,
                "Peek: fractional preset index rejected")
            _check(pcs ~= nil and pcs["test:peek"] == nil,
                "rejected Peek calls never created an entry")
            -- After a create, Peek returns the SAME stored table.
            local created = BfBot.Persist.GetSummonPreset("test:peek", 1)
            local peeked = BfBot.Persist.PeekSummonPreset("test:peek", 1)
            _check(created ~= nil and peeked == created,
                "Peek returns the stored table after create")
            -- Existing identity, uncreated preset index → nil, nothing appears.
            _check(BfBot.Persist.PeekSummonPreset("test:peek", 3) == nil
                and pcs ~= nil and pcs["test:peek"] ~= nil
                and pcs["test:peek"].presets[3] == nil,
                "Peek on uncreated preset index stays nil, creates nothing")
        end)
        if not ok7 then _nok("Peek block errored: " .. tostring(err7)) end
        -- Cleanup OUTSIDE the pcall ([7.3]/[7.4] pattern): a hard error
        -- above must never strand the synthetic identity in the shared save.
        local pc = BfBot.Persist._GetProtagonistConfig()
        local pcs = pc and type(pc.summons) == "table" and pc.summons or nil
        if pcs then pcs["test:peek"] = nil end
        _check(pcs ~= nil and pcs["test:peek"] == nil,
            "cleanup: test:peek identity removed")
    end

    -- [7.2] INI kill-switch default
    _check(BfBot.Persist.GetPref("SummonsJoinCast") == 1,
        "SummonsJoinCast pref defaults to 1")

    -- [7.3] BuildQueueForSummon — fake summon riding the leader's own sprite
    -- (a party sprite is a valid CGameSprite for scan purposes; plan's seam).
    if leader then
        local leaderName = BfBot._GetName(leader)
        -- Deterministic castable picks: sort resrefs, take up to three.
        local castable = BfBot.Scan.GetCastableSpells(leader)
        local picks = {}
        for resref, data in pairs(castable or {}) do
            if type(data) == "table" and data.kind ~= "itm"
                and (data.count or 0) > 0 then
                picks[#picks + 1] = resref
            end
        end
        table.sort(picks)
        local resA, resB, resC = picks[1], picks[2], picks[3]
        if not resA then
            _warning("leader has no castable spell; skipping BuildQueueForSummon checks")
        else
            local ok7, err7 = pcall(function()
                local fake = { oid = leader.m_id, sprite = leader,
                               name = leaderName, kind = "summon",
                               identity = "test:fake" }
                local pc = BfBot.Persist._GetProtagonistConfig()
                local pcs = pc and type(pc.summons) == "table" and pc.summons or nil

                -- Unconfigured identity → no queue AND no config created
                -- (BuildQueueForSummon is a read path — Peek, never Get).
                local q0 = BfBot.Persist.BuildQueueForSummon(fake, 1)
                _check(q0 == nil or #q0 == 0,
                    "unconfigured summon builds no queue")
                _check(pcs ~= nil and pcs["test:fake"] == nil,
                    "queue build created no config for the identity")

                -- Configure: resB pri 1, resA pri 2, resC disabled.
                local sp = BfBot.Persist.GetSummonPreset("test:fake", 1)
                sp.spells[resA] = { on = 1, tgt = "s", pri = 2, rep = 5 }
                if resB then sp.spells[resB] = { on = 1, tgt = "s", pri = 1 } end
                if resC then sp.spells[resC] = { on = 0, tgt = "s", pri = 3 } end

                local q = BfBot.Persist.BuildQueueForSummon(fake, 1)
                local expected = resB and 2 or 1
                _check(q ~= nil and #q == expected,
                    "configured summon queue has " .. expected .. " entries (got "
                    .. tostring(q and #q) .. ")")
                local refsOk, noSlotField, selfTargets = true, true, true
                for _, e in ipairs(q or {}) do
                    if not (type(e.casterRef) == "table"
                        and e.casterRef.kind == "summon"
                        and e.casterRef.oid == leader.m_id
                        and e.casterRef.name == leaderName) then refsOk = false end
                    if e.caster ~= nil then noSlotField = false end
                    if e.target ~= "self" then selfTargets = false end
                end
                _check(refsOk, "entries carry casterRef {kind=summon, oid, name}")
                _check(noSlotField, "entries carry no party caster slot")
                _check(selfTargets, "tgt='s' resolved to the summon itself")
                local repeatSeen = false
                for _, e in ipairs(q or {}) do
                    if e.spell == resA and e.rep == 5 then repeatSeen = true end
                end
                _check(repeatSeen,
                    "summon builder preserves rep=5 despite one castable slot")
                if resB then
                    _check(q ~= nil and q[1] and q[1].spell == resB
                        and q[2] and q[2].spell == resA,
                        "priority order honored (pri 1 before pri 2)")
                end
                if resC then
                    local hasC = false
                    for _, e in ipairs(q or {}) do
                        if e.spell == resC then hasC = true end
                    end
                    _check(hasC == false, "disabled spell excluded (on honored)")
                end

                -- Name target resolves like the party builder does (leader
                -- sits in portrait slot 0 → target 1).
                if leaderName ~= "?" then
                    sp.spells[resA].tgt = leaderName
                    local qn = BfBot.Persist.BuildQueueForSummon(fake, 1)
                    local found = nil
                    for _, e in ipairs(qn or {}) do
                        if e.spell == resA then found = e end
                    end
                    _check(found ~= nil and found.target == 1,
                        "name tgt resolves to party slot target (got "
                        .. tostring(found and found.target) .. ")")
                    sp.spells[resA].tgt = "s"
                end

                -- qc contract: the summon preset's OWN qc drives the cheat
                -- flag; the run-wide qcMode must not override it.
                sp.qc = 2
                local qCheat = BfBot.Persist.BuildQueueForSummon(fake, 1)
                local allCheat = qCheat ~= nil and #qCheat > 0
                for _, e in ipairs(qCheat or {}) do
                    if e.cheat ~= 1 then allCheat = false end
                end
                _check(allCheat, "qc=2 marks every summon entry cheat=1")
                local sKey = "s" .. leader.m_id
                local by1 = BfBot.Exec._BuildQueue(qCheat, 0)  -- run-wide qc OFF
                _check(by1 ~= nil and by1[sKey] ~= nil
                    and by1[sKey][1].cheat == true,
                    "exec honors summon cheat=1 even with qcMode=0")

                sp.qc = 0
                local qPlain = BfBot.Persist.BuildQueueForSummon(fake, 1)
                local nonCheat = qPlain ~= nil and #qPlain > 0
                for _, e in ipairs(qPlain or {}) do
                    if e.cheat ~= 0 then nonCheat = false end
                end
                _check(nonCheat, "qc=0 marks every summon entry cheat=0")
                local by0 = BfBot.Exec._BuildQueue(qPlain, 2)  -- run-wide qc ALL
                _check(by0 ~= nil and by0[sKey] ~= nil
                    and by0[sKey][1].cheat == false,
                    "summon qc=0 beats run-wide qcMode=2 (own qc wins)")
            end)
            if not ok7 then
                _nok("BuildQueueForSummon block errored: " .. tostring(err7))
            end
            -- Cleanup runs even when the block errored mid-way: never leave
            -- the synthetic identity in the save.
            local pc = BfBot.Persist._GetProtagonistConfig()
            local pcs = pc and type(pc.summons) == "table" and pc.summons or nil
            if pcs then pcs["test:fake"] = nil end
            _check(pcs ~= nil and pcs["test:fake"] == nil,
                "cleanup: test:fake identity removed")
        end
    else
        _nok("no leader sprite in slot 0 for BuildQueueForSummon checks")
    end

    -- [7.4] Preset sweep + SummonsJoinCast kill-switch (stubbed detection).
    if leader then
        local leaderName = BfBot._GetName(leader)
        -- Fail-first guard: don't write the pref into baldur.ini before its
        -- default is registered (a pre-implementation SetPref would bake 0 in
        -- and shadow the future default forever).
        if BfBot.Persist._INI_DEFAULTS.SummonsJoinCast == nil then
            _nok("SummonsJoinCast missing from _INI_DEFAULTS — sweep not implemented")
        else
            local castable = BfBot.Scan.GetCastableSpells(leader)
            local picks = {}
            for resref, data in pairs(castable or {}) do
                if type(data) == "table" and data.kind ~= "itm"
                    and (data.count or 0) > 0 then
                    picks[#picks + 1] = resref
                end
            end
            table.sort(picks)
            local resA = picks[1]
            if not resA then
                _warning("leader has no castable spell; skipping sweep checks")
            else
                local savedSummons = BfBot.Scan.GetAlliedSummons
                local savedClassify = BfBot.Scan.ClassifySummonSprite
                local savedPref = BfBot.Persist.GetPref("SummonsJoinCast")
                local ok7, err7 = pcall(function()
                    -- Configure the fake identity's preset 1.
                    local sp = BfBot.Persist.GetSummonPreset("test:fake", 1)
                    sp.spells[resA] = { on = 1, tgt = "s", pri = 1 }

                    -- Stub detection: one fake summon riding the leader's oid.
                    -- ClassifySummonSprite must be stubbed too — the sweep
                    -- re-validates allegiance by re-classifying the fresh
                    -- resolve, and a party sprite classifies nil (portrait
                    -- filter) by design.
                    BfBot.Scan.GetAlliedSummons = function()
                        return { { oid = leader.m_id, name = leaderName,
                                   kind = "summon", identity = "test:fake",
                                   sprite = EEex_Sprite_GetInPortrait(0) } }
                    end
                    BfBot.Scan.ClassifySummonSprite = function(sprite)
                        local okId, id = pcall(function() return sprite.m_id end)
                        if okId and id == leader.m_id then
                            return { oid = leader.m_id, sprite = sprite,
                                     name = leaderName, kind = "summon",
                                     identity = "test:fake" }
                        end
                        return savedClassify(sprite)
                    end

                    local function summonRefs(q)
                        local n = 0
                        for _, e in ipairs(type(q) == "table" and q or {}) do
                            if type(e.casterRef) == "table"
                                and e.casterRef.kind == "summon" then
                                n = n + 1
                            end
                        end
                        return n
                    end

                    BfBot.Persist.SetPref("SummonsJoinCast", 0)
                    local okq0, q0 = pcall(BfBot.Persist.BuildQueueFromPreset, 1)
                    BfBot.Persist.SetPref("SummonsJoinCast", 1)
                    local okq1, q1 = pcall(BfBot.Persist.BuildQueueFromPreset, 1)

                    _check(okq0 and summonRefs(q0) == 0,
                        "pref 0: no summon refs in the queue (ok=" .. tostring(okq0)
                        .. " n=" .. tostring(summonRefs(q0)) .. ")")
                    _check(okq1 and summonRefs(q1) >= 1,
                        "pref 1: sweep appended summon entries (ok=" .. tostring(okq1)
                        .. " n=" .. tostring(summonRefs(q1)) .. ")")
                end)
                -- pcall-safe restore, then assert.
                BfBot.Scan.GetAlliedSummons = savedSummons
                BfBot.Scan.ClassifySummonSprite = savedClassify
                BfBot.Persist.SetPref("SummonsJoinCast", savedPref)
                pcall(BfBot.Scan.InvalidateSummons)  -- drop stub-tainted cache
                local pc = BfBot.Persist._GetProtagonistConfig()
                local pcs = pc and type(pc.summons) == "table" and pc.summons or nil
                if pcs then pcs["test:fake"] = nil end
                if not ok7 then _nok("sweep block errored: " .. tostring(err7)) end
                _check(pcs ~= nil and pcs["test:fake"] == nil,
                    "cleanup: sweep test identity removed")
            end
        end
    else
        _nok("no leader sprite in slot 0 for sweep checks")
    end

    -- [7.5] Puppet-lock policy — pure decision core, synthetic tables only.
    do
        local ok7, err7 = pcall(function()
            _check(type(BfBot.Persist._ApplyPuppetLockPolicy) == "function",
                "_ApplyPuppetLockPolicy is a function")
            local function mk(name, rep, isProjectImage)
                return { caster = 0, spell = "X" .. name, spellName = name,
                    target = "self", pri = 1, rep = rep or 1,
                    isProjectImage = isProjectImage or 0 }
            end
            local caster = { oid = 100, name = "Testmage" }
            local plain = { mk("Stoneskin"), mk("Blur") }

            -- Rule 1: live PI descriptor, owner matched by oid → all skipped.
            local kept, skips = BfBot.Persist._ApplyPuppetLockPolicy(caster, plain,
                { { cloneType = 2, ownerOid = 100, ownerName = "Testmage" } })
            _check(#kept == 0 and #skips == 1,
                "rule 1: PI clone of this owner skips all entries")
            _check(skips[1] ~= nil and type(skips[1].msg) == "string"
                and skips[1].msg:find("puppet-locked by Project Image", 1, true) ~= nil
                and skips[1].msg:find("Testmage", 1, true) ~= nil,
                "rule 1: skip record names the owner and the lock")

            -- Rule 1: oid is authoritative — name matches but oid differs → NOT locked.
            kept, skips = BfBot.Persist._ApplyPuppetLockPolicy(caster, plain,
                { { cloneType = 2, ownerOid = 999, ownerName = "Testmage" } })
            _check(#kept == 2 and #skips == 0,
                "rule 1: oid mismatch wins over name match (not locked)")

            -- Rule 1: name fallback only when the descriptor has no oid.
            kept, skips = BfBot.Persist._ApplyPuppetLockPolicy(caster, plain,
                { { cloneType = 2, ownerName = "Testmage" } })
            _check(#kept == 0 and #skips == 1,
                "rule 1: name fallback locks when descriptor lacks an oid")

            -- Rule 3: Simulacrum locks nothing.
            kept, skips = BfBot.Persist._ApplyPuppetLockPolicy(caster, plain,
                { { cloneType = 3, ownerOid = 100, ownerName = "Testmage" } })
            _check(#kept == 2 and #skips == 0, "rule 3: Simulacrum locks nothing")

            -- Rule 2 uses structural scan identity, independent of the TLK
            -- name. The PI entry itself and everything before it stay.
            local chain = { mk("Stoneskin"), mk("Abbild", 5, 1),
                mk("Blur"), mk("Haste") }
            kept, skips = BfBot.Persist._ApplyPuppetLockPolicy(caster, chain, {})
            _check(#kept == 2 and kept[1].spellName == "Stoneskin"
                and kept[2].spellName == "Abbild",
                "rule 2: entries before + the PI cast retained")
            _check(kept[2] ~= chain[2] and kept[2].rep == 1
                and chain[2].rep == 5,
                "rule 2: retained PI is copied with rep=1; source is unchanged")
            _check(#skips == 1 and skips[1].msg:find(
                "entries after Project Image skipped", 1, true) ~= nil,
                "rule 2: trailing entries dropped with the documented skip line")

            -- Rule 2: PI last in chain → nothing dropped.
            local finalImage = mk("Abbild", 4, 1)
            kept, skips = BfBot.Persist._ApplyPuppetLockPolicy(caster,
                { mk("Stoneskin"), finalImage }, {})
            _check(#kept == 2 and #skips == 0,
                "rule 2: PI as last entry drops nothing")
            _check(kept[2] ~= finalImage and kept[2].rep == 1
                and finalImage.rep == 4,
                "rule 2: last PI is still copied with rep=1")

            local nameOnly = { mk("Project Image", 3), mk("Blur") }
            kept, skips = BfBot.Persist._ApplyPuppetLockPolicy(caster, nameOnly, {})
            _check(#kept == 2 and #skips == 0 and kept[1] == nameOnly[1]
                and kept[1].rep == 3,
                "rule 2: display name alone never identifies Project Image")

            -- No clones, no PI in chain → untouched.
            kept, skips = BfBot.Persist._ApplyPuppetLockPolicy(caster, plain, {})
            _check(#kept == 2 and #skips == 0, "no locks: entries pass through")

            -- _LogBuildSkips: callable with records (writes SKIP lines to the
            -- open suite log) and nil-safe.
            _check(pcall(BfBot.Persist._LogBuildSkips,
                    { { msg = "test skip line (ignore)" } }) == true
                and pcall(BfBot.Persist._LogBuildSkips, nil) == true,
                "_LogBuildSkips handles records and nil")
        end)
        if not ok7 then _nok("puppet-lock block errored: " .. tostring(err7)) end
    end

    -- [7.6] Gone-summon sweep in _SafetyTick: a summon destroyed mid-cast
    -- takes its queued EEex_LuaAction advance with it — the per-step gone
    -- path never fires, so the sweep must finish its record (≤2s) instead of
    -- stalling the run until the watchdog.
    if leader then
        local leaderName = BfBot._GetName(leader)
        local saved = {
            state        = BfBot.Exec._state,
            casters      = BfBot.Exec._casters,
            active       = BfBot.Exec._activeCasters,
            lastSafety   = BfBot.Exec._lastSafetyTick,
            lastProgress = BfBot.Exec._lastProgressGameTime,
            castCount    = BfBot.Exec._castCount,
            skipCount    = BfBot.Exec._skipCount,
        }
        local function _restoreExec()
            BfBot.Exec._state                = saved.state
            BfBot.Exec._casters              = saved.casters
            BfBot.Exec._activeCasters        = saved.active
            BfBot.Exec._lastSafetyTick       = saved.lastSafety
            BfBot.Exec._lastProgressGameTime = saved.lastProgress
            BfBot.Exec._castCount            = saved.castCount
            BfBot.Exec._skipCount            = saved.skipCount
        end
        local function _reopenLog()
            if BfBot._OpenLogAppend then BfBot._OpenLogAppend(BfBot._logFile) end
        end
        local ok7, err7 = pcall(function()
            -- One bogus-oid summon (not done) + one party record already
            -- done. Real leader name keeps _IsStateStale out of the way; the
            -- stray sprite sentinel guards against any cached-userdata read.
            BfBot.Exec._state = "running"
            BfBot.Exec._casters = {
                ["p0"] = { ref = { kind = "party", slot = 0 }, name = leaderName,
                           cheatApplied = false, queue = {}, index = 0,
                           done = true, cheatBoundary = 0 },
                ["s134217727"] = {
                    ref = { kind = "summon", oid = 134217727, name = "GONE" },
                    sprite = "STALE_SENTINEL",  -- stray field: nothing may read it
                    name = "GONE", cheatApplied = false, queue = {}, index = 0,
                    done = false, cheatBoundary = 0 },
            }
            BfBot.Exec._activeCasters = 1
            BfBot.Exec._NoteProgress()      -- watchdog freshly armed (must not trip)
            BfBot.Exec._lastSafetyTick = 0  -- bypass the 2s rate limit
            local stOk, stErr = pcall(BfBot.Exec._SafetyTick)
            _reopenLog()  -- run completion closed the suite's log
            local rec = BfBot.Exec._casters["s134217727"]
            _check(stOk, "sweep tick ran without error (" .. tostring(stErr) .. ")")
            _check(rec ~= nil and rec.done == true,
                "gone summon record finished by the sweep")
            _check(BfBot.Exec._activeCasters <= 0,
                "no active casters left after the sweep")
            _check(BfBot.Exec._state == "done",
                "run completed when the sweep finished the last caster (state="
                .. tostring(BfBot.Exec._state) .. ")")

            -- Healthy summon: resolves + allied → the sweep leaves it alone.
            BfBot.Exec._state = "running"
            BfBot.Exec._casters = {
                ["s" .. leader.m_id] = {
                    ref = { kind = "summon", oid = leader.m_id, name = leaderName },
                    name = leaderName, cheatApplied = false, queue = {}, index = 0,
                    done = false, cheatBoundary = 0 },
            }
            BfBot.Exec._activeCasters = 1
            BfBot.Exec._NoteProgress()
            BfBot.Exec._lastSafetyTick = 0
            local stOk2 = pcall(BfBot.Exec._SafetyTick)
            local rec2 = BfBot.Exec._casters["s" .. leader.m_id]
            _check(stOk2 and BfBot.Exec._state == "running"
                and rec2 ~= nil and rec2.done == false,
                "healthy (resolving, allied) summon untouched by the sweep")
            -- leave clean for restore
            BfBot.Exec._state = "idle"
            BfBot.Exec._casters = {}
            BfBot.Exec._activeCasters = 0
        end)
        _restoreExec()
        if not ok7 then _nok("gone-summon sweep block errored: " .. tostring(err7)) end
    else
        _nok("no leader sprite in slot 0 for gone-summon sweep checks")
    end

    -- [7.7] Per-step allegiance re-read: band predicate + step resolver.
    -- The live hostile-flip (charm/dominate mid-run) is NOT synthetically
    -- testable — mutating EA on a live sprite risks the save; the predicate
    -- and its wiring are covered here, the flip itself is a manual Task 8
    -- scenario.
    do
        local ok7, err7 = pcall(function()
            _check(type(BfBot.Exec._IsAlliedEA) == "function",
                "_IsAlliedEA is a function")
            _check(BfBot.Exec._IsAlliedEA(2) == true,  "EA 2 (PC) allied")
            _check(BfBot.Exec._IsAlliedEA(4) == true,  "EA 4 (ALLY) allied")
            _check(BfBot.Exec._IsAlliedEA(30) == true, "EA 30 upper bound allied")
            _check(BfBot.Exec._IsAlliedEA(1) == false,   "EA 1 not allied")
            _check(BfBot.Exec._IsAlliedEA(31) == false,  "EA 31 not allied")
            _check(BfBot.Exec._IsAlliedEA(128) == false, "EA 128 (neutral) not allied")
            _check(BfBot.Exec._IsAlliedEA(255) == false, "EA 255 (enemy) not allied")
            _check(BfBot.Exec._IsAlliedEA(nil) == false, "EA nil not allied")
            if leader then
                local leaderName = BfBot._GetName(leader)
                _check(BfBot.Exec._SummonStillAllied(leader) == true,
                    "live EA re-read: leader is in the allied band")
                local liveRec = { ref = { kind = "summon", oid = leader.m_id,
                    name = leaderName }, name = leaderName }
                _check(BfBot.Exec._ResolveCasterForStep(liveRec) ~= nil,
                    "step resolver returns a live allied summon's sprite")
                local goneRec = { ref = { kind = "summon", oid = 134217727,
                    name = "GONE" }, name = "GONE" }
                _check(BfBot.Exec._ResolveCasterForStep(goneRec) == nil,
                    "step resolver nil for a gone summon")
                local wrongName = { ref = { kind = "party", slot = 0 },
                    name = "NOT_THE_LEADER" }
                _check(BfBot.Exec._ResolveCasterForStep(wrongName) == nil,
                    "step resolver nil for a reshuffled party slot")
            end
        end)
        if not ok7 then _nok("EA re-read block errored: " .. tostring(err7)) end
    end

    -- [7.8] Cheat boundary derivation is unconditional (review M1). A summon
    -- caster's entries carry the summon preset's OWN precomputed cheat flag
    -- (cheat=1 when its qc>0); in a run started with qcMode=0 (the default
    -- UI path and Task 8's Exec.Start(q, 0)) Start must still derive
    -- cheatBoundary > 0 for that caster, or the BFBTCH apply/strip block in
    -- _ProcessCasterEntry never engages. Party entries carry no cheat flag
    -- under qcMode=0, so their boundary stays 0 (party-inert). Synthetic
    -- Start: _BuildQueue and _ProcessCasterEntry stubbed — no engine action
    -- is ever queued (Watchdog-phase pattern). Checks are asserted AFTER the
    -- restore so their output lands in the suite log, not the exec log that
    -- Start opens.
    if BfBot.Exec.GetState() == "running" then
        _warning("exec currently running; skipping cheat-boundary checks")
    else
        local savedBuild   = BfBot.Exec._BuildQueue
        local savedProcess = BfBot.Exec._ProcessCasterEntry
        local saved = {
            state        = BfBot.Exec._state,
            casters      = BfBot.Exec._casters,
            active       = BfBot.Exec._activeCasters,
            log          = BfBot.Exec._log,
            castCount    = BfBot.Exec._castCount,
            skipCount    = BfBot.Exec._skipCount,
            total        = BfBot.Exec._totalEntries,
            qcMode       = BfBot.Exec._qcMode,
            lastProgress = BfBot.Exec._lastProgressGameTime,
        }
        local res = {}
        local ok7, err7 = pcall(function()
            local function mkE(ref, name, cheat, resref)
                return { casterRef = ref, casterName = name, resref = resref,
                         spellName = resref, targetObj = "Myself",
                         targetName = name, splstates = {}, isAoE = false,
                         cheat = cheat }
            end
            local pRef = { kind = "party", slot = 0 }
            local sRef = { kind = "summon", oid = 424242, name = "CLONESTUB" }
            BfBot.Exec._BuildQueue = function()
                return {
                    ["p0"]      = { mkE(pRef, "PartyStub", false, "XXPART1"),
                                    mkE(pRef, "PartyStub", false, "XXPART2") },
                    ["s424242"] = { mkE(sRef, "CloneStub", 1, "XXSUMM1"),
                                    mkE(sRef, "CloneStub", 1, "XXSUMM2") },
                }, 4
            end
            BfBot.Exec._ProcessCasterEntry = function() end
            res.startOk = BfBot.Exec.Start({ { synthetic = 1 } }, 0)  -- qcMode 0
            local sRec = BfBot.Exec._casters["s424242"]
            local pRec = BfBot.Exec._casters["p0"]
            res.sBoundary = sRec and sRec.cheatBoundary
            res.pBoundary = pRec and pRec.cheatBoundary
            -- Pure helper contract (the factored-out derivation itself;
            -- errors here on pre-fix code where the helper doesn't exist).
            res.h1 = BfBot.Exec._DeriveCheatBoundary({ { cheat = 1 }, { cheat = 0 } })
            res.h2 = BfBot.Exec._DeriveCheatBoundary({ { cheat = false }, { cheat = true } })
            res.h3 = BfBot.Exec._DeriveCheatBoundary({})
        end)
        -- Restore OUTSIDE the pcall: stubs, exec state, and the suite's log
        -- handle (Start switched the open handle to the exec log).
        if BfBot.Apz and type(BfBot.Apz.Restore) == "function" then
            pcall(BfBot.Apz.Restore, "test cleanup")
        end
        BfBot.Exec._BuildQueue           = savedBuild
        BfBot.Exec._ProcessCasterEntry   = savedProcess
        BfBot.Exec._state                = saved.state
        BfBot.Exec._casters              = saved.casters
        BfBot.Exec._activeCasters        = saved.active
        BfBot.Exec._log                  = saved.log
        BfBot.Exec._castCount            = saved.castCount
        BfBot.Exec._skipCount            = saved.skipCount
        BfBot.Exec._totalEntries         = saved.total
        BfBot.Exec._qcMode               = saved.qcMode
        BfBot.Exec._lastProgressGameTime = saved.lastProgress
        if BfBot._OpenLogAppend then BfBot._OpenLogAppend(BfBot._logFile) end
        if not ok7 then _nok("cheat-boundary block errored: " .. tostring(err7)) end
        _check(res.startOk == true, "synthetic Start accepted the stubbed queue")
        _check(type(res.sBoundary) == "number" and res.sBoundary > 0,
            "qcMode=0: summon caster with cheat=1 entries derives boundary > 0 (got "
            .. tostring(res.sBoundary) .. ")")
        _check(res.pBoundary == 0,
            "qcMode=0: party caster stays boundary 0 (party-inert, got "
            .. tostring(res.pBoundary) .. ")")
        _check(res.h1 == 1 and res.h2 == 2 and res.h3 == 0,
            "_DeriveCheatBoundary: highest cheat index wins, none -> 0 (got "
            .. tostring(res.h1) .. "/" .. tostring(res.h2) .. "/"
            .. tostring(res.h3) .. ")")
    end

    -- [7.9] Per-character builder puppet-lock (review M2): the Cast-
    -- Character button builds through
    -- BuildQueueForCharacter, which previously let a Project-Image owner
    -- queue probe-verified zombie casts. Same policy as the preset builder.
    -- Fully synthetic for determinism on the shared save: the scan is
    -- stubbed to a one-spell castable set (so the leader's REAL preset-1
    -- content — tied priorities, an actual Project Image — can't skew the
    -- build), descriptor collection is stubbed, and the synthetic PI
    -- descriptor rides the leader's own object id. Save/restore OUTSIDE
    -- the pcall, asserted.
    if leader then
        local leaderName = BfBot._GetName(leader)
        local pre1 = BfBot.Persist.GetPreset(leader, 1)
        if not pre1 or type(pre1.spells) ~= "table" then
            _warning("no preset 1 on the leader for per-char puppet-lock checks")
        else
            local savedCollect  = BfBot.Persist._CollectLiveCloneDescriptors
            local savedScan     = BfBot.Scan.GetCastableSpells
            local savedSpellCfg = pre1.spells.XXTSTA  -- restore EXACTLY (nil or table)
            local ok7, err7 = pcall(function()
                pre1.spells.XXTSTA = { on = 1, tgt = "s", pri = 1, rep = 5 }
                BfBot.Scan.GetCastableSpells = function()
                    return { XXTSTA = { count = 1, name = "Armor",
                                        durCat = "long" } }
                end

                -- (b) Control: no live clones -> queue builds; exactly the
                -- one synthetic entry, ride-alongs stripped.
                BfBot.Persist._CollectLiveCloneDescriptors = function() return {} end
                local qc, qcErr = BfBot.Persist.BuildQueueForCharacter(0, 1)
                _check(qc ~= nil and #qc == 1,
                    "control build returns the one entry (n=" .. tostring(qc and #qc)
                    .. " err=" .. tostring(qcErr) .. ")")
                local e1 = qc and qc[1]
                _check(e1 ~= nil and e1.caster == 0 and e1.spell == "XXTSTA"
                    and e1.target == "self" and e1.durCat == "long"
                    and e1.rep == 5,
                    "control build: entry fields include normalized rep=5")
                _check(e1 ~= nil and e1.spellName == nil and e1.pri == nil,
                    "control build: spellName/pri ride-alongs stripped")

                -- (a) Live PI clone owned by this caster -> ALL entries
                -- skipped, build nil, skip recorded via _LogBuildSkips.
                BfBot.Persist._CollectLiveCloneDescriptors = function()
                    return { { cloneType = 2, ownerOid = leader.m_id,
                               ownerName = leaderName } }
                end
                local logBefore = #BfBot.Exec._log
                local qa, qaReason = BfBot.Persist.BuildQueueForCharacter(0, 1)
                local skipSeen = false
                for i = logBefore + 1, #BfBot.Exec._log do
                    local le = BfBot.Exec._log[i]
                    if le and le.type == "SKIP" and type(le.msg) == "string"
                        and le.msg:find("puppet-locked by Project Image", 1, true) then
                        skipSeen = true
                    end
                end
                _check(qa == nil, "PI-locked owner: per-char build returns nil")
                _check(qaReason == "reason.queue.project_image_locked",
                    "PI-locked owner: stable project-image reason code (got "
                    .. tostring(qaReason) .. ")")
                _check(skipSeen, "PI-locked owner: skip recorded via _LogBuildSkips")

                -- (b') No descriptors again: output unchanged vs the control
                -- build (same count + same entry fields).
                BfBot.Persist._CollectLiveCloneDescriptors = function() return {} end
                local qc2 = BfBot.Persist.BuildQueueForCharacter(0, 1)
                local e2 = qc2 and qc2[1]
                _check(qc ~= nil and qc2 ~= nil and #qc2 == #qc
                    and e1 ~= nil and e2 ~= nil
                    and e2.caster == e1.caster and e2.spell == e1.spell
                    and e2.target == e1.target and e2.durCat == e1.durCat,
                    "no descriptors: output unchanged vs control build")
            end)
            -- Restore OUTSIDE the pcall (stubs + the leader's preset-1
            -- entry), then assert — never leave synthetic config behind.
            BfBot.Persist._CollectLiveCloneDescriptors = savedCollect
            BfBot.Scan.GetCastableSpells = savedScan
            pre1.spells.XXTSTA = savedSpellCfg
            if not ok7 then
                _nok("per-char puppet-lock block errored: " .. tostring(err7))
            end
            _check(BfBot.Persist._CollectLiveCloneDescriptors == savedCollect
                and BfBot.Scan.GetCastableSpells == savedScan
                and pre1.spells.XXTSTA == savedSpellCfg,
                "cleanup: stubs restored + synthetic preset-1 entry removed")
        end
    else
        _nok("no leader sprite in slot 0 for per-char puppet-lock checks")
    end

    -- [7.10] Summon's own chain can self-lock (review N6): a clone preset
    -- seeded from a PI-enabled owner includes Project Image, and a clone
    -- casting PI engine-locks ITSELF (zombie tail + watchdog stall).
    -- BuildQueueForSummon must apply rule 2 (trailing-entry drop) to the
    -- summon's own chain; rule 1 does NOT apply (a clone is not a party
    -- owner). Scan is stubbed to a synthetic castable set whose middle
    -- entry carries structural Project Image identity and a localized name.
    if leader then
        local leaderName = BfBot._GetName(leader)
        local savedScan = BfBot.Scan.GetCastableSpells
        local ok7, err7 = pcall(function()
            local sp = BfBot.Persist.GetSummonPreset("test:fake", 1)
            sp.spells = {
                XXTSTA = { on = 1, tgt = "s", pri = 1 },
                XXTSTP = { on = 1, tgt = "s", pri = 2, rep = 5 },
                XXTSTB = { on = 1, tgt = "s", pri = 3 },
            }
            BfBot.Scan.GetCastableSpells = function()
                return {
                    XXTSTA = { count = 1, name = "Armor",         durCat = "long"  },
                    XXTSTP = { count = 1, name = "Abbild", durCat = "short",
                        isProjectImage = 1 },
                    XXTSTB = { count = 1, name = "Blur",          durCat = "long"  },
                }
            end
            -- No sprite field: the builder must fresh-resolve from oid+name
            -- (review M3 — caller-supplied sprites are never dereferenced).
            local fake = { oid = leader.m_id, name = leaderName,
                           kind = "summon", identity = "test:fake" }
            local logBefore = #BfBot.Exec._log
            local q = BfBot.Persist.BuildQueueForSummon(fake, 1)
            _check(q ~= nil and #q == 2,
                "summon chain: trailing entry after PI dropped (got "
                .. tostring(q and #q) .. " of 3)")
            _check(q ~= nil and q[1] ~= nil and q[1].spell == "XXTSTA"
                and q[2] ~= nil and q[2].spell == "XXTSTP",
                "summon chain: pre-PI entry + the PI cast itself retained")
            _check(q ~= nil and q[2] ~= nil and q[2].rep == 1
                and sp.spells.XXTSTP.rep == 5,
                "summon chain: retained PI forced to rep=1 without config mutation")
            local stripOk = true
            for _, e in ipairs(q or {}) do
                if e.spellName ~= nil or e.pri ~= nil then stripOk = false end
            end
            _check(stripOk, "summon chain: spellName/pri ride-alongs stripped")
            local skipSeen = false
            for i = logBefore + 1, #BfBot.Exec._log do
                local le = BfBot.Exec._log[i]
                if le and le.type == "SKIP" and type(le.msg) == "string"
                    and le.msg:find("entries after Project Image skipped", 1, true) then
                    skipSeen = true
                end
            end
            _check(skipSeen, "summon chain: rule-2 skip recorded")
        end)
        -- Restore OUTSIDE the pcall (scan stub + synthetic identity), assert.
        BfBot.Scan.GetCastableSpells = savedScan
        local pc = BfBot.Persist._GetProtagonistConfig()
        local pcs = pc and type(pc.summons) == "table" and pc.summons or nil
        if pcs then pcs["test:fake"] = nil end
        if not ok7 then _nok("summon self-lock block errored: " .. tostring(err7)) end
        _check(BfBot.Scan.GetCastableSpells == savedScan
            and pcs ~= nil and pcs["test:fake"] == nil,
            "cleanup: scan stub restored + test:fake identity removed")
    else
        _nok("no leader sprite in slot 0 for summon self-lock checks")
    end

    -- ---- Task 13: conservative multiplayer gate for summons ----
    -- BfBot.Mp.IsSummonLocallyControlled(summonEntry): SP → always true
    -- (short-circuit precedes ANY entry inspection/resolution); an
    -- ESTABLISHED MP session → fail-closed ownership rule: a clone summon
    -- follows its OWNER's control, an ownerless summon is host-only (the
    -- machine controlling portrait slot 0). IsLocallyControlled must never
    -- run on a SUMMON sprite (verified hazard: its GetCharacterIndex
    -- failure path degrades to TRUE for non-party sprites in MP auto mode).

    -- [13.1] Contract + SP short-circuit order.
    P("")
    P("  [13] Conservative multiplayer gate (IsSummonLocallyControlled)")
    _check(type(BfBot.Mp.IsSummonLocallyControlled) == "function",
        "IsSummonLocallyControlled is a function")
    _check(type(BfBot.Mp._IsMpSession) == "function",
        "_IsMpSession detection helper is a function")
    do
        local ok13, err13 = pcall(function()
            _check(BfBot.Mp._IsMpSession() == false,
                "suite runs single-player (_IsMpSession() == false)")
            -- Short-circuit ORDER proof: an unresolvable (bogus-oid) entry
            -- still returns true in SP — resolution is never touched.
            _check(BfBot.Mp.IsSummonLocallyControlled(
                { oid = 999999999, name = "ZZZ_NO_SUCH" }) == true,
                "SP: bogus-oid entry → true (short-circuit precedes resolution)")
            _check(BfBot.Mp.IsSummonLocallyControlled(nil) == true,
                "SP: nil entry → true (entry never inspected in SP)")
        end)
        if not ok13 then _nok("[13.1] SP block errored: " .. tostring(err13)) end
    end

    -- [13.2] MP branches — _IsMpSession stubbed true (no live MP session in
    -- the suite); save/restore OUTSIDE the pcall. IsLocallyControlled keeps
    -- its own independent connection-flag read, so under this stub it still
    -- reports live-SP truth — every branch assert below therefore checks
    -- AGREEMENT with IsLocallyControlled on the owner/slot-0 sprite (the
    -- actual rule) instead of hardcoding true/false.
    if leader then
        local leaderName = BfBot._GetName(leader)
        local savedMp = BfBot.Mp._IsMpSession
        local savedResolve = BfBot.Exec._ResolveCaster
        local ok13, err13 = pcall(function()
            BfBot.Mp._IsMpSession = function() return true end

            -- Fail-closed guards.
            _check(BfBot.Mp.IsSummonLocallyControlled(nil) == false,
                "MP: nil entry → false (fail-closed)")
            _check(BfBot.Mp.IsSummonLocallyControlled(
                { oid = 999999999, name = "ZZZ_NO_SUCH" }) == false,
                "MP: unresolvable entry → false (fail-closed)")

            -- OWNERLESS branch (host heuristic) via leader-as-fake-summon:
            -- the leader resolves through the summon resolver and is not a
            -- copy, so the host-heuristic path runs.
            local okCp, cp = pcall(function() return leader.m_nCopyParent end)
            _check(okCp and cp == -1,
                "leader is no clone (m_nCopyParent == -1) → ownerless branch")
            local direct = BfBot.Mp.IsLocallyControlled(
                EEex_Sprite_GetInPortrait(0)) and true or false
            local viaGate = BfBot.Mp.IsSummonLocallyControlled(
                { oid = leader.m_id, name = leaderName }) and true or false
            _check(viaGate == direct,
                "MP ownerless: gate agrees with IsLocallyControlled(slot 0) ("
                .. tostring(direct) .. ")")

            -- CLONE branch: no live clone exists during the suite, so the
            -- resolver is stubbed to return a minimal sprite stand-in whose
            -- m_nCopyParent is the REAL leader's oid. This honestly covers
            -- owner-oid extraction → owner resolution → party-membership
            -- check → IsLocallyControlled(owner) delegation. NOT covered
            -- here (2-machine-session-only, tracked on issue #19): real
            -- clone userdata reads and true cross-machine ownership of the
            -- delegated IsLocallyControlled result.
            BfBot.Exec._ResolveCaster = function(ref)
                if ref and ref.kind == "summon" and ref.oid == 4711 then
                    return { m_nCopyParent = leader.m_id }
                end
                return savedResolve(ref)
            end
            local viaClone = BfBot.Mp.IsSummonLocallyControlled(
                { oid = 4711, name = "FakePI" }) and true or false
            _check(viaClone == direct,
                "MP clone: gate agrees with IsLocallyControlled(owner) ("
                .. tostring(direct) .. ")")

            -- CLONE branch, owner unresolvable → fail closed.
            BfBot.Exec._ResolveCaster = function(ref)
                if ref and ref.kind == "summon" and ref.oid == 4711 then
                    return { m_nCopyParent = 999999998 }
                end
                return savedResolve(ref)
            end
            _check(BfBot.Mp.IsSummonLocallyControlled(
                { oid = 4711, name = "FakePI" }) == false,
                "MP clone: owner gone → false (fail-closed)")
        end)
        BfBot.Mp._IsMpSession = savedMp
        BfBot.Exec._ResolveCaster = savedResolve
        if not ok13 then _nok("[13.2] MP block errored: " .. tostring(err13)) end
        _check(BfBot.Mp._IsMpSession == savedMp
            and BfBot.Exec._ResolveCaster == savedResolve,
            "cleanup: _IsMpSession + _ResolveCaster stubs restored")
    else
        _nok("no leader sprite in slot 0 for MP gate checks")
    end

    -- [13.3] Seam: _SummonPassesMpRule routes through the Task-13 gate and
    -- propagates its verdict (coerced to a plain boolean).
    do
        -- Live SP end-to-end: the real gate short-circuits true.
        local okSp, spRes = pcall(BfBot.Persist._SummonPassesMpRule,
            { oid = 999999999, name = "ZZZ_NO_SUCH" })
        _check(okSp and spRes == true,
            "seam SP: _SummonPassesMpRule true via the real gate")

        local savedGate = BfBot.Mp.IsSummonLocallyControlled
        local sawEntry = nil
        local sentinel = { oid = 1, name = "SENTINEL" }
        BfBot.Mp.IsSummonLocallyControlled = function(e)
            sawEntry = e
            return false
        end
        local okF, resF = pcall(BfBot.Persist._SummonPassesMpRule, sentinel)
        BfBot.Mp.IsSummonLocallyControlled = function() return true end
        local okT, resT = pcall(BfBot.Persist._SummonPassesMpRule, sentinel)
        BfBot.Mp.IsSummonLocallyControlled = savedGate
        _check(okF and resF == false and sawEntry == sentinel,
            "seam: the entry table reaches the gate; false propagates")
        _check(okT and resT == true, "seam: true propagates")
        _check(BfBot.Mp.IsSummonLocallyControlled == savedGate,
            "cleanup: gate stub restored")
    end

    -- ---- Task 10: Summons view UI — pure bits only (page math, label
    -- composition, list-model copy/filter semantics, view state machine,
    -- build-skip surfacing). Interactive clicks are user-checkpoint
    -- territory and deliberately NOT faked here.
    P("")
    P("  [T10] Summons view — page math, labels, list model, view state")

    -- [T10.1] _SummonPageSlice: sizes + page clamping (6 per page)
    do
        local ok10, err10 = pcall(function()
            local function mk(n)
                local l = {}
                for i = 1, n do
                    l[i] = { oid = i, name = "N" .. i, identity = "id" .. i }
                end
                return l
            end
            local s, p, pc = BfBot.UI._SummonPageSlice({}, 1)
            _check(#s == 0 and p == 1 and pc == 1,
                "slice: empty list → 0 items, page 1/1")
            s, p, pc = BfBot.UI._SummonPageSlice(mk(1), 1)
            _check(#s == 1 and pc == 1, "slice: 1 item → 1 item, 1 page")
            s, p, pc = BfBot.UI._SummonPageSlice(mk(6), 1)
            _check(#s == 6 and pc == 1, "slice: 6 items → one full page")
            s, p, pc = BfBot.UI._SummonPageSlice(mk(7), 1)
            _check(#s == 6 and pc == 2, "slice: 7 items page 1 → 6 of 2 pages")
            s, p, pc = BfBot.UI._SummonPageSlice(mk(7), 2)
            _check(#s == 1 and s[1].oid == 7, "slice: 7 items page 2 → item 7")
            s, p, pc = BfBot.UI._SummonPageSlice(mk(12), 2)
            _check(#s == 6 and pc == 2 and s[1].oid == 7 and s[6].oid == 12,
                "slice: 12 items page 2 → items 7..12")
            s, p, pc = BfBot.UI._SummonPageSlice(mk(13), 3)
            _check(#s == 1 and pc == 3 and s[1].oid == 13,
                "slice: 13 items page 3 → item 13 of 3 pages")
            s, p = BfBot.UI._SummonPageSlice(mk(13), 0)
            _check(p == 1 and s[1].oid == 1, "slice: page 0 clamps to 1")
            s, p = BfBot.UI._SummonPageSlice(mk(13), 99)
            _check(p == 3 and s[1].oid == 13, "slice: page 99 clamps to last")
        end)
        if not ok10 then
            _nok("[T10.1] page-slice block errored: " .. tostring(err10))
        end
    end

    -- [T10.2] _SummonTabLabel composition (clone possessive vs plain summon)
    do
        local ok10, err10 = pcall(function()
            _check(BfBot.UI._SummonTabLabel({ kind = "clone",
                ownerName = "Imoen", cloneType = 2, name = "Imoen" })
                == "Imoen's Image", "label: PI clone → owner-possessive Image")
            _check(BfBot.UI._SummonTabLabel({ kind = "clone",
                ownerName = "Imoen", cloneType = 3, name = "Imoen" })
                == "Imoen's Simulacrum", "label: Sim clone → Simulacrum")
            _check(BfBot.UI._SummonTabLabel({ kind = "clone",
                identity = "clone:Edwin", cloneType = 2, name = "Edwin" })
                == "Edwin's Image",
                "label: owner derived from identity when ownerName absent")
            _check(BfBot.UI._SummonTabLabel({ kind = "clone", name = "Copy",
                identity = "name:copy" }) == "Copy",
                "label: ownerless clone falls back to its name")
            _check(BfBot.UI._SummonTabLabel({ kind = "summon", name = "Deva",
                identity = "deva" }) == "Deva",
                "label: plain summon is its name")
        end)
        if not ok10 then
            _nok("[T10.2] tab-label block errored: " .. tostring(err10))
        end
    end

    -- [T10.3] _BuildSummonListModel: cache-owned input copied (hand-off 5),
    -- nameless entries refused (hand-off 3), no sprite userdata carried.
    do
        local ok10, err10 = pcall(function()
            local raw = {
                { oid = 1, name = "Deva", identity = "deva", kind = "summon" },
                { oid = 2, name = "", identity = "x", kind = "summon" },
                { oid = 3, name = "Imoen", identity = "clone:Imoen",
                  kind = "clone", ownerName = "Imoen", cloneType = 2,
                  sprite = {} },
            }
            local model = BfBot.UI._BuildSummonListModel(raw)
            _check(#model == 2, "model: nameless entry filtered (2 of 3 kept)")
            _check(model[1] ~= raw[1] and model[2] ~= raw[3],
                "model: entries are copies, not aliases")
            _check(model[2].sprite == nil,
                "model: entries never carry the sprite field")
            model[1].name = "MUTATED"
            _check(raw[1].name == "Deva",
                "model: mutating the model leaves scanner tables untouched")
            _check(model[2].ownerName == "Imoen" and model[2].cloneType == 2
                and model[2].identity == "clone:Imoen",
                "model: clone fields copied through")
            local empty = BfBot.UI._BuildSummonListModel(nil)
            _check(type(empty) == "table" and #empty == 0,
                "model: nil input → empty model")
        end)
        if not ok10 then
            _nok("[T10.3] list-model block errored: " .. tostring(err10))
        end
    end

    -- [T10.4] View state machine: identity-stable reselect (never by row
    -- index), SetChar forces party view (hand-off 1), view-aware labels
    -- (hand-off 2). Save/restore ALL touched UI state OUTSIDE the pcall.
    do
        local savedView = BfBot.UI._view
        local savedSlot = BfBot.UI._charSlot
        local savedList = BfBot.UI._summonList
        local savedPage = BfBot.UI._summonPage
        local savedSel  = BfBot.UI._summonSel
        local ok10, err10 = pcall(function()
            BfBot.UI._summonList = {
                { oid = 11, name = "A", identity = "cre:a" },
                { oid = 12, name = "B", identity = "cre:b" },
            }
            BfBot.UI._summonSel = { oid = 12, name = "B", identity = "cre:b" }
            -- List refresh reordered the entries: selection must survive
            BfBot.UI._summonList = {
                { oid = 12, name = "B", identity = "cre:b" },
                { oid = 11, name = "A", identity = "cre:a" },
            }
            BfBot.UI._ReselectSummon()
            local sel = BfBot.UI._SelectedSummon()
            _check(sel ~= nil and sel.oid == 12 and sel.name == "B",
                "reselect: survives reorder via oid+name (not row index)")
            -- Respawned "same" summon: identity fallback picks the new oid
            BfBot.UI._summonList = {
                { oid = 99, name = "B2", identity = "cre:b" },
            }
            BfBot.UI._ReselectSummon()
            sel = BfBot.UI._SelectedSummon()
            _check(sel ~= nil and sel.oid == 99,
                "reselect: identity fallback for a respawned summon")
            -- Selection gone entirely → first live entry
            BfBot.UI._summonSel = { oid = 1000, name = "ZZ", identity = "zz" }
            BfBot.UI._summonList = { { oid = 5, name = "C", identity = "cre:c" } }
            BfBot.UI._ReselectSummon()
            sel = BfBot.UI._SelectedSummon()
            _check(sel ~= nil and sel.oid == 5,
                "reselect: vanished selection → first entry")
            -- Empty list → no selection, page resets
            BfBot.UI._summonList = {}
            BfBot.UI._ReselectSummon()
            _check(BfBot.UI._SelectedSummon() == nil
                and BfBot.UI._summonPage == 1,
                "reselect: empty list → no selection, page 1")

            -- Review MINOR-5: one owner can have BOTH a Project Image and a
            -- Simulacrum alive — they share identity "clone:<owner>". When
            -- the exact oid is gone (expired + resummoned), the identity
            -- fallback must prefer the entry matching the previously
            -- selected clone TYPE, not silently jump to the other type.
            BfBot.UI._summonList = {
                { oid = 21, name = "COPY", identity = "clone:Imoen",
                  kind = "clone", cloneType = 2 },
                { oid = 22, name = "COPY", identity = "clone:Imoen",
                  kind = "clone", cloneType = 3 },
            }
            BfBot.UI._summonSel = { oid = 99, name = "COPY",
                identity = "clone:Imoen", cloneType = 3 }
            BfBot.UI._ReselectSummon()
            sel = BfBot.UI._summonSel
            _check(sel ~= nil and sel.oid == 22 and sel.cloneType == 3,
                "reselect: identity fallback prefers the matching clone type")
            -- The Sim vanished entirely → plain identity fallback (the PI)
            BfBot.UI._summonList = {
                { oid = 21, name = "COPY", identity = "clone:Imoen",
                  kind = "clone", cloneType = 2 },
            }
            BfBot.UI._ReselectSummon()
            sel = BfBot.UI._summonSel
            _check(sel ~= nil and sel.oid == 21,
                "reselect: no type match → first identity match")

            -- Hand-off 1: clicking a portrait tab always leaves summons view
            BfBot.UI._view = "summons"
            BfBot.UI.SetChar(savedSlot)
            _check(BfBot.UI._view == "party", "SetChar forces party view")

            -- Hand-off 2: view-aware labels/selection
            _check(BfBot.UI._CastCharLabel() ~= "Cast (this summon)",
                "party view: cast-char label is per-character")
            BfBot.UI._view = "summons"
            _check(BfBot.UI._CastCharLabel() == "Cast (this summon)",
                "summons view: cast-char label is 'Cast (this summon)'")
            _check(BfBot.UI._IsCharSelected(savedSlot) == false,
                "summons view: no portrait tab reads as selected")
            _check(BfBot.UI._IsPartyView() == false
                and BfBot.UI._ViewBtnLabel() == "Party",
                "summons view: toggle button offers 'Party'")
            BfBot.UI._view = "party"
            _check(BfBot.UI._IsPartyView() == true
                and BfBot.UI._ViewBtnLabel() == "Summons",
                "party view: toggle button offers 'Summons'")
        end)
        BfBot.UI._view = savedView
        BfBot.UI._charSlot = savedSlot
        BfBot.UI._summonList = savedList
        BfBot.UI._summonPage = savedPage
        BfBot.UI._summonSel = savedSel
        if not ok10 then
            _nok("[T10.4] view-state block errored: " .. tostring(err10))
        end
        _check(BfBot.UI._view == savedView
            and BfBot.UI._charSlot == savedSlot
            and BfBot.UI._summonList == savedList,
            "cleanup: view state restored")
        BfBot.UI._Refresh()  -- re-sync UI globals with live state
    end

    -- [T10.5] Build-skip surfacing (hand-off 4): _LogBuildSkips accumulates
    -- messages for the panel; DrainBuildSkips hands them over exactly once.
    -- Review MINOR-1/2: _SurfaceBuildSkips appends to the IN-MEMORY panel
    -- log only (the builders already wrote the file line — a second
    -- _LogEntry would double it), and a refused Start discards pending
    -- skips instead of replaying them into the previous run's panel log.
    -- Stubs + exec state saved/restored OUTSIDE the pcall ([7.8] pattern).
    do
        local savedLogEntry = BfBot.Exec._LogEntry
        local savedLog      = BfBot.Exec._log
        local savedState    = BfBot.Exec._state
        local ok10, err10 = pcall(function()
            _check(type(BfBot.Persist.DrainBuildSkips) == "function",
                "DrainBuildSkips is a function")
            BfBot.Persist.DrainBuildSkips()  -- discard earlier phases' skips
            BfBot.Persist._LogBuildSkips({
                { msg = "T10 skip one" }, { msg = "T10 skip two" } })
            local msgs = BfBot.Persist.DrainBuildSkips()
            _check(type(msgs) == "table" and #msgs == 2
                and msgs[1] == "T10 skip one" and msgs[2] == "T10 skip two",
                "builder skips accumulate for the panel and drain in order")
            local again = BfBot.Persist.DrainBuildSkips()
            _check(type(again) == "table" and #again == 0,
                "drain empties the pending list")

            -- MINOR-1: surfacing must not write the log FILE a second time.
            -- _LogEntry (file + memory) is stubbed to a counter; the fixed
            -- surface inserts straight into the in-memory log, mirroring
            -- _LogEntry's { type, msg } entry shape (the GetLog/panel
            -- contract).
            local fileWrites = 0
            BfBot.Exec._LogEntry = function() fileWrites = fileWrites + 1 end
            BfBot.Exec._log = {}
            table.insert(BfBot.Persist._pendingSkips, "T10 surfaced skip")
            BfBot.UI._SurfaceBuildSkips()
            _check(fileWrites == 0,
                "surface: no second file write via _LogEntry")
            local le = BfBot.Exec._log[1]
            _check(#BfBot.Exec._log == 1 and type(le) == "table"
                and le.type == "SKIP" and le.msg == "T10 surfaced skip",
                "surface: in-memory entry matches the _LogEntry shape")
            _check(#BfBot.Persist.DrainBuildSkips() == 0,
                "surface: drains the pending list")
            BfBot.Exec._LogEntry = savedLogEntry

            -- MINOR-2: a refused Start (already running) must leave the
            -- previous run's panel log untouched and discard the pending
            -- skips (they were file-logged at build time — nothing lost).
            if savedState == "running" then
                error("exec is running — refused-Start check needs idle state")
            end
            BfBot.Exec._log = { { type = "INFO", msg = "previous run line" } }
            BfBot.Exec._state = "running"
            table.insert(BfBot.Persist._pendingSkips, "T10 refused skip")
            local started = BfBot.UI._StartRun({ { synthetic = 1 } }, 0)
            _check(started == false, "refused Start returns false")
            _check(#BfBot.Exec._log == 1
                and BfBot.Exec._log[1].msg == "previous run line",
                "refused Start: previous panel log untouched")
            _check(#BfBot.Persist.DrainBuildSkips() == 0,
                "refused Start: pending skips discarded")
        end)
        BfBot.Exec._LogEntry = savedLogEntry
        BfBot.Exec._log      = savedLog
        BfBot.Exec._state    = savedState
        BfBot.Persist.DrainBuildSkips()  -- never strand synthetic skips
        if not ok10 then
            _nok("[T10.5] skip-surface block errored: " .. tostring(err10))
        end
    end

    -- [T10.6] Summons-view Quick Cast cache (review MINOR-4): the bbQC
    -- button's `text lua`/`text color lua` run EVERY frame — in summons
    -- view they must read the cached BfBot.UI._summonQc instead of
    -- re-resolving _SelectedSummon → PeekSummonPreset → protagonist config
    -- per frame. _RefreshSummonsView and CycleQuickCast keep it fresh.
    -- Fully synthetic identity on the protagonist config; purged +
    -- asserted OUTSIDE the pcall ([7.1] pattern).
    do
        local savedView = BfBot.UI._view
        local savedList = BfBot.UI._summonList
        local savedSel  = BfBot.UI._summonSel
        local savedQc   = BfBot.UI._summonQc
        local savedIdx  = BfBot.UI._presetIdx
        local savedPeek = BfBot.Persist.PeekSummonPreset
        local savedGetPref = BfBot.Persist.GetPref
        local ok10, err10 = pcall(function()
            -- This fixture exercises the normal-mode QC cache. Acceleration
            -- intentionally suspends QC; do not inherit the user's speed
            -- choice or write it to INI while testing this separate contract.
            BfBot.Persist.GetPref = function(key, ...)
                if key == "FastForward" then return 1 end
                return savedGetPref(key, ...)
            end
            local preset = BfBot.Persist.GetSummonPreset("test:qccache", 1)
            if not preset then error("no protagonist config for qc-cache checks") end
            preset.qc = 0
            BfBot.UI._view = "summons"
            BfBot.UI._presetIdx = 1
            BfBot.UI._summonList = {
                { oid = 31, name = "QCCACHE", identity = "test:qccache" } }
            BfBot.UI._summonSel = {
                oid = 31, name = "QCCACHE", identity = "test:qccache" }
            BfBot.UI._UpdateSummonQc()
            _check(BfBot.UI._summonQc == 0
                and BfBot.UI._ViewQuickCast() == 0,
                "qc cache: refresh computes the preset's qc; view reads cache")
            BfBot.UI.CycleQuickCast()
            _check(preset.qc == 1 and BfBot.UI._summonQc == 1
                and BfBot.UI._ViewQuickCast() == 1,
                "qc cache: CycleQuickCast writes preset AND cache")
            -- The per-frame read must never touch the config: poison Peek
            -- and confirm _ViewQuickCast still answers from the cache.
            BfBot.Persist.PeekSummonPreset = function()
                error("per-frame read resolved config")
            end
            local okRead, qcRead = pcall(BfBot.UI._ViewQuickCast)
            BfBot.Persist.PeekSummonPreset = savedPeek
            _check(okRead == true and qcRead == 1,
                "qc cache: per-frame read never re-resolves config")
            -- No selection → cache clears (label falls back to Off)
            BfBot.UI._summonSel = nil
            BfBot.UI._UpdateSummonQc()
            _check(BfBot.UI._summonQc == nil,
                "qc cache: no selection clears the cache")
        end)
        BfBot.Persist.PeekSummonPreset = savedPeek
        BfBot.Persist.GetPref = savedGetPref
        BfBot.UI._view = savedView
        BfBot.UI._summonList = savedList
        BfBot.UI._summonSel = savedSel
        BfBot.UI._summonQc = savedQc
        BfBot.UI._presetIdx = savedIdx
        -- Purge the synthetic identity OUTSIDE the pcall ([7.1] pattern)
        local pc = BfBot.Persist._GetProtagonistConfig()
        local pcs = pc and type(pc.summons) == "table" and pc.summons or nil
        if pcs then pcs["test:qccache"] = nil end
        _check(pcs ~= nil and pcs["test:qccache"] == nil
            and BfBot.Persist.PeekSummonPreset("test:qccache", 1) == nil
            and BfBot.Persist.GetPref == savedGetPref,
            "cleanup: test:qccache identity purged and preferences restored")
        if not ok10 then
            _nok("[T10.6] qc-cache block errored: " .. tostring(err10))
        end
    end

    -- ---- Task 11: late-join listener (summons spawning mid-run) ----
    -- Factored handler BfBot.Exec._OnSpriteLoaded is the registered
    -- listener's whole body (M_BfBot registers a thin namespace-resolving
    -- wrapper); guards are cheap-first in the plan-mandated order and the
    -- work runs inside a CHECKED pcall (a structurally broken listener must
    -- WARN every fire, never silently disable late-join).
    P("")
    P("  [11] Late-join listener (mid-run summon attach)")

    -- [11.1] Start records the run's preset; raw/console Starts leave it
    -- nil (late-join inert); _HardReset clears it. Start and _HardReset
    -- must also clear a pre-seeded _pendingLateJoin — Start BEFORE the
    -- first chain kick (a stale oid from a previous run must never attach
    -- to the new one). Synthetic Start ([7.8] pattern): _BuildQueue +
    -- _ProcessCasterEntry stubbed, save/restore OUTSIDE the pcall, checks
    -- asserted after the restore.
    if BfBot.Exec.GetState() == "running" then
        _warning("exec currently running; skipping late-join checks")
    else
        local savedBuild   = BfBot.Exec._BuildQueue
        local savedProcess = BfBot.Exec._ProcessCasterEntry
        local saved = {
            state        = BfBot.Exec._state,
            casters      = BfBot.Exec._casters,
            active       = BfBot.Exec._activeCasters,
            log          = BfBot.Exec._log,
            castCount    = BfBot.Exec._castCount,
            skipCount    = BfBot.Exec._skipCount,
            total        = BfBot.Exec._totalEntries,
            qcMode       = BfBot.Exec._qcMode,
            lastProgress = BfBot.Exec._lastProgressGameTime,
            runPreset    = BfBot.Exec._runPresetIdx,
            pending      = BfBot.Exec._pendingLateJoin,
        }
        local function _restoreExec11()
            BfBot.Exec._BuildQueue           = savedBuild
            BfBot.Exec._ProcessCasterEntry   = savedProcess
            BfBot.Exec._state                = saved.state
            BfBot.Exec._casters              = saved.casters
            BfBot.Exec._activeCasters        = saved.active
            BfBot.Exec._log                  = saved.log
            BfBot.Exec._castCount            = saved.castCount
            BfBot.Exec._skipCount            = saved.skipCount
            BfBot.Exec._totalEntries         = saved.total
            BfBot.Exec._qcMode               = saved.qcMode
            BfBot.Exec._lastProgressGameTime = saved.lastProgress
            BfBot.Exec._runPresetIdx         = saved.runPreset
            BfBot.Exec._pendingLateJoin      = saved.pending
        end
        local res = {}
        local ok11, err11 = pcall(function()
            local pRef = { kind = "party", slot = 0 }
            BfBot.Exec._BuildQueue = function()
                return { ["p0"] = { { casterRef = pRef, casterName = "PartyStub",
                    resref = "XXPART1", spellName = "XXPART1",
                    targetObj = "Myself", targetName = "PartyStub",
                    splstates = {}, isAoE = false } } }, 1
            end
            BfBot.Exec._ProcessCasterEntry = function()
                -- first chain kick = the run has started; the stale seed
                -- must already be gone by now (MINOR-5a)
                if res.pendingAtKick == nil then
                    res.pendingAtKick =
                        next(BfBot.Exec._pendingLateJoin) ~= nil
                end
            end
            -- stale oid from a "previous run"
            BfBot.Exec._pendingLateJoin = { [55501] = 3 }
            res.s1 = BfBot.Exec.Start({ { synthetic = 1 } }, 0, 3)
            res.p1 = BfBot.Exec._runPresetIdx
            res.pendAfterStart = next(BfBot.Exec._pendingLateJoin) ~= nil
            BfBot.Exec._pendingLateJoin = { [55502] = 3 }
            BfBot.Exec._HardReset()
            res.p2 = BfBot.Exec._runPresetIdx
            res.pendAfterReset = next(BfBot.Exec._pendingLateJoin) ~= nil
            res.s2 = BfBot.Exec.Start({ { synthetic = 1 } }, 0)  -- no presetIdx
            res.p3 = BfBot.Exec._runPresetIdx
            BfBot.Exec._HardReset()
        end)
        -- Restore OUTSIDE the pcall; Start switched the open log handle to
        -- the exec log — reopen the suite's before asserting.
        _restoreExec11()
        if BfBot._OpenLogAppend then BfBot._OpenLogAppend(BfBot._logFile) end
        if not ok11 then _nok("[11.1] run-preset block errored: " .. tostring(err11)) end
        _check(res.s1 == true and res.p1 == 3,
            "Start(q, 0, 3) records _runPresetIdx = 3 (started=" .. tostring(res.s1)
            .. " got " .. tostring(res.p1) .. ")")
        _check(res.p2 == nil, "_HardReset clears _runPresetIdx")
        _check(res.s2 == true and res.p3 == nil,
            "presetIdx-less Start leaves _runPresetIdx nil (raw/console run → "
            .. "late-join inert, got " .. tostring(res.p3) .. ")")
        _check(res.pendingAtKick == false and res.pendAfterStart == false,
            "Start clears a pre-seeded _pendingLateJoin BEFORE the first "
            .. "chain kick (atKick=" .. tostring(res.pendingAtKick)
            .. " after=" .. tostring(res.pendAfterStart) .. ")")
        _check(res.pendAfterReset == false,
            "_HardReset clears _pendingLateJoin")
    end

    -- [11.2] _AttachCaster inserts a Start-shaped caster record into a
    -- RUNNING run: _BuildQueue expansion, bookkeeping (_activeCasters,
    -- _totalEntries), cheatBoundary derived from the NEW entries at attach
    -- time, late-join log line, watchdog progress note, chain kick.
    -- Stubs + exec state save/restore OUTSIDE the pcall ([7.8] pattern).
    do
        local savedBuild   = BfBot.Exec._BuildQueue
        local savedProcess = BfBot.Exec._ProcessCasterEntry
        local saved = {
            state        = BfBot.Exec._state,
            casters      = BfBot.Exec._casters,
            active       = BfBot.Exec._activeCasters,
            log          = BfBot.Exec._log,
            total        = BfBot.Exec._totalEntries,
            qcMode       = BfBot.Exec._qcMode,
            lastProgress = BfBot.Exec._lastProgressGameTime,
        }
        local res = { procCalls = {} }
        local ok11, err11 = pcall(function()
            if type(BfBot.Exec._AttachCaster) ~= "function" then
                error("_AttachCaster is not a function")
            end
            local sRef = { kind = "summon", oid = 87001, name = "LateStub" }
            local entries = {
                { casterRef = sRef, casterName = "LateStub", resref = "XXLATE1",
                  spellName = "XXLATE1", targetObj = "Myself",
                  targetName = "LateStub", splstates = {}, isAoE = false,
                  cheat = 1 },
                { casterRef = sRef, casterName = "LateStub", resref = "XXLATE2",
                  spellName = "XXLATE2", targetObj = "Myself",
                  targetName = "LateStub", splstates = {}, isAoE = false,
                  cheat = 0 },
            }
            BfBot.Exec._BuildQueue = function(q, qc)
                res.buildQ, res.buildQc = q, qc
                return { ["s87001"] = entries }, #entries
            end
            BfBot.Exec._ProcessCasterEntry = function(key, index)
                table.insert(res.procCalls, { key = key, index = index })
            end
            -- Synthetic running run: one party caster mid-flight.
            BfBot.Exec._state = "running"
            BfBot.Exec._casters = { ["p0"] = {
                ref = { kind = "party", slot = 0 }, name = "PartyStub",
                queue = {}, index = 1, done = false,
                cheatBoundary = 0, cheatApplied = false } }
            BfBot.Exec._activeCasters = 1
            BfBot.Exec._totalEntries = 3
            BfBot.Exec._qcMode = 0
            BfBot.Exec._log = {}
            BfBot.Exec._lastProgressGameTime = nil
            local rawQueue = { { synthetic = 1 } }
            res.attach = BfBot.Exec._AttachCaster(
                { oid = 87001, name = "LateStub", identity = "test:late" },
                rawQueue)
            res.rawSeen = (res.buildQ == rawQueue)
            local rec = BfBot.Exec._casters["s87001"]
            if rec then
                res.rec = {
                    refKind = rec.ref and rec.ref.kind,
                    refOid = rec.ref and rec.ref.oid,
                    refName = rec.ref and rec.ref.name,
                    queueIs = (rec.queue == entries),
                    index = rec.index, done = rec.done, name = rec.name,
                    cheatBoundary = rec.cheatBoundary,
                    cheatApplied = rec.cheatApplied,
                }
            end
            res.active = BfBot.Exec._activeCasters
            res.total  = BfBot.Exec._totalEntries
            res.noted  = BfBot.Exec._lastProgressGameTime
            res.lateLog = false
            for _, le in ipairs(BfBot.Exec._log) do
                if le.type == "INFO" and type(le.msg) == "string"
                    and le.msg:find("late-join: LateStub (2 entries)", 1, true) then
                    res.lateLog = true
                end
            end

            -- Expansion FAILURE (nil + reason) is distinct from empty-
            -- expansion churn: attach refused AND a WARN carrying the
            -- builder's reason lands in the run log (MINOR-3).
            BfBot.Exec._BuildQueue = function()
                return nil, "boom reason (synthetic)"
            end
            BfBot.Exec._log = {}
            res.failAttach = BfBot.Exec._AttachCaster(
                { oid = 87002, name = "FailStub", identity = "test:late" },
                { { synthetic = 1 } })
            res.failNoCaster = BfBot.Exec._casters["s87002"] == nil
            res.failWarn = false
            for _, le in ipairs(BfBot.Exec._log) do
                if le.type == "WARN" and type(le.msg) == "string"
                    and le.msg:find("boom reason (synthetic)", 1, true) then
                    res.failWarn = true
                end
            end
        end)
        BfBot.Exec._BuildQueue           = savedBuild
        BfBot.Exec._ProcessCasterEntry   = savedProcess
        BfBot.Exec._state                = saved.state
        BfBot.Exec._casters              = saved.casters
        BfBot.Exec._activeCasters        = saved.active
        BfBot.Exec._log                  = saved.log
        BfBot.Exec._totalEntries         = saved.total
        BfBot.Exec._qcMode               = saved.qcMode
        BfBot.Exec._lastProgressGameTime = saved.lastProgress
        if not ok11 then _nok("[11.2] attach block errored: " .. tostring(err11)) end
        _check(res.attach == true and res.rawSeen == true and res.buildQc == 0,
            "attach expands the builder queue via _BuildQueue (attached="
            .. tostring(res.attach) .. ")")
        _check(res.rec ~= nil and res.rec.refKind == "summon"
            and res.rec.refOid == 87001 and res.rec.refName == "LateStub"
            and res.rec.queueIs == true and res.rec.index == 0
            and res.rec.done == false and res.rec.name == "LateStub"
            and res.rec.cheatApplied == false,
            "attached record matches the Start-created caster shape")
        _check(res.rec ~= nil and res.rec.cheatBoundary == 1,
            "cheatBoundary derived from the attached entries' own cheat flags "
            .. "(got " .. tostring(res.rec and res.rec.cheatBoundary) .. ")")
        _check(res.active == 2 and res.total == 5,
            "bookkeeping: _activeCasters 1→2, _totalEntries 3→5 (got "
            .. tostring(res.active) .. "/" .. tostring(res.total) .. ")")
        _check(#res.procCalls == 1 and res.procCalls[1].key == "s87001"
            and res.procCalls[1].index == 1,
            "chain kicked once via _ProcessCasterEntry(\"s87001\", 1)")
        _check(type(res.noted) == "number",
            "watchdog progress noted at attach time")
        _check(res.lateLog == true, "late-join INFO line logged")
        _check(res.failAttach == false and res.failNoCaster == true
            and res.failWarn == true,
            "expansion failure: attach refused + WARN carries the builder "
            .. "reason (attach=" .. tostring(res.failAttach) .. " warn="
            .. tostring(res.failWarn) .. ")")
    end

    -- [11.3] _OnSpriteLoaded guard order (cheap-first, plan-mandated):
    -- state → run preset → portrait → already-attached → record. The
    -- listener NEVER classifies (probe-verified 2026-07-14: fire-time
    -- name/EA/puppet fields are not set yet — classification is deferred
    -- to _ProcessLateJoins); a classify call-counter proves that AND the
    -- early bail-outs. Portrait -1 branches stub the EEex global;
    -- everything saved/restored OUTSIDE the pcall.
    if leader then
        local savedClassify = BfBot.Scan.ClassifySummonSprite
        local savedPortrait = EEex_Sprite_GetPortraitIndex
        local saved = {
            state     = BfBot.Exec._state,
            casters   = BfBot.Exec._casters,
            pending   = BfBot.Exec._pendingLateJoin,
            runPreset = BfBot.Exec._runPresetIdx,
        }
        local res = {}
        local ok11, err11 = pcall(function()
            if type(BfBot.Exec._OnSpriteLoaded) ~= "function" then
                error("_OnSpriteLoaded is not a function")
            end
            local nClassify = 0
            BfBot.Scan.ClassifySummonSprite = function()
                nClassify = nClassify + 1
                return nil
            end
            local leaderOid = leader.m_id
            BfBot.Exec._casters = {}
            BfBot.Exec._pendingLateJoin = {}

            -- (a) not running → nothing recorded
            BfBot.Exec._state = "idle"
            BfBot.Exec._runPresetIdx = 1
            BfBot.Exec._OnSpriteLoaded(leader)
            res.aPending = next(BfBot.Exec._pendingLateJoin) ~= nil

            -- (b) running but no run preset → nothing recorded
            BfBot.Exec._state = "running"
            BfBot.Exec._runPresetIdx = nil
            BfBot.Exec._OnSpriteLoaded(leader)
            res.bPending = next(BfBot.Exec._pendingLateJoin) ~= nil

            -- (c) running + preset, but the sprite is a PARTY member (the
            -- real leader, portrait 0 ≠ -1) → nothing recorded
            BfBot.Exec._runPresetIdx = 1
            BfBot.Exec._OnSpriteLoaded(leader)
            res.cPending = next(BfBot.Exec._pendingLateJoin) ~= nil

            -- Remaining branches need portrait -1: stub the EEex global.
            EEex_Sprite_GetPortraitIndex = function() return -1 end

            -- (d) records the oid with the full retry budget
            BfBot.Exec._OnSpriteLoaded(leader)
            res.dTries = BfBot.Exec._pendingLateJoin[leaderOid]

            -- (e) re-fire never RESETS an existing entry's budget
            BfBot.Exec._pendingLateJoin[leaderOid] = 2
            BfBot.Exec._OnSpriteLoaded(leader)
            res.eTries = BfBot.Exec._pendingLateJoin[leaderOid]

            -- (f) already-attached key → not recorded
            BfBot.Exec._pendingLateJoin = {}
            BfBot.Exec._casters["s" .. leaderOid] = { done = false }
            BfBot.Exec._OnSpriteLoaded(leader)
            res.fPending = next(BfBot.Exec._pendingLateJoin) ~= nil
            BfBot.Exec._casters["s" .. leaderOid] = nil

            -- (g) CHECKED pcall: a broken body errors → the handler
            -- survives (WARNs instead of propagating to the engine hook)
            EEex_Sprite_GetPortraitIndex = function()
                error("portrait boom (synthetic)")
            end
            res.gOk = pcall(BfBot.Exec._OnSpriteLoaded, leader)

            -- classify must never have been consulted by the listener
            res.classifyCalls = nClassify
        end)
        -- Restore OUTSIDE the pcall — the EEex global FIRST.
        EEex_Sprite_GetPortraitIndex    = savedPortrait
        BfBot.Scan.ClassifySummonSprite = savedClassify
        BfBot.Exec._state               = saved.state
        BfBot.Exec._casters             = saved.casters
        BfBot.Exec._pendingLateJoin     = saved.pending
        BfBot.Exec._runPresetIdx        = saved.runPreset
        if not ok11 then _nok("[11.3] guard-order block errored: " .. tostring(err11)) end
        _check(res.aPending == false,
            "state ≠ running: nothing recorded (cheap-first)")
        _check(res.bPending == false,
            "nil _runPresetIdx: nothing recorded (raw-run inert)")
        _check(res.cPending == false,
            "party sprite (portrait ≠ -1): nothing recorded")
        _check(res.dTries == BfBot.Exec._LATEJOIN_MAX_TRIES,
            "summon sprite recorded with the full retry budget (got "
            .. tostring(res.dTries) .. ")")
        _check(res.eTries == 2,
            "re-fire keeps an existing entry's remaining budget (got "
            .. tostring(res.eTries) .. ")")
        _check(res.fPending == false,
            "already-attached key: not recorded")
        _check(res.gOk == true,
            "checked pcall: broken listener body WARNs instead of propagating")
        _check(res.classifyCalls == 0,
            "listener NEVER classifies — deferred to _ProcessLateJoins "
            .. "(fire-time sprite fields incomplete, probe 2026-07-14)")
    else
        _nok("no leader sprite in slot 0 for late-join guard-order checks")
    end

    -- [11.4] _TryLateJoin sequence (phase 2): already-attached → resolve →
    -- portrait → classify → readiness → MP gate → build → attach; returns
    -- true ONLY for "not initialized yet" (retry), false when finished.
    -- Counters prove the order; portrait/gate/build/attach stubbed,
    -- save/restore OUTSIDE the pcall.
    if leader then
        local savedClassify = BfBot.Scan.ClassifySummonSprite
        local savedPortrait = EEex_Sprite_GetPortraitIndex
        local savedGate     = BfBot.Persist._SummonPassesMpRule
        local savedBuildS   = BfBot.Persist.BuildQueueForSummon
        local savedAttach   = BfBot.Exec._AttachCaster
        local saved = {
            state     = BfBot.Exec._state,
            casters   = BfBot.Exec._casters,
            log       = BfBot.Exec._log,
            runPreset = BfBot.Exec._runPresetIdx,
        }
        local res = {}
        local ok11, err11 = pcall(function()
            if type(BfBot.Exec._TryLateJoin) ~= "function" then
                error("_TryLateJoin is not a function")
            end
            local nClassify, nGate, nBuild, nAttach = 0, 0, 0, 0
            local classifyResult = nil
            local gateValue = true
            BfBot.Scan.ClassifySummonSprite = function()
                nClassify = nClassify + 1
                return classifyResult
            end
            BfBot.Persist._SummonPassesMpRule = function()
                nGate = nGate + 1
                return gateValue
            end
            BfBot.Persist.BuildQueueForSummon = function(e, idx)
                nBuild = nBuild + 1
                res.buildIdx = idx
                return { { synthetic = 1 } }
            end
            BfBot.Exec._AttachCaster = function(e, q)
                nAttach = nAttach + 1
                res.attachEntry, res.attachQ = e, q
                return true
            end
            EEex_Sprite_GetPortraitIndex = function() return -1 end
            local leaderOid = leader.m_id
            BfBot.Exec._state = "running"
            BfBot.Exec._runPresetIdx = 1
            BfBot.Exec._casters = {}
            BfBot.Exec._log = {}

            -- (a) already-attached key → done, classify never reached
            BfBot.Exec._casters["s" .. leaderOid] = { done = false }
            res.a = BfBot.Exec._TryLateJoin(leaderOid)
            res.aClassify = nClassify
            BfBot.Exec._casters["s" .. leaderOid] = nil

            -- (b) unresolvable oid → done (gone), classify never reached
            res.b = BfBot.Exec._TryLateJoin(999999999)
            res.bClassify = nClassify

            -- (c) resolvable but classify nil (not an allied castable
            -- summon) → done, gate never reached
            res.c = BfBot.Exec._TryLateJoin(leaderOid)
            res.cClassify, res.cGate = nClassify, nGate

            -- (d) classified but name "?" → NOT initialized yet → retry,
            -- gate never reached
            classifyResult = { oid = leaderOid, name = "?",
                               identity = "test:late" }
            res.d = BfBot.Exec._TryLateJoin(leaderOid)
            res.dGate = nGate

            -- (e) initialized but MP gate false → done, build never reached
            classifyResult = { oid = leaderOid, name = "LateStub",
                               identity = "test:late" }
            gateValue = false
            res.e = BfBot.Exec._TryLateJoin(leaderOid)
            res.eGate, res.eBuild = nGate, nBuild

            -- (f) happy path → build(entry, RUN preset) → attach
            gateValue = true
            res.f = BfBot.Exec._TryLateJoin(leaderOid)
            res.fBuild, res.fAttach = nBuild, nAttach
            res.fEntryIs = (res.attachEntry == classifyResult)
            res.fQIs = (type(res.attachQ) == "table" and #res.attachQ == 1)
        end)
        -- Restore OUTSIDE the pcall — the EEex global FIRST.
        EEex_Sprite_GetPortraitIndex      = savedPortrait
        BfBot.Scan.ClassifySummonSprite   = savedClassify
        BfBot.Persist._SummonPassesMpRule = savedGate
        BfBot.Persist.BuildQueueForSummon = savedBuildS
        BfBot.Exec._AttachCaster          = savedAttach
        BfBot.Exec._state                 = saved.state
        BfBot.Exec._casters               = saved.casters
        BfBot.Exec._log                   = saved.log
        BfBot.Exec._runPresetIdx          = saved.runPreset
        if not ok11 then _nok("[11.4] try-late-join block errored: " .. tostring(err11)) end
        _check(res.a == false and res.aClassify == 0,
            "already-attached key: done, classify never reached")
        _check(res.b == false and res.bClassify == 0,
            "unresolvable oid: done (gone), classify never reached")
        _check(res.c == false and res.cClassify == 1 and res.cGate == 0,
            "classify nil: done, MP gate never reached")
        _check(res.d == true and res.dGate == 0,
            "name '?': retry requested (half-initialized), gate never reached")
        _check(res.e == false and res.eGate == 1 and res.eBuild == 0,
            "MP gate false: done, build never reached")
        _check(res.f == false and res.fBuild == 1 and res.fAttach == 1
            and res.buildIdx == 1 and res.fEntryIs == true and res.fQIs == true,
            "happy path: build(entry, runPreset) → _AttachCaster(entry, queue)")
        _check(EEex_Sprite_GetPortraitIndex == savedPortrait
            and BfBot.Scan.ClassifySummonSprite == savedClassify
            and BfBot.Persist._SummonPassesMpRule == savedGate
            and BfBot.Persist.BuildQueueForSummon == savedBuildS
            and BfBot.Exec._AttachCaster == savedAttach,
            "cleanup: all late-join stubs restored")
    else
        _nok("no leader sprite in slot 0 for _TryLateJoin checks")
    end

    -- [11.5] _ProcessLateJoins retry accounting + checked pcall + the
    -- _SafetyTick wiring. _TryLateJoin stubbed; exec state save/restore
    -- OUTSIDE the pcall ([7.6] watchdog-isolation pattern for the tick).
    do
        local savedTry = BfBot.Exec._TryLateJoin
        local saved = {
            state        = BfBot.Exec._state,
            casters      = BfBot.Exec._casters,
            active       = BfBot.Exec._activeCasters,
            log          = BfBot.Exec._log,
            pending      = BfBot.Exec._pendingLateJoin,
            lastSafety   = BfBot.Exec._lastSafetyTick,
            lastProgress = BfBot.Exec._lastProgressGameTime,
            runPreset    = BfBot.Exec._runPresetIdx,
        }
        local res = {}
        local ok11, err11 = pcall(function()
            if type(BfBot.Exec._ProcessLateJoins) ~= "function" then
                error("_ProcessLateJoins is not a function")
            end
            -- _ProcessLateJoins only works on a RUNNING run (defensive
            -- guard, MINOR-4); fresh log so the exhaustion WARN scan below
            -- sees only this block's entries
            BfBot.Exec._state = "running"
            BfBot.Exec._log = {}
            -- retry decrements, exhaustion drops WITH a WARN (MINOR-1)
            BfBot.Exec._TryLateJoin = function() return true end
            BfBot.Exec._pendingLateJoin = { [777] = 2 }
            BfBot.Exec._ProcessLateJoins()
            res.afterFirst = BfBot.Exec._pendingLateJoin[777]
            BfBot.Exec._ProcessLateJoins()
            res.afterSecond = BfBot.Exec._pendingLateJoin[777]
            -- done (false) drops immediately even with budget left — and
            -- SILENTLY (the exhaustion WARN is for retry-budget drops only)
            BfBot.Exec._TryLateJoin = function() return false end
            BfBot.Exec._pendingLateJoin = { [778] = 5 }
            BfBot.Exec._ProcessLateJoins()
            res.doneDropped = BfBot.Exec._pendingLateJoin[778] == nil
            res.exhaustWarn, res.doneWarn = false, false
            for _, le in ipairs(BfBot.Exec._log) do
                if le.type == "WARN" and type(le.msg) == "string"
                    and le.msg:find("never initialized", 1, true) then
                    if le.msg:find("777", 1, true) then
                        res.exhaustWarn = true
                    end
                    if le.msg:find("778", 1, true) then
                        res.doneWarn = true
                    end
                end
            end
            -- an erroring entry is dropped and does not propagate
            BfBot.Exec._TryLateJoin = function() error("try boom (synthetic)") end
            BfBot.Exec._pendingLateJoin = { [779] = 5 }
            res.errOk = pcall(BfBot.Exec._ProcessLateJoins)
            res.errDropped = BfBot.Exec._pendingLateJoin[779] == nil
            -- _SafetyTick wiring: a running tick drains the pending list
            -- (healthy synthetic run: no casters, fresh progress)
            local ticked = 0
            BfBot.Exec._TryLateJoin = function() ticked = ticked + 1 return false end
            BfBot.Exec._state = "running"
            BfBot.Exec._casters = {}
            BfBot.Exec._activeCasters = 0
            BfBot.Exec._runPresetIdx = 1
            BfBot.Exec._pendingLateJoin = { [780] = 5 }
            BfBot.Exec._NoteProgress()
            BfBot.Exec._lastSafetyTick = 0  -- bypass the 2s rate limit
            pcall(BfBot.Exec._SafetyTick)
            res.tickCalls = ticked
            res.tickDrained = BfBot.Exec._pendingLateJoin[780] == nil
            res.tickState = BfBot.Exec._state
        end)
        BfBot.Exec._TryLateJoin          = savedTry
        BfBot.Exec._state                = saved.state
        BfBot.Exec._casters              = saved.casters
        BfBot.Exec._activeCasters        = saved.active
        BfBot.Exec._log                  = saved.log
        BfBot.Exec._pendingLateJoin      = saved.pending
        BfBot.Exec._lastSafetyTick       = saved.lastSafety
        BfBot.Exec._lastProgressGameTime = saved.lastProgress
        BfBot.Exec._runPresetIdx         = saved.runPreset
        if not ok11 then _nok("[11.5] process block errored: " .. tostring(err11)) end
        _check(res.afterFirst == 1, "retry decrements the budget (2 → "
            .. tostring(res.afterFirst) .. ")")
        _check(res.afterSecond == nil, "exhausted budget drops the oid")
        _check(res.exhaustWarn == true and res.doneWarn == false,
            "retry-budget exhaustion WARNs (never-initialized drop is loud, "
            .. "finished drop stays silent; got exhaust="
            .. tostring(res.exhaustWarn) .. " done=" .. tostring(res.doneWarn)
            .. ")")
        _check(res.doneDropped == true, "finished oid dropped immediately")
        _check(res.errOk == true and res.errDropped == true,
            "checked pcall: erroring entry WARNs, drops, never propagates")
        _check(res.tickCalls == 1 and res.tickDrained == true
            and res.tickState == "running",
            "_SafetyTick (running) drains pending late-joins (calls="
            .. tostring(res.tickCalls) .. ")")
    end

    -- [11.6] Negative tick (MINOR-5b): a NON-running _SafetyTick never
    -- drains pending late-joins and attaches nothing — and _ProcessLateJoins
    -- ITSELF refuses non-running states (defensive guard, MINOR-4: the tick
    -- call site is gated, but the drain must not rely on that alone).
    -- _TryLateJoin stubbed with a counter; exec state save/restore OUTSIDE
    -- the pcall.
    do
        local savedTry = BfBot.Exec._TryLateJoin
        local saved = {
            state      = BfBot.Exec._state,
            casters    = BfBot.Exec._casters,
            pending    = BfBot.Exec._pendingLateJoin,
            lastSafety = BfBot.Exec._lastSafetyTick,
            runPreset  = BfBot.Exec._runPresetIdx,
        }
        local res = {}
        local ok11, err11 = pcall(function()
            local nTry = 0
            BfBot.Exec._TryLateJoin = function()
                nTry = nTry + 1
                return false
            end
            BfBot.Exec._state = "done"
            BfBot.Exec._casters = {}
            BfBot.Exec._runPresetIdx = 1
            BfBot.Exec._pendingLateJoin = { [781] = 5 }
            BfBot.Exec._lastSafetyTick = 0  -- bypass the 2s rate limit
            pcall(BfBot.Exec._SafetyTick)
            res.tickTries = nTry
            res.tickKept = BfBot.Exec._pendingLateJoin[781] == 5
            res.tickNoAttach = next(BfBot.Exec._casters) == nil
            -- direct call in a non-running state → no drain either
            BfBot.Exec._pendingLateJoin = { [782] = 5 }
            BfBot.Exec._ProcessLateJoins()
            res.directTries = nTry - res.tickTries
            res.directKept = BfBot.Exec._pendingLateJoin[782] == 5
        end)
        BfBot.Exec._TryLateJoin     = savedTry
        BfBot.Exec._state           = saved.state
        BfBot.Exec._casters         = saved.casters
        BfBot.Exec._pendingLateJoin = saved.pending
        BfBot.Exec._lastSafetyTick  = saved.lastSafety
        BfBot.Exec._runPresetIdx    = saved.runPreset
        if not ok11 then _nok("[11.6] negative-tick block errored: " .. tostring(err11)) end
        _check(res.tickTries == 0 and res.tickKept == true
            and res.tickNoAttach == true,
            "non-running _SafetyTick leaves pending late-joins untouched "
            .. "(tries=" .. tostring(res.tickTries) .. ")")
        _check(res.directTries == 0 and res.directKept == true,
            "_ProcessLateJoins itself refuses a non-running state (tries="
            .. tostring(res.directTries) .. " kept="
            .. tostring(res.directKept) .. ")")
    end

    return _summary("SummonCasters")
    end)
end

-- ============================================================
-- BfBot.Test.SelectionRefresh -- issue #67 identity invariants
-- ============================================================

function BfBot.Test.SelectionRefresh()
    P("=== SelectionRefresh: stable spell identity across rebuilds ===")
    _reset()

    local saved = {
        spellTable = buffbot_spellTable,
        selectedRow = buffbot_selectedRow,
        selectedHasVariants = buffbot_selectedHasVariants,
        isOpen = buffbot_isOpen,
        view = BfBot.UI._view,
        charSlot = BfBot.UI._charSlot,
        presetIdx = BfBot.UI._presetIdx,
        spellSel = BfBot.UI._spellSel,
        pending = BfBot.UI._pendingSpellSelectionSync,
        targetAnchor = BfBot.UI._targetSpellAnchor,
        variantAnchor = BfBot.UI._variantSpellAnchor,
        renumber = BfBot.UI._RenumberPriorities,
        searchText = buffbot_searchText,
        visibleSpells = buffbot_visibleSpells,
        visibleSelectedRow = buffbot_visibleSelectedRow,
        appliedSearchText = BfBot.UI._appliedSearchText,
        visibleSpellIndices = BfBot.UI._visibleSpellIndices,
        visibleSpellContext = BfBot.UI._visibleSpellContext,
    }

    local fixtureOk, fixtureError = pcall(function()
        -- Selection invariants use synthetic rows, independently of live search.
        buffbot_searchText, buffbot_visibleSpells, buffbot_visibleSelectedRow = "", {}, 0
        BfBot.UI._appliedSearchText, BfBot.UI._visibleSpellIndices = "", {}
        BfBot.UI._visibleSpellContext = nil
        BfBot.UI._view = "party"
        BfBot.UI._charSlot = 0
        BfBot.UI._presetIdx = 1
        buffbot_isOpen = true
        BfBot.UI._ClearSpellSelection()

        -- Reorder: row projection follows the canonical resref and recomputes
        -- variant state.
        buffbot_spellTable = {
            { resref = "TSTA", hasVariants = 0 },
            { resref = "TSTB", hasVariants = 1 },
        }
        buffbot_selectedRow = 2
        BfBot.UI._OnSpellRowAction(3)
        buffbot_spellTable = {
            { resref = "TSTB", hasVariants = 1 },
            { resref = "TSTA", hasVariants = 0 },
        }
        BfBot.UI._RestoreSpellSelection()
        _check(buffbot_selectedRow == 1
            and buffbot_spellTable[buffbot_selectedRow].resref == "TSTB",
            "rebuild: selection follows resref after reorder")
        _check(buffbot_selectedHasVariants == 1,
            "rebuild: variant state follows the restored spell")

        -- Delayed native-widget clear: the bounded render token repairs it.
        buffbot_selectedRow = 0
        buffbot_selectedHasVariants = 0
        BfBot.UI._SelectionSyncTick()
        _check(buffbot_selectedRow == 1
            and buffbot_selectedHasVariants == 1,
            "render sync: one-frame row clear is repaired")

        -- The widget may also write the OLD valid row number, which now
        -- belongs to another spell. A pending token still restores by resref.
        buffbot_selectedRow = 2
        buffbot_selectedHasVariants = 0
        BfBot.UI._SelectionSyncTick()
        _check(buffbot_selectedRow == 1
            and buffbot_spellTable[1].resref == "TSTB"
            and buffbot_selectedHasVariants == 1,
            "render sync: stale valid row is repaired by resref")

        -- A different valid user selection cancels the pending restoration.
        buffbot_selectedRow = 2
        BfBot.UI._OnSpellRowAction(3)
        BfBot.UI._SelectionSyncTick()
        _check(buffbot_selectedRow == 2
            and buffbot_spellTable[2].resref == "TSTA"
            and BfBot.UI._pendingSpellSelectionSync == nil,
            "render sync: a new user selection wins")

        -- Disappearance clears every selection projection rather than
        -- transferring the old row to a different spell.
        buffbot_spellTable = {
            { resref = "TSTB", hasVariants = 1 },
            { resref = "TSTA", hasVariants = 0 },
        }
        buffbot_selectedRow = 1
        BfBot.UI._OnSpellRowAction(3)
        buffbot_spellTable = { { resref = "TSTA", hasVariants = 0 } }
        BfBot.UI._RestoreSpellSelection()
        _check(buffbot_selectedRow == 0 and BfBot.UI._spellSel == nil
            and buffbot_selectedHasVariants == 0,
            "disappearance: selection clears without row transfer")

        -- Sub-menu anchors resolve by context+resref after a reorder.
        buffbot_spellTable = {
            { resref = "TSTA" }, { resref = "TSTB" },
        }
        local anchor = BfBot.UI._MakeSpellAnchor("TSTB")
        buffbot_spellTable = {
            { resref = "TSTB" }, { resref = "TSTA" },
        }
        local anchored, anchoredRow = BfBot.UI._ResolveSpellAnchor(anchor)
        _check(anchored ~= nil and anchored.resref == "TSTB"
            and anchoredRow == 1,
            "sub-menu: anchor follows parent resref after reorder")

        -- Context comparison preserves the same live summon but refuses a
        -- replacement object, another preset, or another clone type.
        _check(BfBot.UI._SameSpellSelectionContext(
            { view = "summons", preset = 1,
              identity = "clone:Imoen", cloneType = 2,
              oid = 22, name = "Imoen" },
            { view = "summons", preset = 1,
              identity = "clone:Imoen", cloneType = 2,
              oid = 22, name = "Imoen" }),
            "context: same live summon matches")
        _check(not BfBot.UI._SameSpellSelectionContext(
            { view = "summons", preset = 1,
              identity = "clone:Imoen", cloneType = 2,
              oid = 22, name = "Imoen" },
            { view = "summons", preset = 1,
              identity = "clone:Imoen", cloneType = 2,
              oid = 23, name = "Imoen" }),
            "context: replacement summon does not inherit selection")
        _check(not BfBot.UI._SameSpellSelectionContext(
            { view = "summons", preset = 1,
              identity = "clone:Imoen", cloneType = 2,
              oid = 22, name = "Imoen" },
            { view = "summons", preset = 1,
              identity = "clone:Imoen", cloneType = 3,
              oid = 22, name = "Imoen" }),
            "context: different clone type does not inherit selection")
        _check(not BfBot.UI._SameSpellSelectionContext(
            { view = "party", preset = 1, slot = 0,
              oid = 100, name = "Aerie" },
            { view = "party", preset = 2, slot = 0,
              oid = 100, name = "Aerie" }),
            "context: preset change does not inherit selection")
        _check(not BfBot.UI._SameSpellSelectionContext(
            { view = "party", preset = 1, slot = 0,
              oid = 100, name = "Aerie" },
            { view = "party", preset = 1, slot = 0,
              oid = 101, name = "Aerie" }),
            "context: same-name replacement does not inherit selection")

        -- Duration sort uses the same identity restoration path.
        buffbot_spellTable = {
            { resref = "TSTA", dur = 10, lock = 0, hasVariants = 0 },
            { resref = "TSTB", dur = 100, lock = 0, hasVariants = 1 },
        }
        buffbot_selectedRow = 2
        BfBot.UI._OnSpellRowAction(3)
        BfBot.UI._RenumberPriorities = function() end
        BfBot.UI.SortByDuration()
        _check(buffbot_selectedRow == 1
            and buffbot_spellTable[1].resref == "TSTB",
            "duration sort: selection follows the sorted resref")

        _check(BfBot.UI._IsBuffBotGeneratedResref("bfbt11")
            and not BfBot.UI._IsBuffBotGeneratedResref("SPWI101"),
            "event filter: BFBT resrefs are recognized case-insensitively")
    end)

    -- Restore every touched live-UI value outside pcall.
    buffbot_spellTable = saved.spellTable
    buffbot_selectedRow = saved.selectedRow
    buffbot_selectedHasVariants = saved.selectedHasVariants
    buffbot_isOpen = saved.isOpen
    BfBot.UI._view = saved.view
    BfBot.UI._charSlot = saved.charSlot
    BfBot.UI._presetIdx = saved.presetIdx
    BfBot.UI._spellSel = saved.spellSel
    BfBot.UI._pendingSpellSelectionSync = saved.pending
    BfBot.UI._targetSpellAnchor = saved.targetAnchor
    BfBot.UI._variantSpellAnchor = saved.variantAnchor
    BfBot.UI._RenumberPriorities = saved.renumber
    buffbot_searchText = saved.searchText
    buffbot_visibleSpells = saved.visibleSpells
    buffbot_visibleSelectedRow = saved.visibleSelectedRow
    BfBot.UI._appliedSearchText = saved.appliedSearchText
    BfBot.UI._visibleSpellIndices = saved.visibleSpellIndices
    BfBot.UI._visibleSpellContext = saved.visibleSpellContext

    if not fixtureOk then
        _nok("SelectionRefresh fixture errored: " .. tostring(fixtureError))
    end
    return _summary("Selection Refresh")
end

-- ============================================================
-- BfBot.Test.EEexCompatibility -- pure v0.11 boundary checks
-- ============================================================

function BfBot.Test.EEexCompatibility()
    _reset()
    P("")
    P("========================================")
    P("  EEex v0.11 Compatibility Tests")
    P("========================================")
    P("")

    local savedError = BfBot._Error
    local savedCallbackErrors = BfBot._callbackErrors
    local facts = {}

    local fixtureOk, fixtureError = pcall(function()
        local diagnostics = {}
        BfBot._Error = function(message)
            diagnostics[#diagnostics + 1] = message
        end
        BfBot._callbackErrors = {}

        local function pack(...)
            return { n = select("#", ...), ... }
        end
        local success = BfBot._SafeCallback("test.success", function(value)
            return value, nil, "tail", nil
        end)
        local values = pack(success(7))
        facts.multiReturn = values.n == 4 and values[1] == 7
            and values[2] == nil and values[3] == "tail"
            and values[4] == nil

        local failure = BfBot._SafeCallback("test.failure", function()
            error("synthetic callback failure")
        end)
        local firstOk, firstResult = pcall(failure)
        local secondOk, secondResult = pcall(failure)
        facts.failureContained = firstOk and firstResult == nil
            and secondOk and secondResult == nil
        facts.diagnosticDedup = #diagnostics == 1
            and string.find(diagnostics[1], "test.failure", 1, true) ~= nil
            and string.find(diagnostics[1], "synthetic callback failure", 1, true) ~= nil

        local source = {
            enabled = true,
            nested = { disabled = false },
            keep = 7,
        }
        local safe, dropped = BfBot.Persist._MarshalSafeCopy(source)
        facts.marshalSafe = safe ~= source and safe.enabled == 1
            and safe.nested ~= source.nested and safe.nested.disabled == 0
            and safe.keep == 7 and dropped == 0
            and source.enabled == true and source.nested.disabled == false
    end)

    -- Restore shared diagnostics state before reporting any assertion, even if
    -- the fixture itself failed, so this phase cannot affect later tests.
    BfBot._Error = savedError
    BfBot._callbackErrors = savedCallbackErrors

    if not fixtureOk then
        _nok("Compatibility fixture errored: " .. tostring(fixtureError))
        return _summary("EEex Compatibility")
    end

    _check(facts.multiReturn,
        "Safe callback preserves multiple return values and nil slots")
    _check(facts.failureContained,
        "Safe callback contains callback failures")
    _check(facts.diagnosticDedup,
        "Safe callback reports labeled diagnostics once")
    _check(facts.marshalSafe,
        "Marshal-safe copy converts booleans without mutating source")

    return _summary("EEex Compatibility")
end

-- ============================================================
-- BfBot.Test.PlanModel — Shared plan model against the live party
-- ============================================================

--- The offline suite covers the allocator with synthetic snapshots. This phase
--- covers what it cannot reach: that `Snapshot` reads the REAL party, that the
--- pool keys it produces match the uses the engine reports, that radial
--- delivery is recognized on real spells, and that the live per-character
--- config migrates into a plan without losing a configured cast.
---
--- Read-only. It plans and discards; nothing is cast and nothing is saved.
function BfBot.Test.PlanModel()
    -- The phase plans read-only, but it reads the live config to check the
    -- migration, and GetConfig creates and stores a default for a character
    -- that has none. That is a write to the player's save, so this phase
    -- declares the guard like every other one that can reach their state.
    return _GuardPhase("Plan Model", function()
    P("=== Phase: Shared Plan Model (issue #81) ===")

    if not BfBot.Plan then
        _nok("BfBot.Plan is not loaded")
        return _summary("Plan Model")
    end

    local okSnap, snap = pcall(BfBot.Plan.Snapshot)
    if not okSnap or type(snap) ~= "table" then
        _nok("Snapshot failed: " .. tostring(snap))
        return _summary("Plan Model")
    end

    -- Only portraits participate in party-wide expansion. Explicit summon
    -- targets are also addressable, without taking a seventh portrait slot.
    local partyCount = 0
    for key in pairs(snap.actors) do
        if not BfBot.Exec._IsSummonTarget(key) then partyCount = partyCount + 1 end
    end
    _check(partyCount > 0, "snapshot found " .. partyCount .. " party member(s)")
    _check(#snap.order == partyCount, "order list matches the party actors")
    for _, actor in ipairs(snap.order) do
        if not snap.actors[actor.key] or BfBot.Exec._IsSummonTarget(actor.key) then
            _nok("order list includes a non-party actor: " .. tostring(actor.key))
        end
    end

    -- Every actor is addressable, and the protagonist is keyed by join order.
    local sawProtagonist = false
    for key, actor in pairs(snap.actors) do
        if key == "protagonist" then sawProtagonist = true end
        if type(actor.name) ~= "string" or actor.name == "" then
            _nok("actor " .. tostring(key) .. " has no name")
        end
        if BfBot.Exec._IsSummonTarget(key) then
            if actor.slot ~= nil or actor.summonTarget ~= key
                    or not BfBot.Exec._SummonTargetIdentity(key) then
                _nok("invalid summon recipient: " .. tostring(key))
            end
        elseif actor.slot == nil or actor.slot < 0 or actor.slot > 5 then
            _nok("actor " .. tostring(key) .. " has an impossible slot")
        end
    end
    _check(sawProtagonist, "the protagonist is keyed by join order")

    -- Casters are party members plus any allied spellcasting summons.
    _check(#snap.casters >= partyCount,
        "caster list covers the party (" .. #snap.casters .. " caster(s))")

    -- Groups and pools. A party with spellcasters must produce both; a party of
    -- pure fighters legitimately produces neither, so that is a WARN.
    local groupCount, sourceCount, radial = 0, 0, 0
    for _, group in pairs(snap.groups) do
        groupCount = groupCount + 1
        sourceCount = sourceCount + #group.sources
        for _, source in ipairs(group.sources) do
            if type(source.pool) ~= "string" then
                _nok(group.key .. ": source has no pool key")
            end
            if source.id == nil then _nok(group.key .. ": source has no id") end
            if source.row and source.row.radialParty == 1 then radial = radial + 1 end
        end
    end
    if groupCount == 0 then
        _warning("no buff groups — a party without castable buffs?")
    else
        _ok(groupCount .. " buff group(s), " .. sourceCount .. " source(s)")
    end
    P("  INFO: " .. radial .. " radial party source(s) detected")

    -- Pool capacity must never exceed what the engine reports for that spell.
    -- A pool that claims more uses than exist is the one failure mode that
    -- silently promises casts the run cannot make.
    local overclaimed = 0
    for _, group in pairs(snap.groups) do
        for _, source in ipairs(group.sources) do
            local capacity = snap.pools[source.pool]
            if capacity and source.row and source.row.kind ~= "itm"
                and source.row.count and capacity > source.row.count then
                overclaimed = overclaimed + 1
                P("  FAIL: " .. source.pool .. " claims " .. capacity
                    .. " uses, the scan reports " .. source.row.count)
            end
        end
    end
    _check(overclaimed == 0, "no pool claims more uses than the scan reports")

    -- Allocation on the live snapshot. Every group gets one request for its
    -- own caster (or the party, when the delivery is area), which must be
    -- servable: the source exists and its pool has at least one use.
    local requests, expected = {}, 0
    for key, group in pairs(snap.groups) do
        local source = group.sources[1]
        if source and not source.reason and (snap.pools[source.pool] or 0) > 0 then
            -- An area source only accepts "party"; everything else is served
            -- on its own caster, which is legal for self-only sources too.
            local target = source.aoe and "party" or source.actor
            requests[#requests + 1] = { group = key, target = target, on = 1 }
            expected = expected + 1
        end
    end
    if expected == 0 then
        _warning("nothing castable to allocate — no memorized buffs?")
    else
        local okPlan, plan = pcall(BfBot.Plan.Assign, snap, requests)
        if not okPlan then
            _nok("Assign failed: " .. tostring(plan))
        else
            -- Every request was built from a source that exists and has a
            -- use left, so most are served. Not all have to be: the pools are
            -- finite and shared, and a self-only source cannot stand in for
            -- another caster's -- so a group whose first source is spent by an
            -- earlier request may find no substitute. What must hold is that
            -- the allocator never drops one silently: an unserved request
            -- carries a reason, and that reason is one of the documented ones,
            -- because step 3's catalog keys are derived from them.
            local reasons = {}
            for _, name in pairs(BfBot.Plan.REASON) do reasons[name] = true end
            local served, unexplained = 0, 0
            for _, decision in ipairs(plan.decisions) do
                if decision.source then
                    served = served + 1
                else
                    P("  INFO: " .. decision.request.group
                        .. " unserved: " .. tostring(decision.reason))
                    if not reasons[decision.reason] then
                        unexplained = unexplained + 1
                        _nok("unserved with no documented reason: "
                            .. decision.request.group .. " ("
                            .. tostring(decision.reason) .. ")")
                    end
                end
            end
            _check(#plan.decisions == expected,
                "every request got a decision (" .. #plan.decisions
                .. " of " .. expected .. ")")
            _check(unexplained == 0,
                "allocated " .. served .. " of " .. expected
                .. " request(s); every refusal names a documented reason")
            -- No pool may be spent beyond its capacity.
            local overspent = 0
            for pool, used in pairs(plan.used) do
                if used > (snap.pools[pool] or 0) then overspent = overspent + 1 end
            end
            _check(overspent == 0, "no pool was spent past its capacity")
        end
    end

    -- Repeat expansion against the live repeat ceiling.
    local flat = BfBot.Plan.ExpandRequests({
        { group = "x", target = "protagonist", on = 1, rep = BfBot.MAX_SPELL_REPEATS } })
    _check(#flat == BfBot.MAX_SPELL_REPEATS,
        "a repeat of " .. BfBot.MAX_SPELL_REPEATS .. " reserves that many uses")
    _check(#BfBot.Plan.ExpandRequests({
        { group = "x", target = "protagonist", on = 1 } }) == 1,
        "a missing repeat count reserves one use")

    -- Migration of the live configuration. A preset the player actually has
    -- must either migrate completely or name what is missing.
    local protagonist = BfBot.Persist._GetProtagonist and BfBot.Persist._GetProtagonist()
    local config = protagonist and BfBot.Persist.GetConfig(protagonist)
    local active = config and config.ap or 1
    -- Counted BEFORE the migration runs, so the comparison below is real.
    local entriesBefore = 0
    if config and config.presets and config.presets[active] then
        for _ in pairs(config.presets[active].spells or {}) do
            entriesBefore = entriesBefore + 1
        end
    end
    if not config then
        _warning("no protagonist config — load a save before this phase")
    else
        local okImport, migrated, reason, detail = pcall(
            BfBot.Plan.ImportLegacy, snap, active)
        if not okImport then
            _nok("ImportLegacy failed: " .. tostring(migrated))
        elseif migrated then
            _ok("preset " .. active .. " migrated to " .. #migrated .. " request(s)")
            -- A familiar may be packed away. Its saved key must survive as
            -- an unavailable recipient, never turn into another target.
            local bad = 0
            for _, request in ipairs(migrated) do
                if not snap.groups[request.group] then bad = bad + 1 end
                if request.target ~= "party" and not snap.actors[request.target] then
                    local allowed, why = BfBot.Plan.SourceAllowed(
                        snap, { actor = request.source }, request)
                    if not BfBot.Exec._SummonTargetIdentity(request.target)
                            or allowed or why ~= BfBot.Plan.REASON.RECIPIENT_UNAVAILABLE then
                        bad = bad + 1
                    end
                end
                if request.manual == nil then bad = bad + 1 end
            end
            _check(bad == 0, "every migrated request has a group and a valid target key")
        else
            -- A refusal is a correct outcome, not a failure: it means a
            -- configured spell or recipient is genuinely gone.
            _ok("migration refused with a reason: " .. tostring(reason)
                .. " (" .. tostring(detail) .. ")")
        end
    end

    -- The per-character config must come out of the migration unchanged:
    -- migration READS the old presets, it does not consume them, so a
    -- half-finished schema move loses nothing.
    if config and config.presets and config.presets[active] then
        local preset = config.presets[active]
        _check(type(preset.spells) == "table",
            "the migrated preset still holds its own spell table")
        local entries = 0
        for _ in pairs(preset.spells or {}) do entries = entries + 1 end
        _check(entries == entriesBefore,
            "the preset still holds all " .. entriesBefore .. " of its entries")
    end

    return _summary("Plan Model")
    end)
end

-- ============================================================
-- BfBot.Test.PartyTable — the plan as one row per buff, in a live panel
-- ============================================================
-- The projection is covered offline. What is not, and cannot be, is the path
-- from the live party to the rows on screen: Snapshot needs the engine, so
-- nothing offline calls _RefreshPartyRows. Three defects reached a lab
-- through that gap -- a preset index passed as a table, a normalizer whose
-- result was assigned although it returned nothing, and a colour key no
-- palette defines -- so this phase walks the whole path and reads back what
-- the panel would draw.
function BfBot.Test.PartyTable()
    -- It switches the panel's reading and types in its search box, both of
    -- which are the player's own state, and GetConfig can create a config.
    return _GuardPhase("Party Table", function()
    P("=== Phase: Party Table (issue #81) ===")

    if not BfBot.UI or not BfBot.UI._RefreshPartyRows then
        _nok("the party table is not loaded")
        return _summary("Party Table")
    end
    if not BfBot.Plan or not BfBot.Plan.ByGroup then
        _nok("BfBot.Plan.ByGroup is not loaded")
        return _summary("Party Table")
    end

    local wasPerspective = BfBot.UI._perspective
    local wasSearch = buffbot_searchText
    local wasView = BfBot.UI._view

    BfBot.UI._view = "party"
    BfBot.UI._perspective = "recipient"
    _check(BfBot.UI._IsRecipientView(), "the panel reports the other reading")

    local okRows, rows = pcall(BfBot.UI._RefreshPartyRows)
    if not okRows then
        _nok("_RefreshPartyRows raised: " .. tostring(rows))
        BfBot.UI._perspective = wasPerspective
        buffbot_searchText = wasSearch
        BfBot.UI._view = wasView
        return _summary("Party Table")
    end
    _check(type(rows) == "table", "the view built a table of rows")
    buffbot_partyTable = rows

    local chips, clearable = 0, 0
    for _, row in ipairs(rows) do
        if type(row.name) ~= "string" or row.name == "" then
            _nok("a row has no buff name")
        end
        chips = chips + #(row.chips or {})
        if row.clearable == 1 then clearable = clearable + 1 end
        if #(row.chips or {}) > BfBot.UI.MAX_CHIPS then
            _nok(row.name .. " has more chips than the table can draw")
        end
        -- Clearing has to reach every preset that holds this buff, so the
        -- row carries an owner per source. A row with chips and no owners
        -- would offer a Clear that does nothing.
        if row.clearable == 1 and #(row.owners or {}) == 0 then
            _nok(row.name .. " offers Clear with nothing to write to")
        end
        for _, owner in ipairs(row.owners or {}) do
            if type(owner.slot) ~= "number" or owner.slot < 0 or owner.slot > 5 then
                _nok(row.name .. " has an owner outside the portrait slots")
            end
            if type(owner.resref) ~= "string" or owner.resref == "" then
                _nok(row.name .. " has an owner without a resref")
            end
        end
    end
    P("  rows: " .. #rows .. " buff(s), " .. chips .. " chip(s), "
        .. clearable .. " clearable")
    _ok("every row names a buff and can be written back")

    -- The cells the list widget calls, for every row it would draw and for
    -- rows past the end. A nil reaches the engine as the text "nil".
    local bad = 0
    for index = 1, #rows + 2 do
        for _, cell in ipairs({ "Icon", "Name", "Sub", "Uses",
                                "Duration", "Clear" }) do
            local okCell, value = pcall(BfBot.UI["_PartyCell" .. cell], index)
            if not okCell or type(value) ~= "string" then
                bad = bad + 1
                if bad <= 3 then
                    _nok("row " .. index .. " cell " .. cell .. " answered "
                        .. tostring(value))
                end
            end
        end
        for chip = 1, BfBot.UI.MAX_CHIPS do
            for _, cell in ipairs({ "Name", "Duration" }) do
                local okCell, value =
                    pcall(BfBot.UI["_PartyChip" .. cell], index, chip)
                if not okCell or type(value) ~= "string" then
                    bad = bad + 1
                end
            end
        end
    end
    _check(bad == 0, "every cell answers a string, including past the end")

    -- Colours, which the engine wants as packed numbers. A key the palette
    -- does not define answers magenta, and that shipped once (#81).
    local magenta = 0
    for index = 1, #rows do
        local okName, value = pcall(BfBot.UI._PartyNameColor, index)
        if not okName or type(value) ~= "number" then
            _nok("row " .. index .. " has no name colour")
        elseif value == 0xFF00FF then magenta = magenta + 1 end
        for chip = 1, BfBot.UI.MAX_CHIPS do
            for _, fn in ipairs({ BfBot.UI._PartyChipColor,
                                  BfBot.UI._PartyChipDurationColor }) do
                local okColor, colour = pcall(fn, index, chip)
                if not okColor or type(colour) ~= "number" then
                    _nok("row " .. index .. " chip " .. chip .. " has no colour")
                elseif colour == 0xFF00FF then magenta = magenta + 1 end
            end
        end
    end
    _check(magenta == 0, "no cell asks for a colour this palette lacks")

    -- A party-wide chip shows no portrait and says so instead; a personal
    -- one names its character. Both are gated, because the chip columns are
    -- six fixed slots and an unused one must draw nothing at all.
    for index = 1, #rows do
        for chip = 1, BfBot.UI.MAX_CHIPS do
            local exists = BfBot.UI._PartyChipExists(index, chip)
            local isParty = BfBot.UI._PartyChipIsParty(index, chip)
            if isParty and not exists then
                _nok("row " .. index .. " chip " .. chip
                    .. " is a party chip that does not exist")
            end
            if not exists and BfBot.UI._PartyChipName(index, chip) ~= "" then
                _nok("row " .. index .. " chip " .. chip
                    .. " has no slot but draws a name")
            end
        end
    end
    _ok("every chip slot is either filled or silent")

    -- Ticking and unticking, which is the half no offline test can reach:
    -- it writes through Persist into a party member's own preset.
    local openRow, openCell
    for index, row in ipairs(rows) do
        for cell = 1, BfBot.UI.MAX_CHIPS do
            local chip = BfBot.UI._PartyChip(index, cell)
            if not openRow and chip and chip.state == "open"
                and chip.writeSlot and chip.writeResref then
                openRow, openCell = index, cell
            end
        end
    end
    if not openRow then
        _ok("no buff in this preset has a free recipient to tick (skipped)")
    else
        local row = BfBot.UI._PartyRow(openRow)
        local chip = BfBot.UI._PartyChip(openRow, openCell)
        local sprite = EEex_Sprite_GetInPortrait(chip.writeSlot)
        local before = BfBot.Persist.GetSpellConfig(sprite,
            BfBot.UI._presetIdx, chip.writeResref)
        local wasOn = before and before.on or 0
        local wasTgt = before and before.tgt or nil

        local okTick = pcall(BfBot.UI.ToggleRecipient, openRow, openCell)
        _check(okTick, "ticking " .. tostring(row.name) .. " for "
            .. tostring(chip.name) .. " did not raise")

        local after = BfBot.Persist.GetSpellConfig(sprite,
            BfBot.UI._presetIdx, chip.writeResref)
        _check(after ~= nil and after.on == 1,
            "the tick switched the entry on in its caster's own preset")
        local names = BfBot.UI._TargetNames(after and after.tgt)
        local named = false
        for _, name in ipairs(names) do
            if name == chip.name then named = true end
        end
        _check(named or (after and after.tgt == "p"),
            "and named " .. tostring(chip.name) .. " among its targets")

        -- The row has to be rebuilt before unticking: the cell carries the
        -- write target, and a fresh tick picks its caster while an existing
        -- one keeps the request's. Unticking the stale cell would prove
        -- nothing about undoing what the tick did.
        buffbot_partyTable = BfBot.UI._RefreshPartyRows()
        local back, backCell
        for index, line in ipairs(buffbot_partyTable) do
            if line.key == row.key then
                for cell = 1, BfBot.UI.MAX_CHIPS do
                    local candidate = BfBot.UI._PartyChip(index, cell)
                    if candidate and candidate.key == chip.key then
                        back, backCell = index, cell
                    end
                end
            end
        end
        _check(back ~= nil, "the ticked cell is still there to untick")
        if back then
            local now = BfBot.UI._PartyChip(back, backCell)
            _check(BfBot.Plan.IsChosen(now.state),
                "and reads as chosen: " .. tostring(now.state))
            pcall(BfBot.UI.ToggleRecipient, back, backCell)
            local undone = BfBot.Persist.GetSpellConfig(sprite,
                BfBot.UI._presetIdx, chip.writeResref)
            local undoneNames = BfBot.UI._TargetNames(undone and undone.tgt)
            local stillNamed = false
            for _, name in ipairs(undoneNames) do
                if name == chip.name then stillNamed = true end
            end
            _check((undone == nil) or undone.on == 0 or not stillNamed,
                "unticking took that recipient back out")
        end

        -- Whatever the player had is what they get back; _GuardPhase
        -- restores the table, but saying so here is what makes a failure
        -- above readable rather than a mystery two phases later.
        local restored = BfBot.Persist.GetSpellConfig(sprite,
            BfBot.UI._presetIdx, chip.writeResref)
        if restored then
            restored.on = wasOn
            restored.tgt = wasTgt
        end
        _ok("the entry was put back as it was found")
    end

    -- A click that cannot do anything says why. Three refusals, each with
    -- its own sentence: silence is the one answer a cell must never give.
    for _, state in ipairs({ "locked", "impossible", "covered" }) do
        local found = false
        for index = 1, #rows do
            for cell = 1, BfBot.UI.MAX_CHIPS do
                local chip = BfBot.UI._PartyChip(index, cell)
                if not found and chip and chip.state == state then
                    found = true
                    local okRefuse = pcall(BfBot.UI.ToggleRecipient, index, cell)
                    _check(okRefuse, "a " .. state
                        .. " cell refuses without raising")
                end
            end
        end
        if not found then
            _ok("no " .. state .. " cell in this preset (skipped)")
        end
    end

    -- The search box filters this reading too, and a query that matches
    -- nothing empties the table rather than leaving rows with no chips.
    local firstBuff = rows[1] and rows[1].name
    if firstBuff then
        buffbot_searchText = firstBuff
        local okFiltered, filtered = pcall(BfBot.UI._RefreshPartyRows)
        _check(okFiltered and type(filtered) == "table",
            "the search rebuilt the rows")
        if okFiltered and type(filtered) == "table" then
            _check(#filtered > 0 and #filtered <= #rows,
                "searching \"" .. firstBuff .. "\" narrowed the table to "
                    .. #filtered .. " of " .. #rows)
        end
    else
        _ok("nothing is planned, so there is nothing to search (skipped)")
    end

    buffbot_searchText = "zzz-no-such-buff-zzz"
    local okNone, none = pcall(BfBot.UI._RefreshPartyRows)
    _check(okNone and type(none) == "table" and #none == 0,
        "a query that matches nothing leaves no rows")
    buffbot_partyTable = {}
    _check(BfBot.UI._SearchFoundNothing() == true,
        "the empty-state label notices an empty table")
    buffbot_searchText = ""
    _check(BfBot.UI._SearchFoundNothing() == false,
        "and says nothing when the box is empty")

    -- The layout has to be rebuilt for the other reading: it decides the
    -- footer's height, the list's row height and which header strip is live.
    if BfBot.UI._laidOutCounts then
        BfBot.UI._Layout()
        _check(BfBot.UI._laidOutCounts.recipient == true,
            "the layout records which reading it was built for")
        BfBot.UI._perspective = "caster"
        BfBot.UI._RelayoutIfStale()
        _check(BfBot.UI._laidOutCounts.recipient == false,
            "switching back lays the panel out again")
        BfBot.UI._perspective = "recipient"
    else
        _ok("the panel has never been laid out, so there is nothing to "
            .. "re-lay (skipped)")
    end

    -- The switch itself: live in the party view, inert in the summons view,
    -- where there are no recipients to group by.
    BfBot.UI._view = "summons"
    _check(not BfBot.UI._CanTogglePerspective(),
        "the switch is inert in the summons view")
    _check(not BfBot.UI._IsRecipientView(),
        "and that view keeps its own caster list")
    BfBot.UI._view = "party"
    _check(BfBot.UI._CanTogglePerspective(), "and live again in the party view")

    BfBot.UI._perspective = wasPerspective
    buffbot_searchText = wasSearch
    BfBot.UI._view = wasView
    BfBot.UI._Refresh()
    _ok("the panel is back in the reading it was found in")

    return _summary("Party Table")
    end)
end

-- ============================================================
-- BfBot.Test.RunAll — Full test suite
-- ============================================================
-- Remaining-duration threshold / force re-cast (issue #84)
-- ============================================================

--- Live check of the active-buff policy: that an applied effect's remaining
--- lifetime can really be read off this engine, that the threshold resolves
--- from baldur.ini and the run-scoped toggle, and that the skip decision
--- follows from the two.
---
--- Applies four tagged opcode-142 (portrait icon) effects to the party leader
--- and removes them again with opcode 321 before returning, so nothing of the
--- test survives it. A portrait icon carries no gameplay effect either way.
function BfBot.Test.RefreshThreshold()
    return _GuardPhase("RefreshThreshold", function()
    _reset()
    P("")
    P("========================================")
    P("  Remaining-Duration Threshold")
    P("========================================")
    P("")

    if BfBot.Exec.GetState() == "running" then
        _warning("Skipping: exec currently running")
        return _summary("RefreshThreshold")
    end

    -- ---- 1. API surface ----
    _check(type(BfBot.Exec._EffectRemaining) == "function",
        "_EffectRemaining is a function")
    _check(type(BfBot.Exec._ActiveEffectRemaining) == "function",
        "_ActiveEffectRemaining is a function")
    _check(type(BfBot.Exec._ActiveStateMarkerRemaining) == "function",
        "_ActiveStateMarkerRemaining is a function")
    _check(type(BfBot.Exec._ActiveItemEffectRemaining) == "function",
        "_ActiveItemEffectRemaining is a function")
    _check(type(BfBot.Exec._RefreshThreshold) == "function",
        "_RefreshThreshold is a function")
    _check(type(BfBot.Exec._ActiveBlocksCast) == "function",
        "_ActiveBlocksCast is a function")
    _check(type(BfBot.Exec._ForceAll) == "function",
        "_ForceAll is a function")
    _check(type(BfBot.Exec.GetForceMode) == "function"
            and type(BfBot.Exec.SetForceMode) == "function"
            and type(BfBot.Exec.CycleForceMode) == "function",
        "Exec owns the force selection, reachable without the panel")
    _check(type(BfBot.Persist.GetRefreshBelow) == "function",
        "Persist.GetRefreshBelow is a function")
    _check(type(BfBot.UI.CycleForceRecast) == "function",
        "UI.CycleForceRecast is a function")

    -- ---- 2. Threshold resolution against the real baldur.ini ----
    --
    -- From here on the phase writes the player's real baldur.ini and
    -- applies live effects to a party member, including a PERMANENT one.
    -- This phase runs inside RunAll(), so an error in the middle must not
    -- be able to leave either behind: a stuck portrait-icon effect and a
    -- RefreshBelow of 864000 would read as "re-cast everything, always"
    -- with no visible cause. Everything side-effecting therefore runs in
    -- a pcall, and the restore below runs unconditionally.
    local savedPref = BfBot.Persist.GetPref("RefreshBelow")
    local TAG = "BFBTPRB"

    -- The probes are inert portrait-icon effects (op142, icon PROBE_ICON).
    -- A creature that prevents that icon (op169; IWD:EE's Enrage does for
    -- icon 0) or is immune to op142 (op101) never holds them, so the live
    -- reads use the first party member without such a blocker.
    local PROBE_ICON = 0
    local function _blocksProbe(member)
        local blocked = false
        for _, list in ipairs({ member.m_timedEffectList, member.m_equipedEffectList }) do
            pcall(EEex_Utility_IterateCPtrList, list, function(effect)
                if (effect.m_effectId == 169 and effect.m_dWFlags == PROBE_ICON)
                        or (effect.m_effectId == 101 and effect.m_dWFlags == 142) then
                    blocked = true
                    return true
                end
            end)
        end
        return blocked
    end
    local sprite, blockedMembers = nil, 0
    for slot = 0, 5 do
        local member = EEex_Sprite_GetInPortrait(slot)
        if member then
            if not _blocksProbe(member) then
                sprite = member
                break
            end
            blockedMembers = blockedMembers + 1
        end
    end

    local guarded, guardErr = pcall(function()

        BfBot.Persist.SetRefreshBelow(0)
        _check(BfBot.Exec._RefreshThreshold(0) == 0,
            "option off: threshold 0 - every active buff still skips")
        _check(BfBot.Exec._RefreshThreshold(1) == BfBot.REFRESH_LOW_SECONDS,
            "option off + Refresh Low: falls back to "
                .. tostring(BfBot.REFRESH_LOW_SECONDS) .. "s")
        -- Force All is a flag, not a threshold value: it must work with the
        -- option off and leave the configured threshold untouched (#84).
        _check(BfBot.Exec._RefreshThreshold(2) == 0,
            "Force All does not pretend the threshold is infinite")
        _check(BfBot.Exec._ForceAll(2) == true
                and BfBot.Exec._ForceAll(1) == false
                and BfBot.Exec._ForceAll(0) == false,
            "Force All raises its own flag instead")

        BfBot.Persist.SetRefreshBelow(45)
        _check(BfBot.Persist.GetRefreshBelow() == 45,
            "RefreshBelow round-trips through baldur.ini")
        _check(BfBot.Exec._RefreshThreshold(0) == 45,
            "option 45s reaches the default mode")
        _check(BfBot.Exec._RefreshThreshold(1) == 45,
            "Refresh Low prefers the configured option over the fallback")

        -- A hand-edited baldur.ini must not widen the threshold.
        BfBot.Persist.SetPref("RefreshBelow", -5)
        _check(BfBot.Persist.GetRefreshBelow() == 0,
            "a negative stored value validates back to off")
        BfBot.Persist.SetPref("RefreshBelow", 10 * BfBot.MAX_REFRESH_BELOW)
        _check(BfBot.Persist.GetRefreshBelow() == BfBot.MAX_REFRESH_BELOW,
            "an oversized stored value clamps to "
                .. tostring(BfBot.MAX_REFRESH_BELOW) .. "s")

        -- ---- 3. Reading a LIVE applied effect ----
        -- `sprite` is the handle the unconditional cleanup below uses; do not
        -- shadow it here, or a probe could be applied to one sprite and
        -- cleaned off another.
        local now = BfBot.Exec._GetGameTime()
        if not sprite and blockedMembers > 0 then
            _warning("Every party member prevents the probe icon or is immune"
                .. " to op142 - skipped the live effect reads")
        elseif not sprite then
            _warning("No party member - skipped the live effect reads")
        elseif type(EEex_GameObject_ApplyEffect) ~= "function" then
            _warning("EEex_GameObject_ApplyEffect missing - skipped live reads")
        elseif type(now) ~= "number" then
            _warning("World time unreadable - skipped the live effect reads")
        else
            local probes = {
                { name = "60s timed",   durationType = 0,  duration = 60 },
                { name = "150 ticks",   durationType = 10, duration = 150 },
                { name = "permanent",   durationType = 9,  duration = 0 },
                { name = "delayed 60s", durationType = 3,  duration = 60 },
            }
            local applied = 0
            for _, probe in ipairs(probes) do
                local ok = pcall(EEex_GameObject_ApplyEffect, sprite, {
                    effectID     = 142,   -- Display Portrait Icon: timed, inert
                    targetType   = 2,
                    effectAmount = 1,
                    dwFlags      = PROBE_ICON,
                    durationType = probe.durationType,
                    duration     = probe.duration,
                    m_sourceRes  = TAG,
                    sourceID     = sprite.m_id,
                    sourceTarget = sprite.m_id,
                })
                if ok then applied = applied + 1
                else _nok("could not apply the " .. probe.name .. " probe") end
            end
            _check(applied == #probes,
                "applied " .. applied .. "/" .. #probes .. " probe effects")

            -- Collect what the engine now reports for each of them.
            local seen = {}
            local permanent, pending, timed = 0, 0, 0
            local permLeft, permDetail = nil, nil
            pcall(function()
                EEex_Utility_IterateCPtrList(sprite.m_timedEffectList,
                    function(effect)
                        if effect.m_sourceRes:get() ~= TAG then return end
                        local left, detail =
                            BfBot.Exec._EffectRemaining(effect, now)
                        seen[#seen + 1] = string.format("dt=%s -> %s",
                            tostring(effect.m_durationType),
                            BfBot.Exec._FormatRemaining(left, detail))
                        if detail == "perm" then
                            permanent = permanent + 1
                            permLeft, permDetail = left, detail
                        elseif detail == "pending" then pending = pending + 1
                        elseif detail == nil and left < math.huge then
                            timed = timed + 1
                        end
                    end)
            end)
            for _, line in ipairs(seen) do P("    " .. line) end

            _check(timed >= 2,
                "both timed probes report a finite remaining lifetime ("
                    .. timed .. ")")
            _check(permanent >= 1, "the permanent probe reports permanent")
            if pending < 1 then
                _warning("the delayed probe already fired - timing 6 not seen")
            else
                _ok("the delayed probe reports pending, not a remainder")
            end

            -- The permanent and delayed probes must NOT hide the 60s deadline:
            -- real spells carry such siblings (live Armor has an op174 in mode 7).
            local left, detail = BfBot.Exec._ActiveEffectRemaining(sprite, TAG)
            _check(detail == nil and type(left) == "number" and left < math.huge,
                "a readable deadline wins over permanent/delayed siblings ("
                    .. BfBot.Exec._FormatRemaining(left, detail) .. ")")
            _check(type(left) == "number" and left > 30,
                "and it is the LONGEST readable one, the 60s probe")
            _check(BfBot.Exec._ActiveEffectRemaining(sprite, "BFBTNON") == nil,
                "an unrelated resref reports nothing active")

            -- The skip decision itself, on live data.
            _check(BfBot.Exec._ActiveBlocksCast(left, 0, false) == true,
                "an active buff blocks a cast at threshold 0")
            _check(BfBot.Exec._ActiveBlocksCast(left, 3600, false) == false,
                "and is cast again once the threshold is above what is left")
            _check(BfBot.Exec._ActiveBlocksCast(left, 0, true) == false,
                "Force All casts through regardless, at threshold 0")

            -- The case only the flag can reach: the permanent probe reports no
            -- remaining lifetime at all, so no threshold can ever refresh it.
            if permDetail == "perm" then
                _check(permLeft == math.huge,
                    "the permanent probe reports no readable lifetime")
                _check(BfBot.Exec._ActiveBlocksCast(permLeft,
                        BfBot.MAX_REFRESH_BELOW, false) == true,
                    "a permanent buff skips even at the largest threshold allowed")
                _check(BfBot.Exec._ActiveBlocksCast(permLeft, 0, true) == false,
                    "and Force All casts it again anyway")
            else
                _warning("no permanent probe measured - skipping the Force All "
                    .. "override check on a permanent effect")
            end

        end

    end)

    -- ---- 4. Unconditional cleanup, whether or not the above finished ----
    -- Opcode 321 removes effects by source resource. Safe to repeat: if
    -- the probes were already removed it matches nothing.
    if sprite and type(EEex_GameObject_ApplyEffect) == "function" then
        pcall(EEex_GameObject_ApplyEffect, sprite, {
            effectID     = 321,
            targetType   = 2,
            res          = TAG,
            sourceID     = sprite.m_id,
            sourceTarget = sprite.m_id,
        })
        local leftover = BfBot.Exec._ActiveEffectRemaining(sprite, TAG)
        if leftover == nil then
            _ok("probe effects removed again - nothing left on the sprite")
        else
            _nok("probe effects SURVIVED cleanup: reload without saving")
        end
    end

    -- _GuardPhase afterwards also removes the key again when the player's
    -- baldur.ini never had it.
    BfBot.Persist.SetPref("RefreshBelow", savedPref)
    _check(BfBot.Persist.GetPref("RefreshBelow") == savedPref,
        "restored the player's own RefreshBelow setting")

    -- A failure inside the guarded part must fail the phase, not vanish.
    if not guarded then
        _nok("the guarded section errored: " .. tostring(guardErr))
    end

    return _summary("RefreshThreshold")
    end)
end

-- ============================================================

--- The predicted spellbook of a clone that does not exist yet (#107).
---
--- Everything here needs a game. `ReadProfile` reads a sprite's stats and its
--- memorized lists, `Rule` reads an MXSPL 2DA, `ReadCreature` parses a CRE,
--- and `PredictedSummons` walks the party's presets -- none of which an
--- offline test can do, which is why v1.14.0 shipped with this uncovered.
---
--- The save decides how much can be exercised: a party with no caster, or a
--- preset with no creation step, skips the parts it cannot reach and says so
--- rather than passing silently.
function BfBot.Test.SummonPrediction()
    -- GetSummonPreset creates a preset on the protagonist, and the phase
    -- reads the player's own party presets.
    return _GuardPhase("Summon Prediction", function()
    P("=== Phase: Summon Prediction (issue #107) ===")

    if not BfBot.Summon or not BfBot.Summon.Predict then
        _nok("BfBot.Summon is not loaded")
        return _summary("Summon Prediction")
    end

    -- ------------------------------------------------------------------
    -- The 2DA rules. nil and 0 mean different things here, so both are
    -- checked: "no rules" must never be read as "no spell slots".
    -- ------------------------------------------------------------------
    BfBot.Summon.ClearRules()
    local wiz = BfBot.Summon.Rule("MXSPLWIZ", 1, 1)
    _check(wiz ~= nil, "MXSPLWIZ is readable (a level-1 mage's level-1 slots: "
        .. tostring(wiz) .. ")")
    if wiz ~= nil then
        _check(type(wiz) == "number" and wiz >= 1,
            "and a level-1 mage has at least one level-1 slot")
    end
    local missing = BfBot.Summon.Rule("BFBTNOPE", 1, 1)
    _check(missing == nil, "an absent table answers nil, not 0")

    -- ------------------------------------------------------------------
    -- Reading a real party member.
    -- ------------------------------------------------------------------
    local caster, casterSlot
    for slot = 0, 5 do
        local sprite = EEex_Sprite_GetInPortrait(slot)
        if sprite and not caster then
            local profile = BfBot.Summon.ReadProfile(sprite)
            if profile then
                local spells = 0
                for _, levels in pairs(profile.books or {}) do
                    for _, entries in ipairs(levels) do
                        spells = spells + #entries
                    end
                end
                if spells > 0 then caster, casterSlot = profile, slot end
            end
        end
    end

    if not caster then
        _ok("no party member has a memorized spell in this save "
            .. "(profile and prediction skipped)")
    else
        P("  owner: slot " .. casterSlot .. " class=" .. tostring(caster.class)
            .. " levels=" .. table.concat(caster.levels, "/")
            .. " wis=" .. tostring(caster.wis)
            .. " kit=" .. tostring(caster.kit))
        _check(type(caster.class) == "number" and caster.class >= 1,
            "the profile carries a class from the engine")
        _check(type(caster.levels) == "table" and #caster.levels == 3,
            "and three level fields")
        _check(type(caster.copyLevel) == "number",
            "and the engine's own average level ("
            .. tostring(caster.copyLevel) .. "), which the drain uses")

        -- Every memorized entry needs the generic name the engine sorts by:
        -- the resref fallback would move hidden spells to the end and
        -- predict the wrong survivors.
        local named, total = 0, 0
        for _, levels in pairs(caster.books or {}) do
            for _, entries in ipairs(levels) do
                for _, entry in ipairs(entries) do
                    total = total + 1
                    if entry.sortName ~= nil then named = named + 1 end
                end
            end
        end
        _check(total > 0 and named == total,
            "every memorized entry carries a sort name (" .. named
            .. " of " .. total .. ")")

        -- The two image types, against the real spell-slot tables.
        local image, whyImage = BfBot.Summon.Predict(caster, 2)
        _check(image ~= nil, "a Project Image is predicted"
            .. (image and "" or ": " .. tostring(whyImage)))
        local sim, whySim = BfBot.Summon.Predict(caster, 3)
        _check(sim ~= nil, "a Simulacrum is predicted"
            .. (sim and "" or ": " .. tostring(whySim)))

        if image and sim then
            _check(sim.drain >= 0, "the Simulacrum drain is a number ("
                .. sim.drain .. ")")
            _check(image.drain == 0, "and a Project Image drains nothing")
            -- A Simulacrum at a reduced level can hold no more than the
            -- image does, which copies the book as it stands.
            local imageTotal, simTotal = 0, 0
            for _, count in pairs(image.counts) do imageTotal = imageTotal + count end
            for _, count in pairs(sim.counts) do simTotal = simTotal + count end
            P("  predicted uses: image=" .. imageTotal .. " sim=" .. simTotal)
            _check(imageTotal >= 0 and simTotal >= 0,
                "both predictions count their uses")

            -- The rows are the shape the panel and the plan expect.
            local rows = BfBot.Summon.BuildRows(caster, sim)
            local shaped, sample = 0, nil
            for resref, row in pairs(rows or {}) do
                shaped = shaped + 1
                sample = sample or (resref .. " '" .. tostring(row.name)
                    .. "' lvl " .. tostring(row.casterLevel))
                if row.predicted ~= 1 then
                    _nok("a predicted row is not marked predicted: " .. resref)
                end
            end
            if shaped > 0 then
                _check(true, "the predicted rows are built (" .. shaped
                    .. ", e.g. " .. tostring(sample) .. ")")
            else
                _ok("this owner's prediction yields no rows (nothing "
                    .. "memorized that survives the copy)")
            end
        end
    end

    -- ------------------------------------------------------------------
    -- Reading what a spell creates, off the installed data.
    -- ------------------------------------------------------------------
    local probed, creators = 0, 0
    for slot = 0, 5 do
        local sprite = EEex_Sprite_GetInPortrait(slot)
        if sprite then
            local okScan, rows = pcall(BfBot.Scan.GetCastableSpells, sprite)
            if okScan and rows then
                for _, row in pairs(rows) do
                    if probed < 40 then
                        probed = probed + 1
                        local found = BfBot.Summon.Creators(row)
                        if #found > 0 then
                            creators = creators + 1
                            P("  creates: " .. tostring(row.name) .. " -> "
                                .. tostring(found[1].kind)
                                .. tostring(found[1].image or "")
                                .. tostring(found[1].resource or ""))
                        end
                    end
                end
            end
        end
    end
    _check(probed > 0, "the discovery walk ran over real spells (" .. probed
        .. " probed, " .. creators .. " create a caster)")

    -- ------------------------------------------------------------------
    -- The predicted tabs, and that a preset keyed to one is the preset the
    -- real spawn would read.
    -- ------------------------------------------------------------------
    local predicted = BfBot.Summon.PredictedSummons(BfBot.UI and BfBot.UI._presetIdx or 1)
    _check(type(predicted) == "table",
        "the predicted-summon sweep answers a list (" .. #predicted .. ")")

    if #predicted == 0 then
        _ok("no preset in this save creates a clone (tab checks skipped)")
    else
        local entry = predicted[1]
        P("  predicted tab: " .. entry.name .. " identity=" .. entry.identity)
        _check(entry.predicted == 1, "the entry is marked predicted")
        _check(type(entry.oid) == "number" and entry.oid < 0,
            "and carries a negative id, which no engine object can collide with")

        -- The property the whole feature rests on.
        local live = BfBot.Scan._SummonIdentity({
            kind = "clone", ownerName = entry.ownerName })
        _check(entry.identity == live,
            "the identity is the one the real spawn will have (" .. live .. ")")

        local rows, why = BfBot.Summon.PredictedRows(entry)
        _check(rows ~= nil, "the tab has rows to show"
            .. (rows and "" or ": " .. tostring(why)))

        -- Seeding: the tab must not open empty, or the feature looks broken.
        if BfBot.UI and BfBot.UI._EnsureSummonPreset then
            local okSeed = pcall(BfBot.UI._EnsureSummonPreset, entry)
            _check(okSeed, "seeding the predicted tab did not raise")
            local preset = BfBot.Persist.PeekSummonPreset(entry.identity,
                BfBot.UI._presetIdx)
            _check(preset ~= nil and type(preset.spells) == "table",
                "and the preset exists afterwards")
            if preset and type(preset.spells) == "table" then
                local seeded = 0
                for _ in pairs(preset.spells) do seeded = seeded + 1 end
                _ok("the predicted tab seeded " .. seeded .. " entries")
            end
        end
    end

    return _summary("Summon Prediction")
    end)
end

--- Verify Auto-Pause: Spell Cast suppression, restore, external change preservation,
--- and crash-marker recovery (#121). Runs inside _GuardPhase so the player's own
--- option and INI key are never altered.
function BfBot.Test.AutoPause()
    return _GuardPhase("Auto-Pause Suppression", function()
    _reset()
    P("=== Auto-Pause Suppression (#121) ===")

    local apz = BfBot.Apz
    _check(type(apz) == "table", "BfBot.Apz module loaded")
    if type(apz) ~= "table" then return _summary("Auto-Pause Suppression") end
    _check(type(apz.Suppress) == "function" and type(apz.Restore) == "function"
        and type(apz.Recover) == "function" and type(apz.Tick) == "function",
        "Suppress / Restore / Recover / Tick functions present")

    if type(Infinity_GetOption) ~= "function" or type(Infinity_ChangeOption) ~= "function" then
        _ok("Infinity_GetOption/ChangeOption unavailable on this build (skipping live option checks)")
        return _summary("Auto-Pause Suppression")
    end

    local function resetMarker()
        apz.record = nil
        apz._lastTry = nil
        apz._recoverWarned = false
        if type(Infinity_RemoveINIEntry) == "function" then
            pcall(Infinity_RemoveINIEntry, "BuffBot", "AutoPauseRestore")
        elseif type(Infinity_SetINIValue) == "function" then
            pcall(Infinity_SetINIValue, "BuffBot", "AutoPauseRestore", -1)
        end
    end

    resetMarker()
    Infinity_ChangeOption(31, 1, 10)
    local onVal = Infinity_GetOption(31, 10)
    _check(type(onVal) == "number" and onVal ~= 0,
        "option (31, 10) enabled (read back " .. tostring(onVal) .. ")")

    local sOk = apz.Suppress()
    _check(sOk == true, "Suppress() succeeds when option is on")
    _check(Infinity_GetOption(31, 10) == 0, "Suppress() clears option (31, 10) to 0")
    _check(type(apz.record) == "table" and apz.record.original == onVal,
        "Suppress() records original value " .. tostring(onVal))
    _check(Infinity_GetINIValue("BuffBot", "AutoPauseRestore", -1) == onVal,
        "Suppress() writes AutoPauseRestore=" .. tostring(onVal) .. " INI crash marker")

    apz.Tick()
    _check(Infinity_GetOption(31, 10) == 0 and apz.record ~= nil,
        "Tick() leaves active suppression untouched")

    local rOk = apz.Restore("test")
    _check(rOk == true, "Restore() returns true")
    _check(Infinity_GetOption(31, 10) == onVal,
        "Restore() restores option (31, 10) to " .. tostring(onVal))
    _check(apz.record == nil, "Restore() clears ownership record")
    _check(Infinity_GetINIValue("BuffBot", "AutoPauseRestore", -1) == -1,
        "Restore() clears AutoPauseRestore INI marker")
    if type(Infinity_GetINIString) == "function" and type(Infinity_RemoveINIEntry) == "function" then
        _check(Infinity_GetINIString("BuffBot", "AutoPauseRestore", "__absent__") == "__absent__",
            "Restore() removes AutoPauseRestore INI entry cleanly")
    end

    -- Already off: no-op, Restore never turns it on
    resetMarker()
    Infinity_ChangeOption(31, 0, 10)
    local offOk = apz.Suppress()
    _check(offOk == true and apz.record == nil, "Suppress() is a no-op when option is already 0")
    apz.Restore("already-off")
    _check(Infinity_GetOption(31, 10) == 0, "Restore() keeps option off when it started off")

    -- Mid-run external change is preserved
    resetMarker()
    Infinity_ChangeOption(31, 1, 10)
    apz.Suppress()
    Infinity_ChangeOption(31, 1, 10)
    local extOk = apz.Restore("external")
    _check(extOk == true and apz.record == nil and Infinity_GetOption(31, 10) == onVal,
        "Restore() releases ownership without overwriting an outside change")

    -- Crash-marker recovery on next tick (even when marker stores boolean 1)
    resetMarker()
    Infinity_ChangeOption(31, 0, 10)
    Infinity_SetINIValue("BuffBot", "AutoPauseRestore", 1)
    apz.Tick()
    _check(Infinity_GetOption(31, 10) == onVal, "Tick() recovers interrupted run from INI marker")
    _check(Infinity_GetINIValue("BuffBot", "AutoPauseRestore", -1) == -1,
        "Tick() clears INI marker after crash recovery")

    resetMarker()
    return _summary("Auto-Pause Suppression")
    end)
end

function BfBot.Test.RunAll()
    -- Open log file so output is captured
    BfBot._OpenLog()

    -- The whole suite runs against scratch player state as well, so a phase
    -- that reaches it only indirectly (GetConfig creates a missing config)
    -- leaves nothing behind either, and a raise ends the run cleanly.
    local ran, allOk, problems = _WithPlayerState(function()
    P("========================================")
    P("  BuffBot Test Suite v" .. (BfBot.VERSION or "?"))
    P("========================================")

    -- Phase 1: Field verification (must pass)
    local fieldsOk = BfBot.Test.CheckFields()
    P("")
    if not fieldsOk then
        P("CRITICAL: Field verification failed.")
        P("Run BfBot.Test.DumpFeatureBlocks('SPWI305') to investigate.")
        return false
    end

    -- Phase 2: Known spell classification
    local classOk = BfBot.Test.VerifyKnownSpells()
    P("")

    -- Phase 3: Party scan
    local scanOk = BfBot.Test.ScanAll()
    P("")

    -- Phase 4: Persistence
    local persistOk = BfBot.Test.Persist()
    P("")

    -- Phase: EEex v0.11 callback and marshal compatibility
    local eeexCompatOk = BfBot.Test.EEexCompatibility()
    P("")

    -- Phase 5: Quick Cast
    local qcOk = BfBot.Test.QuickCast()
    P("")

    -- Phase 6: Overrides
    local ovrOk = BfBot.Test.Override()
    P("")

    -- Phase 7: Export/Import
    local exportOk = BfBot.Test.ExportImport()
    P("")

    -- Phase 8: Scanner Refactor
    local scanRefOk = BfBot.Test.ScannerRefactor()
    P("")

    -- Phase 9: Target Picker
    local tgtOk = BfBot.Test.TargetPicker()
    P("")

    -- Phase 10: Combat Safety
    local combatOk = BfBot.Test.CombatSafety()
    P("")

    -- Phase 11: Subwindow Selection
    local subwinOk = BfBot.Test.SubwindowDetection()
    P("")

    -- Phase: Spell Lock Persistence
    local lockOk = BfBot.Test.SpellLockPersist()
    P("")

    -- Phase: Summon Casters (caster keys + resolver, issue #19)
    local summonOk = BfBot.Test.SummonCasters()
    P("")

    -- Phase: Name Strip (cdtweaks Colorize NPC Names compat)
    local nameStripOk = BfBot.Test.NameStrip()
    P("")

    -- Phase: Spell Lock Order
    local lockOrderOk = BfBot.Test.SpellLockOrder()
    P("")

    -- Phase: Add Spell picker ordering (issue #63)
    local pickerSortOk = BfBot.Test.SpellPickerSort()
    P("")

    -- Phase: Selection preservation across event-driven refreshes (issue #67)
    local selectionOk = BfBot.Test.SelectionRefresh()
    P("")

    -- Phase 12: Movable Panel
    local movPanelOk = BfBot.Test.MovablePanel()
    P("")

    -- Phase 13: Duration Recursion (issue #33)
    local durRecOk = BfBot.Test.DurationRecursion()
    P("")

    -- Phase: leftover F12 innates from earlier versions are removed
    local legacyInnateOk = BfBot.Test.LegacyInnateCleanup()
    P("")

    -- Phase 14: Theming (issue #32)
    local themingOk = BfBot.Test.Theming()
    P("")

    -- Phase 15: Stale State Recovery (issue #38)
    local staleOk = BfBot.Test.StaleState()
    P("")

    -- Phase 16: Items + potions
    local itemsOk = BfBot.Test.Items()
    P("")

    -- Phase 17: Watchdog / stuck-caster recovery (multiplayer hang)
    local watchdogOk = BfBot.Test.Watchdog()
    P("")

    -- Phase 18: Multiplayer caster filter
    local mpOk = BfBot.Test.Mp()
    P("")

    -- Phase 19: Remaining-duration threshold / force re-cast (issue #84)
    local refreshOk = BfBot.Test.RefreshThreshold()
    P("")

    -- Phase: Shared plan model against the live party (issue #81)
    local planOk = BfBot.Test.PlanModel()
    P("")

    -- Phase: the same plan as one row per buff (issue #81)
    local recipientOk = BfBot.Test.PartyTable()
    P("")

    -- Phase: the predicted book of a clone that is not there yet
    local predictionOk = BfBot.Test.SummonPrediction()
    P("")

    -- Phase: Auto-Pause: Spell Cast suppression & crash recovery (#121)
    local apzOk = BfBot.Test.AutoPause()
    P("")

    -- Summary
    P("========================================")
    P("  Fields: " .. (fieldsOk and "PASS" or "FAIL"))
    P("  Classification: " .. (classOk and "PASS" or "FAIL"))
    P("  Party scan: " .. (scanOk and "PASS" or "FAIL"))
    P("  Persistence: " .. (persistOk and "PASS" or "FAIL"))
    P("  EEex Compatibility: " .. (eeexCompatOk and "PASS" or "FAIL"))
    P("  Quick Cast: " .. (qcOk and "PASS" or "FAIL"))
    P("  Overrides: " .. (ovrOk and "PASS" or "FAIL"))
    P("  Export/Import: " .. (exportOk and "PASS" or "FAIL"))
    P("  Scanner Refactor: " .. (scanRefOk and "PASS" or "FAIL"))
    P("  Target Picker: " .. (tgtOk and "PASS" or "FAIL"))
    P("  Combat Safety: " .. (combatOk and "PASS" or "FAIL"))
    P("  Subwindow Selection: " .. (subwinOk and "PASS" or "FAIL"))
    P("  Spell Lock Persist: " .. (lockOk and "PASS" or "FAIL"))
    P("  Summon Casters:     " .. (summonOk and "PASS" or "FAIL"))
    P("  Name Strip:         " .. (nameStripOk and "PASS" or "FAIL"))
    P("  Spell Lock Order:   " .. (lockOrderOk and "PASS" or "FAIL"))
    P("  Spell Picker Sort:  " .. (pickerSortOk and "PASS" or "FAIL"))
    P("  Selection Refresh:   " .. (selectionOk and "PASS" or "FAIL"))
    P("  Movable Panel: " .. (movPanelOk and "PASS" or "FAIL"))
    P("  Duration Recursion: " .. (durRecOk and "PASS" or "FAIL"))
    P("  Legacy Innates:     " .. (legacyInnateOk and "PASS" or "FAIL"))
    P("  Theming: " .. (themingOk and "PASS" or "FAIL"))
    P("  Stale State: " .. (staleOk and "PASS" or "FAIL"))
    P("  Items: " .. (itemsOk and "PASS" or "FAIL"))
    P("  Watchdog: " .. (watchdogOk and "PASS" or "FAIL"))
    P("  Multiplayer: " .. (mpOk and "PASS" or "FAIL"))
    P("  Refresh Threshold:  " .. (refreshOk and "PASS" or "FAIL"))
    P("  Plan Model:         " .. (planOk and "PASS" or "FAIL"))
    P("  Party Table:        " .. (recipientOk and "PASS" or "FAIL"))
    P("  Summon Prediction:  " .. (predictionOk and "PASS" or "FAIL"))
    P("  Auto-Pause:         " .. (apzOk and "PASS" or "FAIL"))
    P("========================================")
    P("Log written to: " .. BfBot._logFile)

    return fieldsOk and classOk and scanOk and persistOk and qcOk and ovrOk and exportOk and scanRefOk and tgtOk and combatOk and subwinOk and lockOk and summonOk and nameStripOk and lockOrderOk and pickerSortOk and selectionOk and movPanelOk and durRecOk and legacyInnateOk and themingOk and staleOk and itemsOk and watchdogOk and mpOk and eeexCompatOk and refreshOk and planOk and recipientOk and predictionOk and apzOk
    end)

    for _, problem in ipairs(problems) do
        P("CRITICAL: could not restore " .. problem)
    end
    if not ran then
        P("CRITICAL: the suite stopped: " .. tostring(allOk))
    end
    BfBot._CloseLog()
    return ran and allOk and #problems == 0
end

-- ============================================================
-- BfBot.Test.BuildTestQueue — Full dynamic buff discovery
-- ============================================================

--- Scan ALL party members for ALL memorized buff spells and build a queue.
-- Returns: queue table suitable for BfBot.Exec.Start(), or nil if nothing found
function BfBot.Test.BuildTestQueue()
    P("[BuffBot] Scanning party for ALL buff spells...")

    local queue = {}
    local totalSpells = 0
    local totalBuffs = 0

    -- Duration category sort order: long buffs first (most valuable to have up)
    local durOrder = { permanent = 1, long = 2, short = 3, instant = 4 }

    for slot = 0, 5 do
        local sprite = EEex_Sprite_GetInPortrait(slot)
        if not sprite then goto nextSlot end

        local name = BfBot._GetName(sprite)
        BfBot.Scan.Invalidate(sprite)
        local spells, count = BfBot.Scan.GetCastableSpells(sprite)
        if not spells or count == 0 then goto nextSlot end

        totalSpells = totalSpells + count
        local casterBuffs = {}

        for resref, data in pairs(spells) do
            if data.class and data.class.isBuff and data.count > 0 then
                local target = (data.class.defaultTarget == "s") and "self" or "all"
                table.insert(casterBuffs, {
                    caster = slot,
                    spell = resref,
                    target = target,
                    name = data.name or resref,
                    durCat = data.durCat or "?",
                    duration = data.duration or 0,
                    level = data.level or 0,
                    count = data.count,
                })
            end
        end

        -- Sort: long buffs first, then short, then by level desc, then name
        table.sort(casterBuffs, function(a, b)
            local oa = durOrder[a.durCat] or 5
            local ob = durOrder[b.durCat] or 5
            if oa ~= ob then return oa < ob end
            if a.duration ~= b.duration then return a.duration > b.duration end
            if a.level ~= b.level then return a.level > b.level end
            return a.name < b.name
        end)

        totalBuffs = totalBuffs + #casterBuffs
        P(string.format("[BuffBot]   %s (slot %d): %d buffs of %d spells",
            name, slot, #casterBuffs, count))
        for _, b in ipairs(casterBuffs) do
            P(string.format("[BuffBot]     %s [%s] L%d x%d (%s)",
                b.name, b.spell, b.level, b.count, b.durCat))
            table.insert(queue, { caster = b.caster, spell = b.spell, target = b.target })
        end

        ::nextSlot::
    end

    P(string.format("[BuffBot] Total: %d buffs from %d spells across party", totalBuffs, totalSpells))

    if #queue == 0 then
        P("[BuffBot] No buff spells found! Make sure characters have buffs memorized.")
        return nil
    end

    return queue
end

-- ============================================================
-- BfBot.Test.Persist — Persistence module tests
-- ============================================================

--- Helper: recursively check that no value in a table is boolean.
local function _hasBooleans(tbl, path)
    path = path or "config"
    for k, v in pairs(tbl) do
        local vt = type(v)
        local kpath = path .. "." .. tostring(k)
        if vt == "boolean" then
            return true, kpath
        elseif vt == "table" then
            local found, where = _hasBooleans(v, kpath)
            if found then return true, where end
        end
    end
    return false, nil
end

--- Helper: count entries in a table (pairs).
local function _tcount(tbl)
    local n = 0
    for _ in pairs(tbl) do n = n + 1 end
    return n
end

--- Test the persistence module.
-- Usage from console: BfBot.Test.Persist()
function BfBot.Test.Persist()
    return _GuardPhase("Persistence", function()
    _reset()
    P("")
    P("========================================")
    P("  Phase 4: Persistence Tests")
    P("========================================")
    P("")

    -- Need at least one party member
    local sprite = EEex_Sprite_GetInPortrait(0)
    if not sprite then
        _nok("No party member in slot 0")
        return _summary("Persistence")
    end
    _ok("Got sprite for slot 0")

    -- ---- Test 1: GetDefaultConfig ----
    P("")
    P("  [1] Default config structure")

    local defCfg = BfBot.Persist.GetDefaultConfig()
    if defCfg then _ok("GetDefaultConfig() returned table")
    else _nok("GetDefaultConfig() returned nil"); return _summary("Persistence") end

    if defCfg.v == BfBot.Persist._SCHEMA_VERSION then _ok("Schema version: " .. defCfg.v)
    else _nok("Schema version: expected " .. BfBot.Persist._SCHEMA_VERSION .. ", got " .. tostring(defCfg.v)) end

    if defCfg.ap == 1 then _ok("Active preset: 1")
    else _nok("Active preset: expected 1, got " .. tostring(defCfg.ap)) end

    if defCfg.presets and defCfg.presets[1] and defCfg.presets[1].name == "Long Buffs" then
        _ok("Preset 1: Long Buffs")
    else _nok("Preset 1 missing or wrong name") end

    if defCfg.presets and defCfg.presets[2] and defCfg.presets[2].name == "Short Buffs" then
        _ok("Preset 2: Short Buffs")
    else _nok("Preset 2 missing or wrong name") end

    if defCfg.opts and defCfg.opts.skip == 1 then _ok("opts.skip = 1")
    else _nok("opts.skip missing or wrong") end

    if defCfg.presets[1].qc == 0 then _ok("preset 1 qc = 0")
    else _nok("preset 1 qc missing or wrong") end

    -- ---- Test 2: Boolean safety on default config ----
    P("")
    P("  [2] Boolean safety (default config)")

    local hasBool, boolPath = _hasBooleans(defCfg)
    if not hasBool then _ok("No booleans in default config")
    else _nok("Boolean found at " .. tostring(boolPath)) end

    -- ---- Test 2b: Marshal-safe copy and export boundary ----
    P("")
    P("  [2b] Marshal-safe, non-mutating export")

    do
        local shared = { enabled = true, label = "shared" }
        local unsafeFunction = function() return "live" end
        local unsafeThread = coroutine.create(function() end)
        local source = {
            enabled = true,
            nested = { disabled = false },
            left = shared,
            right = shared,
            unsafeFunction = unsafeFunction,
            unsafeUserdata = sprite,
            unsafeThread = unsafeThread,
            [1] = "numeric key survives",
            [true] = "boolean key drops",
        }
        source.self = source

        local safe, dropped = BfBot.Persist._MarshalSafeCopy(source)
        _check(type(safe) == "table" and safe.enabled == 1
            and safe.nested.disabled == 0,
            "Marshal copy converts nested booleans to 1/0")
        _check(safe[1] == "numeric key survives" and safe[true] == nil,
            "Marshal copy drops boolean key without colliding with numeric key 1")
        _check(safe.unsafeFunction == nil and safe.unsafeUserdata == nil
            and safe.unsafeThread == nil and safe.self == nil and dropped >= 5,
            "Marshal copy drops unsafe values, keys, and cycles")
        _check(type(safe.left) == "table" and type(safe.right) == "table"
            and safe.left.enabled == 1 and safe.right.enabled == 1
            and safe.left ~= safe.right,
            "Marshal copy preserves shared acyclic child on both paths")
        _check(source.enabled == true and source.nested.disabled == false
            and source.left == shared and source.right == shared
            and shared.enabled == true and source.unsafeFunction == unsafeFunction
            and source.unsafeUserdata == sprite and source.unsafeThread == unsafeThread
            and source.self == source and source[true] == "boolean key drops",
            "Marshal copy leaves hostile source deeply unchanged")

        -- Exercise the real export boundary while guaranteeing restoration of
        -- the player's live UDAux config and every temporarily replaced hook.
        local auxOk, aux = pcall(EEex_GetUDAux, sprite)
        if not auxOk or type(aux) ~= "table" then
            _nok("Could not access UDAux for protected export fixture")
        else
            local savedConfig = aux[BfBot.Persist._KEY]
            local savedWarn = BfBot._Warn
            local savedIsCopy = EEex and EEex.IsMarshallingCopy
            local warnings = {}
            local exportOk, exported = pcall(function()
                aux[BfBot.Persist._KEY] = source
                BfBot._Warn = function(message)
                    warnings[#warnings + 1] = message
                end
                if EEex then
                    EEex.IsMarshallingCopy = function() return false end
                end
                return BfBot.Persist._Export(sprite)
            end)

            -- Cleanup is unconditional and happens before any assertions.
            aux[BfBot.Persist._KEY] = savedConfig
            BfBot._Warn = savedWarn
            if EEex then EEex.IsMarshallingCopy = savedIsCopy end

            _check(exportOk and type(exported) == "table"
                and type(exported.cfg) == "table"
                and exported.cfg ~= source and exported.cfg.enabled == 1
                and exported.cfg.unsafeFunction == nil and exported.cfg.self == nil,
                "Export returns a fresh marshal-safe cfg copy")
            _check(#warnings == 1,
                "Export warns once when marshal-unsafe data is dropped")
            _check(aux[BfBot.Persist._KEY] == savedConfig
                and source.enabled == true and source.self == source,
                "Export fixture restores UDAux and does not mutate live source")
        end
    end

    -- ---- Test 3: Create default config for sprite (with auto-population) ----
    P("")
    P("  [3] CreateDefaultConfig + auto-population")

    -- Clear existing config
    pcall(function()
        EEex_GetUDAux(sprite)[BfBot.Persist._KEY] = nil
    end)

    local config = BfBot.Persist.GetConfig(sprite)
    if config then _ok("GetConfig returned config after clear")
    else _nok("GetConfig returned nil"); return _summary("Persistence") end

    if config.v == BfBot.Persist._SCHEMA_VERSION then _ok("Created config has correct version")
    else _nok("Created config version: " .. tostring(config.v)) end

    -- Check auto-population (both presets should have ALL buff spells)
    local p1Count = _tcount(config.presets[1].spells)
    local p2Count = _tcount(config.presets[2].spells)
    P("    Preset 1 (Long Buffs): " .. p1Count .. " spells total")
    P("    Preset 2 (Short Buffs): " .. p2Count .. " spells total")

    if p1Count > 0 or p2Count > 0 then
        _ok("Auto-populated " .. p1Count .. " buff spells into both presets")
    else
        _warning("No buff spells auto-populated (character may have no buffs memorized)")
    end

    if p1Count == p2Count then
        _ok("Both presets have equal spell count (" .. p1Count .. ")")
    else
        _nok("Preset counts differ: P1=" .. p1Count .. " P2=" .. p2Count)
    end

    -- Check priorities are sequential and enabled spells sort before disabled
    if p1Count > 0 then
        local maxPri = 0
        local priOk = true
        local maxEnabledPri, minDisabledPri = 0, 9999
        for _, entry in pairs(config.presets[1].spells) do
            if entry.pri > maxPri then maxPri = entry.pri end
            if type(entry.pri) ~= "number" then priOk = false end
            if entry.on == 1 and entry.pri > maxEnabledPri then maxEnabledPri = entry.pri end
            if entry.on == 0 and entry.pri < minDisabledPri then minDisabledPri = entry.pri end
        end
        if priOk and maxPri <= p1Count then _ok("Preset 1 priorities sequential (max=" .. maxPri .. ")")
        elseif priOk then _warning("Preset 1 max priority " .. maxPri .. " > count " .. p1Count)
        else _nok("Preset 1 has non-numeric priorities") end

        if maxEnabledPri > 0 and minDisabledPri < 9999 then
            if maxEnabledPri < minDisabledPri then
                _ok("Preset 1: enabled spells have lower pri than disabled")
            else
                _nok("Preset 1: enabled pri " .. maxEnabledPri .. " >= disabled pri " .. minDisabledPri)
            end
        end
    end

    -- Boolean safety on created config
    hasBool, boolPath = _hasBooleans(config)
    if not hasBool then _ok("No booleans in created config")
    else _nok("Boolean found at " .. tostring(boolPath)) end

    -- ---- Test 3b: New-companion preset structure inheritance ----
    P("")
    P("  [3b] New-companion preset structure inheritance")

    do
        local savedGetCharacterIndex = EEex_Sprite_GetCharacterIndex
        local savedGetInPortrait = EEex_Sprite_GetInPortrait
        local savedGetUDAux = EEex_GetUDAux
        local savedGetProtagonist = BfBot.Persist._GetProtagonist
        local target, protagonist = {}, {}
        local source = BfBot.Persist.GetDefaultConfig()
        source.presets[1].name = "Preparation"
        source.presets[1].qc = 2
        source.presets[2] = nil
        source.presets[4] = {
            name = "Boss Fight", cat = "encounter", qc = 1,
            spells = { OWNERONLY = { on = 1 } },
        }
        source.ap = 4

        local inheritedOk, inherited = pcall(function()
            EEex_Sprite_GetCharacterIndex = function(seen)
                assert(seen == target)
                return 1
            end
            EEex_Sprite_GetInPortrait = function() return nil end
            EEex_GetUDAux = function(seen)
                assert(seen == protagonist)
                return { [BfBot.Persist._KEY] = source }
            end
            BfBot.Persist._GetProtagonist = function() return protagonist end
            return BfBot.Persist._GetInheritedPresetStructure(target)
        end)

        -- Restore every live function before evaluating the result.
        EEex_Sprite_GetCharacterIndex = savedGetCharacterIndex
        EEex_Sprite_GetInPortrait = savedGetInPortrait
        EEex_GetUDAux = savedGetUDAux
        BfBot.Persist._GetProtagonist = savedGetProtagonist

        _check(inheritedOk and type(inherited) == "table"
            and inherited.presets[1].name == "Preparation"
            and inherited.presets[4].name == "Boss Fight"
            and inherited.presets[4].cat == "encounter"
            and inherited.presets[2] == nil and inherited.presets[3] == nil,
            "Copies exact sparse preset indices and names from protagonist")
        _check(inheritedOk and inherited.presets[1].qc == 0
            and inherited.presets[4].qc == 0 and inherited.ap == 1,
            "Inherited Quick Cast is off and first preset is active")
        _check(inheritedOk and next(inherited.presets[4].spells) == nil
            and inherited.presets[4] ~= source.presets[4]
            and inherited.presets[4].spells ~= source.presets[4].spells
            and source.presets[4].spells.OWNERONLY.on == 1,
            "Does not copy or alias protagonist spell settings")
    end

    -- ---- Test 4: Spell config accessors ----
    P("")
    P("  [4] Spell config accessors")

    -- Pick a spell resref to test with
    local testResref = nil
    for resref, _ in pairs(config.presets[1].spells) do
        testResref = resref
        break
    end
    if not testResref then
        -- Use a synthetic resref
        testResref = "ZZTST01"
        BfBot.Persist.SetSpellEnabled(sprite, 1, testResref, 1)
    end

    -- Enable/disable round-trip
    BfBot.Persist.SetSpellEnabled(sprite, 1, testResref, 1)
    local entry = BfBot.Persist.GetSpellConfig(sprite, 1, testResref)
    if entry and entry.on == 1 then _ok("SetSpellEnabled(true) -> on=1")
    else _nok("SetSpellEnabled(true) failed: on=" .. tostring(entry and entry.on)) end

    BfBot.Persist.SetSpellEnabled(sprite, 1, testResref, 0)
    entry = BfBot.Persist.GetSpellConfig(sprite, 1, testResref)
    if entry and entry.on == 0 then _ok("SetSpellEnabled(false) -> on=0")
    else _nok("SetSpellEnabled(false) failed: on=" .. tostring(entry and entry.on)) end

    -- Target round-trip
    BfBot.Persist.SetSpellTarget(sprite, 1, testResref, "3")
    entry = BfBot.Persist.GetSpellConfig(sprite, 1, testResref)
    if entry and entry.tgt == "3" then _ok("SetSpellTarget('3') -> tgt='3'")
    else _nok("SetSpellTarget failed: tgt=" .. tostring(entry and entry.tgt)) end

    BfBot.Persist.SetSpellTarget(sprite, 1, testResref, "s")
    entry = BfBot.Persist.GetSpellConfig(sprite, 1, testResref)
    if entry and entry.tgt == "s" then _ok("SetSpellTarget('s') -> tgt='s'")
    else _nok("SetSpellTarget failed: tgt=" .. tostring(entry and entry.tgt)) end

    -- Priority round-trip
    BfBot.Persist.SetSpellPriority(sprite, 1, testResref, 42)
    entry = BfBot.Persist.GetSpellConfig(sprite, 1, testResref)
    if entry and entry.pri == 42 then _ok("SetSpellPriority(42) -> pri=42")
    else _nok("SetSpellPriority failed: pri=" .. tostring(entry and entry.pri)) end

    -- ---- Test 5: Active preset ----
    P("")
    P("  [5] Active preset switching")

    BfBot.Persist.SetActivePreset(sprite, 2)
    local preset, idx = BfBot.Persist.GetActivePreset(sprite)
    if idx == 2 then _ok("SetActivePreset(2) -> idx=2")
    else _nok("SetActivePreset(2) failed: idx=" .. tostring(idx)) end

    if preset and preset.name == "Short Buffs" then _ok("Active preset is 'Short Buffs'")
    else _nok("Active preset name wrong: " .. tostring(preset and preset.name)) end

    -- Clamp test
    BfBot.Persist.SetActivePreset(sprite, 99)
    _, idx = BfBot.Persist.GetActivePreset(sprite)
    if idx == BfBot.MAX_PRESETS then _ok("SetActivePreset(99) clamped to " .. BfBot.MAX_PRESETS)
    else _nok("Clamp failed: idx=" .. tostring(idx)) end

    BfBot.Persist.SetActivePreset(sprite, 0)
    _, idx = BfBot.Persist.GetActivePreset(sprite)
    if idx == 1 then _ok("SetActivePreset(0) clamped to 1")
    else _nok("Clamp failed: idx=" .. tostring(idx)) end

    -- Restore to 1
    BfBot.Persist.SetActivePreset(sprite, 1)

    -- ---- Test 6: Options ----
    P("")
    P("  [6] Per-character options")

    BfBot.Persist.SetOpt(sprite, "skip", 0)
    if BfBot.Persist.GetOpt(sprite, "skip") == 0 then _ok("SetOpt skip=0 round-trip")
    else _nok("SetOpt skip=0 failed") end

    BfBot.Persist.SetOpt(sprite, "skip", 1)
    if BfBot.Persist.GetOpt(sprite, "skip") == 1 then _ok("SetOpt skip=1 round-trip")
    else _nok("SetOpt skip=1 failed") end

    -- ---- Test 7: Validation ----
    P("")
    P("  [7] Config validation")

    -- Corrupt config: missing fields
    local corrupt1 = { v = 1 }
    local repaired1 = BfBot.Persist._ValidateConfig(corrupt1)
    if repaired1.presets and repaired1.presets[1] then _ok("Repaired missing presets")
    else _nok("Failed to repair missing presets") end

    if repaired1.opts and repaired1.opts.skip == 1 then _ok("Repaired missing opts")
    else _nok("Failed to repair missing opts") end

    -- Corrupt config: not a table
    local repaired2 = BfBot.Persist._ValidateConfig("garbage")
    if type(repaired2) == "table" and repaired2.v == BfBot.Persist._SCHEMA_VERSION then
        _ok("Non-table input -> fresh default config")
    else _nok("Non-table input not handled") end

    -- Table-format target validation (ordered name list from target picker)
    local tblCfg = BfBot.Persist.GetDefaultConfig()
    tblCfg.presets[1].spells["TESTSPELL"] = {
        on = 1, tgt = {"Branwen", "Ajantis"}, pri = 1
    }
    tblCfg.presets[1].spells["TESTSPELL2"] = {
        on = 1, tgt = {"Branwen", 42, "Ajantis", true}, pri = 2  -- mixed types
    }
    tblCfg.presets[1].spells["TESTSPELL3"] = {
        on = 1, tgt = {}, pri = 3  -- empty table
    }
    local repairedTbl = BfBot.Persist._ValidateConfig(tblCfg)
    local tgt1 = repairedTbl.presets[1].spells["TESTSPELL"].tgt
    if type(tgt1) == "table" and #tgt1 == 2 and tgt1[1] == "Branwen" and tgt1[2] == "Ajantis" then
        _ok("Table target {Branwen,Ajantis} preserved through validation")
    else _nok("Table target lost: " .. tostring(type(tgt1))) end

    local tgt2 = repairedTbl.presets[1].spells["TESTSPELL2"].tgt
    if type(tgt2) == "table" and #tgt2 == 2 and tgt2[1] == "Branwen" and tgt2[2] == "Ajantis" then
        _ok("Non-string entries stripped from table target")
    else _nok("Mixed table not cleaned: " .. tostring(type(tgt2)) .. " len=" .. tostring(type(tgt2) == "table" and #tgt2 or "?")) end

    local tgt3 = repairedTbl.presets[1].spells["TESTSPELL3"].tgt
    if tgt3 == "p" then _ok("Empty table target → 'p' default")
    else _nok("Empty table not defaulted: " .. tostring(tgt3)) end

    -- ---- Test 8: Marshal round-trip ----
    P("")
    P("  [8] Marshal export/import round-trip")

    -- Re-enable the test spell
    BfBot.Persist.SetSpellEnabled(sprite, 1, testResref, 1)
    BfBot.Persist.SetSpellPriority(sprite, 1, testResref, 7)

    do
        local exported = BfBot.Persist._Export(sprite)
        if type(exported) ~= "table" then
            _nok("Export returned " .. type(exported))
        elseif not exported.cfg then
            -- May be empty if IsMarshallingCopy returned true (harmless in test)
            _warning("Export empty (IsMarshallingCopy may be true in test context)")
        else
            _ok("Export returned table with 'cfg' key")

            -- Import on same sprite (simulates save/load)
            BfBot.Persist._Import(sprite, exported)
            local reimported = BfBot.Persist.GetConfig(sprite)
            if not reimported then
                _nok("Import failed — config nil after import")
            else
                _ok("Import succeeded")
                local reEntry = BfBot.Persist.GetSpellConfig(sprite, 1, testResref)
                if reEntry and reEntry.on == 1 and reEntry.pri == 7 then
                    _ok("Round-trip preserved spell entry (on=1, pri=7)")
                else
                    _nok("Round-trip lost data: on=" .. tostring(reEntry and reEntry.on) ..
                         " pri=" .. tostring(reEntry and reEntry.pri))
                end

                -- Test table-format target survives round-trip
                BfBot.Persist.SetSpellTarget(sprite, 1, testResref, {"Branwen", "Ajantis"})
                local exported2 = BfBot.Persist._Export(sprite)
                if exported2 and exported2.cfg then
                    BfBot.Persist._Import(sprite, exported2)
                    local rtEntry = BfBot.Persist.GetSpellConfig(sprite, 1, testResref)
                    if rtEntry and type(rtEntry.tgt) == "table" and #rtEntry.tgt == 2
                       and rtEntry.tgt[1] == "Branwen" and rtEntry.tgt[2] == "Ajantis" then
                        _ok("Round-trip preserved table target {Branwen,Ajantis}")
                    else
                        _nok("Round-trip lost table target: " .. tostring(type(rtEntry and rtEntry.tgt)))
                    end
                end
            end
        end
    end

    -- ---- Test 9: BuildQueueFromPreset ----
    P("")
    P("  [9] BuildQueueFromPreset")

    -- Ensure we have enabled spells for the queue builder
    BfBot.Persist.SetSpellEnabled(sprite, 1, testResref, 1)

    local queue, qErr = BfBot.Persist.BuildQueueFromPreset(1)
    if queue then
        _ok("BuildQueueFromPreset(1) returned " .. #queue .. " entries")

        -- Validate queue entry format. Two legitimate caster shapes since
        -- Task 7 (#19): party entries carry numeric caster 0..5; summon
        -- entries (a configured live summon during the suite run) carry
        -- casterRef {kind="summon", oid, name} instead. Anything else
        -- still fails.
        local formatOk = true
        for i, entry in ipairs(queue) do
            local partyOk = type(entry.caster) == "number"
                and entry.caster >= 0 and entry.caster <= 5
            local ref = entry.casterRef
            local summonOk = type(ref) == "table" and ref.kind == "summon"
                and type(ref.oid) == "number"
                and type(ref.name) == "string" and ref.name ~= ""
            if not (partyOk or summonOk) then
                _nok("Entry " .. i .. ": bad caster=" .. tostring(entry.caster)
                    .. " casterRef=" .. tostring(ref))
                formatOk = false
            end
            if type(entry.spell) ~= "string" or entry.spell == "" then
                _nok("Entry " .. i .. ": bad spell=" .. tostring(entry.spell))
                formatOk = false
            end
            local t = entry.target
            if t ~= "self" and t ~= "all" and not BfBot.Exec._SummonTargetIdentity(t)
                    and (type(t) ~= "number" or t < 1 or t > 6) then
                _nok("Entry " .. i .. ": bad target=" .. tostring(t))
                formatOk = false
            end
        end
        if formatOk then _ok("All queue entries have valid format")
        else _warning("Some queue entries had format issues") end
    else
        -- Queue may be nil if no enabled castable spells (e.g., pure fighter in slot 0)
        _warning("BuildQueueFromPreset(1) returned nil: " .. tostring(qErr))
    end

    -- ---- Test 10: INI preferences ----
    P("")
    P("  [10] INI preferences")

    local iniOk = true
    local setOk = pcall(BfBot.Persist.SetPref, "BB_TestKey", 42)
    if setOk then
        local val = BfBot.Persist.GetPref("BB_TestKey")
        if val == 42 then _ok("INI round-trip: SetPref/GetPref = 42")
        else
            _warning("INI GetPref returned " .. tostring(val) .. " (expected 42; INI may not be writable)")
            iniOk = false
        end
    else
        _warning("INI SetPref failed (INI functions may not be available)")
        iniOk = false
    end

    -- Clean up test key
    if iniOk then pcall(BfBot.Persist.SetPref, "BB_TestKey", 0) end

    -- ---- Test 11: Schema v10 migration (kind field) ----
    P("")
    P("  [11] Schema v10 migration (kind field)")

    -- v9→v10: kind field added to party entries only. Summon presets remain
    -- spell-only under their own whitelist and do not gain a kind field.
    local v9 = {
        v = 9, ap = 1,
        presets = {
            [1] = { name = "P1", cat = "long", qc = 0, spells = {
                ["SPWI304"] = { on = 1, tgt = "s", pri = 1, rep = 1, lock = 0 },
            }},
        },
        opts = { skip = 1 }, ovr = {},
        summons = { ["test:summon"] = { presets = {
            [1] = { qc = 0, spells = {
                ["SPIN101"] = { on = 1, tgt = "s", pri = 1, rep = 1 },
            } },
        } } },
    }
    local migrated = BfBot.Persist._MigrateConfig(v9, 9)
    local summonKind = migrated.summons["test:summon"]
        .presets[1].spells["SPIN101"].kind
    if migrated.v == 10
        and migrated.presets[1].spells["SPWI304"].kind == "spl"
        and summonKind == nil then
        _ok("v9→v10 sets party kind=\"spl\" and keeps summons kindless")
    else
        _nok("v9→v10 migration failed: party="
            .. tostring(migrated.presets[1].spells["SPWI304"].kind)
            .. " summon=" .. tostring(summonKind))
    end

    -- Validator repairs missing/invalid kind to "spl"
    local kindCfg = BfBot.Persist.GetDefaultConfig()
    kindCfg.presets[1].spells["TSTKND"] = { on = 1, tgt = "s", pri = 1, lock = 0, kind = "bogus" }
    local repairedKind = BfBot.Persist._ValidateConfig(kindCfg)
    if repairedKind.presets[1].spells["TSTKND"].kind == "spl" then
        _ok("Validator repairs invalid kind to \"spl\"")
    else
        _nok("Validator kind repair failed: " ..
             tostring(repairedKind.presets[1].spells["TSTKND"].kind))
    end

    -- ---- Test 12: Item kind through entry-creation paths ----
    P("")
    P("  [12] Item kind through entry-creation paths")

    -- _MakeDefaultEntry(kind="itm"): kind + tgt + on semantics
    local itmDef = BfBot.Persist._MakeDefaultEntry(nil, nil, "itm")
    if itmDef.kind == "itm" then _ok("_MakeDefaultEntry(nil, nil, \"itm\") -> kind=\"itm\"")
    else _nok("Item entry kind wrong: " .. tostring(itmDef.kind)) end

    if itmDef.tgt == "s" then _ok("Item entry defaults tgt=\"s\"")
    else _nok("Item entry tgt wrong: " .. tostring(itmDef.tgt)) end

    if itmDef.on == 1 then _ok("Item entry on=1 when enabled arg omitted")
    else _nok("Item entry default-on wrong: " .. tostring(itmDef.on)) end

    local itmOff = BfBot.Persist._MakeDefaultEntry(nil, 0, "itm")
    if itmOff.on == 0 then _ok("_MakeDefaultEntry(nil, 0, \"itm\") -> on=0")
    else _nok("Item entry enabled=0 not honored: " .. tostring(itmOff.on)) end

    -- Omitted kind still yields the spell defaults (regression guard)
    local splDef = BfBot.Persist._MakeDefaultEntry(nil)
    if splDef.kind == "spl" and splDef.tgt == "p" then
        _ok("_MakeDefaultEntry(nil) -> kind=\"spl\", tgt=\"p\" (unchanged)")
    else
        _nok("Spell default entry changed: kind=" .. tostring(splDef.kind) ..
             " tgt=" .. tostring(splDef.tgt))
    end

    -- CreatePreset union copy preserves item kind. CreatePreset reads config
    -- from the sprite's UDAux (no pure-table entry point), so this follows the
    -- ZZTST01 pattern: inject a synthetic entry, act, assert, clean up fully.
    do
        local p1 = BfBot.Persist.GetPreset(sprite, 1)
        if not p1 or not p1.spells then
            _warning("No preset 1 — skipping CreatePreset kind test")
        else
            p1.spells["ZZITM01"] = BfBot.Persist._MakeDefaultEntry(nil, 0, "itm")
            local newIdx = BfBot.Persist.CreatePreset(sprite, "ZZKindTest")
            if not newIdx then
                _warning("CreatePreset returned nil (all preset slots taken?) — skipping")
            else
                local newPreset = BfBot.Persist.GetPreset(sprite, newIdx)
                local copied = newPreset and newPreset.spells
                               and newPreset.spells["ZZITM01"] or nil
                if copied and copied.kind == "itm" then
                    _ok("CreatePreset union copy preserves kind=\"itm\"")
                else
                    _nok("CreatePreset dropped item kind: " ..
                         tostring(copied and copied.kind))
                end
                if copied and copied.on == 0 then
                    _ok("CreatePreset item copy is disabled (on=0)")
                else
                    _nok("CreatePreset item copy on wrong: " ..
                         tostring(copied and copied.on))
                end
                if copied and copied.tgt == "s" then
                    _ok("CreatePreset item copy keeps tgt=\"s\" (no SPL re-classify)")
                else
                    _nok("CreatePreset item copy tgt wrong: " ..
                         tostring(copied and copied.tgt))
                end
                BfBot.Persist.DeletePreset(sprite, newIdx)
            end
            p1.spells["ZZITM01"] = nil
        end
    end
    -- NOTE: _CreateDefaultConfig's listed-but-disabled item handling is not
    -- exercised here — it requires a live sprite scan (inventory-dependent).
    -- Covered by in-game QA.

    -- ---- Summary ----
    P("")

    -- Clean up synthetic resref if we created one
    if testResref == "ZZTST01" then
        local p = BfBot.Persist.GetPreset(sprite, 1)
        if p and p.spells then p.spells["ZZTST01"] = nil end
    end

    local result = _summary("Persistence")

    P("")
    P("  To test save/load persistence:")
    P("    1. Run BfBot.Test.Persist() (this test)")
    P("    2. Save the game")
    P("    3. Load the saved game")
    P("    4. Run BfBot.Test.Persist() again")
    P("    5. Config should survive the save/load cycle")
    P("")

    return result
    end)
end

-- ============================================================
-- BfBot.Test.Exec — Live execution test
-- ============================================================

--- Run the execution engine with auto-discovered buff spells.
-- Usage from console: BfBot.Test.Exec()
function BfBot.Test.Exec()
    P("")
    P("========================================")
    P("  BuffBot Execution Engine Test")
    P("========================================")

    local queue = BfBot.Test.BuildTestQueue()
    if not queue then
        P("[BuffBot] Cannot run test — no spells found.")
        return false
    end

    P("")
    P("[BuffBot] Starting execution (parallel per-caster)...")
    P("[BuffBot] Watch in-game: each caster works through their own queue simultaneously.")
    P("[BuffBot] Call BfBot.Test.ExecLog() after completion to review.")
    P("[BuffBot] Call BfBot.Exec.Stop() to abort mid-run.")
    P("")

    local ok, err = BfBot.Exec.Start(queue)
    if not ok then
        P("[BuffBot] Failed to start: " .. tostring(err))
        return false
    end

    return true
end

--- Print the execution log from the last run.
function BfBot.Test.ExecLog()
    local log = BfBot.Exec.GetLog()
    local state = BfBot.Exec.GetState()

    P("")
    P("[BuffBot] === Execution Log (state: " .. state .. ") ===")

    if #log == 0 then
        P("[BuffBot]   (no entries)")
    else
        for i, entry in ipairs(log) do
            P("[BuffBot]   " .. i .. ". [" .. entry.type .. "] " .. entry.msg)
        end
    end

    P("[BuffBot] Log file: " .. BfBot.Exec._logFile)
    P("")
end

--- Stop execution and show status.
function BfBot.Test.ExecStop()
    BfBot.Exec.Stop()
    BfBot.Test.ExecLog()
end

-- ============================================================
-- Leftover F12 Innate Diagnostics
-- ============================================================

--- Diagnostic: the F12 preset innates of earlier versions that party members
--- still carry.
function BfBot.Test.Innate()
    local P = Infinity_DisplayString

    P("")
    P("[BuffBot] === Leftover F12 Innate Diagnostics ===")
    P("")

    for slot = 0, 5 do
        local sprite = EEex_Sprite_GetInPortrait(slot)
        if sprite then
            local name = BfBot._GetName(sprite)
            local counts, total = BfBot.Innate._LegacyCopies(sprite)
            if not counts then
                P(string.format("[BuffBot] Slot %d (%s): known innates unreadable (%s)",
                    slot, name, tostring(total)))
            else
                local most = 0
                for _, copies in pairs(counts) do
                    if copies > most then most = copies end
                end
                local okId, id = pcall(function() return sprite.m_id end)
                local handled = okId and BfBot.Innate._cleaned[id] == true
                P(string.format("[BuffBot] Slot %d (%s): %d leftover F12 innate(s)%s%s",
                    slot, name, total,
                    most > 1 and string.format(" [ACCUMULATION x%d]", most) or "",
                    handled and ", handled in this game" or ""))
            end
        end
    end

    P("")
    P("[BuffBot] The safety tick removes leftovers once per member and game.")
    P("")
end

-- ============================================================
-- BfBot.Test.QuickCast — Quick Cast feature tests
-- ============================================================

function BfBot.Test.QuickCast()
    return _GuardPhase("Quick Cast", function()
    _reset()
    P("")
    P("========================================")
    P("  Quick Cast Tests")
    P("========================================")
    P("")

    local sprite = EEex_Sprite_GetInPortrait(0)
    if not sprite then
        _nok("No party member in slot 0")
        return _summary("Quick Cast")
    end

    -- ---- Test 1: Schema migration (v3 -> v4) ----
    P("  [1] Schema migration v3->v4")

    local oldConfig = {
        v = 3, ap = 1,
        presets = {
            [1] = { name = "Long Buffs", cat = "long", spells = {} },
            [2] = { name = "Short Buffs", cat = "short", spells = {} },
        },
        opts = { skip = 1, cheat = 1 },
    }
    local migrated = BfBot.Persist._MigrateConfig(oldConfig, 3)
    if migrated.v == BfBot.Persist._SCHEMA_VERSION then _ok("Version bumped to " .. BfBot.Persist._SCHEMA_VERSION)
    else _nok("Version: " .. tostring(migrated.v)) end

    if migrated.presets[1].qc == 2 then _ok("Preset 1 qc=2 (from opts.cheat=1)")
    else _nok("Preset 1 qc=" .. tostring(migrated.presets[1].qc)) end

    if migrated.presets[2].qc == 2 then _ok("Preset 2 qc=2 (from opts.cheat=1)")
    else _nok("Preset 2 qc=" .. tostring(migrated.presets[2].qc)) end

    if migrated.opts.cheat == nil then _ok("opts.cheat removed after migration")
    else _nok("opts.cheat still present: " .. tostring(migrated.opts.cheat)) end

    local oldConfig2 = {
        v = 3, ap = 1,
        presets = { [1] = { name = "P1", cat = "long", spells = {} } },
        opts = { skip = 1, cheat = 0 },
    }
    local migrated2 = BfBot.Persist._MigrateConfig(oldConfig2, 3)
    if migrated2.presets[1].qc == 0 then _ok("cheat=0 -> qc=0")
    else _nok("cheat=0 migration: qc=" .. tostring(migrated2.presets[1].qc)) end

    -- ---- Test 2: Quick Cast accessors ----
    P("")
    P("  [2] Quick Cast accessors")

    local config = BfBot.Persist.GetConfig(sprite)
    if not config then
        _nok("No config for sprite"); return _summary("Quick Cast")
    end

    BfBot.Persist.SetQuickCast(sprite, 1, 0)
    if BfBot.Persist.GetQuickCast(sprite, 1) == 0 then _ok("SetQuickCast(0) round-trip")
    else _nok("SetQuickCast(0) failed") end

    BfBot.Persist.SetQuickCast(sprite, 1, 1)
    if BfBot.Persist.GetQuickCast(sprite, 1) == 1 then _ok("SetQuickCast(1) round-trip")
    else _nok("SetQuickCast(1) failed") end

    BfBot.Persist.SetQuickCast(sprite, 1, 2)
    if BfBot.Persist.GetQuickCast(sprite, 1) == 2 then _ok("SetQuickCast(2) round-trip")
    else _nok("SetQuickCast(2) failed") end

    BfBot.Persist.SetQuickCast(sprite, 1, 5)
    if BfBot.Persist.GetQuickCast(sprite, 1) == 2 then _ok("SetQuickCast(5) clamped to 2")
    else _nok("Clamp failed: " .. tostring(BfBot.Persist.GetQuickCast(sprite, 1))) end

    BfBot.Persist.SetQuickCast(sprite, 1, -1)
    if BfBot.Persist.GetQuickCast(sprite, 1) == 0 then _ok("SetQuickCast(-1) clamped to 0")
    else _nok("Clamp failed: " .. tostring(BfBot.Persist.GetQuickCast(sprite, 1))) end

    BfBot.Persist.SetQuickCast(sprite, 1, 0)

    -- ---- Test 3: Default config has qc=0 ----
    P("")
    P("  [3] Default config qc field")

    local defCfg = BfBot.Persist.GetDefaultConfig()
    if defCfg.presets[1].qc == 0 then _ok("Default preset 1 qc=0")
    else _nok("Default preset 1 qc=" .. tostring(defCfg.presets[1].qc)) end

    if defCfg.presets[2].qc == 0 then _ok("Default preset 2 qc=0")
    else _nok("Default preset 2 qc=" .. tostring(defCfg.presets[2].qc)) end

    -- ---- Test 4: Validation repairs invalid qc ----
    P("")
    P("  [4] Validation repairs qc")

    local badConfig = BfBot.Persist.GetDefaultConfig()
    badConfig.presets[1].qc = 99
    badConfig.presets[2].qc = nil
    local repaired = BfBot.Persist._ValidateConfig(badConfig)
    if repaired.presets[1].qc == 0 then _ok("qc=99 repaired to 0")
    else _nok("qc=99 not repaired: " .. tostring(repaired.presets[1].qc)) end

    if repaired.presets[2].qc == 0 then _ok("qc=nil repaired to 0")
    else _nok("qc=nil not repaired: " .. tostring(repaired.presets[2].qc)) end

    -- ---- Test 5: SPL file generation ----
    P("")
    P("  [5] Cheat SPL files")

    local cheatData = BfBot.Innate._BuildCheatSPL()
    if type(cheatData) == "string" and #cheatData == 250 then
        _ok("BFBTCH.SPL: 250 bytes")
    else
        _nok("BFBTCH.SPL: " .. type(cheatData) .. " " .. tostring(cheatData and #cheatData))
    end

    if cheatData:sub(1, 4) == "SPL " then _ok("BFBTCH signature OK")
    else _nok("BFBTCH bad signature: " .. cheatData:sub(1, 4)) end

    local removerData = BfBot.Innate._BuildCheatRemoverSPL()
    if type(removerData) == "string" and #removerData == 202 then
        _ok("BFBTCR.SPL: 202 bytes")
    else
        _nok("BFBTCR.SPL: " .. type(removerData) .. " " .. tostring(removerData and #removerData))
    end

    if removerData:sub(1, 4) == "SPL " then _ok("BFBTCR signature OK")
    else _nok("BFBTCR bad signature: " .. removerData:sub(1, 4)) end

    -- ---- Summary ----
    P("")
    return _summary("Quick Cast")
    end)
end

-- ============================================================
-- Spell Search — find spells by name substring
-- Usage: BfBot.Test.FindSpell("project") or BfBot.Test.FindSpell("simul")
-- ============================================================

function BfBot.Test.FindSpell(query)
    BfBot._OpenLogAppend("buffbot_probe.log")
    P("=== Spell Search: '" .. tostring(query) .. "' ===")
    local q = string.lower(tostring(query))
    local found = 0
    for slot = 0, 5 do
        local sprite = EEex_Sprite_GetInPortrait(slot)
        if sprite then
            local name = BfBot._GetName(sprite)
            local ok, spells = pcall(function() return BfBot.Scan.GetCastableSpells(sprite) end)
            if ok and spells then
                for _, sp in ipairs(spells) do
                    local spName = string.lower(sp.name or "")
                    local spRes = string.lower(sp.resref or "")
                    if spName:find(q, 1, true) or spRes:find(q, 1, true) then
                        found = found + 1
                        P("  " .. name .. ": " .. (sp.resref or "?") .. " = " .. (sp.name or "?")
                            .. " (src=" .. tostring(sp.source) .. " lvl=" .. tostring(sp.level) .. ")")
                    end
                end
            else
                P("  " .. name .. ": scanner error — " .. tostring(spells))
            end
        end
    end
    if found == 0 then P("  No matches found via scanner.") end
    P("=== " .. found .. " matches ===")
    BfBot._CloseLog()
end

--- Dump ALL spells for a party slot (bypasses scanner, shows everything)
--- Usage: BfBot.Test.DumpSpells(0) for party slot 0
function BfBot.Test.DumpSpells(slot)
    BfBot._OpenLogAppend("buffbot_probe.log")
    local sprite = EEex_Sprite_GetInPortrait(slot or 0)
    if not sprite then P("No sprite in slot " .. tostring(slot)); BfBot._CloseLog(); return end
    P("=== All Spells for slot " .. tostring(slot) .. " (" .. BfBot._GetName(sprite) .. ") ===")
    local function _dumpBook(btype, lbl)
        P("  [" .. lbl .. "]")
        local ok, btns = pcall(function() return sprite:GetQuickButtons(btype, false) end)
        if not ok then P("    ERROR: " .. tostring(btns)); return end
        if not btns then P("    nil"); return end
        -- Try ipairs first (ordered), fall back to manual index
        local count = 0
        pcall(function()
            local i = 0
            while true do
                local entry = btns[i]
                if not entry then break end
                local resref = "?"
                pcall(function() resref = entry.m_quickItemResRef:get() end)
                if resref == "?" then
                    pcall(function() resref = entry.m_res:get() end)
                end
                if resref == "?" then
                    pcall(function() resref = tostring(entry) end)
                end
                P("    [" .. i .. "] " .. resref)
                count = count + 1
                i = i + 1
                if i > 300 then break end
            end
        end)
        P("    total: " .. count)
    end
    _dumpBook(2, "Wizard+Priest")
    _dumpBook(4, "Innate")
    P("=== Done ===")
    BfBot._CloseLog()
end

-- ============================================================
-- Clone/Summon Probe — diagnostic for non-party sprites
-- Usage: select a clone/summon in-game, then: BfBot.Test.Probe()
-- Also scans nearby object IDs to find non-party sprites.
-- Output: buffbot_probe.log in game directory + in-game display
-- ============================================================

BfBot.Probe = {}

-- Safe field read: returns string
local function _probeField(obj, field)
    local ok, val = pcall(function() return obj[field] end)
    if not ok then return nil end
    if val == nil then return nil end
    if type(val) == "userdata" then
        local ok2, str = pcall(function() return val:get() end)
        if ok2 and str then return tostring(str) end
        return tostring(val)
    end
    return tostring(val)
end

-- Dump everything we can learn about a sprite.
-- Each section is wrapped in pcall so one crash doesn't kill the rest.
local function _dumpSprite(sprite, label)
    P("")
    P("--- " .. label .. " ---")

    -- Identity
    local sid = _probeField(sprite, "m_id") or "?"
    local sname = "?"
    pcall(function() sname = sprite:getName() end)
    P("  id=" .. sid .. " name=" .. sname)

    -- Script names (try multiple field names)
    pcall(function()
        local scripts = {"m_sName", "m_scriptName", "m_sScriptOverride", "m_sScriptClass",
            "m_sScriptRace", "m_sScriptGeneral", "m_sScriptDefault", "m_sScriptSpecific",
            "m_sAreaName", "m_sDialogRes", "m_sDeathVariable"}
        for _, f in ipairs(scripts) do
            local v = _probeField(sprite, f)
            if v and v ~= "" then P("  " .. f .. "=" .. v) end
        end
    end)

    -- Base stats
    pcall(function()
        local stats = sprite.m_baseStats
        if stats then
            local sfields = {"m_generalState", "m_nClass", "m_nRace", "m_nGender",
                "m_nAlignment", "m_nKit", "m_nSpecific", "m_nEA", "m_nGeneral",
                "m_nLevel_first", "m_nLevel_second", "m_nLevel_third",
                "m_nHitPoints", "m_nMaxHitPoints"}
            for _, f in ipairs(sfields) do
                local v = _probeField(stats, f)
                if v then P("  " .. f .. "=" .. v) end
            end
        end
    end)

    -- THE KEY UNKNOWNS: relationship / summoner fields
    P("  [Relationship fields]")
    local foundRel = 0
    local relFields = {
        "m_summoner", "m_summonerID", "m_nSummonerID",
        "m_controllerID", "m_masterID", "m_ownerId", "m_ownerID",
        "m_parentID", "m_creatorID", "m_cloneOf", "m_cloneID",
        "m_originalID", "m_bSummon", "m_bIsSummon", "m_nSummonType",
        "m_bIsClone", "m_nImageType", "m_bFamiliar", "m_familiarOwner",
        "m_allegiance", "m_nAllegiance", "m_controlledBy", "m_controller",
        "m_bInParty", "m_nInParty", "m_nPortraitSlot", "m_bSelectable",
        "m_bVisible", "m_pArea", "m_posX", "m_posY",
    }
    for _, f in ipairs(relFields) do
        pcall(function()
            local v = _probeField(sprite, f)
            if v then
                P("  ** " .. f .. "=" .. v .. " **")
                foundRel = foundRel + 1
            end
        end)
    end
    if foundRel == 0 then P("  (none found)") end

    -- Party slot check
    pcall(function()
        local inSlot = -1
        local myId = tonumber(sid)
        if myId then
            for s = 0, 5 do
                local ps = EEex_Sprite_GetInPortrait(s)
                if ps then
                    local psid = _probeField(ps, "m_id")
                    if tonumber(psid) == myId then inSlot = s; break end
                end
            end
        end
        P("  partySlot=" .. (inSlot >= 0 and tostring(inSlot) or "NONE"))
    end)

    -- Active effects (first 30, highlight interesting opcodes)
    P("  [Active effects]")
    local effCount = 0
    pcall(function()
        EEex_Utility_IterateCPtrList(sprite.m_timedEffectList, function(eff)
            effCount = effCount + 1
            if effCount <= 30 then
                local op = _probeField(eff, "m_effectId") or "?"
                local src = "?"
                pcall(function() src = eff.m_sourceRes:get() end)
                local p1 = _probeField(eff, "m_effectAmount") or "?"
                local p2 = _probeField(eff, "m_dWFlags") or "?"
                local opN = tonumber(op) or -1
                local mark = ""
                if opN == 158 or opN == 260 or opN == 228 or opN == 402 then mark = " <<<" end
                P("    #" .. effCount .. " op=" .. op .. " src=" .. src
                    .. " p1=" .. p1 .. " p2=" .. p2 .. mark)
            end
        end)
    end)
    P("  total effects: " .. effCount)

    -- Spellbook — use BfBot.Scan.GetCastableSpells (safe, already tested)
    -- instead of raw GetQuickButtons which crashes on pairs()
    P("  [Spellbook]")
    pcall(function()
        local spells, count = BfBot.Scan.GetCastableSpells(sprite)
        if spells then
            P("  castable spells: " .. tostring(count))
            local shown = 0
            for _, sp in ipairs(spells) do
                if shown < 10 then
                    P("    " .. (sp.resref or "?") .. " = " .. (sp.name or "?")
                        .. " (lvl=" .. tostring(sp.level) .. ")")
                    shown = shown + 1
                end
            end
            if count > 10 then P("    ... (+" .. (count - 10) .. " more)") end
        else
            P("  GetCastableSpells returned nil")
        end
    end)

    -- UDAux
    pcall(function()
        local aux = EEex_GetUDAux(sprite)
        P("  UDAux: accessible (type=" .. type(aux) .. ")")
    end)

    -- Spell states (sample 0-79)
    pcall(function()
        local states = {}
        for i = 0, 79 do
            local ssOk, active = pcall(function() return sprite:getSpellState(i) end)
            if ssOk and active then table.insert(states, i) end
        end
        if #states > 0 then P("  SPLSTATEs: " .. table.concat(states, ",")) end
    end)

    -- Test action queuing
    pcall(function()
        local aqOk = pcall(function()
            EEex_Action_QueueResponseStringOnAIBase('DisplayStringHead(Myself,14674)', sprite)
        end)
        P("  ActionQueue: " .. (aqOk and "OK" or "FAILED"))
    end)
end

-- Find non-party sprites by scanning object IDs near party member IDs
local function _scanNearbyObjects()
    P("")
    P("=== Scanning nearby object IDs ===")
    local partyIds = {}
    for slot = 0, 5 do
        local sp = EEex_Sprite_GetInPortrait(slot)
        if sp then
            local id = tonumber(_probeField(sp, "m_id"))
            if id then table.insert(partyIds, id) end
        end
    end
    if #partyIds == 0 then P("  No party members found"); return end

    local minId, maxId = partyIds[1], partyIds[1]
    for _, id in ipairs(partyIds) do
        if id < minId then minId = id end
        if id > maxId then maxId = id end
    end
    P("  Party ID range: " .. minId .. " - " .. maxId)

    -- Build party ID lookup
    local isParty = {}
    for _, id in ipairs(partyIds) do isParty[id] = true end

    -- Scan a wider range around party IDs
    local nonParty = {}
    for testId = math.max(1, minId - 20), maxId + 50 do
        if not isParty[testId] then
            local ok, obj = pcall(function() return EEex_GameObject_Get(testId) end)
            if ok and obj then
                local oname = "?"
                pcall(function() oname = obj:getName() end)
                if oname and oname ~= "" and oname ~= "?" then
                    table.insert(nonParty, {id = testId, obj = obj, name = oname})
                    P("  ** NON-PARTY id=" .. testId .. " name=" .. oname .. " **")
                end
            end
        end
    end
    return nonParty
end

-- Deep probe of m_lVertSort objects — v5 (SAFE: no EEex_PtrToUD)
-- v4 crashed: the list values are object IDs, not memory pointers.
-- EEex_PtrToUD on an ID causes a native segfault. Use EEex_GameObject_Get instead.
local function _probeAreaObjects()
    P("")
    P("=== Deep probe of area objects (m_lVertSort) v5 ===")

    local area = nil
    pcall(function()
        local sp = EEex_Sprite_GetInPortrait(0)
        if sp then area = sp.m_pArea end
    end)
    if not area then P("  Cannot get area object"); return end

    local vertSort = nil
    pcall(function() vertSort = area.m_lVertSort end)
    if not vertSort then P("  Cannot get m_lVertSort"); return end

    -- Collect all values from the list
    local ids = {}
    pcall(function()
        EEex_Utility_IterateCPtrList(vertSort, function(obj)
            -- Extract numeric value (could be number or userdata containing a number)
            local val = nil
            if type(obj) == "number" then
                val = obj
            else
                -- Try tonumber on tostring (worked in v3: "131139536")
                pcall(function() val = tonumber(tostring(obj)) end)
            end
            if val then table.insert(ids, val) end
        end)
    end)
    P("  Extracted " .. #ids .. " values from m_lVertSort")
    if #ids > 0 then
        P("  First 5: " .. table.concat({unpack(ids, 1, math.min(5, #ids))}, ", "))
    end

    -- Try EEex_GameObject_Get on each value (safe — returns nil if not found)
    P("")
    P("  [Looking up objects via EEex_GameObject_Get]")
    local creatures = {}
    local foundCount = 0
    local failCount = 0

    -- Build party ID lookup
    local partyIds = {}
    for s = 0, 5 do
        pcall(function()
            local ps = EEex_Sprite_GetInPortrait(s)
            if ps then partyIds[ps.m_id] = s end
        end)
    end

    for i, id in ipairs(ids) do
        local obj = nil
        local ok = pcall(function() obj = EEex_GameObject_Get(id) end)
        if ok and obj then
            foundCount = foundCount + 1
            local name = nil
            pcall(function() name = obj:getName() end)
            local oid = _probeField(obj, "m_id")
            local otype = _probeField(obj, "m_objectType")

            if name and name ~= "" then
                local oidNum = tonumber(oid)
                local slot = oidNum and partyIds[oidNum]
                if slot then
                    P("  [" .. i .. "] PARTY slot " .. slot .. ": " .. name
                        .. " (id=" .. (oid or "?") .. " type=" .. (otype or "?") .. ")")
                else
                    P("  [" .. i .. "] ** NON-PARTY: " .. name
                        .. " (id=" .. (oid or "?") .. " type=" .. (otype or "?") .. ") **")
                    table.insert(creatures, {obj = obj, name = name, idx = i, id = id})
                end
            else
                -- Non-creature object (door, trigger, etc.) — just count type
                if i <= 5 then
                    P("  [" .. i .. "] object: id=" .. (oid or "?")
                        .. " type=" .. (otype or "?") .. " name=<none>")
                end
            end
        else
            failCount = failCount + 1
        end
    end

    P("")
    P("  EEex_GameObject_Get: " .. foundCount .. " found, " .. failCount .. " failed")
    P("  Non-party creatures: " .. #creatures)

    -- Full dump of each non-party creature
    for _, c in ipairs(creatures) do
        _dumpSprite(c.obj, "AREA CREATURE: " .. c.name .. " (listVal=" .. c.id .. ")")
    end

    return creatures
end

-- Probe area access — globals, area fields, and deep object probe
local function _probeAreaAccess()
    P("")
    P("=== Area access probes ===")

    -- Global accessors that EEex v0.11 through v1.3.1 define (the earlier
    -- EEex_GetCurrentArea / EEex_Area_GetCurrent / g_pBaldurChitin guesses
    -- never existed; see bg-eeex-buffbot#76)
    local globalAttempts = {
        {"EEex_Area_GetVisible", function() return EEex_Area_GetVisible() end},
        {"EngineGlobals.g_pBaldurChitin", function() return EngineGlobals.g_pBaldurChitin end},
    }
    for _, a in ipairs(globalAttempts) do
        pcall(function()
            local val = a[2]()
            if val ~= nil then
                P("  ** " .. a[1] .. " = " .. tostring(val) .. " (type=" .. type(val) .. ") **")
            end
        end)
    end

    -- Deep probe the area objects
    return _probeAreaObjects()
end

--- Main probe: dumps party baseline, probes area objects, finds creatures
function BfBot.Probe.Run()
    BfBot._OpenLogAppend("buffbot_probe.log")
    P("=== BuffBot Clone/Summon Probe v5 ===")

    -- 1. Party baseline (slot 0) — abbreviated
    local baseline = EEex_Sprite_GetInPortrait(0)
    if baseline then
        local bname = BfBot._GetName(baseline)
        local bid = _probeField(baseline, "m_id") or "?"
        P("Party slot 0: " .. bname .. " (id=" .. bid .. ")")
    end

    -- 2. Area object deep probe (the main event)
    --    Iterates m_lVertSort, identifies creatures, dumps non-party ones
    local creatures = _probeAreaAccess()

    if not creatures or #creatures == 0 then
        P("")
        P("No non-party creatures found in area.")
        P("Make sure summons/clones are alive in the current area.")
    end

    P("")
    P("=== Probe complete — see buffbot_probe.log ===")
    BfBot._CloseLog()
end

--- Quick probe: just area objects, no party baseline
function BfBot.Probe.Quick()
    BfBot._OpenLogAppend("buffbot_probe.log")
    P("=== Quick Probe v5 ===")
    _probeAreaObjects()
    P("=== Done ===")
    BfBot._CloseLog()
end

-- ============================================================
-- Module loaded
-- ============================================================

-- No output at load time — Infinity_DisplayString may not be available yet
