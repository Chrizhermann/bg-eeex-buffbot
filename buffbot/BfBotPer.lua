-- ============================================================
-- BfBotPer.lua — Configuration Persistence (BfBot.Persist)
-- Save/load per-character config via EEex marshal handlers,
-- global preferences via INI
-- ============================================================

BfBot.Persist = {}

-- Constants
BfBot.Persist._SCHEMA_VERSION = 10
BfBot.Persist._KEY = "BB"        -- UDAux storage key
BfBot.Persist._HANDLER = "BuffBot" -- marshal handler name
BfBot.Persist._MP_GUEST_FILE = "buffbot_mp_guest.lua"
BfBot.Persist._MP_GUEST_INI_KEY = "MpGuestStore"
BfBot.Persist._MP_GUEST_VERSION = 1

BfBot.Persist._mpGuestStore = nil
BfBot.Persist._mpGuestLoaded = false
BfBot.Persist._mpGuestSummonIdentities = {}
BfBot.Persist._inMpGuestSync = false
BfBot.Persist._mpGuestBatchDepth = 0
BfBot.Persist._mpGuestBatchDirty = false
BfBot.Persist._mpGuestBatchHint = nil
BfBot.Persist._mpGuestWarned = {}

-- An interrupted equipment swap is a save-bound recovery journal, separate
-- from portable presets. Only these scalar fields may cross the save boundary.
function BfBot.Persist._ValidateItemSwap(value)
    if type(value) ~= "table" then return nil end
    local function resref(v, empty)
        return type(v) == "string" and #v <= 8 and (empty or #v > 0)
            and not v:find('[%c"\\]')
    end
    local function integer(v, low, high)
        return type(v) == "number" and v == math.floor(v) and v >= low and v <= high
    end
    if not resref(value.item, false) or not resref(value.previous, true)
        or not integer(value.pack, 18, 33) or not integer(value.equip, 0, 38)
        or value.equip == 1 or value.equip == 10 or value.equip == 34
        or (value.equip >= 18 and value.equip <= 33) then return nil end
    local clean = { item = value.item, previous = value.previous,
        pack = value.pack, equip = value.equip }
    if integer(value.weapon, 0, 38) and integer(value.weaponAbility, 0, 65535) then
        clean.weapon, clean.weaponAbility = value.weapon, value.weaponAbility
    end
    return clean
end

function BfBot.Persist.GetItemSwap(sprite)
    local ok, value = pcall(function() return EEex_GetUDAux(sprite).BBItemSwap end)
    return ok and value or nil
end

function BfBot.Persist.SetItemSwap(sprite, value)
    EEex_GetUDAux(sprite).BBItemSwap = value
end

local function _LocalizedDefault(key, fallback)
    local l10n = BfBot.L10N
    if l10n and type(l10n.Get) == "function" then
        local ok, value = pcall(l10n.Get, key)
        if ok and type(value) == "string" and value ~= "" then
            return value
        end
    end
    return fallback
end

local function _LocalizedIndexedPreset(index)
    local l10n = BfBot.L10N
    if l10n and type(l10n.Format) == "function" then
        local ok, value = pcall(l10n.Format, "default.preset.indexed",
            { index = index })
        if ok and type(value) == "string" and value ~= "" then
            return value
        end
    end
    return "Preset " .. tostring(index)
end

-- INI preference defaults (cross-save, stored in baldur.ini)
BfBot.Persist._INI_DEFAULTS = {
    LongThreshold = 300,  -- seconds (5 turns) — divides "long" from "short"
    DefaultPreset = 1,    -- which preset tab opens by default
    HotkeyCode    = 87,   -- F11
    ShowTooltips  = 1,    -- show spell tooltips in panel
    ConfirmCast   = 0,    -- show confirmation before casting
    CombatInterrupt = 1,  -- stop casting when hostiles detected nearby
    PanelX        = -1,   -- -1 = use default (centered)
    PanelY        = -1,
    PanelW        = -1,   -- -1 = use default (80% of screen)
    PanelH        = -1,
    Theme         = "bg2_light",  -- palette key (string)
    FontSize      = 2,    -- 1=small, 2=medium, 3=large
    MpControlMode = "auto",  -- multiplayer caster filter: "auto" | "manual" | "all"
    MpControlNames = "",     -- manual mode: comma-separated names the local player controls
    SummonsJoinCast = 1,     -- allied summons/clones with configured presets join party casts (#19)
    ItemUseMode = "inventory", -- "inventory" | "swap" (equip/use/restore)
    FastForward = 1,      -- 1 = normal, 2/4 = temporary native simulation speed
    RefreshBelow = 0,        -- seconds; cast an active buff again when less than
                             -- this is left of it. 0 = off, every active buff
                             -- skips (the behavior before issue #84).
}

-- ---- Default config ----

--- Return a fresh empty config with correct schema.
function BfBot.Persist.GetDefaultConfig()
    return {
        v  = BfBot.Persist._SCHEMA_VERSION,
        ap = 1,
        presets = {
            [1] = { name = _LocalizedDefault("default.preset.long", "Long Buffs"),
                cat = "long", qc = 0, spells = {} },
            [2] = { name = _LocalizedDefault("default.preset.short", "Short Buffs"),
                cat = "short", qc = 0, spells = {} },
        },
        opts = { skip = 1 },
        ovr  = {},
        -- v8: per-identity summon presets (issue #19). Present on every
        -- config for uniformity, but only the PROTAGONIST's is ever read —
        -- see GetSummonPreset.
        summons = {},
    }
end

--- Return a safe per-spell repeat count. Only finite integer Lua numbers in
--- the configured range are accepted; missing or malformed values reset to 1.
--- This is deliberately strict: imported strings are never coerced or clamped.
-- @param value  candidate repeat count
-- @return number: value in 1..BfBot.MAX_SPELL_REPEATS, otherwise 1
function BfBot.Persist._NormalizeSpellRepeat(value)
    if type(value) ~= "number" or value ~= value
        or value == math.huge or value == -math.huge
        or value ~= math.floor(value)
        or value < 1 or value > BfBot.MAX_SPELL_REPEATS then
        return 1
    end
    return value
end

--- Create a default entry for a preset spell or item slot.
-- @param classResult  classification table (may be nil)
-- @param enabled      optional 0 or 1 (default 1)
-- @param kind         "spl" (default) or "itm"
function BfBot.Persist._MakeDefaultEntry(classResult, enabled, kind)
    kind = kind or "spl"
    local tgt = "p"
    if classResult and classResult.defaultTarget == "s" then
        tgt = "s"
    elseif kind == "itm" then
        tgt = "s"  -- items default to self (most are self-drink potions)
    end
    return {
        kind = kind,
        on = (enabled == 0) and 0 or 1,
        tgt = tgt,
        pri = 999,
        rep = 1,
        lock = 0,
    }
end

--- Copy the protagonist's party-wide preset structure for a config-less
--- companion. Reads UDAux directly so finding the template can never create a
--- second config or recurse through GetConfig. Only scalar structure fields
--- are copied; spell settings and every other per-character subtree stay local.
-- @param sprite  config-less party sprite
-- @return table|nil: { presets = fresh table, ap = valid copied index }
function BfBot.Persist._GetInheritedPresetStructure(sprite)
    local indexOk, characterIndex = pcall(EEex_Sprite_GetCharacterIndex, sprite)
    if not indexOk or type(characterIndex) ~= "number"
        or characterIndex < 1 or characterIndex > 5
        or type(EEex_Sprite_GetInPortrait) ~= "function" then
        return nil
    end

    local protagonistOk, protagonist = pcall(BfBot.Persist._GetProtagonist)
    if not protagonistOk or not protagonist then return nil end

    local configOk, sourceConfig = pcall(function()
        return EEex_GetUDAux(protagonist)[BfBot.Persist._KEY]
    end)
    if not configOk or type(sourceConfig) ~= "table"
        or type(sourceConfig.presets) ~= "table" then
        return nil
    end

    local presets = {}
    local firstIndex = nil
    for i = 1, BfBot.MAX_PRESETS do
        local source = sourceConfig.presets[i]
        if type(source) == "table" then
            presets[i] = {
                name = type(source.name) == "string"
                    and source.name or _LocalizedIndexedPreset(i),
                cat = type(source.cat) == "string" and source.cat or "custom",
                qc = 0,
                -- The order toggle is how the preset is meant to run, like
                -- its category -- unlike Quick Cast, which is a cheat and
                -- always starts off.
                ord = (source.ord == 1) and 1 or nil,
                spells = {},
            }
            if not firstIndex then firstIndex = i end
        end
    end
    if not firstIndex then return nil end

    return { presets = presets, ap = firstIndex }
end

--- Scan a character's spells and create a populated default config.
function BfBot.Persist._CreateDefaultConfig(sprite)
    local config = BfBot.Persist.GetDefaultConfig()
    local inherited = BfBot.Persist._GetInheritedPresetStructure(sprite)
    if inherited then
        config.presets = inherited.presets
        config.ap = inherited.ap
    end

    -- Try to populate from scanner (may fail if sprite not fully loaded)
    local ok, spells, count = pcall(BfBot.Scan.GetCastableSpells, sprite)
    if not ok or not spells or count == 0 then
        -- Store empty config; will be populated when UI opens
        local setOk = pcall(function()
            EEex_GetUDAux(sprite)[BfBot.Persist._KEY] = config
        end)
        if not setOk then
            BfBot._Warn("[Persist] Failed to store default config in UDAux")
        end
        return config
    end

    -- Collect buff spells and items with classification data
    local buffs = {}
    for resref, data in pairs(spells) do
        if data.class and data.class.isBuff and data.count > 0 then
            table.insert(buffs, {
                resref    = resref,
                kind      = data.kind or "spl",
                classData = data.class,
                duration  = data.duration or 0,
                durCat    = data.durCat or "short",
            })
        end
    end

    -- Sort: permanent first, then long desc, then short desc
    local durOrder = { permanent = 1, long = 2, short = 3, instant = 4 }
    table.sort(buffs, function(a, b)
        local oa = durOrder[a.durCat] or 5
        local ob = durOrder[b.durCat] or 5
        if oa ~= ob then return oa < ob end
        if a.duration ~= b.duration then return a.duration > b.duration end
        return a.resref < b.resref
    end)

    -- Populate every preset from this character's own scan. A first party
    -- config keeps the established Long/Short defaults; a joining companion's
    -- inherited structure starts fully disabled for safe player review.
    for presetIndex = 1, BfBot.MAX_PRESETS do
        local preset = config.presets[presetIndex]
        if preset then
            local function isEnabled(buff)
                if inherited then return false end
                if buff.kind == "itm" then return false end
                if preset.cat == "long" then
                    return buff.durCat == "long" or buff.durCat == "permanent"
                end
                return preset.cat == "short" and buff.durCat == "short"
            end

            local enabledCount = 0
            for _, buff in ipairs(buffs) do
                if isEnabled(buff) then enabledCount = enabledCount + 1 end
            end

            local enabledPriority, disabledPriority = 1, 1
            for _, buff in ipairs(buffs) do
                local enabled = isEnabled(buff)
                local entry = BfBot.Persist._MakeDefaultEntry(
                    buff.classData, enabled and 1 or 0, buff.kind)
                if enabled then
                    entry.pri = enabledPriority
                    enabledPriority = enabledPriority + 1
                else
                    entry.pri = enabledCount + disabledPriority
                    disabledPriority = disabledPriority + 1
                end
                preset.spells[buff.resref] = entry
            end
        end
    end

    -- Store in UDAux.
    local setOk = pcall(function()
        EEex_GetUDAux(sprite)[BfBot.Persist._KEY] = config
    end)
    if not setOk then
        BfBot._Warn("[Persist] Failed to store default config in UDAux")
    end

    return config
end

-- ---- Validation ----

--- Validate and repair a config table. Never errors.
function BfBot.Persist._ValidateConfig(config)
    if type(config) ~= "table" then
        return BfBot.Persist.GetDefaultConfig()
    end

    -- Schema version
    if type(config.v) ~= "number" then
        config.v = BfBot.Persist._SCHEMA_VERSION
    end

    -- Presets
    if type(config.presets) ~= "table" then
        config.presets = {
            [1] = { name = _LocalizedDefault("default.preset.long", "Long Buffs"),
                cat = "long", spells = {} },
            [2] = { name = _LocalizedDefault("default.preset.short", "Short Buffs"),
                cat = "short", spells = {} },
        }
    end

    -- Active preset
    local activePresetValid = type(config.ap) == "number"
        and config.ap >= 1 and config.ap <= BfBot.MAX_PRESETS
        and config.presets[config.ap] ~= nil
    if not activePresetValid then
        config.ap = 1
    end

    -- Validate each preset
    for idx, preset in pairs(config.presets) do
        if type(preset) ~= "table" then
            config.presets[idx] = {
                name = _LocalizedIndexedPreset(idx), cat = "custom", spells = {},
            }
        else
            if type(preset.name) ~= "string" then
                preset.name = _LocalizedIndexedPreset(idx)
            end
            if type(preset.cat) ~= "string" then preset.cat = "custom" end
            if type(preset.qc) ~= "number" or preset.qc < 0 or preset.qc > 2 then
                preset.qc = 0
            end
            -- `ord` is optional and only ever 1: off is absence, so a save
            -- from before the toggle existed needs no migration, and a
            -- corrupt value heals into off rather than into a third state.
            if preset.ord ~= 1 then preset.ord = nil end
            -- Which clone kinds this preset plans (#116). Same shape as
            -- `ord`: absent is Off, so nothing migrates, and anything else
            -- heals into Off rather than into a fourth state.
            if preset.cln ~= 1 and preset.cln ~= 2 and preset.cln ~= 3 then
                preset.cln = nil
            end
            if type(preset.spells) ~= "table" then
                preset.spells = {}
            else
                -- Validate individual spell entries
                for resref, entry in pairs(preset.spells) do
                    if type(entry) ~= "table" then
                        preset.spells[resref] = nil  -- remove corrupt entry
                    else
                        if type(entry.on) ~= "number" then entry.on = 0 end
                        -- tgt: string ("s", "p", "1"-"6") or table of name strings
                        local tt = type(entry.tgt)
                        if tt == "table" then
                            -- Validate table entries: keep only strings, drop corrupt
                            local cleaned = {}
                            for _, v in ipairs(entry.tgt) do
                                if type(v) == "string" then
                                    table.insert(cleaned, v)
                                end
                            end
                            if #cleaned == 0 then
                                entry.tgt = "p"  -- empty table → default
                            else
                                entry.tgt = cleaned
                            end
                        elseif tt ~= "string" then
                            entry.tgt = "p"
                        end
                        if type(entry.pri) ~= "number" then entry.pri = 999 end
                        entry.rep = BfBot.Persist._NormalizeSpellRepeat(entry.rep)
                        if type(entry.lock) ~= "number" or (entry.lock ~= 0 and entry.lock ~= 1) then
                            entry.lock = 0
                        end
                        -- tgtUnlock is optional: normalize only what is
                        -- present, so untouched entries stay field-free.
                        if entry.tgtUnlock ~= nil and entry.tgtUnlock ~= 0
                            and entry.tgtUnlock ~= 1 then
                            entry.tgtUnlock = 0
                        end
                        if type(entry.kind) ~= "string" or (entry.kind ~= "spl" and entry.kind ~= "itm") then
                            entry.kind = "spl"
                        end
                    end
                end
            end
        end
    end

    -- Options
    if type(config.opts) ~= "table" then
        config.opts = { skip = 1 }
    else
        if type(config.opts.skip) ~= "number" then config.opts.skip = 1 end
    end

    -- Overrides (classification-level)
    if type(config.ovr) ~= "table" then
        config.ovr = {}
    else
        for resref, val in pairs(config.ovr) do
            if val ~= 1 and val ~= -1 then
                config.ovr[resref] = nil
            end
        end
    end

    -- Summons (schema v9): full subtree scrub — see _ValidateSummons. This
    -- is NOT left to the runtime accessor (GetSummonPreset): hand-edited
    -- preset files enter through ImportConfig → _ValidateConfig, and a single
    -- marshal-unsafe value (boolean/userdata) parked anywhere in the config
    -- crashes the NEXT save. Runtime reads/writes still go through
    -- GetSummonPreset (protagonist-only), which additionally repairs shape
    -- for mid-session mutations.
    if type(config.summons) ~= "table" then
        config.summons = {}
    else
        BfBot.Persist._ValidateSummons(config.summons)
    end

    return config
end

--- Scrub the summons subtree in place (schema v9). Whitelist by construction:
--- identity entries must be { presets = { [1..MAX_PRESETS] = { qc, spells } } };
--- unknown keys are dropped, known fields are type-enforced, malformed
--- identities/presets/entries are removed. Guarantees the subtree holds only
--- numbers/strings/tables (marshal constraint) after the pass.
-- @param summons  config.summons table (mutated in place)
-- @return the same table, scrubbed
function BfBot.Persist._ValidateSummons(summons)
    if type(summons) ~= "table" then return {} end
    for identity, entry in pairs(summons) do
        if type(identity) ~= "string" or identity == ""
            or type(entry) ~= "table" or type(entry.presets) ~= "table" then
            summons[identity] = nil
        else
            -- Identity entry: whitelist { presets }
            for k in pairs(entry) do
                if k ~= "presets" then entry[k] = nil end
            end
            for idx, preset in pairs(entry.presets) do
                if type(idx) ~= "number" or idx ~= math.floor(idx)
                    or idx < 1 or idx > BfBot.MAX_PRESETS
                    or type(preset) ~= "table" then
                    entry.presets[idx] = nil
                else
                    -- Preset: whitelist { qc, spells }
                    for k in pairs(preset) do
                        if k ~= "qc" and k ~= "spells" then preset[k] = nil end
                    end
                    if type(preset.qc) ~= "number"
                        or preset.qc < 0 or preset.qc > 2 then
                        preset.qc = 0
                    end
                    if type(preset.spells) ~= "table" then preset.spells = {} end
                    for resref, se in pairs(preset.spells) do
                        if type(resref) ~= "string" or type(se) ~= "table" then
                            preset.spells[resref] = nil
                        else
                            -- Spell entry: whitelist
                            -- { on, tgt, pri, rep, var, tgtUnlock }
                            for k in pairs(se) do
                                if k ~= "on" and k ~= "tgt"
                                    and k ~= "pri" and k ~= "rep"
                                    and k ~= "var" and k ~= "tgtUnlock" then
                                    se[k] = nil
                                end
                            end
                            if type(se.on) ~= "number" then se.on = 0 end
                            local tt = type(se.tgt)
                            if tt == "table" then
                                local cleaned = {}
                                for _, v in ipairs(se.tgt) do
                                    if type(v) == "string" then
                                        table.insert(cleaned, v)
                                    end
                                end
                                if #cleaned == 0 then
                                    se.tgt = "p"
                                else
                                    se.tgt = cleaned
                                end
                            elseif tt ~= "string" then
                                se.tgt = "p"
                            end
                            if type(se.pri) ~= "number" then se.pri = 999 end
                            se.rep = BfBot.Persist._NormalizeSpellRepeat(se.rep)
                            if se.var ~= nil and type(se.var) ~= "string" then
                                se.var = nil
                            end
                            -- Optional, same contract as the party path: the
                            -- summons view needs the unlock escape hatch for
                            -- spells the classifier reports as self-only or
                            -- party-wide (#82).
                            if se.tgtUnlock ~= nil and se.tgtUnlock ~= 0
                                and se.tgtUnlock ~= 1 then
                                se.tgtUnlock = 0
                            end
                        end
                    end
                end
            end
        end
    end
    return summons
end

--- Migrate config from an older schema version.
function BfBot.Persist._MigrateConfig(config, fromVersion)
    if fromVersion < 4 then
        local globalCheat = (config.opts and config.opts.cheat == 1) and 2 or 0
        if config.presets then
            for _, preset in pairs(config.presets) do
                if type(preset) == "table" and preset.qc == nil then
                    preset.qc = globalCheat
                end
            end
        end
        if config.opts then
            config.opts.cheat = nil
        end
    end
    if fromVersion < 5 then
        if not config.ovr then config.ovr = {} end
    end
    if fromVersion < 6 then
        -- Add lock = 0 to all existing spell entries (validator default would also
        -- handle missing, but making it explicit documents the migration).
        if config.presets then
            for _, preset in pairs(config.presets) do
                if type(preset) == "table" and type(preset.spells) == "table" then
                    for _, entry in pairs(preset.spells) do
                        if type(entry) == "table" and entry.lock == nil then
                            entry.lock = 0
                        end
                    end
                end
            end
        end
    end
    if fromVersion < 7 then
        -- Strip Tweaks Anthology "Colorize NPC Names" color escapes (^0xAABBGGRR<name>^-)
        -- from persisted target names. Pre-v7 configs may have prefixed names baked in,
        -- which would never match a stripped _GetName(sprite) result post-fix. See #40.
        if config.presets then
            for _, preset in pairs(config.presets) do
                if type(preset) == "table" and type(preset.spells) == "table" then
                    for _, entry in pairs(preset.spells) do
                        if type(entry) == "table" then
                            if type(entry.tgt) == "string" then
                                entry.tgt = BfBot._StripColorEscape(entry.tgt)
                            elseif type(entry.tgt) == "table" then
                                for i, v in ipairs(entry.tgt) do
                                    if type(v) == "string" then
                                        entry.tgt[i] = BfBot._StripColorEscape(v)
                                    end
                                end
                            end
                        end
                    end
                end
            end
        end
    end
    if fromVersion < 8 then
        -- v8: summon casters (#19) — per-identity summon presets under
        -- config.summons. The table is added uniformly to EVERY character's
        -- config (simplest uniform bump), but only the PROTAGONIST's summons
        -- table is ever read or written — see _GetProtagonistConfig /
        -- GetSummonPreset.
        config.summons = config.summons or {}
    end
    -- Schema number 8 existed on both development lineages: released main
    -- used it for summons, while the older items branch used it for `kind`.
    -- Guarantee the current summons shape even when migrating an item-v8 save
    -- that legitimately has no summons subtree.
    if type(config.summons) ~= "table" then
        config.summons = {}
    end
    if fromVersion < 9 then
        -- v9: bounded per-spell repeat attempts (#66). Normalize explicitly
        -- across both party and summon presets so v8 saves have a complete
        -- shape before they are stamped current.
        if type(config.presets) == "table" then
            for _, preset in pairs(config.presets) do
                if type(preset) == "table" and type(preset.spells) == "table" then
                    for _, entry in pairs(preset.spells) do
                        if type(entry) == "table" then
                            entry.rep = BfBot.Persist._NormalizeSpellRepeat(entry.rep)
                        end
                    end
                end
            end
        end
        if type(config.summons) == "table" then
            for _, summon in pairs(config.summons) do
                if type(summon) == "table" and type(summon.presets) == "table" then
                    for _, preset in pairs(summon.presets) do
                        if type(preset) == "table"
                            and type(preset.spells) == "table" then
                            for _, entry in pairs(preset.spells) do
                                if type(entry) == "table" then
                                    entry.rep = BfBot.Persist._NormalizeSpellRepeat(
                                        entry.rep)
                                end
                            end
                        end
                    end
                end
            end
        end
    end
    if fromVersion < 10 then
        -- v10: item/potion sources (#21). PARTY entries lacking kind are
        -- legacy spells; an existing kind from the colliding item-v8
        -- development lineage is retained. Summon presets deliberately
        -- remain spell-only and keep their v9 whitelist without a kind field.
        if type(config.presets) == "table" then
            for _, preset in pairs(config.presets) do
                if type(preset) == "table" and type(preset.spells) == "table" then
                    for _, entry in pairs(preset.spells) do
                        if type(entry) == "table" and entry.kind == nil then
                            entry.kind = "spl"
                        end
                    end
                end
            end
        end
    end
    config.v = BfBot.Persist._SCHEMA_VERSION
    return config
end

--- Lazy migration: fix wrong default targets from v1/v2 AoE misclassification.
--- Loads SPL data directly for each resref (works regardless of memorization state).
function BfBot.Persist._MigrateV1Targets(sprite, config)
    for _, preset in pairs(config.presets or {}) do
        if type(preset) ~= "table" or not preset.spells then goto nextPreset end
        for resref, spellCfg in pairs(preset.spells) do
            if spellCfg.tgt == "p" then
                -- Load SPL directly — works regardless of memorization state
                local ok, header = pcall(EEex_Resource_Demand, resref, "SPL")
                if ok and header then
                    local aOk, ability = pcall(function() return header:getAbility(0) end)
                    if aOk and ability then
                        local cOk, classResult = pcall(BfBot.Class.Classify, resref, header, ability)
                        if cOk and classResult and not classResult.isAoE then
                            spellCfg.tgt = "s"
                        end
                    end
                end
            end
        end
        ::nextPreset::
    end
end

-- ---- Marshal handlers ----

--- Whether a Lua number round-trips through EEex v0.11's selected integer
--- writer. Its signed writer thresholds contain gaps that would overflow the
--- chosen width, so finite/integral/range checks alone are not sufficient.
function BfBot.Persist._IsV011MarshalSafeNumber(value)
    if type(value) ~= "number" or value ~= value
        or value == math.huge or value == -math.huge
        or value ~= math.floor(value) then
        return false
    end

    if value >= 0 then return value < (2 ^ 64) end
    return value >= -128
        or (value < -256 and value >= -32768)
        or (value < -65536 and value >= -(2 ^ 31))
        or (value < -4294967296 and value >= -(2 ^ 63))
end

--- Return a fresh copy containing only values supported by the pre-v1 EEex
--- marshal: numbers, strings, and tables. Boolean values become 1/0. Table
--- keys must already be numbers or strings; unsupported values, keys, and
--- ancestor cycles are dropped. The second return value counts drops so the
--- export boundary can issue one concise warning without touching live data.
-- @param value      value to copy
-- @param ancestors  internal recursion stack (path-local, not global visited)
-- @return safe copy (or nil), number of dropped entries
function BfBot.Persist._MarshalSafeCopy(value, ancestors)
    local valueType = type(value)
    if valueType == "nil" then return nil, 0 end
    if valueType == "number" then
        if BfBot.Persist._IsV011MarshalSafeNumber(value) then return value, 0 end
        return nil, 1
    end
    if valueType == "string" then return value, 0 end
    if valueType == "boolean" then return value and 1 or 0, 0 end
    if valueType ~= "table" then return nil, 1 end

    ancestors = ancestors or {}
    if ancestors[value] then return nil, 1 end

    ancestors[value] = true
    local copy = {}
    local dropped = 0
    for key, child in pairs(value) do
        local keyType = type(key)
        local keyIsSafe = keyType == "string"
            or (keyType == "number"
                and BfBot.Persist._IsV011MarshalSafeNumber(key))
        if keyIsSafe then
            local childCopy, childDropped =
                BfBot.Persist._MarshalSafeCopy(child, ancestors)
            dropped = dropped + childDropped
            if childCopy ~= nil then copy[key] = childCopy end
        else
            dropped = dropped + 1
        end
    end
    ancestors[value] = nil

    return copy, dropped
end

--- Exporter: called by EEex during save.
function BfBot.Persist._Export(sprite)
    local ok, result = pcall(function()
        -- Skip temporary copies (quicksave previews, area transitions)
        local copyOk, isCopy = pcall(function() return EEex.IsMarshallingCopy() end)
        if copyOk and isCopy then
            return {}
        end
        local config = EEex_GetUDAux(sprite)[BfBot.Persist._KEY]
        if config then
            local safe, dropped = BfBot.Persist._MarshalSafeCopy(config)
            if dropped > 0 then
                pcall(BfBot._Warn, "[Persist] Save export dropped " .. dropped
                    .. " marshal-unsafe entries")
            end
            if safe then return { cfg = safe,
                itemSwap = BfBot.Persist._ValidateItemSwap(
                    BfBot.Persist.GetItemSwap(sprite)) } end
        end
        return {}
    end)
    if ok then return result end
    pcall(function()
        BfBot._Warn("[Persist] Save export failed: " .. tostring(result))
    end)
    return {}  -- on error, return empty (don't crash save)
end

--- Importer: called by EEex during load.
function BfBot.Persist._Import(sprite, data)
    local ok, err = pcall(function()
        if not data or type(data) ~= "table" then return end
        local config = data.cfg
        if not config then return end

        -- Validate and repair
        config = BfBot.Persist._ValidateConfig(config)

        -- Migrate if needed
        if config.v < BfBot.Persist._SCHEMA_VERSION then
            config = BfBot.Persist._MigrateConfig(config, config.v)
        end

        EEex_GetUDAux(sprite)[BfBot.Persist._KEY] = config
        BfBot.Persist.SetItemSwap(sprite,
            BfBot.Persist._ValidateItemSwap(data.itemSwap))

        -- Sync persisted overrides to classifier
        if config.ovr then
            for resref, val in pairs(config.ovr) do
                if val == 1 then
                    BfBot.Class.SetOverride(resref, true)
                elseif val == -1 then
                    BfBot.Class.SetOverride(resref, false)
                end
            end
        end
    end)
    if not ok then
        BfBot._Warn("[Persist] Import failed: " .. tostring(err))
    end
end

--- Register marshal handlers and game-destroyed listener. Call once at load time.
function BfBot.Persist.Init()
    EEex_Sprite_AddMarshalHandlers(BfBot.Persist._HANDLER,
        function(sprite) return BfBot.Persist._Export(sprite) end,
        function(sprite, data) BfBot.Persist._Import(sprite, data) end
    )
    if not BfBot._persistDestroyedListenerRegistered
        and type(EEex_GameState_AddDestroyedListener) == "function" then
        BfBot._persistDestroyedListenerRegistered = true
        local cb = function()
            if BfBot.Persist then
                BfBot.Persist._mpGuestSummonIdentities = {}
                BfBot.Persist._inMpGuestSync = false
            end
            if BfBot.UI then
                BfBot.UI._mpGuestInitialSlotChosen = nil
            end
        end
        if BfBot._SafeCallback then
            cb = BfBot._SafeCallback("persist.game_destroyed", cb)
        end
        EEex_GameState_AddDestroyedListener(cb)
    end
end

-- ============================================================
-- Multiplayer Guest Client-Side Persistence
-- ============================================================
-- In multiplayer, only the host writes BALDUR.gam. Whenever the host saves
-- (and especially when the host opens BuffBot), host-side marshal records
-- overwrite the guest's characters on every load game. Because EEex runs an
-- independent Lua VM on the guest, this store keeps the guest's locally
-- controlled configs, preset headers, and edited summon presets in memory
-- plus buffbot_mp_guest.lua (with a hex-encoded baldur.ini fallback when
-- LuaJIT file I/O is unavailable).

local function _mpGuestWarnOnce(key, msg)
    BfBot.Persist._mpGuestWarned = BfBot.Persist._mpGuestWarned or {}
    if BfBot.Persist._mpGuestWarned[key] then return end
    BfBot.Persist._mpGuestWarned[key] = true
    if BfBot._Warn then BfBot._Warn(msg) end
end

local function _HexEncode(str)
    return (str:gsub(".", function(c)
        return string.format("%02X", string.byte(c))
    end))
end

local function _HexDecode(hex)
    if type(hex) ~= "string" or hex == "" or (#hex % 2) ~= 0
        or hex:find("[^0-9A-Fa-f]") then
        return nil
    end
    return (hex:gsub("..", function(cc)
        return string.char(tonumber(cc, 16))
    end))
end

local function _mpChunkDiagnostic(detail)
    return nil, detail
end

function BfBot.Persist._ParseMpGuestChunk(content)
    if type(content) ~= "string" or content == "" then return nil end
    -- Reject binary Lua bytecode chunks unconditionally.
    if content:sub(1, 1) == "\27" then
        return _mpChunkDiagnostic("binary chunk rejected")
    end
    local env = { BfBot = {} }
    local chunk, loadErr
    if type(setfenv) == "function" and type(loadstring) == "function" then
        chunk, loadErr = loadstring(content, "mp_guest")
        if chunk then setfenv(chunk, env) end
    elseif type(load) == "function" then
        chunk, loadErr = load(content, "mp_guest", "t", env)
    else
        return _mpChunkDiagnostic("no Lua chunk loader available")
    end
    if not chunk then
        return nil, tostring(loadErr)
    end
    local ok, execErr = pcall(chunk)
    if not ok then
        return nil, tostring(execErr)
    end
    if type(env.BfBot._mpGuest) ~= "table" then
        return _mpChunkDiagnostic("missing BfBot._mpGuest table")
    end
    return env.BfBot._mpGuest
end

function BfBot.Persist._ValidateMpGuestStore(raw)
    local store = {
        v = BfBot.Persist._MP_GUEST_VERSION,
        campaigns = {},
    }
    if type(raw) ~= "table" or type(raw.campaigns) ~= "table" then
        return store
    end
    for partyKey, rawCamp in pairs(raw.campaigns) do
        if type(partyKey) == "string" and partyKey ~= ""
            and type(rawCamp) == "table" then
            local camp = {
                chars = {},
                presetHeaders = {},
                summons = {},
            }
            if type(rawCamp.presetHeaders) == "table" then
                for idx, rawH in pairs(rawCamp.presetHeaders) do
                    if type(idx) == "number" and idx == math.floor(idx)
                        and idx >= 1 and idx <= BfBot.MAX_PRESETS
                        and type(rawH) == "table" then
                        local qc = (type(rawH.qc) == "number"
                            and rawH.qc >= 0 and rawH.qc <= 2) and rawH.qc or 0
                        local cln = (rawH.cln == 1 or rawH.cln == 2
                            or rawH.cln == 3) and rawH.cln or nil
                        camp.presetHeaders[idx] = {
                            name = type(rawH.name) == "string"
                                and rawH.name or _LocalizedIndexedPreset(idx),
                            cat = type(rawH.cat) == "string"
                                and rawH.cat or "custom",
                            qc = qc,
                            ord = (rawH.ord == 1) and 1 or nil,
                            cln = cln,
                        }
                    end
                end
            end
            if type(rawCamp.ap) == "number"
                and rawCamp.ap == math.floor(rawCamp.ap)
                and camp.presetHeaders[rawCamp.ap] ~= nil then
                camp.ap = rawCamp.ap
            else
                for i = 1, BfBot.MAX_PRESETS do
                    if camp.presetHeaders[i] ~= nil then
                        camp.ap = i
                        break
                    end
                end
            end
            if type(rawCamp.chars) == "table" then
                for charKey, rawCfg in pairs(rawCamp.chars) do
                    if type(charKey) == "string" and charKey ~= ""
                        and type(rawCfg) == "table" then
                        local cfg = BfBot.Persist._MarshalSafeCopy(rawCfg)
                        cfg = BfBot.Persist._ValidateConfig(cfg)
                        if cfg.v < BfBot.Persist._SCHEMA_VERSION then
                            cfg = BfBot.Persist._MigrateConfig(cfg, cfg.v)
                        end
                        cfg.summons = {}
                        camp.chars[charKey] = cfg
                    end
                end
            end
            if type(rawCamp.summons) == "table" then
                local copySummons = BfBot.Persist._MarshalSafeCopy(rawCamp.summons)
                camp.summons = BfBot.Persist._ValidateSummons(copySummons)
            end
            store.campaigns[partyKey] = camp
        end
    end
    return store
end

function BfBot.Persist._LoadMpGuestStore()
    if BfBot.Persist._mpGuestLoaded
        and type(BfBot.Persist._mpGuestStore) == "table" then
        return BfBot.Persist._mpGuestStore
    end

    local parsed = nil
    local fileFound = false
    if not BfBot._noIO and type(io) == "table" and type(io.open) == "function" then
        local f = io.open(BfBot.Persist._MP_GUEST_FILE, "r")
        if f then
            fileFound = true
            local content = f:read("*a")
            f:close()
            if content and content ~= "" then
                local data, parseErr = BfBot.Persist._ParseMpGuestChunk(content)
                if data then
                    parsed = data
                else
                    _mpGuestWarnOnce("parse_file",
                        "[Persist] Failed to parse " .. BfBot.Persist._MP_GUEST_FILE
                        .. ": " .. tostring(parseErr))
                end
            end
        end
    end

    if not parsed and not fileFound
        and type(Infinity_GetINIString) == "function" then
        local okIni, hex = pcall(Infinity_GetINIString, "BuffBot",
            BfBot.Persist._MP_GUEST_INI_KEY, "")
        if okIni and type(hex) == "string" and hex ~= "" then
            local decoded = _HexDecode(hex)
            if decoded then
                local data, parseErr = BfBot.Persist._ParseMpGuestChunk(decoded)
                if data then
                    parsed = data
                else
                    _mpGuestWarnOnce("parse_ini",
                        "[Persist] Failed to parse INI MpGuestStore: "
                        .. tostring(parseErr))
                end
            else
                _mpGuestWarnOnce("decode_ini",
                    "[Persist] Failed to decode INI MpGuestStore hex payload")
            end
        end
    end

    local store = BfBot.Persist._ValidateMpGuestStore(parsed)
    BfBot.Persist._mpGuestStore = store
    BfBot.Persist._mpGuestLoaded = true
    return store
end

function BfBot.Persist._SaveMpGuestStore()
    local store = BfBot.Persist._mpGuestStore
    if type(store) ~= "table" then return false end
    local safe = BfBot.Persist._MarshalSafeCopy(store)
    local serialized = "BfBot._mpGuest = " .. BfBot.Persist._Serialize(safe) .. "\n"

    if not BfBot._noIO and type(io) == "table" and type(io.open) == "function" then
        local f, err = io.open(BfBot.Persist._MP_GUEST_FILE, "w")
        if f then
            f:write("-- BuffBot multiplayer guest persistence\n")
            f:write(serialized)
            f:close()
            return true
        end
        _mpGuestWarnOnce("write_file",
            "[Persist] Failed to write " .. BfBot.Persist._MP_GUEST_FILE
            .. " (" .. tostring(err) .. ") — falling back to baldur.ini")
    end

    local hex = _HexEncode(serialized)
    if type(Infinity_SetINIString) == "function" then
        local ok = pcall(Infinity_SetINIString, "BuffBot",
            BfBot.Persist._MP_GUEST_INI_KEY, hex)
        if ok then return true end
    end
    if type(Infinity_SetINIValue) == "function" then
        local ok = pcall(Infinity_SetINIValue, "BuffBot",
            BfBot.Persist._MP_GUEST_INI_KEY, hex)
        if ok then return true end
    end
    _mpGuestWarnOnce("write_ini",
        "[Persist] Failed to persist MP guest state to baldur.ini")
    return false
end

--- Quietly find the seated protagonist (character index 0 in portrait slots 0..5).
-- Unlike _GetProtagonist(), never logs a warning when sprites are unseated.
function BfBot.Persist._FindSeatedProtagonist()
    if type(EEex_Sprite_GetInPortrait) ~= "function"
        or type(EEex_Sprite_GetCharacterIndex) ~= "function" then
        return nil
    end
    for slot = 0, 5 do
        local sprite = EEex_Sprite_GetInPortrait(slot)
        if sprite then
            local ok, idx = pcall(EEex_Sprite_GetCharacterIndex, sprite)
            if ok and idx == 0 then
                return sprite, slot
            end
        end
    end
    return nil
end

local function _baseMpCharIdentity(sprite)
    if not sprite then return nil end
    local dv = BfBot._GetDeathVar and BfBot._GetDeathVar(sprite) or ""
    if type(dv) == "string" and dv ~= "" and dv:lower() ~= "none" then
        return "dv:" .. dv:lower()
    end
    local name = BfBot._GetName and BfBot._GetName(sprite) or ""
    if type(name) == "string" and name ~= "" and name ~= "?" then
        return "name:" .. name
    end
    return nil
end

function BfBot.Persist._MpPartyKey()
    local prot = BfBot.Persist._FindSeatedProtagonist()
    if not prot then return nil end
    return _baseMpCharIdentity(prot)
end

function BfBot.Persist._MpCharacterKey(sprite)
    if not sprite then return nil end
    if type(EEex_Sprite_GetPortraitIndex) ~= "function"
        or type(EEex_Sprite_GetCharacterIndex) ~= "function" then
        return nil
    end
    local okP, pIdx = pcall(EEex_Sprite_GetPortraitIndex, sprite)
    if not okP or type(pIdx) ~= "number" or pIdx < 0 or pIdx > 5 then
        return nil
    end
    local okC, charIdx = pcall(EEex_Sprite_GetCharacterIndex, sprite)
    if not okC or type(charIdx) ~= "number" or charIdx < 0 or charIdx > 5 then
        return nil
    end
    local base = _baseMpCharIdentity(sprite)
    if not base then return nil end
    local dupes = 0
    for slot = 0, 5 do
        local other = EEex_Sprite_GetInPortrait(slot)
        if other and _baseMpCharIdentity(other) == base then
            dupes = dupes + 1
        end
    end
    if dupes > 1 then
        return base .. ":idx:" .. tostring(charIdx)
    end
    return base
end

function BfBot.Persist._ExtractMpPresetHeaders(config)
    if type(config) ~= "table" or type(config.presets) ~= "table" then
        return nil, nil
    end
    local headers = {}
    local firstIdx = nil
    for i = 1, BfBot.MAX_PRESETS do
        local p = config.presets[i]
        if type(p) == "table" then
            headers[i] = {
                name = type(p.name) == "string"
                    and p.name or _LocalizedIndexedPreset(i),
                cat = type(p.cat) == "string" and p.cat or "custom",
                qc = (type(p.qc) == "number" and p.qc >= 0 and p.qc <= 2)
                    and p.qc or 0,
                ord = (p.ord == 1) and 1 or nil,
                cln = (p.cln == 1 or p.cln == 2 or p.cln == 3)
                    and p.cln or nil,
            }
            if not firstIdx then firstIdx = i end
        end
    end
    if not firstIdx then return nil, nil end
    local ap = (type(config.ap) == "number" and headers[config.ap] ~= nil)
        and config.ap or firstIdx
    return headers, ap
end

function BfBot.Persist._ApplyMpPresetHeaders(config, headers, ap)
    if type(config) ~= "table" or type(headers) ~= "table"
        or next(headers) == nil then
        return false
    end
    if type(config.presets) ~= "table" then config.presets = {} end
    local firstIdx = nil
    for i = 1, BfBot.MAX_PRESETS do
        local h = headers[i]
        if type(h) == "table" then
            local existing = config.presets[i]
            if type(existing) == "table" then
                existing.name = h.name
                existing.cat = h.cat
                existing.qc = h.qc
                existing.ord = h.ord
                existing.cln = h.cln
                if type(existing.spells) ~= "table" then
                    existing.spells = {}
                end
            else
                config.presets[i] = {
                    name = h.name,
                    cat = h.cat,
                    qc = h.qc,
                    ord = h.ord,
                    cln = h.cln,
                    spells = {},
                }
            end
            if not firstIdx then firstIdx = i end
        else
            config.presets[i] = nil
        end
    end
    if ap and config.presets[ap] then
        config.ap = ap
    elseif not config.presets[config.ap] and firstIdx then
        config.ap = firstIdx
    end
    return true
end

--- Hydrate a multiplayer guest's saved characters, preset headers, and summon
--- presets onto the currently loaded party sprites. Safe and idempotent to call
--- frequently; short-circuits immediately in SP, on MP hosts, or when all
--- seated sprites already match their expected hydration state.
function BfBot.Persist.SyncMpGuestRestore()
    if BfBot.Persist._inMpGuestSync then return false end
    if not (BfBot.Mp and BfBot.Mp.IsMpGuest and BfBot.Mp.IsMpGuest()) then
        return false
    end
    if type(EEex_Sprite_GetInPortrait) ~= "function"
        or type(EEex_GetUDAux) ~= "function" then
        return false
    end

    local prot = BfBot.Persist._FindSeatedProtagonist()
    if not prot then return false end

    -- Fast O(1) check before loading store or computing keys: if every seated
    -- sprite already has BBMpGuestHydrated == (local? 2 : 1) and protagonist
    -- has BBMpGuestSummonsHydrated == 1, nothing changed (e.g. no reload and
    -- no mid-session Arbitration handover).
    local needsSync = false
    local seated = {}
    for slot = 0, 5 do
        local sprite = EEex_Sprite_GetInPortrait(slot)
        if sprite then
            local okIdx, charIdx = pcall(EEex_Sprite_GetCharacterIndex, sprite)
            if not okIdx or type(charIdx) ~= "number"
                or charIdx < 0 or charIdx > 5 then
                return false  -- party still mid-seat; retry on next tick/call
            end
            local okAux, aux = pcall(EEex_GetUDAux, sprite)
            if not okAux or type(aux) ~= "table" then return false end
            local isLocal = BfBot.Mp.IsLocallyControlled(sprite) and true or false
            local wantState = isLocal and 2 or 1
            if aux.BBMpGuestHydrated ~= wantState then
                needsSync = true
            end
            seated[#seated + 1] = {
                sprite = sprite,
                aux = aux,
                isLocal = isLocal,
                wantState = wantState,
            }
        end
    end
    if #seated == 0 then return false end

    local okPAux, protAux = pcall(EEex_GetUDAux, prot)
    if not okPAux or type(protAux) ~= "table" then return false end
    if protAux.BBMpGuestSummonsHydrated ~= 1 then
        needsSync = true
    end
    if not needsSync then return false end

    local partyKey = BfBot.Persist._MpPartyKey()
    if not partyKey then return false end

    BfBot.Persist._inMpGuestSync = true
    local ok, err = pcall(function()
        local store = BfBot.Persist._LoadMpGuestStore()
        local camp = store and store.campaigns and store.campaigns[partyKey]

        for _, member in ipairs(seated) do
            if member.aux.BBMpGuestHydrated ~= member.wantState then
                local charKey = BfBot.Persist._MpCharacterKey(member.sprite)
                if member.wantState == 2 then
                    local savedCfg = camp and camp.chars and charKey
                        and camp.chars[charKey]
                    if type(savedCfg) == "table" then
                        local restored = BfBot.Persist._MarshalSafeCopy(savedCfg)
                        restored = BfBot.Persist._ValidateConfig(restored)
                        if restored.v < BfBot.Persist._SCHEMA_VERSION then
                            restored = BfBot.Persist._MigrateConfig(
                                restored, restored.v)
                        end
                        restored.summons = {}
                        member.aux[BfBot.Persist._KEY] = restored
                        if restored.ovr and BfBot.Class and BfBot.Class.SetOverride then
                            for resref, val in pairs(restored.ovr) do
                                if val == 1 then
                                    BfBot.Class.SetOverride(resref, true)
                                elseif val == -1 then
                                    BfBot.Class.SetOverride(resref, false)
                                end
                            end
                        end
                        if BfBot.Scan and BfBot.Scan.Invalidate then
                            pcall(BfBot.Scan.Invalidate, member.sprite)
                        end
                    elseif camp and type(camp.presetHeaders) == "table"
                        and next(camp.presetHeaders) ~= nil then
                        local existing = member.aux[BfBot.Persist._KEY]
                        if type(existing) == "table" then
                            BfBot.Persist._ApplyMpPresetHeaders(
                                existing, camp.presetHeaders, camp.ap)
                        end
                    end
                else
                    if camp and type(camp.presetHeaders) == "table"
                        and next(camp.presetHeaders) ~= nil then
                        local existing = member.aux[BfBot.Persist._KEY]
                        if type(existing) ~= "table" then
                            existing = BfBot.Persist.GetDefaultConfig()
                            member.aux[BfBot.Persist._KEY] = existing
                        end
                        BfBot.Persist._ApplyMpPresetHeaders(
                            existing, camp.presetHeaders, camp.ap)
                    end
                end
                member.aux.BBMpGuestHydrated = member.wantState
            end
        end

        if protAux.BBMpGuestSummonsHydrated ~= 1 then
            if camp and type(camp.summons) == "table"
                and next(camp.summons) ~= nil then
                local protCfg = protAux[BfBot.Persist._KEY]
                if type(protCfg) ~= "table" then
                    protCfg = BfBot.Persist.GetDefaultConfig()
                    if type(camp.presetHeaders) == "table"
                        and next(camp.presetHeaders) ~= nil then
                        BfBot.Persist._ApplyMpPresetHeaders(
                            protCfg, camp.presetHeaders, camp.ap)
                    end
                    protAux[BfBot.Persist._KEY] = protCfg
                end
                if type(protCfg.summons) ~= "table" then
                    protCfg.summons = {}
                end
                local safeSummons = BfBot.Persist._ValidateSummons(
                    BfBot.Persist._MarshalSafeCopy(camp.summons))
                for identity, sumData in pairs(safeSummons) do
                    protCfg.summons[identity] = sumData
                    BfBot.Persist._mpGuestSummonIdentities[identity] = 1
                end
            end
            protAux.BBMpGuestSummonsHydrated = 1
        end
    end)
    BfBot.Persist._inMpGuestSync = false
    if not ok then
        _mpGuestWarnOnce("sync_err",
            "[Persist] SyncMpGuestRestore failed: " .. tostring(err))
        return false
    end
    return true
end

function BfBot.Persist.SaveMpGuestParty(hintSprite)
    BfBot.Persist.SyncMpGuestRestore()
    if not (BfBot.Mp and BfBot.Mp.IsMpGuest and BfBot.Mp.IsMpGuest()) then
        return false
    end
    if BfBot.Persist._mpGuestBatchDepth > 0 then
        BfBot.Persist._mpGuestBatchDirty = true
        if hintSprite then BfBot.Persist._mpGuestBatchHint = hintSprite end
        return true
    end

    local partyKey = BfBot.Persist._MpPartyKey()
    if not partyKey then return false end

    local store = BfBot.Persist._LoadMpGuestStore()
    store.campaigns = store.campaigns or {}
    local camp = store.campaigns[partyKey]
    if type(camp) ~= "table" then
        camp = { chars = {}, presetHeaders = {}, summons = {} }
        store.campaigns[partyKey] = camp
    end
    camp.chars = type(camp.chars) == "table" and camp.chars or {}
    camp.presetHeaders = type(camp.presetHeaders) == "table" and camp.presetHeaders or {}
    camp.summons = type(camp.summons) == "table" and camp.summons or {}

    local headerSourceCfg = nil
    local localCloneIdentities = {}
    for slot = 0, 5 do
        local sprite = EEex_Sprite_GetInPortrait(slot)
        if sprite and BfBot.Mp.IsLocallyControlled(sprite) then
            local okAux, aux = pcall(EEex_GetUDAux, sprite)
            -- Hydration-before-save invariant: never overwrite saved guest data
            -- from an unhydrated sprite.
            if okAux and type(aux) == "table" and aux.BBMpGuestHydrated == 2 then
                local cfg = aux[BfBot.Persist._KEY]
                local charKey = BfBot.Persist._MpCharacterKey(sprite)
                if type(cfg) == "table" and charKey then
                    local copy = BfBot.Persist._MarshalSafeCopy(cfg)
                    copy = BfBot.Persist._ValidateConfig(copy)
                    copy.summons = {}
                    camp.chars[charKey] = copy
                    if not headerSourceCfg or sprite == hintSprite then
                        headerSourceCfg = copy
                    end
                end
                local name = BfBot._GetName and BfBot._GetName(sprite) or ""
                if name ~= "" and name ~= "?" then
                    localCloneIdentities["clone:" .. name] = 1
                end
            end
        end
    end

    if headerSourceCfg then
        local headers, ap = BfBot.Persist._ExtractMpPresetHeaders(headerSourceCfg)
        if headers then
            camp.presetHeaders = headers
            camp.ap = ap
        end
    end

    local prot = BfBot.Persist._FindSeatedProtagonist()
    if prot then
        local okPAux, protAux = pcall(EEex_GetUDAux, prot)
        local protCfg = okPAux and type(protAux) == "table"
            and protAux[BfBot.Persist._KEY] or nil
        if type(protCfg) == "table" and type(protCfg.summons) == "table" then
            local saveIdentities = {}
            for id in pairs(BfBot.Persist._mpGuestSummonIdentities or {}) do
                saveIdentities[id] = 1
            end
            for id in pairs(camp.summons) do
                saveIdentities[id] = 1
            end
            for id in pairs(localCloneIdentities) do
                if protCfg.summons[id] ~= nil then
                    saveIdentities[id] = 1
                end
            end
            local toValidate = {}
            for id in pairs(saveIdentities) do
                local sumData = protCfg.summons[id]
                if type(sumData) == "table" then
                    toValidate[id] = BfBot.Persist._MarshalSafeCopy(sumData)
                end
            end
            local clean = BfBot.Persist._ValidateSummons(toValidate)
            for id in pairs(saveIdentities) do
                if clean[id] ~= nil then
                    camp.summons[id] = clean[id]
                end
            end
        end
    end

    return BfBot.Persist._SaveMpGuestStore()
end

function BfBot.Persist.NotifyMpGuestEdited(hintSprite)
    if not (BfBot.Mp and BfBot.Mp.IsMpGuest and BfBot.Mp.IsMpGuest()) then
        return false
    end
    return BfBot.Persist.SaveMpGuestParty(hintSprite)
end

function BfBot.Persist.NotifyMpGuestSummonEdited(identity)
    if not (BfBot.Mp and BfBot.Mp.IsMpGuest and BfBot.Mp.IsMpGuest()) then
        return false
    end
    if type(identity) == "string" and identity ~= "" then
        BfBot.Persist._mpGuestSummonIdentities[identity] = 1
    end
    return BfBot.Persist.SaveMpGuestParty(nil)
end

function BfBot.Persist._WithMpGuestBatch(fn)
    BfBot.Persist._mpGuestBatchDepth = BfBot.Persist._mpGuestBatchDepth + 1
    local ok, r1, r2, r3, r4 = pcall(fn)
    BfBot.Persist._mpGuestBatchDepth = math.max(0, BfBot.Persist._mpGuestBatchDepth - 1)
    if BfBot.Persist._mpGuestBatchDepth == 0 and BfBot.Persist._mpGuestBatchDirty then
        local hint = BfBot.Persist._mpGuestBatchHint
        BfBot.Persist._mpGuestBatchDirty = false
        BfBot.Persist._mpGuestBatchHint = nil
        BfBot.Persist.SaveMpGuestParty(hint)
    end
    if not ok then error(r1, 0) end
    return r1, r2, r3, r4
end

-- ---- Config access ----

--- Get the config for a character sprite. Creates default if none exists.
function BfBot.Persist.GetConfig(sprite)
    if not sprite then return nil end
    if not BfBot.Persist._inMpGuestSync then
        BfBot.Persist.SyncMpGuestRestore()
    end
    local ok, config = pcall(function()
        return EEex_GetUDAux(sprite)[BfBot.Persist._KEY]
    end)
    -- A failed read is NOT "this character has no config": returning nil here
    -- keeps _CreateDefaultConfig below out of reach, so a transient UDAux
    -- glitch can never write fresh defaults over the player's presets (#42).
    -- It has to be said out loud, though -- the one path at this layer that
    -- used to fail in silence, which is also how a load-order window would
    -- announce itself if one exists.
    if not ok then
        BfBot._Warn("[Persist] GetConfig: UDAux read failed for "
            .. tostring(BfBot._GetName and BfBot._GetName(sprite) or sprite)
            .. ": " .. tostring(config))
        return nil
    end
    if not config then
        config = BfBot.Persist._CreateDefaultConfig(sprite)
    end
    -- Lazy migration: fix wrong default targets from v1/v2 AoE misclassification
    if config and type(config.v) == "number" and config.v < 3 then
        BfBot.Persist._MigrateV1Targets(sprite, config)
        config.v = 3
    end
    -- Lazy schema migration: _Import migrates at save load, but a config can
    -- still be at an older version mid-session (e.g. the module was reloaded
    -- after a schema bump). _MigrateConfig mutates in place, so the table
    -- held by UDAux stays migrated after the first access.
    if config and type(config.v) == "number"
        and config.v < BfBot.Persist._SCHEMA_VERSION then
        config = BfBot.Persist._MigrateConfig(config, config.v)
    end
    -- Summons shape guarantee (introduced in v8): a config can carry the
    -- current version yet miss the summons table (stamped by an intermediate
    -- module state, or a table
    -- lost across a round-trip under an older module). The migration gate
    -- can't catch that — v is already current — so repair at the read path;
    -- _ValidateConfig does the same at import/SetConfig time.
    if config and type(config.summons) ~= "table" then
        config.summons = {}
    end
    return config
end

--- Store a config on a character sprite. Validates before storing.
function BfBot.Persist.SetConfig(sprite, config)
    if not sprite or not config then return end
    BfBot.Persist.SyncMpGuestRestore()
    config = BfBot.Persist._ValidateConfig(config)
    pcall(function()
        EEex_GetUDAux(sprite)[BfBot.Persist._KEY] = config
    end)
    BfBot.Persist.NotifyMpGuestEdited(sprite)
end

--- Get a specific preset for a character.
function BfBot.Persist.GetPreset(sprite, presetIndex)
    local config = BfBot.Persist.GetConfig(sprite)
    if not config or not config.presets then return nil end
    return config.presets[presetIndex]
end

--- Get the active preset and its index.
function BfBot.Persist.GetActivePreset(sprite)
    local config = BfBot.Persist.GetConfig(sprite)
    if not config then return nil, 1 end
    local idx = config.ap or 1
    return config.presets[idx], idx
end

--- Set the active preset index (clamped 1-5).
function BfBot.Persist.SetActivePreset(sprite, presetIndex)
    local config = BfBot.Persist.GetConfig(sprite)
    if not config then return end
    config.ap = math.max(1, math.min(BfBot.MAX_PRESETS, presetIndex))
    BfBot.Persist.NotifyMpGuestEdited(sprite)
end

-- ---- Spell config accessors ----

--- Set whether a spell/item is enabled in a preset.
-- @param kind  optional "spl"/"itm" — only used when the entry must be
--              lazily created (default "spl"); pass it when scan/row data
--              is available so item entries aren't mis-kinded.
function BfBot.Persist.SetSpellEnabled(sprite, presetIndex, resref, enabled, kind)
    local preset = BfBot.Persist.GetPreset(sprite, presetIndex)
    if not preset then return end
    if not preset.spells[resref] then
        preset.spells[resref] = BfBot.Persist._MakeDefaultEntry(nil, nil, kind)
    end
    preset.spells[resref].on = (enabled == 1) and 1 or 0
    BfBot.Persist.NotifyMpGuestEdited(sprite)
end

--- Get the bounded repeat count for a spell (default 1). Repairs malformed
--- live values on read so current-version mid-session mutations stay safe.
function BfBot.Persist.GetSpellRepeat(sprite, presetIndex, resref)
    local preset = BfBot.Persist.GetPreset(sprite, presetIndex)
    if not preset or not preset.spells or not preset.spells[resref] then return 1 end
    local entry = preset.spells[resref]
    entry.rep = BfBot.Persist._NormalizeSpellRepeat(entry.rep)
    return entry.rep
end

--- Set the bounded repeat count for a spell. Creates a default entry when
--- needed; invalid values reset to 1 rather than being coerced or clamped.
-- @param kind  optional "spl"/"itm" — only used on lazy entry creation
function BfBot.Persist.SetSpellRepeat(sprite, presetIndex, resref, value, kind)
    local preset = BfBot.Persist.GetPreset(sprite, presetIndex)
    if not preset then return end
    if not preset.spells[resref] then
        preset.spells[resref] = BfBot.Persist._MakeDefaultEntry(nil, nil, kind)
    end
    preset.spells[resref].rep = BfBot.Persist._NormalizeSpellRepeat(value)
    BfBot.Persist.NotifyMpGuestEdited(sprite)
end

--- Set the target for a spell in a preset.
function BfBot.Persist.SetSpellTarget(sprite, presetIndex, resref, target)
    local preset = BfBot.Persist.GetPreset(sprite, presetIndex)
    if not preset or not preset.spells[resref] then return end
    preset.spells[resref].tgt = target
    BfBot.Persist.NotifyMpGuestEdited(sprite)
end

--- Set the tgtUnlock override for a spell in a preset.
-- When set to 1, the target picker is enabled even for self-only/AoE spells.
function BfBot.Persist.SetTgtUnlock(sprite, presetIndex, resref, value)
    local preset = BfBot.Persist.GetPreset(sprite, presetIndex)
    if not preset or not preset.spells[resref] then return end
    preset.spells[resref].tgtUnlock = (value == 1) and 1 or 0
    BfBot.Persist.NotifyMpGuestEdited(sprite)
end

--- Get the tgtUnlock override for a spell in a preset.
-- @return number: 1 if unlocked, 0 or nil if locked (default)
function BfBot.Persist.GetTgtUnlock(sprite, presetIndex, resref)
    local preset = BfBot.Persist.GetPreset(sprite, presetIndex)
    if not preset or not preset.spells or not preset.spells[resref] then return 0 end
    return preset.spells[resref].tgtUnlock or 0
end

--- Get the selected variant resref for a spell in a preset.
--- @return string|nil: variant resref, or nil if not set
function BfBot.Persist.GetSpellVariant(sprite, presetIndex, resref)
    local preset = BfBot.Persist.GetPreset(sprite, presetIndex)
    if not preset or not preset.spells or not preset.spells[resref] then return nil end
    return preset.spells[resref].var
end

--- Set the selected variant resref for a spell in a preset.
-- @param kind  optional "spl"/"itm" — only used on lazy entry creation
--              (default "spl"); see SetSpellEnabled.
function BfBot.Persist.SetSpellVariant(sprite, presetIndex, resref, variantResref, kind)
    local preset = BfBot.Persist.GetPreset(sprite, presetIndex)
    if not preset then return end
    if not preset.spells[resref] then
        preset.spells[resref] = BfBot.Persist._MakeDefaultEntry(nil, nil, kind)
    end
    preset.spells[resref].var = variantResref  -- string or nil to clear
    BfBot.Persist.NotifyMpGuestEdited(sprite)
end

--- Set the priority for a spell in a preset.
function BfBot.Persist.SetSpellPriority(sprite, presetIndex, resref, priority)
    local preset = BfBot.Persist.GetPreset(sprite, presetIndex)
    if not preset or not preset.spells[resref] then return end
    preset.spells[resref].pri = priority
    BfBot.Persist.NotifyMpGuestEdited(sprite)
end

--- Get the lock state for a spell in a preset (0 = unlocked, 1 = locked).
function BfBot.Persist.GetSpellLock(sprite, presetIndex, resref)
    local preset = BfBot.Persist.GetPreset(sprite, presetIndex)
    if not preset or not preset.spells or not preset.spells[resref] then return 0 end
    return preset.spells[resref].lock or 0
end

--- Set the lock state for a spell in a preset. Creates the entry if missing.
-- @param kind  optional "spl"/"itm" — only used on lazy entry creation
--              (default "spl"); see SetSpellEnabled.
function BfBot.Persist.SetSpellLock(sprite, presetIndex, resref, locked, kind)
    local preset = BfBot.Persist.GetPreset(sprite, presetIndex)
    if not preset then return end
    if not preset.spells[resref] then
        preset.spells[resref] = BfBot.Persist._MakeDefaultEntry(nil, nil, kind)
    end
    preset.spells[resref].lock = (locked == 1) and 1 or 0
    BfBot.Persist.NotifyMpGuestEdited(sprite)
end

--- Get the config entry for a spell in a preset.
function BfBot.Persist.GetSpellConfig(sprite, presetIndex, resref)
    local preset = BfBot.Persist.GetPreset(sprite, presetIndex)
    if not preset or not preset.spells then return nil end
    return preset.spells[resref]
end

-- ---- Summon config accessors (schema v9, issue #19) ----
-- Summon/clone presets are keyed by summon IDENTITY (BfBot.Scan._SummonIdentity)
-- and live ONLY on the protagonist's config:
--     config.summons[identity] = { presets = { [n] = { qc, spells } } }
-- Every character's config carries a summons table (uniform v8 migration),
-- but all reads and writes go through the protagonist so the data has one
-- authoritative home that survives party reordering.

--- Find the protagonist sprite: the party member whose JOIN-ORDER character
--- index is 0 (EEex_Sprite_GetCharacterIndex) — NOT portrait slot 0, which
--- changes when portraits are reordered.
-- @return sprite or nil (+ warn) if no character-index-0 member exists
function BfBot.Persist._GetProtagonist()
    local firstErr = nil
    for slot = 0, 5 do
        local sprite = EEex_Sprite_GetInPortrait(slot)
        if sprite then
            local ok, idx = pcall(EEex_Sprite_GetCharacterIndex, sprite)
            if ok and idx == 0 then
                return sprite
            elseif not ok and not firstErr then
                firstErr = tostring(idx)  -- surface API failure, don't mask it
            end
        end
    end
    BfBot._Warn("[Persist] _GetProtagonist: no party sprite with character index 0"
        .. (firstErr and (" (GetCharacterIndex error: " .. firstErr .. ")") or ""))
    return nil
end

--- Config of the protagonist (nil-safe). All summon config lives here.
function BfBot.Persist._GetProtagonistConfig()
    local prot = BfBot.Persist._GetProtagonist()
    if not prot then return nil end
    return BfBot.Persist.GetConfig(prot)
end

--- PURE (no engine calls): seed a clone's spell table from its owner's
--- preset, filtered to the spells the clone can actually cast. Deep-copies
--- on/tgt/pri/rep/var/tgtUnlock — tgt may be an ordered TABLE of names, which must be
--- copied, never aliased, so edits to the summon config can never mutate the
--- owner's preset (or vice versa). Output holds numbers/strings/tables only
--- (marshal constraint: no booleans, no userdata).
--- Nil-safe: invalid ownerPreset or cloneCastable returns {}.
-- @param ownerPreset    owner preset table { spells = { [resref] = entry } }
-- @param cloneCastable  scan result for the clone { [resref] = {count=..} }
-- @return table: fresh spells table (never aliases input tables)
--- @param afterPriority optional: only entries the owner casts LATER than
---        this arrive enabled. A Project Image passes the priority of the
---        spell that creates it, because what it freezes is what it should
---        take over, and an entry the owner casts first would be redone out
---        of the same shared slots (#116). Absent copies `on` verbatim,
---        which is what a Simulacrum wants.
function BfBot.Persist._SeedCloneSpells(ownerPreset, cloneCastable,
                                        afterPriority)
    local seeded = {}
    if type(ownerPreset) ~= "table" or type(ownerPreset.spells) ~= "table"
        or type(cloneCastable) ~= "table" then
        return seeded
    end
    for resref, entry in pairs(ownerPreset.spells) do
        local scanData = cloneCastable[resref]
        if type(entry) == "table" and entry.kind ~= "itm"
            and type(scanData) == "table" and scanData.kind ~= "itm"
            and (tonumber(scanData.count) or 0) > 0 then
            local on = (type(entry.on) == "number") and entry.on or 0
            if afterPriority ~= nil then
                local pri = (type(entry.pri) == "number") and entry.pri or 999
                if pri <= afterPriority then on = 0 end
            end
            local copy = {
                on  = on,
                pri = (type(entry.pri) == "number") and entry.pri or 999,
                rep = BfBot.Persist._NormalizeSpellRepeat(entry.rep),
            }
            if type(entry.var) == "string" then copy.var = entry.var end
            -- The seeded tgt is copied verbatim, so the owner's unlock has to
            -- come along: otherwise a clone row would show a name target the
            -- picker reports as locked (#82).
            if entry.tgtUnlock == 1 then copy.tgtUnlock = 1 end
            if type(entry.tgt) == "table" then
                local t = {}
                for _, v in ipairs(entry.tgt) do
                    if type(v) == "string" then table.insert(t, v) end
                end
                if #t > 0 then copy.tgt = t else copy.tgt = "p" end
            elseif type(entry.tgt) == "string" then
                copy.tgt = entry.tgt
            else
                copy.tgt = "p"
            end
            seeded[resref] = copy
        end
    end
    return seeded
end

--- Shared argument validation for the summon-preset accessors
--- (GetSummonPreset / PeekSummonPreset). Same contract for both:
--- invalid args → warn + nil.
--- Integer preset index required: the Get accessor CREATES at the key, and a
--- fractional key would persist entries the export serializer silently drops
--- (its integer-key walk requires k == floor(k)).
-- @param fn        accessor name for the warn prefix
-- @param identity  summon identity key (non-empty string)
-- @param presetIdx preset index 1..BfBot.MAX_PRESETS (integer)
-- @return 1 when valid, nil (+ warn) otherwise
function BfBot.Persist._CheckSummonArgs(fn, identity, presetIdx)
    if type(identity) ~= "string" or identity == "" then
        BfBot._Warn("[Persist] " .. fn .. ": invalid identity ("
            .. tostring(identity) .. ")")
        return nil
    end
    if type(presetIdx) ~= "number" or presetIdx < 1
        or presetIdx > BfBot.MAX_PRESETS
        or presetIdx ~= math.floor(presetIdx) then
        BfBot._Warn("[Persist] " .. fn .. ": invalid preset index ("
            .. tostring(presetIdx) .. ")")
        return nil
    end
    return 1
end

--- READ-ONLY summon-preset lookup: the stored preset table, or nil when the
--- identity/preset does not exist. NEVER creates, never seeds, never mutates
--- config. Contract: queue building is a read path — only UI/seed flows may
--- create presets (via GetSummonPreset). Without this, every detected summon
--- would pollute the protagonist config (and thus the save) with empty
--- identities. Malformed stored shapes read as nil here (no repair — the
--- write accessor and _ValidateSummons own repairs).
-- @param identity   summon identity key (non-empty string)
-- @param presetIdx  preset index 1..BfBot.MAX_PRESETS
-- @return preset table { qc, spells } or nil
function BfBot.Persist.PeekSummonPreset(identity, presetIdx)
    if not BfBot.Persist._CheckSummonArgs("PeekSummonPreset", identity, presetIdx) then
        return nil
    end
    BfBot.Persist.SyncMpGuestRestore()
    local config = BfBot.Persist._GetProtagonistConfig()
    if not config then
        BfBot._Warn("[Persist] PeekSummonPreset: no protagonist config")
        return nil
    end
    if type(config.summons) ~= "table" then return nil end
    local entry = config.summons[identity]
    if type(entry) ~= "table" or type(entry.presets) ~= "table" then return nil end
    local preset = entry.presets[presetIdx]
    if type(preset) ~= "table" then return nil end
    return preset
end

--- Get (lazily creating) a summon preset on the protagonist's config.
--- Seeding happens on CREATE only; later reads return the stored table
--- untouched (shape-repaired, never re-seeded). Everything stored is
--- numbers/strings/tables only (marshal constraint).
-- @param identity   summon identity key (non-empty string)
-- @param presetIdx  preset index 1..BfBot.MAX_PRESETS
-- @param seedCtx    optional { ownerSprite=..., cloneSprite=... }: on create,
--                   seed from the owner's same-index preset filtered to the
--                   clone's castable set. Owner preset missing → seeds empty.
-- @return preset table { qc, spells }, or nil (+ warn) on invalid args /
--         no protagonist
function BfBot.Persist.GetSummonPreset(identity, presetIdx, seedCtx)
    if not BfBot.Persist._CheckSummonArgs("GetSummonPreset", identity, presetIdx) then
        return nil
    end
    BfBot.Persist.SyncMpGuestRestore()
    local config = BfBot.Persist._GetProtagonistConfig()
    if not config then
        BfBot._Warn("[Persist] GetSummonPreset: no protagonist config")
        return nil
    end
    -- Shape repair on read — _ValidateSummons scrubs the subtree at
    -- import/SetConfig time; this path covers mid-session mutations. Repairs
    -- of EXISTING (non-nil) data warn: external corruption must be
    -- diagnosable, never silently discarded.
    if type(config.summons) ~= "table" then config.summons = {} end
    local entry = config.summons[identity]
    if type(entry) ~= "table" or type(entry.presets) ~= "table" then
        if entry ~= nil then
            BfBot._Warn("[Persist] GetSummonPreset: malformed entry for '"
                .. identity .. "' (" .. type(entry) .. ") replaced")
        end
        entry = { presets = {} }
        config.summons[identity] = entry
    end
    local preset = entry.presets[presetIdx]
    local created = false
    if type(preset) ~= "table" then
        created = true
        if preset ~= nil then
            BfBot._Warn("[Persist] GetSummonPreset: corrupt preset " .. presetIdx
                .. " for '" .. identity .. "' (" .. type(preset) .. ") recreated")
        end
        -- CREATE path — the only place seeding ever happens
        preset = { qc = 0, spells = {} }
        if seedCtx ~= nil then
            -- `cloneRows` is the predicted book of a clone that does not
            -- exist yet (#107). It seeds exactly as a live scan does, which is
            -- the point: the preset the player fills in before conjuring is
            -- the one the real spawn then reads.
            if type(seedCtx) == "table" and seedCtx.ownerSprite
                and (seedCtx.cloneSprite or seedCtx.cloneRows) then
                local ownerPreset = BfBot.Persist.GetPreset(
                    seedCtx.ownerSprite, presetIdx)
                local castable = seedCtx.cloneRows
                if not castable then
                    local scanOk, scanned = pcall(
                        BfBot.Scan.GetCastableSpells, seedCtx.cloneSprite)
                    if not scanOk then
                        BfBot._Warn("[Persist] GetSummonPreset: clone scan"
                            .. " failed, seeding empty ("
                            .. tostring(scanned) .. ")")
                        scanned = nil
                    end
                    castable = scanned
                end
                preset.spells = BfBot.Persist._SeedCloneSpells(
                    ownerPreset, castable, seedCtx.afterPriority)
            else
                BfBot._Warn("[Persist] GetSummonPreset: malformed seedCtx"
                    .. " ignored (need ownerSprite + cloneSprite or cloneRows)")
            end
        end
        entry.presets[presetIdx] = preset
    else
        -- READ path — repair shape (warn: see above), never re-seed
        if type(preset.spells) ~= "table" then
            if preset.spells ~= nil then
                BfBot._Warn("[Persist] GetSummonPreset: spells for '" .. identity
                    .. "' preset " .. presetIdx .. " was " .. type(preset.spells)
                    .. " — reset to empty")
            end
            preset.spells = {}
        end
        for _, spellEntry in pairs(preset.spells) do
            if type(spellEntry) == "table" then
                spellEntry.rep = BfBot.Persist._NormalizeSpellRepeat(
                    spellEntry.rep)
            end
        end
        -- qc: same 0..2 contract as _ValidateSummons — out-of-range values
        -- from hand-imported files must never reach consumers
        if type(preset.qc) ~= "number" or preset.qc < 0 or preset.qc > 2 then
            if preset.qc ~= nil then
                BfBot._Warn("[Persist] GetSummonPreset: qc for '" .. identity
                    .. "' preset " .. presetIdx .. " was "
                    .. tostring(preset.qc) .. " — reset to 0")
            end
            preset.qc = 0
        end
    end
    if created and BfBot.Mp and BfBot.Mp.IsMpGuest and BfBot.Mp.IsMpGuest() then
        BfBot.Persist.NotifyMpGuestSummonEdited(identity)
    end
    return preset
end

-- ---- Options ----

--- Get a per-character option value.
function BfBot.Persist.GetOpt(sprite, key)
    local config = BfBot.Persist.GetConfig(sprite)
    if not config or not config.opts then return 0 end
    return config.opts[key] or 0
end

--- Set a per-character option value.
function BfBot.Persist.SetOpt(sprite, key, value)
    local config = BfBot.Persist.GetConfig(sprite)
    if not config or not config.opts then return end
    if type(value) == "boolean" then value = value and 1 or 0 end
    config.opts[key] = value
    BfBot.Persist.NotifyMpGuestEdited(sprite)
end

-- ---- Quick Cast (per-preset) ----

function BfBot.Persist.GetQuickCast(sprite, presetIndex)
    local preset = BfBot.Persist.GetPreset(sprite, presetIndex)
    if not preset then return 0 end
    return preset.qc or 0
end

function BfBot.Persist.SetQuickCast(sprite, presetIndex, value)
    local preset = BfBot.Persist.GetPreset(sprite, presetIndex)
    if not preset then return end
    preset.qc = math.max(0, math.min(2, value or 0))
    BfBot.Persist.NotifyMpGuestEdited(sprite)
end

function BfBot.Persist.SetQuickCastAll(presetIndex, value)
    BfBot.Persist._WithMpGuestBatch(function()
        for slot = 0, 5 do
            local sprite = EEex_Sprite_GetInPortrait(slot)
            if sprite then
                BfBot.Persist.SetQuickCast(sprite, presetIndex, value)
            end
        end
        BfBot.Persist.NotifyMpGuestEdited()
    end)
end

-- ---- Override accessors ----

--- Get all classification overrides for a character.
function BfBot.Persist.GetOverrides(sprite)
    local config = BfBot.Persist.GetConfig(sprite)
    if not config then return {} end
    return config.ovr or {}
end

--- Set a classification override (1=include, -1=exclude, nil=clear).
function BfBot.Persist.SetOverride(sprite, resref, value)
    local config = BfBot.Persist.GetConfig(sprite)
    if not config then return end
    if not config.ovr then config.ovr = {} end
    config.ovr[resref] = value
    -- Sync to classifier in-memory table
    if value == 1 then
        BfBot.Class.SetOverride(resref, true)
    elseif value == -1 then
        BfBot.Class.SetOverride(resref, false)
    else
        BfBot.Class.SetOverride(resref, nil)
    end
    BfBot.Persist.NotifyMpGuestEdited(sprite)
end

-- ---- Config export/import ----

BfBot.Persist._PRESETS_DIR = "override/bfbot_presets"

-- Lua keywords can never be emitted as bare table keys (`end = {...}` is a
-- syntax error on re-import). Reachable via summon identities: a summon with
-- script name "END" derives identity "end". Includes goto (LuaJIT 5.1+ext).
BfBot.Persist._LUA_KEYWORDS = {
    ["and"] = 1, ["break"] = 1, ["do"] = 1, ["else"] = 1, ["elseif"] = 1,
    ["end"] = 1, ["false"] = 1, ["for"] = 1, ["function"] = 1, ["goto"] = 1,
    ["if"] = 1, ["in"] = 1, ["local"] = 1, ["nil"] = 1, ["not"] = 1,
    ["or"] = 1, ["repeat"] = 1, ["return"] = 1, ["then"] = 1, ["true"] = 1,
    ["until"] = 1, ["while"] = 1,
}

--- Recursively serialize a Lua value to a string representation.
-- Supports number, string, table, nil. Sorts keys: integers first (ascending),
-- then strings (alphabetical). Short arrays (<=10 items, all simple) inline.
-- @param val     any value to serialize
-- @param indent  string: current indentation level (default "")
-- @return string: Lua source code representing the value
function BfBot.Persist._Serialize(val, indent)
    indent = (indent and type(indent) == "string") and indent or ""
    local vt = type(val)

    if vt == "number" then
        -- Use integer format for whole numbers, float otherwise
        if val == math.floor(val) and val >= -2147483648 and val <= 2147483647 then
            return string.format("%d", val)
        else
            return string.format("%.17g", val)
        end
    elseif vt == "string" then
        return string.format("%q", val)
    elseif vt == "nil" then
        return "nil"
    elseif vt == "boolean" then
        -- Shouldn't appear in config, but handle gracefully (convert to 1/0)
        return val and "1" or "0"
    elseif vt ~= "table" then
        return "nil" -- unsupported type
    end

    -- Table serialization
    -- Separate integer keys from string keys
    local intKeys = {}
    local strKeys = {}
    for k, _ in pairs(val) do
        if type(k) == "number" and k == math.floor(k) and k >= 1 then
            table.insert(intKeys, k)
        elseif type(k) == "string" then
            table.insert(strKeys, k)
        end
    end
    table.sort(intKeys)
    table.sort(strKeys)

    -- Check if this is a short simple array (for inline formatting)
    local isSimpleArray = #strKeys == 0 and #intKeys <= 10
    if isSimpleArray then
        -- Verify contiguous keys starting at 1 and all values are simple
        for i, k in ipairs(intKeys) do
            if k ~= i then isSimpleArray = false; break end
            local et = type(val[k])
            if et ~= "number" and et ~= "string" then
                isSimpleArray = false; break
            end
        end
    end

    if isSimpleArray and #intKeys > 0 then
        -- Inline format: {1, 2, "foo"}
        local parts = {}
        for _, k in ipairs(intKeys) do
            table.insert(parts, BfBot.Persist._Serialize(val[k]))
        end
        return "{" .. table.concat(parts, ", ") .. "}"
    end

    -- Multi-line format
    local nextIndent = indent .. "    "
    local lines = {}
    table.insert(lines, "{")

    -- Integer keys first
    for _, k in ipairs(intKeys) do
        local serialized = BfBot.Persist._Serialize(val[k], nextIndent)
        table.insert(lines, nextIndent .. "[" .. k .. "] = " .. serialized .. ",")
    end

    -- String keys
    for _, k in ipairs(strKeys) do
        local serialized = BfBot.Persist._Serialize(val[k], nextIndent)
        -- Use simple key format for valid identifiers (keywords excluded —
        -- a bare `end = ...` would make the export unparseable), bracketed otherwise
        if k:match("^[%a_][%w_]*$") and not BfBot.Persist._LUA_KEYWORDS[k] then
            table.insert(lines, nextIndent .. k .. " = " .. serialized .. ",")
        else
            table.insert(lines, nextIndent .. "[" .. string.format("%q", k) .. "] = " .. serialized .. ",")
        end
    end

    table.insert(lines, indent .. "}")
    return table.concat(lines, "\n")
end

--- Ensure the presets directory exists.
function BfBot.Persist._EnsurePresetsDir()
    if not os then return end
    os.execute('mkdir "' .. BfBot.Persist._PRESETS_DIR .. '" 2>nul')
end

--- File name, without ".lua", that ExportConfig writes for a character.
-- @param sprite  character sprite
-- @return safeName, rawName (the unsanitized character name)
function BfBot.Persist._ExportFileName(sprite)
    -- Get character name and sanitize for filename
    local rawName = BfBot._GetName(sprite)
    if type(rawName) ~= "string" then rawName = tostring(rawName or "?") end
    local safeName = rawName:gsub("[^%w_]", "")
    if safeName == "" then
        local indexOk, characterIndex = false, nil
        if type(EEex_Sprite_GetCharacterIndex) == "function" then
            indexOk, characterIndex = pcall(
                EEex_Sprite_GetCharacterIndex, sprite)
        end
        if indexOk and type(characterIndex) == "number"
            and characterIndex == math.floor(characterIndex)
            and characterIndex >= 0 and characterIndex <= 5 then
            safeName = "BuffBot-Player" .. tostring(characterIndex + 1)
        else
            -- Export is normally party-only, so the join-order branch above is
            -- authoritative. Keep a deterministic ASCII fallback for unusual
            -- direct callers where the character-index API is unavailable.
            local bytes = {}
            for i = 1, #rawName do
                bytes[#bytes + 1] = string.format("%02X", rawName:byte(i))
            end
            safeName = "BuffBot-Name-" .. table.concat(bytes)
        end
    end

    -- Prevent path traversal (extra safety — gsub already strips . and /)
    safeName = safeName:gsub("%.%.", ""):gsub("[/\\]", "")
    return safeName, rawName
end

--- Export a character's full config to a Lua file in the presets directory.
-- @param sprite  character sprite
-- @return true, safeName on success; false, reasonCode, detail on failure
function BfBot.Persist.ExportConfig(sprite)
    if BfBot._noIO then
        return false, "reason.export.luajit_required", {}
    end
    if not sprite then return false, "reason.export.no_sprite", {} end

    local config = BfBot.Persist.GetConfig(sprite)
    if not config then return false, "reason.export.no_config", {} end

    local safeName, rawName = BfBot.Persist._ExportFileName(sprite)

    BfBot.Persist._EnsurePresetsDir()

    local filepath = BfBot.Persist._PRESETS_DIR .. "/" .. safeName .. ".lua"
    local f, err = io.open(filepath, "w")
    if not f then
        return false, "reason.export.cannot_open_file",
            { error = tostring(err) }
    end

    -- Write header comment
    f:write("-- BuffBot config export: " .. rawName .. "\n")
    f:write("-- Exported: " .. (os.date and os.date("%Y-%m-%d %H:%M:%S") or "?") .. "\n")
    f:write("-- Schema version: " .. tostring(config.v) .. "\n\n")

    -- Serialize config
    local serialized = BfBot.Persist._Serialize(config)
    f:write("BfBot._import = " .. serialized .. "\n")

    f:close()
    return true, safeName
end

--- List available export files in the presets directory.
-- @return array of {name=displayName, filename=fullFilename}
function BfBot.Persist.ListExports()
    if BfBot._noIO then return {} end
    local results = {}
    local pipe = io.popen('dir /b "override\\bfbot_presets\\*.lua" 2>nul')
    if not pipe then return results end

    for line in pipe:lines() do
        if line and line ~= "" then
            -- Strip .lua extension for display name
            local display = line:gsub("%.lua$", "")
            table.insert(results, { name = display, filename = line })
        end
    end
    pipe:close()
    return results
end

--- Import a config from a file and apply it to a character.
-- Filters out spells the character cannot cast. Syncs overrides to classifier.
-- @param sprite    character sprite
-- @param filename  filename (just the name, e.g. "Jaheira.lua")
-- @return true, presetCount, skippedCount on success;
--         false, reasonCode, detail on failure
function BfBot.Persist.ImportConfig(sprite, filename)
    if BfBot._noIO then
        return false, "reason.import.luajit_required", {}
    end
    if not sprite then return false, "reason.import.no_sprite", {} end
    if not filename then return false, "reason.import.no_filename", {} end

    -- Sanitize filename to prevent path traversal
    if filename:find("%.%.") or filename:find("[/\\]") then
        return false, "reason.import.invalid_filename", {}
    end

    local filepath = BfBot.Persist._PRESETS_DIR .. "/" .. filename
    local f, err = io.open(filepath, "r")
    if not f then
        return false, "reason.import.cannot_open_file",
            { error = tostring(err) }
    end

    local content = f:read("*a")
    f:close()

    if not content or content == "" then
        return false, "reason.import.empty_file", {}
    end

    -- Execute the file content to populate BfBot._import
    BfBot._import = nil
    local chunk, loadErr = loadstring(content)
    if not chunk then
        BfBot._import = nil
        return false, "reason.import.parse_error",
            { error = tostring(loadErr) }
    end

    local execOk, execErr = pcall(chunk)
    if not execOk then
        BfBot._import = nil
        return false, "reason.import.exec_error",
            { error = tostring(execErr) }
    end

    local imported = BfBot._import
    BfBot._import = nil  -- cleanup global immediately

    if type(imported) ~= "table" then
        return false, "reason.import.invalid_data", {}
    end

    -- Validate and migrate
    imported = BfBot.Persist._ValidateConfig(imported)
    if imported.v < BfBot.Persist._SCHEMA_VERSION then
        imported = BfBot.Persist._MigrateConfig(imported, imported.v)
    end

    -- Get character's castable spells to filter imported config
    local castable = nil
    local scanOk, spells = pcall(BfBot.Scan.GetCastableSpells, sprite)
    if scanOk and spells then
        castable = spells
    end

    -- Filter spells in each preset: remove spells this character can't cast
    local totalSkipped = 0
    local presetCount = 0
    for idx, preset in pairs(imported.presets) do
        if type(preset) == "table" and preset.spells then
            presetCount = presetCount + 1
            if castable then
                local toRemove = {}
                for resref, entry in pairs(preset.spells) do
                    if entry.kind == "itm" then
                        -- Keep item entries regardless of current inventory.
                        -- Inventory is fluid: player may pick up the item later.
                        -- The catalog-driven UI naturally hides item rows when the
                        -- resref isn't in inventory now.
                    elseif not castable[resref] then
                        table.insert(toRemove, resref)
                    end
                end
                for _, resref in ipairs(toRemove) do
                    preset.spells[resref] = nil
                    totalSkipped = totalSkipped + 1
                end
            end
        end
    end

    -- Store the imported config
    BfBot.Persist.SyncMpGuestRestore()
    pcall(function()
        EEex_GetUDAux(sprite)[BfBot.Persist._KEY] = imported
    end)

    -- Sync overrides to classifier
    if imported.ovr then
        for resref, val in pairs(imported.ovr) do
            if val == 1 then
                BfBot.Class.SetOverride(resref, true)
            elseif val == -1 then
                BfBot.Class.SetOverride(resref, false)
            end
        end
    end

    -- Invalidate scan cache so UI picks up changes
    pcall(BfBot.Scan.Invalidate, sprite)
    BfBot.Persist.NotifyMpGuestEdited(sprite)

    return true, presetCount, totalSkipped
end

-- ---- Queue building ----

--- Resolve a stored character identity to a party slot (0-5).
-- Current display names remain the primary key. If none match, fall back to
-- the stable death variable so targets survive in-game renames.
-- @param name string: character name to find
-- @return number|nil: slot (0-5) or nil if not in party
function BfBot.Persist._ResolveNameToSlot(name)
    if type(name) ~= "string" or name == "" then return nil end
    -- Preserve the historical exact display-name behavior, including its
    -- precedence if another party member's display name matches a DV.
    for slot = 0, 5 do
        local sprite = EEex_Sprite_GetInPortrait(slot)
        if sprite and BfBot._GetName(sprite) == name then
            return slot
        end
    end
    -- Death variables are case-insensitive in script resolution. Empty and
    -- "None" are unusable identities (most notably on the protagonist).
    local loweredName = name:lower()
    for slot = 0, 5 do
        local sprite = EEex_Sprite_GetInPortrait(slot)
        if sprite then
            local deathVar = BfBot._GetDeathVar(sprite)
            if type(deathVar) == "string" then
                deathVar = deathVar:lower()
                if deathVar ~= "" and deathVar ~= "none"
                    and deathVar == loweredName then
                    return slot
                end
            end
        end
    end
    return nil
end

--- Resolve a config target (tgt field) into one or more exec queue entries.
-- Accepts both legacy slot strings ("1"-"6") and name strings ("Branwen").
-- @param tgt string|table: "s", "p", slot string, name string, or table of slot/name strings
-- @param caster number|table: party slot 0-5 (legacy party path — entries get
--        `caster = slot`, byte-identical to the historical output) OR a
--        pre-built caster-ref table (summon path, issue #19 — entries get
--        `casterRef = ref`, the Task-4 exec seam; `tgt = "s"` then means the
--        summon itself)
-- @param resref string: spell resref
-- @param pri number: priority value
-- @return table: array of {caster|casterRef, spell, target, pri} entries
function BfBot.Persist._ResolveConfigTarget(tgt, caster, resref, pri)
    local results = {}
    -- Entry factory: the only line that differs between the party and summon
    -- paths. The same ref TABLE is shared across a spell's entries — exec
    -- treats casterRef as read-only, so aliasing is safe.
    local function mkEntry(target, priVal)
        local e = { spell = resref, target = target, pri = priVal }
        if type(caster) == "table" then
            e.casterRef = caster
        else
            e.caster = caster
        end
        return e
    end
    if type(tgt) == "table" then
        -- Ordered target list: one queue entry per target.
        -- Fractional sub-priority preserves target order within the spell
        -- after BuildQueueFromPreset sorts by pri (Lua sort is unstable).
        local subPri = 0
        for _, entry in ipairs(tgt) do
            subPri = subPri + 1
            local num = tonumber(entry)
            if num and num >= 1 and num <= 6 then
                -- Legacy slot string
                table.insert(results, mkEntry(num, pri + subPri / 1000))
            else
                -- Name-based: resolve to slot
                local resolved = BfBot.Persist._ResolveNameToSlot(entry)
                if resolved then
                    -- slot 0-5 → Player 1-6
                    table.insert(results, mkEntry(resolved + 1, pri + subPri / 1000))
                end
                -- Unresolved names are skipped. If every configured target is
                -- unresolved, the queue builder surfaces a build-time skip.
            end
        end
    else
        local target
        if tgt == "s" then
            target = "self"
        elseif tgt == "p" then
            target = "all"
        else
            local num = tonumber(tgt)
            if num and num >= 1 and num <= 6 then
                -- Legacy slot string
                target = num
            else
                -- Name-based: resolve to slot
                local resolved = BfBot.Persist._ResolveNameToSlot(tgt)
                if resolved then
                    target = resolved + 1
                end
            end
        end
        -- Never turn a stale single-character target into a party-wide cast.
        if target ~= nil then
            table.insert(results, mkEntry(target, pri))
        end
    end
    return results
end

-- ---- Summon queue building (issue #19) ----

--- Multiplayer gate for the summon sweep — Task 13 seam. Single-player →
--- always true. An ESTABLISHED multiplayer session → false: BuffBot's cast
--- chains are queued on the LOCAL action list only (see BfBotMp.lua), so
--- queuing onto a summon another machine may own would hang its chain. The
--- conservative ownership rule (clone follows its owner's control, ownerless
--- summons host-only) lands with Task 13 as
--- BfBot.Mp.IsSummonLocallyControlled; this predicate defers to it once it
--- exists.
-- @param summonEntry detection entry (unused until Task 13)
-- @return boolean
function BfBot.Persist._SummonPassesMpRule(summonEntry)
    if BfBot.Mp and BfBot.Mp.IsSummonLocallyControlled then
        return BfBot.Mp.IsSummonLocallyControlled(summonEntry) and true or false
    end
    -- Pre-Task-13 fallback: single-player detection via the engine's
    -- connection flag, mirroring BfBot.Mp.IsLocallyControlled's short-circuit.
    -- Reflection failure → treat as single-player (never silently stop SP
    -- buffing; the exec watchdog backstops any resulting MP hang).
    local ok, established = pcall(function()
        local chitin = rawget(_G, "EEex_EngineGlobal_CBaldurChitin")
            or (rawget(_G, "EngineGlobals") and EngineGlobals.g_pBaldurChitin)
        if not chitin then return false end
        local conn = chitin.cNetwork.m_bConnectionEstablished
        return conn ~= nil and conn ~= false and conn ~= 0
    end)
    if ok and established then return false end
    return true
end

--- Collect live Project-Image clone descriptors for the puppet-lock policy.
--- Fresh by construction: drops the summon sweep cache, then re-classifies
--- each candidate off a fresh oid+name resolve (detection entries reflect
--- allegiance/liveness at sweep time only). Only PI-type clones
--- (stat 139 == 2) produce descriptors — Simulacrum (3) locks nothing.
--- Owner linkage is read directly off the LIVE clone sprite: m_nCopyParent
--- is the owner's object id (probe-verified); the detection entry only
--- carries ownerName.
--- LIMITATION: detection rides on GetAlliedSummons, so a spell-less clone
--- would be missed — acceptable: Project Image exists only on casters, and
--- clones copy the full spellbook.
-- @return array of { cloneType = 2, ownerOid = number|nil, ownerName = string|nil }
function BfBot.Persist._CollectLiveCloneDescriptors()
    local out = {}
    if not (BfBot.Scan and BfBot.Scan.GetAlliedSummons
        and BfBot.Exec and BfBot.Exec._ResolveCaster) then
        return out
    end
    pcall(BfBot.Scan.InvalidateSummons)  -- build-time freshness (≤2s TTL cache)
    local okList, list = pcall(BfBot.Scan.GetAlliedSummons)
    if not okList or type(list) ~= "table" then return out end
    for _, e in ipairs(list) do
        local sprite = BfBot.Exec._ResolveCaster({
            kind = "summon", oid = e.oid, name = e.name })
        if sprite then
            local okC, fresh = pcall(BfBot.Scan.ClassifySummonSprite, sprite)
            if okC and type(fresh) == "table" and fresh.kind == "clone"
                and fresh.cloneType == 2 then
                local ownerOid = nil
                local okP, cp = pcall(function() return sprite.m_nCopyParent end)
                if okP and type(cp) == "number" and cp ~= -1 then
                    ownerOid = cp
                end
                out[#out + 1] = { cloneType = fresh.cloneType,
                    ownerOid = ownerOid, ownerName = fresh.ownerName }
            end
        end
    end
    return out
end

--- PURE decision core for the Project-Image owner-lock policy (issue #19).
--- Probe-verified engine fact: while a PI clone lives, actions queued on its
--- OWNER are engine-delayed and fire as "zombie casts" when the image
--- expires. Rules, in order:
---   Rule 1: a live PI clone (cloneType 2) owned by this caster → ALL
---           entries skipped (the clone casts instead). Owner matched by
---           object id when the descriptor carries one; name compare is the
---           fallback only when it doesn't.
---   Rule 2: the caster's own chain casts Project Image with entries AFTER
---           it → trailing entries dropped; entries before it and the PI
---           cast itself stay. Detection uses the scan entry's structural
---           `isProjectImage=1` flag (opcode 236, image type 2), so it is
---           independent of the active TLK and spell resref.
---   Rule 3: Simulacrum (cloneType 3) locks nothing — only cloneType 2
---           participates, no other handling.
--- No logging here (pure, synthetic-testable) — callers log the returned
--- skip records (see _LogBuildSkips).
-- @param caster     { oid = number|nil, name = string|nil } — the party caster
-- @param entries    ONE caster's priority-sorted entry list; each entry
--                   carries integer `isProjectImage` from the scan result
-- @param liveClones array of { cloneType, ownerOid|nil, ownerName|nil }
-- @return kept array using the original entry tables, except a retained
--              Project Image entry is a shallow copy with rep=1;
--         skips array of { msg = string }
function BfBot.Persist._ApplyPuppetLockPolicy(caster, entries, liveClones)
    local kept, skips = {}, {}
    if type(entries) ~= "table" then return kept, skips end
    if type(caster) ~= "table" then caster = {} end
    if type(liveClones) ~= "table" then liveClones = {} end

    -- Rule 1: is this caster the owner of a live PI clone?
    for _, c in ipairs(liveClones) do
        if type(c) == "table" and c.cloneType == 2 then
            local owned
            if c.ownerOid ~= nil then
                -- Object id is authoritative when available
                owned = (caster.oid ~= nil and c.ownerOid == caster.oid)
            else
                owned = (c.ownerName ~= nil and c.ownerName == caster.name)
            end
            if owned then
                if #entries > 0 then
                    skips[#skips + 1] = { msg = tostring(caster.name)
                        .. " puppet-locked by Project Image — cast again"
                        .. " after the image expires" }
                end
                return kept, skips  -- kept stays empty
            end
        end
    end

    -- Rule 2: drop trailing entries after a Project Image cast in the chain.
    -- A retained PI is always ONE attempt: once it resolves the owner locks,
    -- so expanding another attempt would only create a delayed zombie cast.
    -- Copy the entry before forcing rep=1 so queue building never mutates the
    -- caller's persisted/config-derived table.
    for i, e in ipairs(entries) do
        if e.isProjectImage == 1 then
            local retained = {}
            for k, v in pairs(e) do retained[k] = v end
            retained.rep = 1
            kept[#kept + 1] = retained
            if #entries > i then
                skips[#skips + 1] = { msg = tostring(caster.name) .. ": "
                    .. (#entries - i) .. " entries after Project Image skipped"
                    .. " — owner locked while image is active" }
            end
            break
        else
            kept[#kept + 1] = e
        end
    end
    return kept, skips
end

--- Log puppet-lock skip records from the queue builders. Uses the exec
--- SKIP-logging convention (BfBot.Exec._LogEntry). Builders run BEFORE
--- Exec.Start opens the run's log, so when no log handle is open this
--- briefly opens buffbot_exec.log in append mode (the _SweepOrphanCheat
--- pattern); when one IS open (test suite, mid-run), it writes there and
--- leaves the handle alone.
function BfBot.Persist._LogBuildSkips(skips)
    if type(skips) ~= "table" or #skips == 0 then return end
    if not (BfBot.Exec and BfBot.Exec._LogEntry) then return end
    local hadLog = BfBot._logHandle ~= nil
    if not hadLog then BfBot._OpenLogAppend(BfBot.Exec._logFile) end
    for _, s in ipairs(skips) do
        if type(s) == "table" and type(s.msg) == "string" then
            BfBot.Exec._LogEntry("SKIP", s.msg)
            -- Also queue for the panel: Exec.Start resets the in-memory log
            -- an instant after the builders write it, so the UI drains this
            -- and re-appends the lines into the fresh run's IN-MEMORY log
            -- only (Task 10) — the file line above is the single file write.
            table.insert(BfBot.Persist._pendingSkips, s.msg)
        end
    end
    if not hadLog then BfBot._CloseLog() end
end

-- Build-time SKIP messages awaiting panel surfacing (transient, never saved).
BfBot.Persist._pendingSkips = BfBot.Persist._pendingSkips or {}

--- Hand over (and clear) the build-time SKIP messages collected since the
--- last drain. UI cast handlers drain once BEFORE building (discard stale)
--- and once after a SUCCESSFUL Exec.Start (surface into the fresh run's
--- panel log); a refused Start drains and discards them (the lines were
--- file-logged at build time).
-- @return array of message strings (possibly empty)
function BfBot.Persist.DrainBuildSkips()
    local msgs = BfBot.Persist._pendingSkips
    BfBot.Persist._pendingSkips = {}
    return msgs
end

--- 5E Spellcasting: a prepared spell whose casts are missing only because
--- upstream is between stripping and regranting its wrappers stays in the
--- queue — the executor waits for the regrant instead of the builder
--- dropping the entry unseen. Everything else needs a live cast count.
local function _Queueable(scanData)
    if not scanData then return false end
    if scanData.count > 0 then return true end
    return BfBot.FiveE ~= nil and BfBot.FiveE.AwaitingRefresh ~= nil
        and BfBot.FiveE.AwaitingRefresh(scanData) == true
end

local function _NoTargetSkip(casterName, spellName)
    return {
        msg = tostring(casterName) .. ": " .. tostring(spellName)
            .. " skipped -- no configured targets are currently in the party",
    }
end

--- Build an execution queue for a single allied summon/clone (issue #19).
--- READ path by contract: uses PeekSummonPreset — an unconfigured summon
--- must never create config (queue building would otherwise pollute the
--- protagonist's save with an empty identity per detected summon).
--- Mirrors the per-character builder's spells walk exactly: honors on
--- (enabled), pri (priority order), tgt (via _ResolveConfigTarget with a
--- summon caster ref: "s" → the summon itself, names/tables → party slots
--- as today), var (variant), and rep (bounded repeat attempts).
--- Quick Cast: the summon preset carries its OWN qc (0..2); the cheat flag
--- is computed here per entry with the same duration-boundary rule
--- Exec._BuildQueue applies to qcMode, and attached as entry.cheat (1/0) so
--- the summon follows its own qc even inside a party run with a different
--- mode.
-- @param summonEntry detection-entry table {oid, name, identity}
--        (ClassifySummonSprite shape; a sprite field, if present, is
--        IGNORED — the builder always fresh-resolves from oid+name)
-- @param presetIdx  preset index 1..BfBot.MAX_PRESETS
-- @return queue array compatible with BfBot.Exec.Start(), or nil + code + detail
--- Reorder a pri-ordered list longest-duration-first, locked items pinned.
---
--- `items` is an array already in the player's own order; each entry needs
--- `dur` (seconds, -1 permanent, nil unknown) and `lock` (1 pinned). A
--- locked item keeps its index and the rest fill the gaps around it, which
--- is what the Lock column promises. Equal durations keep the order the
--- player gave them, so the result does not shuffle between calls.
---
--- Returns a new array; nothing here writes to a preset. That matters:
--- the automatic order is a view of the manual one, and switching the
--- toggle off has to give the manual order back untouched.
function BfBot.Persist.OrderByDuration(items)
    local count = #items
    if count < 2 then return items end

    local function key(item)
        local duration = item and item.dur
        if duration == nil then return -2 end     -- unknown sorts last
        if duration == -1 then return 1e9 end     -- permanent sorts first
        return duration
    end

    local pinned, loose = {}, {}
    for index, item in ipairs(items) do
        if item.lock == 1 then
            pinned[index] = item
        else
            loose[#loose + 1] = { item = item, was = index }
        end
    end
    table.sort(loose, function(a, b)
        local ka, kb = key(a.item), key(b.item)
        if ka ~= kb then return ka > kb end
        return a.was < b.was
    end)

    local ordered, next = {}, 1
    for index = 1, count do
        if pinned[index] then
            ordered[index] = pinned[index]
        else
            ordered[index] = loose[next].item
            next = next + 1
        end
    end
    return ordered
end

--- resref -> cast rank for one preset, honouring its order toggle.
---
--- With the toggle off -- the default, and the project's standing rule --
--- this is the player's own `pri` order. With it on, the same reordering
--- the Sort button applies once by hand is applied on every build, without
--- being written back. `durationOf(resref)` supplies the duration; a resref
--- it knows nothing about sorts last.
function BfBot.Persist.EffectiveOrder(preset, durationOf)
    local items = {}
    for resref, spellCfg in pairs((preset and preset.spells) or {}) do
        items[#items + 1] = {
            resref = resref,
            pri = tonumber(spellCfg.pri) or 999,
            lock = spellCfg.lock or 0,
            dur = durationOf and durationOf(resref) or nil,
        }
    end
    table.sort(items, function(a, b)
        if a.pri ~= b.pri then return a.pri < b.pri end
        return a.resref < b.resref      -- duplicate pri still orders the same
    end)

    if BfBot.Persist.IsAutoOrder(preset) then
        items = BfBot.Persist.OrderByDuration(items)
    end

    local rank = {}
    for index, item in ipairs(items) do rank[item.resref] = index end
    return rank
end

--- True when this preset casts longest-duration-first instead of in the
--- player's own order. Absent means off, which is every preset ever saved
--- before this existed.
function BfBot.Persist.IsAutoOrder(preset)
    return type(preset) == "table" and preset.ord == 1
end

--- PURE: which clone kinds a preset plans (#116).
--- 0 none, 1 Project Image, 2 Simulacrum, 3 both.
function BfBot.Persist.GetClones(preset)
    if type(preset) ~= "table" then return 0 end
    local value = preset.cln
    if value == 1 or value == 2 or value == 3 then return value end
    return 0
end

--- PURE: does `selection` include image type `image` (2 = Project Image,
--- 3 = Simulacrum)? The stored value is a two-bit set, so a preset that
--- plans both says so in one number.
function BfBot.Persist.ClonesInclude(selection, image)
    if image == 2 then return selection == 1 or selection == 3 end
    if image == 3 then return selection == 2 or selection == 3 end
    return false
end

--- The clone selection of one character's preset.
function BfBot.Persist.GetClonesFor(sprite, presetIndex)
    return BfBot.Persist.GetClones(
        BfBot.Persist.GetPreset(sprite, presetIndex))
end

--- Store it on one character's preset. Absent is Off, so the preset keeps
--- the shape it had and the field only appears where it is switched on.
function BfBot.Persist.SetClones(sprite, presetIndex, value)
    local preset = BfBot.Persist.GetPreset(sprite, presetIndex)
    if not preset then return end
    preset.cln = (value == 1 or value == 2 or value == 3) and value or nil
    BfBot.Persist.NotifyMpGuestEdited(sprite)
end

--- The setting belongs to the plan, not to a character, so it is written to
--- every party member the way the order toggle is.
function BfBot.Persist.SetClonesAll(presetIndex, value)
    BfBot.Persist._WithMpGuestBatch(function()
        for slot = 0, 5 do
            local sprite = EEex_Sprite_GetInPortrait(slot)
            if sprite then
                BfBot.Persist.SetClones(sprite, presetIndex, value)
            end
        end
        BfBot.Persist.NotifyMpGuestEdited()
    end)
end

--- The order toggle of one character's preset.
function BfBot.Persist.GetAutoOrder(sprite, presetIndex)
    return BfBot.Persist.IsAutoOrder(
        BfBot.Persist.GetPreset(sprite, presetIndex)) and 1 or 0
end

function BfBot.Persist.SetAutoOrder(sprite, presetIndex, value)
    local preset = BfBot.Persist.GetPreset(sprite, presetIndex)
    if not preset then return end
    -- Off is stored as absence, not as 0: a preset that never asked for this
    -- keeps the shape it had, and the field only ever appears where the
    -- player switched it on.
    preset.ord = (value == 1) and 1 or nil
    BfBot.Persist.NotifyMpGuestEdited(sprite)
end

--- Presets are parallel across the party, so the toggle follows the preset
--- index for everyone -- the same contract Quick Cast has.
function BfBot.Persist.SetAutoOrderAll(presetIndex, value)
    BfBot.Persist._WithMpGuestBatch(function()
        for slot = 0, 5 do
            local sprite = EEex_Sprite_GetInPortrait(slot)
            if sprite then
                BfBot.Persist.SetAutoOrder(sprite, presetIndex, value)
            end
        end
        BfBot.Persist.NotifyMpGuestEdited()
    end)
end

function BfBot.Persist.BuildQueueForSummon(summonEntry, presetIdx)
    if type(summonEntry) ~= "table" or type(summonEntry.oid) ~= "number"
        or type(summonEntry.name) ~= "string" then
        return nil, "reason.queue.invalid_summon", {}
    end

    local preset = BfBot.Persist.PeekSummonPreset(summonEntry.identity, presetIdx)
    if not preset or type(preset.spells) ~= "table"
        or next(preset.spells) == nil then
        return nil, "reason.queue.no_summon_preset",
            { index = presetIdx, identity = summonEntry.identity }
    end

    -- Build-time sprite: ALWAYS a fresh oid+name resolve — never the
    -- caller-supplied summonEntry.sprite, whose freshness this function
    -- cannot verify (issue-#38 class: pcall does NOT catch the access
    -- violation from dereferencing a freed CGameSprite, and stored
    -- detection entries WILL be handed in once the summon UI lands). The
    -- resolver also carries the anti-recycle name guard, so a recycled
    -- object id never builds a queue for the wrong sprite.
    if not (BfBot.Exec and BfBot.Exec._ResolveCaster) then
        return nil, "reason.queue.caster_resolver_unavailable", {}
    end
    local sprite = BfBot.Exec._ResolveCaster({ kind = "summon",
        oid = summonEntry.oid, name = summonEntry.name })
    if not sprite then
        BfBot._Warn("[Persist] BuildQueueForSummon: summon gone ("
            .. summonEntry.name .. ", oid " .. summonEntry.oid .. ")")
        return nil, "reason.queue.summon_gone",
            { name = summonEntry.name, oid = summonEntry.oid }
    end

    if not BfBot.Persist._SummonPassesMpRule(summonEntry) then
        return nil, "reason.queue.not_locally_controlled",
            { name = summonEntry.name }
    end

    -- Fresh scan (same invalidate-then-scan the party builders do)
    BfBot.Scan.Invalidate(sprite)
    local ok, castable, _ = pcall(BfBot.Scan.GetCastableSpells, sprite)
    if not ok or not castable then
        return nil, "reason.queue.summon_scan_failed",
            { name = summonEntry.name, error = not ok and tostring(castable) or nil }
    end

    local casterRef = { kind = "summon", oid = summonEntry.oid,
                        name = summonEntry.name }

    -- Collect enabled, castable spells with priority
    local entries = {}
    local noTargetSkips = {}
    for resref, spellCfg in pairs(preset.spells) do
        if spellCfg.on == 1 then
            local scanData = castable[resref]
            -- Summon presets are deliberately spell-only. The normal summon
            -- scanner cannot produce item rows, but keep this guard here as a
            -- last line of defense for synthetic seams and future callers that
            -- resolve a party sprite through a summon-shaped reference.
            if scanData and scanData.kind ~= "itm" and _Queueable(scanData) then
                local resolved = BfBot.Persist._ResolveConfigTarget(
                    spellCfg.tgt, casterRef, resref, spellCfg.pri or 999)
                if #resolved == 0 then
                    table.insert(noTargetSkips,
                        _NoTargetSkip(summonEntry.name, scanData.name or resref))
                end
                for _, e in ipairs(resolved) do
                    e.rep = BfBot.Persist._NormalizeSpellRepeat(spellCfg.rep)
                    -- Transient structural flag for puppet-lock rule 2;
                    -- never copied onto the final execution queue entry.
                    e.isProjectImage = (scanData.isProjectImage == 1) and 1 or 0
                    table.insert(entries, e)
                end
            end
        end
    end
    BfBot.Persist._LogBuildSkips(noTargetSkips)

    -- Sort by priority (ascending: lower = cast first)
    table.sort(entries, function(a, b) return a.pri < b.pri end)

    -- Puppet-lock rule 2 on the summon's OWN chain (issue #19): a clone
    -- preset seeded from a PI-enabled owner includes Project Image
    -- (_SeedCloneSpells mirrors the owner by design), and a clone casting
    -- PI engine-locks ITSELF — the trailing entries would sit as zombie
    -- casts and stall the run into the watchdog. Empty descriptor list:
    -- rule 1 is owner-only (a clone is not a party owner), so only the
    -- trailing-entry drop applies here.
    do
        local kept, skips = BfBot.Persist._ApplyPuppetLockPolicy(
            { oid = summonEntry.oid, name = summonEntry.name }, entries, {})
        BfBot.Persist._LogBuildSkips(skips)
        entries = kept
    end

    -- Append to queue (strip priority/structural ride-alongs, retain normalized
    -- rep for Exec's per-attempt expansion).
    local qc = (type(preset.qc) == "number") and preset.qc or 0
    local queue = {}
    for _, e in ipairs(entries) do
        local scanData = castable[e.spell]
        local spellCfg = preset.spells[e.spell]
        local durCat = scanData and scanData.durCat or "short"
        local isCheat = (qc == 2)
            or (qc == 1 and (durCat == "long" or durCat == "permanent"))
        table.insert(queue, {
            casterRef = e.casterRef,
            spell  = e.spell,
            target = e.target,
            durCat = durCat,
            var    = spellCfg and spellCfg.var or nil,
            rep    = BfBot.Persist._NormalizeSpellRepeat(e.rep),
            cheat  = isCheat and 1 or 0,  -- explicit 0: own qc beats run qcMode
        })
    end

    if #queue == 0 then
        return nil, "reason.queue.no_castable_summon_spells",
            { index = presetIdx, identity = summonEntry.identity }
    end

    return queue
end

--- Build an execution queue from a preset across all party members, plus
--- (issue #19) any configured allied summons/clones in the leader's area.
-- Returns queue compatible with BfBot.Exec.Start(), or nil + code + detail.
function BfBot.Persist.BuildQueueFromPreset(presetIndex)
    if not presetIndex then return nil, "reason.queue.no_preset_index", {} end

    local queue = {}

    -- Live Project-Image clones engine-lock their owners (probe-verified:
    -- actions queued on a PI owner sit in the queue and fire as "zombie
    -- casts" when the image expires). Collect live-clone descriptors ONCE up
    -- front. This runs regardless of the SummonsJoinCast pref — the engine
    -- lock is a fact, not a feature.
    local liveClones = BfBot.Persist._CollectLiveCloneDescriptors()

    for slot = 0, 5 do
        local sprite = EEex_Sprite_GetInPortrait(slot)
        if not sprite then goto nextSlot end

        -- Multiplayer: skip casters the local machine doesn't control — queuing
        -- casts on another player's character never runs locally and would hang.
        if BfBot.Mp and BfBot.Mp.IsLocallyControlled
            and not BfBot.Mp.IsLocallyControlled(sprite) then
            goto nextSlot
        end

        local config = BfBot.Persist.GetConfig(sprite)
        if not config then goto nextSlot end

        local preset = config.presets[presetIndex]
        if not preset or not preset.spells then goto nextSlot end

        -- Invalidate scan cache for fresh data
        BfBot.Scan.Invalidate(sprite)
        local ok, castable, _ = pcall(BfBot.Scan.GetCastableSpells, sprite)
        if not ok or not castable then goto nextSlot end

        -- Collect enabled, castable spells in the preset's own cast order
        local rank = BfBot.Persist.EffectiveOrder(preset, function(resref)
            local scanData = castable[resref]
            return scanData and scanData.duration or nil
        end)
        local entries = {}
        local noTargetSkips = {}
        for resref, spellCfg in pairs(preset.spells) do
            if spellCfg.on == 1 then
                local scanData = castable[resref]
                if _Queueable(scanData) then
                    local resolved = BfBot.Persist._ResolveConfigTarget(
                        spellCfg.tgt, slot, resref, rank[resref] or 999)
                    if #resolved == 0 then
                        table.insert(noTargetSkips,
                            _NoTargetSkip(BfBot._GetName(sprite),
                                scanData.name or resref))
                    end
                    for _, e in ipairs(resolved) do
                        e.rep = BfBot.Persist._NormalizeSpellRepeat(spellCfg.rep)
                        -- Transient structural flag for puppet-lock rule 2;
                        -- never copied onto the final execution queue entry.
                        e.isProjectImage = (scanData.isProjectImage == 1)
                            and 1 or 0
                        table.insert(entries, e)
                    end
                end
            end
        end
        BfBot.Persist._LogBuildSkips(noTargetSkips)

        -- Sort by priority (ascending: lower = cast first)
        table.sort(entries, function(a, b) return a.pri < b.pri end)

        -- Puppet-lock policy (issue #19): a PI-locked owner's entries are
        -- skipped entirely; a chain that casts PI drops its trailing entries.
        do
            local casterOid = nil
            local okId, id = pcall(function() return sprite.m_id end)
            if okId and type(id) == "number" then casterOid = id end
            local kept, skips = BfBot.Persist._ApplyPuppetLockPolicy(
                { oid = casterOid, name = BfBot._GetName(sprite) },
                entries, liveClones)
            BfBot.Persist._LogBuildSkips(skips)
            entries = kept
        end

        -- Append to queue (strip priority/structural ride-alongs, retain rep).
        for _, e in ipairs(entries) do
            local scanData = castable[e.spell]
            local spellCfg = preset.spells[e.spell]
            table.insert(queue, {
                caster = e.caster,
                spell  = e.spell,
                target = e.target,
                durCat = scanData and scanData.durCat or "short",
                var    = spellCfg and spellCfg.var or nil,
                kind   = scanData and scanData.kind or "spl",
                leafResrefs = scanData and scanData.leafResrefs,
                rep    = BfBot.Persist._NormalizeSpellRepeat(e.rep),
            })
        end

        ::nextSlot::
    end

    -- ---- Allied-summon sweep (issue #19) ----
    -- Configured allied summons/clones join the party cast. Kill-switch: INI
    -- pref SummonsJoinCast (default 1). NOTE the puppet-lock policy above is
    -- NOT behind this pref — the engine lock exists whether or not summons
    -- join the cast.
    if BfBot.Persist.GetPref("SummonsJoinCast") == 1
        and BfBot.Scan and BfBot.Scan.GetAlliedSummons
        and BfBot.Exec and BfBot.Exec._ResolveCaster then
        local okList, list = pcall(BfBot.Scan.GetAlliedSummons)
        if not okList then
            BfBot._Warn("[Persist] summon sweep failed: " .. tostring(list))
            list = nil
        end
        for _, entry in ipairs(type(list) == "table" and list or {}) do
            -- (1) Multiplayer rule seam — single-player always true; the
            --     conservative ownership rule lands with Task 13.
            -- (2) Allegiance re-validation: detection entries reflect
            --     allegiance at sweep time only — re-classify off a fresh
            --     oid+name resolve so a stale/charmed/dead summon drops out
            --     at build time.
            local fresh = nil
            if BfBot.Persist._SummonPassesMpRule(entry) then
                local sprite = BfBot.Exec._ResolveCaster({
                    kind = "summon", oid = entry.oid, name = entry.name })
                if sprite then
                    local okC, fc = pcall(BfBot.Scan.ClassifySummonSprite, sprite)
                    if okC then
                        fresh = fc
                    else
                        BfBot._Warn("[Persist] summon re-classify failed ("
                            .. tostring(entry.name) .. "): " .. tostring(fc))
                    end
                end
            end
            -- (3) Only a configured preset with ≥1 enabled spell builds —
            --     PeekSummonPreset: the sweep must never create config.
            if fresh then
                local preset = BfBot.Persist.PeekSummonPreset(
                    fresh.identity, presetIndex)
                local anyOn = false
                if preset and type(preset.spells) == "table" then
                    for _, se in pairs(preset.spells) do
                        if type(se) == "table" and se.on == 1 then
                            anyOn = true
                            break
                        end
                    end
                end
                if anyOn then
                    local sq = BfBot.Persist.BuildQueueForSummon(fresh, presetIndex)
                    if sq then
                        for _, e in ipairs(sq) do
                            table.insert(queue, e)
                        end
                    end
                end
            end
        end
    end

    if #queue == 0 then
        return nil, "reason.queue.no_castable_preset_spells",
            { index = presetIndex }
    end

    return queue
end

-- ---- INI preferences (global, cross-save) ----

--- Get a global preference from baldur.ini.
-- String defaults dispatch to Infinity_GetINIString; numbers use Infinity_GetINIValue.
function BfBot.Persist.GetPref(key)
    local default = BfBot.Persist._INI_DEFAULTS[key] or 0
    if type(default) == "string" then
        if Infinity_GetINIString then
            local ok, val = pcall(Infinity_GetINIString, "BuffBot", key, default)
            if ok then return val end
        end
        return default
    end
    local ok, val = pcall(Infinity_GetINIValue, "BuffBot", key, default)
    if ok then return val end
    return default
end

--- Set a global preference in baldur.ini.
-- String values dispatch to Infinity_SetINIString if available; numbers use Infinity_SetINIValue.
function BfBot.Persist.SetPref(key, value)
    if type(value) == "string" then
        if Infinity_SetINIString then
            pcall(Infinity_SetINIString, "BuffBot", key, value)
        else
            -- Fallback: some EEex builds may only expose SetINIValue
            pcall(Infinity_SetINIValue, "BuffBot", key, value)
        end
    else
        pcall(Infinity_SetINIValue, "BuffBot", key, value)
    end
end

--- Clamp a candidate RefreshBelow value to whole seconds in range (issue #84).
--- baldur.ini is a plain text file a player can hand-edit, so a value read back
--- is untrusted: NaN, infinities, fractions, negatives and strings all collapse
--- to 0, which means "off" and keeps the old skip-every-active-buff behavior.
-- @param value  candidate threshold in seconds
-- @return number: integer in 0..BfBot.MAX_REFRESH_BELOW
function BfBot.Persist._NormalizeRefreshBelow(value)
    if type(value) == "string" then value = tonumber(value) end
    if type(value) ~= "number" or value ~= value
        or value == math.huge or value == -math.huge
        or value < 0 then
        return 0
    end
    value = math.floor(value)
    if value > BfBot.MAX_REFRESH_BELOW then return BfBot.MAX_REFRESH_BELOW end
    return value
end

--- Validated RefreshBelow threshold in seconds (0 = off). Every caller that
--- compares a remaining duration must go through this, never GetPref directly.
function BfBot.Persist.GetRefreshBelow()
    return BfBot.Persist._NormalizeRefreshBelow(
        BfBot.Persist.GetPref("RefreshBelow"))
end

--- Store a RefreshBelow threshold, validated the same way as on read.
-- @return number: the value actually stored
function BfBot.Persist.SetRefreshBelow(value)
    local normalized = BfBot.Persist._NormalizeRefreshBelow(value)
    BfBot.Persist.SetPref("RefreshBelow", normalized)
    return normalized
end

-- ---- Preset management ----

--- Rename a preset.
function BfBot.Persist.RenamePreset(sprite, presetIndex, newName)
    local preset = BfBot.Persist.GetPreset(sprite, presetIndex)
    if not preset then return end
    preset.name = tostring(newName)
    BfBot.Persist.NotifyMpGuestEdited(sprite)
end

--- Create a new preset (up to 5). Populates with all buff spells from existing
--- presets (union), all disabled. Returns the new preset index, or nil if full.
function BfBot.Persist.CreatePreset(sprite, name)
    local config = BfBot.Persist.GetConfig(sprite)
    if not config then return nil end

    -- Find next available slot (max 5)
    local idx = nil
    for i = 1, BfBot.MAX_PRESETS do
        if not config.presets[i] then
            idx = i
            break
        end
    end
    if not idx then return nil end  -- all 5 taken

    -- Collect union of all spells/items across existing presets
    local allSpells = {}
    for _, preset in pairs(config.presets) do
        if preset.spells then
            for resref, cfg in pairs(preset.spells) do
                if not allSpells[resref] then
                    local kind = cfg.kind or "spl"
                    -- Re-classify target from SPL data (don't copy potentially stale
                    -- tgt). Spells only — an item resref names an ITM, not a SPL, so
                    -- a same-named SPL would be an unrelated resource; keep stored tgt.
                    local tgt = cfg.tgt or "p"
                    if kind == "spl" then
                        local ok, header = pcall(EEex_Resource_Demand, resref, "SPL")
                        if ok and header then
                            local aOk, ability = pcall(function() return header:getAbility(0) end)
                            if aOk and ability then
                                local cOk, classResult = pcall(BfBot.Class.Classify, resref, header, ability)
                                if cOk and classResult then
                                    tgt = classResult.defaultTarget or "s"
                                end
                            end
                        end
                    end
                    allSpells[resref] = { kind = kind, tgt = tgt, pri = cfg.pri or 999 }
                end
            end
        end
    end

    -- Build spell table for new preset — all disabled
    local spells = {}
    for resref, info in pairs(allSpells) do
        spells[resref] = {
            kind = info.kind, on = 0, tgt = info.tgt, pri = info.pri, rep = 1,
        }
    end

    config.presets[idx] = {
        name = name or _LocalizedIndexedPreset(idx),
        cat = "custom",
        qc = 0,
        spells = spells,
    }
    BfBot.Persist.NotifyMpGuestEdited(sprite)

    return idx
end

--- Delete a preset by index. Refuses to delete the last remaining preset.
--- Returns 1 on success, nil on failure.
function BfBot.Persist.DeletePreset(sprite, presetIndex)
    local config = BfBot.Persist.GetConfig(sprite)
    if not config then return nil end

    -- Count existing presets
    local count = 0
    for i = 1, BfBot.MAX_PRESETS do
        if config.presets[i] then count = count + 1 end
    end
    if count <= 1 then return nil end  -- can't delete last preset

    if not config.presets[presetIndex] then return nil end
    config.presets[presetIndex] = nil

    -- Always validate config.ap points to an existing preset
    if not config.presets[config.ap] then
        for i = 1, BfBot.MAX_PRESETS do
            if config.presets[i] then
                config.ap = i
                break
            end
        end
    end
    BfBot.Persist.NotifyMpGuestEdited(sprite)

    return 1  -- integer, not boolean
end

-- ============================================================
-- Party-wide preset operations
-- ============================================================

--- Create a new preset for ALL party members at the same index.
--- Finds the first slot free across all characters. Returns index or nil.
function BfBot.Persist.CreatePresetAll(name)
    return BfBot.Persist._WithMpGuestBatch(function()
        -- Find first index free across all party members
        local idx = nil
        for i = 1, BfBot.MAX_PRESETS do
            local allFree = true
            for slot = 0, 5 do
                local sprite = EEex_Sprite_GetInPortrait(slot)
                if sprite then
                    local config = BfBot.Persist.GetConfig(sprite)
                    if config and config.presets[i] then
                        allFree = false
                        break
                    end
                end
            end
            if allFree then idx = i; break end
        end
        if not idx then return nil end

        -- Create at that index for each party member
        for slot = 0, 5 do
            local sprite = EEex_Sprite_GetInPortrait(slot)
            if sprite then
                local config = BfBot.Persist.GetConfig(sprite)
                if config then
                    -- Collect union of all spells/items across existing presets
                    local allSpells = {}
                    for _, preset in pairs(config.presets) do
                        if preset.spells then
                            for resref, cfg in pairs(preset.spells) do
                                if not allSpells[resref] then
                                    allSpells[resref] = {
                                        kind = cfg.kind or "spl",
                                        tgt = cfg.tgt or "p",
                                        pri = cfg.pri or 999,
                                    }
                                end
                            end
                        end
                    end
                    local spells = {}
                    for resref, info in pairs(allSpells) do
                        spells[resref] = {
                            kind = info.kind, on = 0, tgt = info.tgt,
                            pri = info.pri, rep = 1,
                        }
                    end
                    config.presets[idx] = {
                        name = name or _LocalizedIndexedPreset(idx),
                        cat = "custom",
                        qc = 0,
                        spells = spells,
                    }
                end
            end
        end
        BfBot.Persist.NotifyMpGuestEdited()
        return idx
    end)
end

--- Delete a preset for ALL party members. Returns 1 if any were deleted.
function BfBot.Persist.DeletePresetAll(presetIndex)
    return BfBot.Persist._WithMpGuestBatch(function()
        local anyDeleted = nil
        for slot = 0, 5 do
            local sprite = EEex_Sprite_GetInPortrait(slot)
            if sprite then
                local result = BfBot.Persist.DeletePreset(sprite, presetIndex)
                if result then anyDeleted = 1 end
            end
        end
        if anyDeleted then BfBot.Persist.NotifyMpGuestEdited() end
        return anyDeleted
    end)
end

--- Rename a preset for ALL party members.
function BfBot.Persist.RenamePresetAll(presetIndex, newName)
    BfBot.Persist._WithMpGuestBatch(function()
        for slot = 0, 5 do
            local sprite = EEex_Sprite_GetInPortrait(slot)
            if sprite then
                BfBot.Persist.RenamePreset(sprite, presetIndex, newName)
            end
        end
        BfBot.Persist.NotifyMpGuestEdited()
    end)
end

--- Build an execution queue for a single character's preset.
-- Returns queue compatible with BfBot.Exec.Start(), or nil + reason + detail.
function BfBot.Persist.BuildQueueForCharacter(slot, presetIndex)
    if not slot or not presetIndex then
        return nil, "reason.queue.missing_slot_or_preset", {}
    end

    local sprite = EEex_Sprite_GetInPortrait(slot)
    if not sprite then
        return nil, "reason.queue.no_sprite_in_slot", { slot = slot }
    end

    -- Multiplayer: refuse to build a queue for a caster this machine doesn't
    -- control (the cast would never run locally and would hang the engine).
    if BfBot.Mp and BfBot.Mp.IsLocallyControlled
        and not BfBot.Mp.IsLocallyControlled(sprite) then
        return nil, "reason.queue.not_locally_controlled",
            { slot = slot, name = BfBot._GetName(sprite) }
    end

    local config = BfBot.Persist.GetConfig(sprite)
    if not config then
        return nil, "reason.queue.no_config_for_slot", { slot = slot }
    end

    local preset = config.presets[presetIndex]
    if not preset or not preset.spells then
        return nil, "reason.queue.no_preset_for_slot",
            { preset = presetIndex, slot = slot }
    end

    -- Invalidate scan cache for fresh data
    BfBot.Scan.Invalidate(sprite)
    local ok, castable, _ = pcall(BfBot.Scan.GetCastableSpells, sprite)
    if not ok or not castable then
        return nil, "reason.queue.scan_failed_for_slot",
            { slot = slot, error = not ok and tostring(castable) or nil }
    end

    -- Collect enabled, castable spells in the preset's own cast order
    local rank = BfBot.Persist.EffectiveOrder(preset, function(resref)
        local scanData = castable[resref]
        return scanData and scanData.duration or nil
    end)
    local entries = {}
    local noTargetSkips = {}
    for resref, spellCfg in pairs(preset.spells) do
        if spellCfg.on == 1 then
            local scanData = castable[resref]
            if _Queueable(scanData) then
                local resolved = BfBot.Persist._ResolveConfigTarget(
                    spellCfg.tgt, slot, resref, rank[resref] or 999)
                if #resolved == 0 then
                    table.insert(noTargetSkips,
                        _NoTargetSkip(BfBot._GetName(sprite),
                            scanData.name or resref))
                end
                for _, e in ipairs(resolved) do
                    e.rep = BfBot.Persist._NormalizeSpellRepeat(spellCfg.rep)
                    -- Transient structural flag for puppet-lock rule 2;
                    -- never copied onto the final execution queue entry.
                    e.isProjectImage = (scanData.isProjectImage == 1) and 1 or 0
                    table.insert(entries, e)
                end
            end
        end
    end
    BfBot.Persist._LogBuildSkips(noTargetSkips)

    -- Sort by priority (ascending: lower = cast first)
    table.sort(entries, function(a, b) return a.pri < b.pri end)

    -- Puppet-lock policy (issue #19), same rules as BuildQueueFromPreset: a
    -- PI-locked owner's entries are skipped entirely (the probe-verified
    -- zombie-cast hazard applies to the Cast-Character button, which builds
    -- here, just the same); a chain that casts PI
    -- drops its trailing entries. Deliberate scope extension of the plan's
    -- puppet-lock policy to the per-character builder (Task 7 review).
    -- Guarded on #entries: an empty build can't be locked, so don't pay for
    -- the area sweep (the policy on empty input is a no-op either way).
    local puppetLocked = nil
    if #entries > 0 then
        local liveClones = BfBot.Persist._CollectLiveCloneDescriptors()
        local casterOid = nil
        local okId, id = pcall(function() return sprite.m_id end)
        if okId and type(id) == "number" then casterOid = id end
        local kept, skips = BfBot.Persist._ApplyPuppetLockPolicy(
            { oid = casterOid, name = BfBot._GetName(sprite) },
            entries, liveClones)
        BfBot.Persist._LogBuildSkips(skips)
        -- Rule 1 is the only path that empties a non-empty build: surface it
        -- as a distinct reason so the panel doesn't blame "no spells" (T10).
        if #kept == 0 then puppetLocked = 1 end
        entries = kept
    end

    -- Strip priority/structural ride-alongs; retain normalized rep for Exec.
    local queue = {}
    for _, e in ipairs(entries) do
        local scanData = castable[e.spell]
        local spellCfg = preset.spells[e.spell]
        table.insert(queue, {
            caster = e.caster,
            spell  = e.spell,
            target = e.target,
            durCat = scanData and scanData.durCat or "short",
            var    = spellCfg and spellCfg.var or nil,
            kind   = scanData and scanData.kind or "spl",
            leafResrefs = scanData and scanData.leafResrefs,
            rep    = BfBot.Persist._NormalizeSpellRepeat(e.rep),
        })
    end

    if #queue == 0 then
        if puppetLocked == 1 then
            return nil, "reason.queue.project_image_locked",
                { slot = slot, name = BfBot._GetName(sprite) }
        end
        return nil, "reason.queue.no_castable_spells_for_slot",
            { preset = presetIndex, slot = slot }
    end

    return queue
end
