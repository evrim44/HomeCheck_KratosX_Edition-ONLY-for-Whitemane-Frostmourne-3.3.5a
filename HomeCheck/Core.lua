HomeCheck = CreateFrame("Frame")

HomeCheck.LibGroupTalents = LibStub("LibGroupTalents-1.0")
HomeCheck.LibSharedMedia = LibStub("LibSharedMedia-3.0")
HomeCheck.LibRangeCheck = LibStub("LibRangeCheck-2.0")

LibStub("AceTimer-3.0"):Embed(HomeCheck)
LibStub("AceComm-3.0"):Embed(HomeCheck)
LibStub("AceSerializer-3.0"):Embed(HomeCheck)

HomeCheck.groups = {}
HomeCheck.localizedSpellNames = {}
HomeCheck.deadUnits = {}
HomeCheck.RebirthTargets = {}
HomeCheck.db_ver = 4

HomeCheck.comms = {
    oRA = "oRA",
    oRA3 = "oRA3",
    BLT = "BLT Raid Cooldowns",
    CTRA = "CTRA",
    RCD2 = "RaidCooldowns",
    FRCD3 = "FatCooldowns",
    FRCD3S = "FatCooldowns (single report)",
    HomeCheck = "HomeCheck",
}

local playerInRaid = UnitInRaid("player")

local updateRaidRosterCooldown = 2
local updateRaidRosterTimestamp
local updateRaidRosterScheduleTimer

local ReadinessTimestamp = {}

local childSpells = {}

-- Misdirection / Tricks of the Trade: the initial cast (34477 / 57934) puts a buff on the
-- hunter / rogue. The game starts the real 30 sec cooldown only when that buff ends (first attack,
-- cancelled, expired, caster died); from then on the effect spell (35079 / 59628) shows the bar.
local initialCastEffects = {
    [34477] = 35079, -- Misdirection
    [57934] = 59628, -- Tricks of the Trade
}
local effectInitialCasts = {
    [35079] = 34477,
    [59628] = 57934,
}

-- WoW never frees frames: bars that are removed are kept here and reused
-- for the next cooldown instead of creating new frames every time
local framePool = {}

-- auras that share their name with a tracked spell but are NOT that spell
-- (looked up by name they would restart the wrong bar)
local ignoredSpellIDs = {
    [57933] = true, -- Tricks of the Trade: 15% damage buff (shares the name with the threat transfer)
    -- Guardian Spirit proc: the saved player "casts" this heal himself and it has the same name as
    -- Guardian Spirit. Without this it became a Guardian Spirit bar of the saved player (tanks shown as
    -- priests). The proc itself is still read from SPELL_HEAL (GSProc), that path is not affected.
    [48153] = true,
}

local relevantCombatEvents = {
    SPELL_CAST_SUCCESS = true,
    SPELL_RESURRECT = true,
    SPELL_AURA_APPLIED = true,
    SPELL_HEAL = true,
    UNIT_DIED = true,
    SPELL_AURA_REMOVED = true, -- ends the "active effect" display early
    SPELL_MISSED = true, -- immune / resisted: the effect never landed
}

-- last miss per caster + spell, in case the miss is logged before the cast
local recentMisses = {}

-- casts with a target seen in our own combat log: "spellID:caster:target" -> time (kept 30 sec).
-- Used to spot reports that are the exact reverse of such a cast (caster and target swapped).
local recentTargetedCasts = {}
local function rememberCast(spellID, caster, target)
    local now = GetTime()
    for key, seen in pairs(recentTargetedCasts) do
        if now - seen > 30 then
            recentTargetedCasts[key] = nil
        end
    end
    recentTargetedCasts[spellID .. ":" .. caster .. ":" .. target] = now
end

-- Diagnosis (silent, no chat): where the report that is being handled right now comes from.
-- Set by the combat log and addon message handlers, read only when a wrong report is recorded.
local srcKind, srcA, srcB, srcC, srcD, srcE
local function setReportSource(kind, a, b, c, d, e)
    srcKind, srcA, srcB, srcC, srcD, srcE = kind, a, b, c, d, e
end

-- title bar properties are never inherited (created once instead of on every call)
local titleBarProperties = {
    showTitleBar = true,
    titleText = true,
    titleBarHeight = true,
    titleFontSize = true,
    titleBackgroundColor = true
}

-- range results are cached briefly: one player with several bars is checked only once
local rangeCache, rangeCacheTime = {}, 0
-- same for "is this player dead": sorting compares every bar with every other bar
local deadCache, deadCacheTime = {}, 0

local groups = 10

local date, floor, GetTime, pairs, select, string, strsplit, table, time, tonumber, tostring, type, unpack = date, floor, GetTime, pairs, select, {
    find = string.find,
    gmatch = string.gmatch,
    format = string.format
}, strsplit, {
    insert = table.insert,
    remove = table.remove,
    wipe = table.wipe
}, time, tonumber, tostring, type, unpack

HomeCheck:RegisterEvent("ADDON_LOADED")

-- Timer text "1:05" / "45": the same text as date("!%M:%S", seconds):gsub('^0+:?0?', ''),
-- without building and pattern-matching two extra strings per bar every second.
-- (60+ minutes now show as "60:00" instead of starting again at "0".)
local function formatTime(seconds)
    seconds = floor(seconds)
    if seconds < 60 then
        return tostring(seconds)
    end
    return string.format("%d:%02d", floor(seconds / 60), seconds % 60)
end

function HomeCheck:LibGroupTalents_Update(...)
    local unit = select(3, ...)
    local playerName = UnitName(unit)
    
    if playerName then
        self:refreshPlayerCooldowns(playerName)

        for i = 1, #self.groups do
            for j = 1, #self.groups[i].CooldownFrames do
                local frame = self.groups[i].CooldownFrames[j]


                if frame.playerName == playerName and frame.CDLeft and frame.CDLeft > 0 then

                else

                    if frame.playerName == playerName then
                        local correctMaxCD = self:getSpellCooldown(frame)
                        if frame.CD ~= correctMaxCD then
                            frame.CD = correctMaxCD
                        end
                    end
                end
            end
        end
    end
    
    self:repositionFrames()
end


function HomeCheck:LibGroupTalents_RoleChange(...)
    self:LibGroupTalents_Update(...)
end

HomeCheck:SetScript("OnEvent", function(self, event, ...)
    if event == "COMBAT_LOG_EVENT_UNFILTERED" then
        local _, combatEvent, _, playerName, _, destGUID, targetName, _, spellID, spellName = ...
        -- cheap check first: ignore the hundreds of combat log events we never use
        if not relevantCombatEvents[combatEvent] then
            return
        end

        if combatEvent == "UNIT_DIED" then
            -- the dead unit is the destination, there is no source
            playerName = targetName
        elseif combatEvent ~= "SPELL_HEAL" then
            if ignoredSpellIDs[spellID] then
                if spellID == 48153 and (UnitInRaid(playerName) or UnitInParty(playerName)) then
                    setReportSource("log", combatEvent, playerName, targetName, spellID, spellName)
                    self:RecordWrongReport("Guardian Spirit proc logged as a cast, ignored", 47788, playerName, targetName)
                end
                return
            end
            setReportSource("log", combatEvent, playerName, targetName, spellID, spellName)
            -- buff that only shows the active effect of a tracked spell (never starts a cooldown)
            if not self.spells[spellID] and self.activeAuraNames and self.activeAuraNames[spellName]
                    and (combatEvent == "SPELL_AURA_APPLIED" or combatEvent == "SPELL_AURA_REMOVED") then
                if UnitInRaid(playerName) or UnitInParty(playerName) then
                    self:ActiveAuraEvent(combatEvent, playerName, self.activeAuraNames[spellName], spellName, targetName)
                end
                return
            end
            -- resolve the spell before the (more expensive) raid/party lookup
            if not self.spells[spellID] then
                spellID = self.localizedSpellNames[spellName]
            end
            if not spellID then
                -- a spell nobody here tracks
                return
            end
        elseif spellID ~= 48153 then
            -- the only heal we care about is the Guardian Spirit proc
            return
        end

        if not UnitInRaid(playerName) and not UnitInParty(playerName) then
            return
        end



        if combatEvent == "SPELL_CAST_SUCCESS" or combatEvent == "SPELL_RESURRECT" or combatEvent == "SPELL_AURA_APPLIED" then
            -- The exact reverse of a cast we just saw (target and caster swapped) must not start a
            -- cooldown for the target: e.g. "Maewa used Hand of Sacrifice on Machwuff" right after
            -- Machwuff used it on Maewa. Casts: only within 1 sec (real casts are never that close),
            -- auras: within 30 sec (seen in raids about 10 sec after the real cast, when Hand of
            -- Sacrifice ends).
            local reverseWindow = (combatEvent == "SPELL_CAST_SUCCESS" and 1) or (combatEvent == "SPELL_AURA_APPLIED" and 30)
            if reverseWindow and self:IsReversedReport(spellID, playerName, targetName, reverseWindow) then
                self:RecordWrongReport("caster and target swapped, ignored", spellID, playerName, targetName)
                return
            end

            if combatEvent == "SPELL_AURA_APPLIED" then
                -- exact remaining time of the effect (talents/glyphs) for the active display
                self:RefineActive(playerName, spellID, targetName or playerName)
                -- keep the target for auras on someone else (e.g. Soulstone),
                -- drop it for auras on the caster himself (procs, trinkets, MD/ToT effect)
                if targetName == playerName then
                    targetName = nil
                end
                -- An aura only starts a cooldown when that bar is not already running.
                -- Spells that are cast have started it already; this stops later or repeated
                -- auras (Hymn/Tranquility ticks, procs) from restarting a running bar.
                -- Aura-only spells (Soulstone, trinket procs ...) still start normally.
                if self:getCDLeft(playerName, spellID) > 0 then
                    return
                end
            end

            if combatEvent == "SPELL_RESURRECT" then
                self:ForgetUnitState(targetName)
            end
            if combatEvent == "SPELL_CAST_SUCCESS" and targetName and targetName ~= playerName and self:PlayerClassMatches(playerName, spellID) then
                rememberCast(spellID, playerName, targetName)
            end
            -- player target? (some effects are shorter on players, e.g. Repentance)
            self.castOnPlayer = destGUID and destGUID ~= "" and tonumber(destGUID:sub(5, 5), 16) and tonumber(destGUID:sub(5, 5), 16) % 8 == 0 or nil
            self:setCooldown(spellID, playerName, true, targetName)
            self.castOnPlayer = nil
        elseif combatEvent == "SPELL_AURA_REMOVED" then
            self:AuraRemoved(playerName, spellID, targetName)
            self:InitialCastEnded(playerName, spellID)
        elseif combatEvent == "SPELL_MISSED" then
            self:ActiveMissed(playerName, spellID, targetName)
        elseif combatEvent == "SPELL_HEAL" and spellID == 48153 then
            self:GSProc(targetName)
        elseif combatEvent == "UNIT_DIED" then
            self.deadUnits[playerName] = true
            self:ForgetUnitState(playerName)
            -- skull and grey bar right away, together with the move (not with the next refresh)
            self:RefreshUnitVisuals(playerName)
            self:sortFrames() 
        elseif combatEvent == "SPELL_RESURRECT" then
            self:sortFrames()
        end

    -- UNIT_SPELLCAST events are used to detect double Rebirth only
    elseif event == "UNIT_SPELLCAST_SENT"
            or event == "UNIT_SPELLCAST_FAILED"
            or event == "UNIT_SPELLCAST_SUCCEEDED" then
        local unit, spellName, _, targetName = ...
        local spellID = self.localizedSpellNames[spellName]
        if spellID == 48477 then
            self:Rebirth(event, (UnitName(unit)), targetName)
        end
    elseif event == "RAID_ROSTER_UPDATE" then
        local instant
        if playerInRaid ~= UnitInRaid("player") then
            if playerInRaid then
                self:RegisterEvent("PARTY_MEMBERS_CHANGED")
            else
                self:UnregisterEvent("PARTY_MEMBERS_CHANGED")
                instant = true
            end
            playerInRaid = UnitInRaid("player")
        end
        if playerInRaid then
            self:updateRaidRoster(instant)
        else
            self:updateFramesVisibility()
        end
    elseif event == "PARTY_MEMBERS_CHANGED" then
        self:updateRaidRoster()
        self:updateFramesVisibility()
    elseif event == "PLAYER_ENTERING_WORLD" then
        self:cacheLocalizedSpellNames()
        self:ScheduleTimer(function()
            self:updateRaidCooldowns()
        end, 0.2)
        self:ScheduleTimer(function()
            self:updateRaidCooldowns()
        end, 10)
        self:ScheduleTimer(function()
            self:updateRaidCooldowns()
        end, 30)

        -- Initialize test mode if it was enabled
        if self.db.global.testMode then
            self:setTestMode(true)
        end
    elseif event == "ADDON_LOADED" then
        if (...) ~= "HomeCheck" then
            return
        end
        self.db = LibStub("AceDB-3.0"):New("HomeCheck_DB", self.defaults, true)

        self:upgradeDB()

        for playerName, spells in pairs(self.db.global.CDs) do
            for spellID, cd in pairs(spells) do
                if not cd.timestamp or cd.timestamp < time() then
                    table.wipe(self.db.global.CDs[playerName][spellID])
                end
            end
        end

        for childSpellID, childSpellConfig in pairs(self.spells) do
            if childSpellConfig.parent then
                childSpells[childSpellConfig.parent] = childSpellID
            end
        end

        -- buffs with their own name that show a spell's active effect (e.g. Improved Lay on Hands)
        self.activeAuraNames = {}
        for trackedID, spellConfig in pairs(self.spells) do
            if spellConfig.activeAuraSpell then
                local auraName = GetSpellInfo(spellConfig.activeAuraSpell)
                if auraName then
                    self.activeAuraNames[auraName] = trackedID
                end
            end
        end

        for i = 1, groups do
            self:getGroup(i)
        end

        self.db.RegisterCallback(self, "OnProfileChanged", "loadProfile")
        self.db.RegisterCallback(self, "OnProfileCopied", "loadProfile")
        self.db.RegisterCallback(self, "OnProfileReset", "loadProfile")

        self:OptionsPanel()
        SLASH_HOMECHECKRESET1 = "/hcreset"
        SLASH_HOMECHECKRESET2 = "/homecheck reset"
        SlashCmdList["HOMECHECKRESET"] = function()
            HomeCheck:ResetAllCooldowns()
        end
        print("|cff00ff00[HomeCheck]|r KratosX Edition v" .. (GetAddOnMetadata("HomeCheck", "Version") or "?") .. " loaded. |cffffff00/homecheck|r = options, |cffffff00/hcreset|r = reset all bars (if they did not reset)")
        self:UnregisterEvent("ADDON_LOADED")
        self:RegisterEvent("COMBAT_LOG_EVENT_UNFILTERED")
        self:RegisterEvent("UNIT_SPELLCAST_SENT")
        self:RegisterEvent("UNIT_SPELLCAST_FAILED")
        self:RegisterEvent("UNIT_SPELLCAST_SUCCEEDED")
        self:RegisterEvent("RAID_ROSTER_UPDATE")
        if not playerInRaid then
            self:RegisterEvent("PARTY_MEMBERS_CHANGED")
        end
        self:RegisterEvent("PLAYER_ENTERING_WORLD")

        self.LibGroupTalents.RegisterCallback(self, "LibGroupTalents_Update")
        self.LibGroupTalents.RegisterCallback(self, "LibGroupTalents_RoleChange")

        for k, _ in pairs(self.comms) do
            if self.db.global.comms[k] then
                self:RegisterComm(k)
            end
        end

        -- one shared 1-second ticker for all running cooldown bars
        self:ScheduleRepeatingTimer("TickCooldowns", 1)

        self:ScheduleRepeatingTimer(function()

            if not self.db.global.testMode and self.units then
                for playerName, _ in pairs(self.units) do
                    if UnitInRaid(playerName) or UnitInParty(playerName) then
                        if CanInspect(playerName) and CheckInteractDistance(playerName, 1) then
                            local trinket1 = GetInventoryItemID(playerName, 13)
                            local trinket2 = GetInventoryItemID(playerName, 14)
                            local refresh = false

                            if trinket1 or trinket2 then
                                if self:getUnit(playerName).trinket1 ~= trinket1 then
                                    self:getUnit(playerName).trinket1 = trinket1
                                    refresh = true
                                end
                                if self:getUnit(playerName).trinket2 ~= trinket2 then
                                    self:getUnit(playerName).trinket2 = trinket2
                                    refresh = true
                                end
                                if refresh then
                                    self:refreshPlayerCooldowns(playerName)
                                end
                            end
                        end
                    end
                end
            end

            -- colours and range of every bar first (without sorting in between),
            -- then one sort per group below
            for i = 1, #self.groups do
                for j = 1, #self.groups[i].CooldownFrames do
                    self:setTimerColor(self.groups[i].CooldownFrames[j])
                    self:updateRange(self.groups[i].CooldownFrames[j], true)
                end
            end
            
            for i = 1, #self.groups do
                self:sortFrames(i)
            end
        end, 1.5) -- range / colours / sorting refresh (seconds)
        if IsAddOnLoaded("DBM-Core") then
            self:ScheduleTimer("HookDBM", 1)
        else
            local dbmFrame = CreateFrame("Frame")
            dbmFrame:RegisterEvent("ADDON_LOADED")
            dbmFrame:SetScript("OnEvent", function(f, _, addon)
                if addon == "DBM-Core" then
                    f:UnregisterAllEvents()
                    HomeCheck:ScheduleTimer("HookDBM", 0.5)
                end
            end)
        end
    end
end)

function HomeCheck:HookDBM()
    if self.dbmHooked or not (DBM and DBM.RegisterCallback) then
        return
    end
    self.dbmHooked = true
    DBM:RegisterCallback("kill", function() HomeCheck:ResetAllCooldowns() end)
    DBM:RegisterCallback("wipe", function() HomeCheck:ResetAllCooldowns() end)
    print("|cff00ff00[HomeCheck]|r Hooked into DBM for boss kill/wipe detection")
end

function HomeCheck:OnCommReceived(...)
    local prefix, message, _, sender = ...

    if not self.db.global.comms[prefix] then
        return
    end

    if sender == (UnitName("player")) then
        return
    end
    setReportSource("comm", prefix, sender, type(message) == "string" and message:sub(1, 120) or tostring(message))

    local success, messageType, spellID, spellName, playerName, CDLeft, target
    if prefix == "oRA3" then
        success, messageType, spellID, CDLeft, target = self:Deserialize(message)

        if not success then
            return
        end

        if type(messageType) ~= "string" or messageType ~= "Cooldown" then
            return
        end
    elseif prefix == "BLT" then
        if not string.find(message, ":") then
            return
        end

        messageType, message = strsplit(":", message)
        if messageType ~= "CD" then
            return
        end

        if not string.find(message, ";") then
            return
        end

        playerName, spellName, spellID, target = strsplit(";", message)
        

        if playerName and playerName ~= "" then
            sender = playerName
        end
    elseif prefix == "oRA" or prefix == "CTRA" then
        spellID, CDLeft = select(3, message:find("CD (%d) (%d+)"))
    elseif prefix == "RCD2" then
        spellID, CDLeft = select(3, message:find("(%d+) (%d+)"))
    elseif prefix == "FRCD3S" then
        spellID, playerName, CDLeft, target = select(3, message:find("(%d+)(%a+)(%d+)(%a*)"))
        
        if playerName and playerName ~= "" then
            sender = playerName
        end
    elseif prefix == "FRCD3" then
        playerName = tostring(sender)
        if not UnitInRaid(playerName) and not UnitInParty(playerName) then
            return
        end

        for w in string.gmatch(message, "([^,]*),") do
            spellID, CDLeft = select(3, w:find("(%d+)-(%d+)"))
            spellID = tonumber(spellID)
            CDLeft = tonumber(CDLeft)

            if not spellID or not CDLeft then
                return
            end

            if not self.spells[spellID] then
                spellName = GetSpellInfo(spellID)
                if spellName then
                    spellID = self.localizedSpellNames[spellName]
                end
            end

            self:setCooldown(spellID, playerName, CDLeft, nil, true)
        end
        return
    elseif prefix == "HomeCheck" then
        success, spellID, playerName, target = self:Deserialize(message)
        if not success then
            return
        end
    end

    if not spellID then
        return
    end

    playerName = playerName and tostring(playerName) or sender

    if not UnitInRaid(playerName) and not UnitInParty(playerName) then
        return
    end

    spellID = tonumber(spellID)

    CDLeft = CDLeft and tonumber(CDLeft)

    if not CDLeft then
        CDLeft = true
    elseif CDLeft <= 0 and not self:getSpellAlwaysShow(spellID) then
        return
    end

    if prefix == "oRA" then
        if spellID == 1 then
            spellID = 48477 -- Rebirth
        elseif spellID == 2 then
            spellID = 21169 -- Reincarnation
        elseif spellID == 3 then
            spellID = 47883 -- Soulstone Resurrection
        elseif spellID == 4 then
            spellID = 19752 -- Divine Intervention
        end
    elseif prefix == "BLT" then
        if spellID == 57934 then
            spellID = 59628
        elseif spellID == 34477 then
            spellID = 35079
        end
    end

    if not self.spells[spellID] then
        if not spellName then
            spellName = GetSpellInfo(spellID)
        end
        if spellName then
            spellID = self.localizedSpellNames[spellName]
        end
    end

    if prefix == "RCD2" and CDLeft == 0 and not self:UnitHasAbility(playerName, spellID) then
        return
    end

    if target then
        if target == "" then
            target = nil
        else
            target = tostring(target)
        end
    end

    -- the reverse of a cast our own combat log just showed (names swapped by the sender) is ignored;
    -- within 30 sec: in raids it came about 10 sec after the real cast, messages can be later
    if not self:IsReversedReport(spellID, playerName, target, 30) then
        self:setCooldown(spellID, playerName, CDLeft, target, true)
    else
        self:RecordWrongReport("caster and target swapped, ignored", spellID, playerName, target)
    end
end

---@param spellID number
---@param playerName string
---@param CDLeft number|boolean|nil
---@param target string|nil
---@param isRemote boolean|nil
function HomeCheck:setCooldown(spellID, playerName, CDLeft, target, isRemote, testMode)
    -- A class spell only for players of that class: a wrong report (from the combat log or
    -- another addon) must never show e.g. a warlock with Hand of Sacrifice. Also removes such a bar.
    if not testMode and not self:PlayerClassMatches(playerName, spellID) then
        self:RecordWrongReport("wrong class, ignored", spellID, playerName, target)
        self:removeCooldownFrames(playerName, spellID)
        return
    end

    -- a fresh cast (not restored/synced remaining time) also starts the "active effect" display
    local freshCast = CDLeft == true

    if CDLeft == 0 then
        for i = 1, #self.groups do
            for j = 1, #self.groups[i].CooldownFrames do
                local frame = self.groups[i].CooldownFrames[j]
                if frame.spellID == spellID and frame.playerName == playerName then
                    if frame.activeEnd then
                        self:EndActive(frame)
                    end
                    frame.target = nil
                    if frame.targetFontString then 
                        frame.targetFontString:SetText("") 
                    end
                end
            end
        end
    end

    if spellID == 48788 and not testMode then
        local spellProfile = self.db.profile.spells[spellID]
        if spellProfile then
            local pointsLoH = self:GetTalentPoints(playerName, 1, 8) or 0
            

            if spellProfile.improvedloh and pointsLoH == 0 then
                self:removeCooldownFrames(playerName, spellID)
                return
            end
        end
    end


    if spellID == 498 and not testMode then
        local tanksOnlySetting = self.db.profile.spells[spellID] and self.db.profile.spells[spellID].tanksonly
        if tanksOnlySetting then
            local role = self.LibGroupTalents:GetUnitRole(playerName)
            local pointsProt = self:GetTalentPoints(playerName, 2, 13) or 0
            if role ~= "tank" and pointsProt == 0 then
                self:removeCooldownFrames(playerName, spellID)
                return 
            end
        end
    end


    if spellID == 48792 and not testMode then
        local tanksOnlySetting = self.db.profile.spells[spellID] and self.db.profile.spells[spellID].tanksonly
        if tanksOnlySetting then
            local role = self.LibGroupTalents:GetUnitRole(playerName)
            local pointsWotN = self:GetTalentPoints(playerName, 1, 24) or 0
            local pointsImpFrost = self:GetTalentPoints(playerName, 2, 21) or 0
            if role ~= "tank" and pointsWotN == 0 and pointsImpFrost == 0 then
                self:removeCooldownFrames(playerName, spellID)
                return 
            end
        end
    end

    if spellID == 51271 and not testMode then
        local tanksOnlySetting = self.db.profile.spells[spellID] and self.db.profile.spells[spellID].tanksonly
        if tanksOnlySetting then
            local role = self.LibGroupTalents:GetUnitRole(playerName)
            local pointsWotN = self:GetTalentPoints(playerName, 1, 24) or 0
            local pointsImpFrost = self:GetTalentPoints(playerName, 2, 21) or 0
            
            if role ~= "tank" and pointsWotN == 0 and pointsImpFrost == 0 then
                self:removeCooldownFrames(playerName, spellID)
                return 
            end
        end
    end


    if spellID == 48707 and not testMode then
        local tanksOnlySetting = self.db.profile.spells[spellID] and self.db.profile.spells[spellID].tanksonly
        if tanksOnlySetting then
            local role = self.LibGroupTalents:GetUnitRole(playerName)
            local pointsWotN = self:GetTalentPoints(playerName, 1, 24) or 0
            local pointsImpFrost = self:GetTalentPoints(playerName, 2, 21) or 0
            if role ~= "tank" and pointsWotN == 0 and pointsImpFrost == 0 then
                self:removeCooldownFrames(playerName, spellID)
                return 
            end
        end
    end


    if spellID == 871 and not testMode then
        local tanksOnlySetting = self.db.profile.spells[spellID] and self.db.profile.spells[spellID].tanksonly
        if tanksOnlySetting then
            local role = self.LibGroupTalents:GetUnitRole(playerName)
            local pointsWarrior = self:GetTalentPoints(playerName, 3, 17) or 0
            if role ~= "tank" and pointsWarrior == 0 then
                self:removeCooldownFrames(playerName, spellID)
                return 
            end
        end
    end


    if spellID == 22812 and not testMode then
        local tanksOnlySetting = self.db.profile.spells[spellID] and self.db.profile.spells[spellID].tanksonly
        if tanksOnlySetting then
            local role = self.LibGroupTalents:GetUnitRole(playerName)
            local pointsNatReact = self:GetTalentPoints(playerName, 2, 16) or 0
            if role ~= "tank" or pointsNatReact == 0 then
                self:removeCooldownFrames(playerName, spellID)
                return 
            end
        end
    end


    if spellID == 61336 and not testMode then
        local tanksOnlySetting = self.db.profile.spells[spellID] and self.db.profile.spells[spellID].tanksonly
        if tanksOnlySetting then
            local role = self.LibGroupTalents:GetUnitRole(playerName)
            local pointsNatReact = self:GetTalentPoints(playerName, 2, 16) or 0
            if role ~= "tank" or pointsNatReact == 0 then
                self:removeCooldownFrames(playerName, spellID)
                return 
            end
        end
    end



    if spellID == 23989 and CDLeft == true then
        -- Readiness: only a real cast resets the hunter's cooldowns
        -- (not a roster refresh, a restore after /reload or a reset of the Readiness bar itself)
        self:Readiness(playerName)
    end

    if not spellID or not self.spells[spellID] then
        return
    end

    if not isRemote and CDLeft == true then
        self:SendCommMessage("HomeCheck", self:Serialize(spellID, playerName, target), "RAID")
    end

    if self.db.global.selfignore and playerName == UnitName("player") then
        return
    end

    if not self:isSpellEnabled(spellID) then
        return
    end

    -- Misdirection / Tricks of the Trade: while the initial cast still waits for the first attack,
    -- its bar keeps running. A roster refresh (no time given) must never replace it with a
    -- ready bar; after /reload or relog the waiting bar comes back from the saved variables.
    if CDLeft == nil and not testMode and effectInitialCasts[spellID] then
        local initialID = effectInitialCasts[spellID]
        if self:getCDLeft(playerName, initialID) > 0 then
            return
        end
        if self:getCDLeft(playerName, spellID) <= 0 then
            local savedEffect = self.db.global.CDs[playerName][spellID].timestamp
            local savedInitial = self.db.global.CDs[playerName][initialID].timestamp
            if not (savedEffect and savedEffect > time()) and savedInitial and savedInitial > time() + 5 then
                return self:setCooldown(initialID, playerName, nil, nil, isRemote, testMode)
            end
        end
    end

    if self.spells[spellID].parent then
        local frame = self:getCooldownFrame(playerName, self.spells[spellID].parent)
        if frame then
            if frame.CDLeft ~= 0 then
                self:setTarget(frame, target)
                return
            else
                self:removeCooldownFrames(playerName, self.spells[spellID].parent)
            end
        end
    end

    local frame = self:createCooldownFrame(playerName, spellID, testMode)

    if CDLeft == true then
        CDLeft = self:getSpellCooldown(frame)
    end

    if not CDLeft and frame.CDLeft == 0 and self.db.global.CDs[playerName][spellID].timestamp and self.db.global.CDs[playerName][spellID].timestamp > time() then
        -- restoring CD info from SV
        CDLeft = self.db.global.CDs[playerName][spellID].timestamp - time()
        target = self.db.global.CDs[playerName][spellID].target
        -- unknown data source and reliability, treat it as remote
        isRemote = true
    end

    target = self:setTarget(frame, target)

    if CDLeft then
        if frame.isRemote then
            if isRemote then
                if frame.CDLeft > 5 then
                    if CDLeft >= frame.CDLeft and CDLeft - frame.CDLeft < 5 then
                        return
                    end
                end
            else
                frame.isRemote = false
            end
        else
            if isRemote then
                if frame.CDLeft > 5 then
                    return
                end
                if CDLeft >= frame.CDLeft and CDLeft - frame.CDLeft < 5 then
                    return
                end
            else
                if CDLeft >= frame.CDLeft and CDLeft - frame.CDLeft < 2 then
                    return
                end
            end
        end

        frame.CDLeft = CDLeft
    elseif frame.initialized then
        return
    end

    if childSpells[spellID] then
        if not target then
            self:setTarget(frame, self:getTarget(playerName, childSpells[spellID]))
        end
        self:removeCooldownFrames(playerName, childSpells[spellID])
        -- MD/ToT: the waiting initial cast is over, it must not come back after /reload
        if effectInitialCasts[spellID] and not testMode then
            table.wipe(self.db.global.CDs[playerName][childSpells[spellID]])
        end
    end

    frame.CDLeft = CDLeft or frame.CDLeft
    frame.CDReady = GetTime() + frame.CDLeft
    frame.isRemote = isRemote
    frame.CD = self:getSpellCooldown(frame)
    if frame.CD < frame.CDLeft then
        frame.CD = frame.CDLeft
    end

    if not testMode then
        self.db.global.CDs[playerName][spellID].timestamp = frame.CDLeft > 0 and (time() + frame.CDLeft) or nil
    end

    if frame.CDLeft > 0 then
        frame.timerFontString:SetText(formatTime(frame.CDLeft))

        -- counted down by the shared ticker (TickCooldowns)
        frame.ticking = true
        if freshCast and self:HasActiveTalent(frame) and not self:MissedJustNow(playerName, spellID) then
            self:StartActive(frame)
        end
    elseif not self:getSpellAlwaysShow(spellID) then
        self:removeCooldownFrames(playerName, spellID, true)
        self:repositionFrames(self:getSpellGroup(spellID))
        return
    else
        frame.timerFontString:SetText("R")
    end

    self:updateCooldownBarProgress(frame)

    self:sortFrames(self:getSpellGroup(spellID))

    self:setTimerColor(frame)

    frame.initialized = true
end

-- Counts down every running bar once per second (one timer instead of one per bar).
-- Walks each group backwards, so a bar that expires and is removed never makes the loop skip another.
function HomeCheck:TickCooldowns()
    local now = GetTime()
    for i = 1, #self.groups do
        local frames = self.groups[i].CooldownFrames
        for j = #frames, 1, -1 do
            local frame = frames[j]
            if frame and frame.ticking then
                frame.CDLeft = frame.CDReady - now

                if frame.CDLeft <= 0 then
                    frame.ticking = nil
                    local playerName, spellID = frame.playerName, frame.spellID
                    table.wipe(self.db.global.CDs[playerName][spellID])
                    if not self:getSpellAlwaysShow(spellID) then
                        self:removeCooldownFrames(playerName, spellID)
                        self:repositionFrames(self:getSpellGroup(spellID))
                    else
                        frame.CDLeft = 0
                        frame.timerFontString:SetText("R")
                        self:setTimerColor(frame)
                        self:updateCooldownBarProgress(frame)
                    end
                else
                    if frame.timerText ~= floor(frame.CDLeft) then
                        frame.timerText = floor(frame.CDLeft)
                        frame.timerFontString:SetText(formatTime(frame.CDLeft))
                        self:setTimerColor(frame)
                    end
                    self:updateCooldownBarProgress(frame)
                end
            end
        end
    end

    if self.sortPending then
        -- somebody died or came back during this round
        self:sortFrames()
    end
end

-- ============================================================================
-- Active effect display: how long a cast spell (e.g. Shield Wall) is still ACTIVE,
-- shown on top of its cooldown bar. Per frame group: Off / Spiral / Strip / Spiral + strip,
-- plus optional seconds on the icon. Duration comes from "duration" in Spells.lua and is
-- corrected by the real buff (UnitBuff) and ended early by SPELL_AURA_REMOVED.
-- Cost: "Off" does nothing. The spiral is drawn by the game itself (no addon code runs).
-- Strip/seconds use one small updater that only runs while such an effect is active.
-- ============================================================================
local activeFrames = {}
local activeDriver = CreateFrame("Frame")
activeDriver:Hide()
local activeElapsed = 0
activeDriver:SetScript("OnUpdate", function(driver, elapsed)
    activeElapsed = activeElapsed + elapsed
    if activeElapsed < 0.05 then
        return
    end
    activeElapsed = 0
    local any = false
    for frame in pairs(activeFrames) do
        HomeCheck:UpdateActiveFrame(frame)
        any = true
    end
    if not any or not next(activeFrames) then
        driver:Hide()
    end
end)

-- some effects need a talent (e.g. Improved Lay on Hands): "activeTalent = {tab, index}" in Spells.lua
function HomeCheck:HasActiveTalent(frame)
    local need = self.spells[frame.spellID] and self.spells[frame.spellID].activeTalent
    if not need then
        return true
    end
    return (self:GetTalentPoints(frame.playerName, need[1], need[2]) or 0) > 0
end

-- immune, resisted, evaded ...: the debuff/buff never landed, so there is nothing active to show
function HomeCheck:ActiveMissed(caster, spellID, dest)
    if not spellID or not self.spells[spellID] or not self.spells[spellID].duration then
        return
    end
    recentMisses[caster .. ":" .. spellID] = GetTime()
    local frame = self:getCooldownFrame(caster, spellID)
    if frame and frame.activeEnd and (not frame.target or frame.target == dest) then
        self:EndActive(frame)
    end
end

function HomeCheck:MissedJustNow(caster, spellID)
    local missed = recentMisses[caster .. ":" .. spellID]
    return missed and GetTime() - missed < 0.5
end

-- per spell: "Show active duration" in the spell options (default on)
function HomeCheck:isActiveEnabledForSpell(spellID)
    local spellProfile = self.db.profile.spells[spellID]
    return not spellProfile or spellProfile.activeDuration ~= false
end

-- applied/removed buff that belongs to a tracked spell under another name
function HomeCheck:ActiveAuraEvent(combatEvent, caster, trackedID, auraName, dest)
    local frame = self:getCooldownFrame(caster, trackedID)
    if not frame then
        return
    end
    if combatEvent == "SPELL_AURA_APPLIED" then
        -- the buff itself proves the talent, so this starts the display even without talent data
        local _, _, _, _, _, duration, expires = UnitBuff(dest or caster, auraName)
        if duration and duration > 0 and expires and expires > GetTime() then
            self:StartActive(frame, duration, expires)
        elseif not frame.activeEnd then
            self:StartActive(frame)
        end
    elseif frame.activeEnd and (dest == caster or (dest and dest == frame.target)) then
        self:EndActive(frame)
    end
end

function HomeCheck:StartActive(frame, duration, expires)
    local spell = self.spells[frame.spellID]
    if not duration and spell and spell.pvpDuration and self.castOnPlayer then
        duration = spell.pvpDuration
    end
    duration = duration or (spell and spell.duration)
    if not duration or duration <= 0 then
        return
    end
    frame.activeDur = duration
    frame.activeEnd = expires or (GetTime() + duration)
    self:ApplyActiveVisuals(frame)
end

function HomeCheck:EndActive(frame)
    frame.activeEnd, frame.activeDur = nil, nil
    self:ApplyActiveVisuals(frame)
end

-- the real buff tells the exact duration (talents, glyphs); called on SPELL_AURA_APPLIED
function HomeCheck:RefineActive(caster, spellID, dest)
    if not spellID or not self.spells[spellID] or not self.spells[spellID].duration or self.spells[spellID].activeFixed then
        return
    end
    local frame = self:getCooldownFrame(caster, spellID)
    if not frame or not frame.activeEnd or not dest then
        return
    end
    -- buffs on friends; debuffs (stun, incapacitate) can only be read on group members
    local spellName = GetSpellInfo(spellID)
    local _, _, _, _, _, duration, expires = UnitBuff(dest, spellName)
    if not duration then
        _, _, _, _, _, duration, expires = UnitDebuff(dest, spellName)
    end
    if duration and duration > 0 and expires and expires > GetTime() then
        self:StartActive(frame, duration, expires)
    end
end

-- buff gone early (consumed, cancelled, dispelled, caster/target died)
function HomeCheck:AuraRemoved(caster, spellID, dest)
    if not spellID or not self.spells[spellID] or not self.spells[spellID].duration or self.spells[spellID].activeFixed then
        return
    end
    local frame = self:getCooldownFrame(caster, spellID)
    if frame and frame.activeEnd and (dest == caster or (dest and dest == frame.target)) then
        self:EndActive(frame)
    end
end

-- Misdirection / Tricks of the Trade: the buff of the initial cast ended (used on the first attack,
-- cancelled, expired, caster died). The game starts the 30 sec cooldown right now.
function HomeCheck:InitialCastEnded(caster, spellID)
    local effectID = initialCastEffects[spellID]
    if not effectID then
        return
    end
    local now = GetTime()
    -- cast again just now (after Readiness): the removal belongs to the previous buff
    local initial = self:getCooldownFrame(caster, spellID)
    if initial and initial.CDLeft > 0 and initial.CDReady and initial.CD and now - (initial.CDReady - initial.CD) < 1 then
        return
    end
    -- the first attack applied 35079 / 59628 at the same moment and has started the bar already
    local effect = self:getCooldownFrame(caster, effectID)
    if effect and effect.CDLeft > 0 and effect.CDReady and effect.CD and now - (effect.CDReady - effect.CD) < 1 then
        return
    end
    self:setCooldown(effectID, caster, true)
end

function HomeCheck:ApplyActiveVisuals(frame)
    local active = frame.activeEnd and frame.activeEnd > GetTime() and self:isActiveEnabledForSpell(frame.spellID)
    local style = active and self:getIPropBySpellId(frame.spellID, "activeStyle") or "off"
    local showSpiral = style == "spiral" or style == "both"
    local showStrip = style == "strip" or style == "both"
    local showNumber = active and self:getIPropBySpellId(frame.spellID, "activeNumber")

    if showSpiral then
        if not frame.activeSpiral then
            frame.activeSpiral = CreateFrame("Cooldown", nil, frame)
            frame.activeSpiral:SetAllPoints(frame.icon)
            frame.activeSpiral.noCooldownCount = true -- OmniCC: no extra numbers on this spiral
        end
        frame.activeSpiral:Show()
        frame.activeSpiral:SetCooldown(frame.activeEnd - frame.activeDur, frame.activeDur)
    elseif frame.activeSpiral then
        frame.activeSpiral:SetCooldown(0, 0)
        frame.activeSpiral:Hide()
    end

    if showStrip then
        if not frame.activeStrip then
            frame.activeStrip = frame.bar:CreateTexture(nil, "OVERLAY")
            frame.activeStrip:SetTexture("Interface\\Buttons\\WHITE8X8")
            frame.activeStrip:SetVertexColor(0.49, 1, 0.49, 0.9)
            frame.activeStrip:SetPoint("BOTTOMLEFT", frame.bar, "BOTTOMLEFT")
        end
        frame.activeStrip:SetHeight(math.max(2, floor((frame:GetHeight() or 14) * 0.15 + 0.5)))
        frame.activeStrip:Show()
    elseif frame.activeStrip then
        frame.activeStrip:Hide()
    end

    if showNumber then
        if not frame.activeOverlay then
            -- own frame level so the seconds stay above the spiral
            frame.activeOverlay = CreateFrame("Frame", nil, frame)
            frame.activeOverlay:SetAllPoints(frame.icon)
            frame.activeNumber = frame.activeOverlay:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
            frame.activeNumber:SetPoint("CENTER", frame.activeOverlay, "CENTER", 0, 0)
            frame.activeNumber:SetTextColor(0.49, 1, 0.49, 1)
        end
        frame.activeOverlay:SetFrameLevel(frame:GetFrameLevel() + 5)
        local font = frame.activeNumber:GetFont()
        frame.activeNumber:SetFont(font, math.max(8, floor((frame:GetHeight() or 14) * 0.65)), "OUTLINE")
        frame.activeNumberValue = nil
        frame.activeOverlay:Show()
    elseif frame.activeOverlay then
        frame.activeOverlay:Hide()
    end

    -- the spiral animates by itself; only strip and seconds need the updater
    if showStrip or showNumber then
        activeFrames[frame] = true
        self:UpdateActiveFrame(frame)
        activeDriver:Show()
    else
        activeFrames[frame] = nil
    end
end

function HomeCheck:UpdateActiveFrame(frame)
    local left = frame.activeEnd and (frame.activeEnd - GetTime()) or 0
    if left <= 0 then
        self:EndActive(frame)
        return
    end
    if frame.activeStrip and frame.activeStrip:IsShown() then
        local width = (frame.bar:GetWidth() or 0) * left / frame.activeDur
        frame.activeStrip:SetWidth(width > 1 and width or 1)
    end
    if frame.activeOverlay and frame.activeOverlay:IsShown() then
        local seconds = math.ceil(left)
        if frame.activeNumberValue ~= seconds then
            frame.activeNumberValue = seconds
            frame.activeNumber:SetText(seconds)
        end
    end
end

-- re-apply after an option change (style / seconds) for every bar of the affected groups
function HomeCheck:RefreshActiveVisuals(groupIndex)
    for j = 1, #self.groups do
        if j == groupIndex or self.db.profile[j].inherit == groupIndex then
            for k = 1, #self.groups[j].CooldownFrames do
                self:ApplyActiveVisuals(self.groups[j].CooldownFrames[k])
            end
        end
    end
end

function HomeCheck:getCooldownFrame(playerName, spellID)
    local group = self:getGroup(self:getSpellGroup(spellID))
    for i = 1, #group.CooldownFrames do
        if group.CooldownFrames[i].playerName == playerName and group.CooldownFrames[i].spellID == spellID then
            return group.CooldownFrames[i]
        end
    end
end

function HomeCheck:createCooldownFrame(playerName, spellID, testMode)
    local frame = self:getCooldownFrame(playerName, spellID)

    if frame then
        return frame
    end

    local group = self:getGroup(self:getSpellGroup(spellID))
    frame = table.remove(framePool)
    if frame then
        -- reused bar: forget everything the previous cooldown left behind
        frame.target = nil
        frame.targetFontString:SetText("")
        frame.timerFontString:SetText("")
        frame.timerText = nil
        frame.inRange = nil
        frame.barColorState, frame.barColorOpacity, frame.barColorClass = nil, nil, nil
        frame.timerColorState = nil
        frame.initialized = nil
        frame.isRemote = nil
        frame.CDReady = nil
        frame.ticking = nil
        frame.lastClick = nil
        frame.barWidth, frame.deadFull, frame.testDead, frame.sortDead = nil, nil, nil, nil
        frame.posY, frame.posGroup = nil, nil
        self:HideSkull(frame)
        frame:SetParent(group)
        frame:Show()
    else
        frame = CreateFrame("Frame", nil, group)

        frame.icon = frame:CreateTexture(nil, "OVERLAY")
        frame.icon:SetPoint("LEFT")

        frame.bar = CreateFrame("Frame", nil, frame)
        frame.bar:SetPoint("TOPLEFT", frame.icon, "TOPRIGHT")
        frame.bar:SetPoint("BOTTOMRIGHT")

        frame.bar.active = frame.bar:CreateTexture(nil, "ARTWORK")
        frame.bar.active:SetPoint("LEFT")
        frame.bar.inactive = frame.bar:CreateTexture(nil, "ARTWORK")
        frame.bar.inactive:SetPoint("RIGHT")
        frame.bar.inactive:SetPoint("LEFT", frame.bar.active, "RIGHT")

        frame.playerNameFontString = frame.bar:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        frame.playerNameFontString:SetTextColor(1, 1, 1, 1)

        frame.targetFontString = frame.bar:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        frame.targetFontString:SetPoint("LEFT", frame.playerNameFontString, "RIGHT", 1, 0)

        frame.timerFontString = frame.bar:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    end

    frame.playerName = playerName
    frame.spellID = spellID
    frame.CDLeft = 0
    frame.class = self.spells[spellID].class
    if not frame.class then
        frame.class = testMode and select(2, UnitClass("player")) or select(2, UnitClass(playerName))
    end
    frame.CD = self:getSpellCooldown(frame)
    frame.testMode = testMode

    frame.icon:SetTexture(select(3, GetSpellInfo(spellID)))
    frame.playerNameFontString:SetText(frame.playerName)

    self:updateRange(frame)

    self:applyGroupSettings(frame)

    -- a reused bar may still carry the click handler of the old setting
    self:EnableMouse(frame, not self.db.global.link)

    table.insert(group.CooldownFrames, frame)
    
    if HomeCheck.addonHidden then
        frame:Hide()
    end

    self:updateFramesVisibility(self:getSpellGroup(spellID))
    return frame
end

function HomeCheck:EnableMouse(frame, disable)
    if disable then
        frame:SetScript("OnMouseDown", nil)
        frame:EnableMouse(false)
    else
        frame:SetScript("OnMouseDown", function(self, button)
            if button == "LeftButton" then 
                if IsShiftKeyDown() then
                    local message = self.playerName .. " " .. (GetSpellLink(self.spellID))
                    if self.CDLeft <= 0 then
                        message = message .. " READY"
                    else
                        if self.target then
                            message = message .. " (" .. self.target .. ")"
                        end
                        message = message .. " " .. date("!%M:%S", self.CDLeft)
                    end
                    ChatThrottleLib:SendChatMessage("NORMAL", "HomeCheck", message, (UnitInRaid("player") and "RAID") or "PARTY")
                else
                    -- DOPPELKLICK LOGIK
                    local currentTime = GetTime()
                    if self.lastClick and (currentTime - self.lastClick) < 0.5 then
                        local message = "Use " .. (GetSpellLink(self.spellID)) .. " please!"
                        ChatThrottleLib:SendChatMessage("NORMAL", "HomeCheck", message, "WHISPER", nil, self.playerName)
                        self.lastClick = 0 -- Reset nach Erfolg
                    else
                        self.lastClick = currentTime -- Erster Klick Zeit merken
                    end
                end
            end
        end)
        frame:EnableMouse(true)
    end
end


function HomeCheck:repositionFrames(groupIndex)
    if not groupIndex then
        for i = 1, #self.groups do
            self:repositionFrames(i)
        end
        return
    end
    local titleBarHeight = 0
    if self:getIProp(groupIndex, "showTitleBar") and self.groups[groupIndex].titleBar and self.groups[groupIndex].titleBar:IsShown() then
        titleBarHeight = self:getIProp(groupIndex, "titleBarHeight")
    end
    local group = self.groups[groupIndex]
    local step = self:getIProp(groupIndex, "iconSize") + self:getIProp(groupIndex, "padding")
    for j = 1, #group.CooldownFrames do
        local frame = group.CooldownFrames[j]
        local y = -titleBarHeight - step * (j - 1)
        -- re-anchor only bars whose place (or window) really changed
        if frame.posY ~= y or frame.posGroup ~= group then
            frame:SetPoint("TOPLEFT", 0, y)
            frame.posY, frame.posGroup = y, group
        end
    end
end

function HomeCheck:loadProfile()
    for i = 1, #self.groups do
        self.groups[i].anchor:ClearAllPoints()
        self.groups[i].anchor:SetPoint(self.db.profile[i].pos.point, self.db.profile[i].pos.relativeTo, self.db.profile[i].pos.relativePoint, self.db.profile[i].pos.xOfs, self.db.profile[i].pos.yOfs)
        for j = 1, #self.groups[i].CooldownFrames do
            if i ~= self:getSpellGroup(self.groups[i].CooldownFrames[j].spellID) then
                self:moveFrameToGroup(self.groups[i].CooldownFrames[j].spellID, i, self:getSpellGroup(self.groups[i].CooldownFrames[j].spellID))
            else
                self:applyGroupSettings(self.groups[i].CooldownFrames[j])
            end
        end
    end
    self:updateRaidCooldowns()
    self:sortFrames()
end

function HomeCheck:removeCooldownFrames(playerName, spellID, onlyWhenReady, startGroup, startIndex, testMode)
    if spellID then
        startGroup = self:getSpellGroup(spellID)
    end
    for i = startGroup or 1, #self.groups do
        for j = startIndex or 1, #self.groups[i].CooldownFrames do
            if (
                    self.groups[i].CooldownFrames[j].playerName == playerName
                            and (not spellID or self.groups[i].CooldownFrames[j].spellID == spellID)
                            and (not onlyWhenReady or self.groups[i].CooldownFrames[j].CDLeft <= 0)
            ) or (
                    testMode and self.groups[i].CooldownFrames[j].testMode
            ) then
                local released = table.remove(self.groups[i].CooldownFrames, j)
                released:Hide()
                released.ticking = nil
                if released.activeEnd then
                    self:EndActive(released)
                end
                framePool[#framePool + 1] = released
                self:updateFramesVisibility(i)
                if spellID then
                    break
                end
                return self:removeCooldownFrames(playerName, spellID, onlyWhenReady, i, j, testMode)
            end
        end

        if startIndex then
            -- reset start frame index when we proceed to next frames group
            startIndex = nil
        end
    end
end

function HomeCheck:updateRaidRoster(instant, startGroup, startIndex)
    if not instant then
        if updateRaidRosterScheduleTimer then
            -- update is scheduled
            return
        end

        if updateRaidRosterTimestamp and time() - updateRaidRosterTimestamp < updateRaidRosterCooldown then
            -- update is on cooldown
            updateRaidRosterScheduleTimer = self:ScheduleTimer(function()
                updateRaidRosterScheduleTimer = nil
                self:updateRaidRoster()
            end, updateRaidRosterCooldown)
            return
        end
    end

    for i = startGroup or 1, #self.groups do
        for j = startIndex or 1, #self.groups[i].CooldownFrames do
            if not UnitInRaid(self.groups[i].CooldownFrames[j].playerName) and not UnitInParty(self.groups[i].CooldownFrames[j].playerName) or not UnitIsConnected(self.groups[i].CooldownFrames[j].playerName) then
                self:removeCooldownFrames(self.groups[i].CooldownFrames[j].playerName)
                return self:updateRaidRoster(true, i, j)
            end
        end
    end
    self:updateRaidCooldowns()
    updateRaidRosterTimestamp = time()
end

function HomeCheck:updateRaidCooldowns()
    if GetNumRaidMembers() > 0 then
        for i = 1, 40 do
            local playerName, _, _, _, _, class, _, online, isDead = GetRaidRosterInfo(i)
            if isDead then
                self.deadUnits[playerName] = true
            end
            if playerName and online then
                self:refreshPlayerCooldowns(playerName, class)
            end
        end
    else
        self:refreshPlayerCooldowns((UnitName("player")))
        for i = 1, GetNumPartyMembers() do
            if UnitIsConnected("party" .. i) then
                self:refreshPlayerCooldowns((UnitName("party" .. i)))
            end
        end
    end
    self:repositionFrames()
    self:sortFrames()
end

function HomeCheck:refreshPlayerCooldowns(playerName, class)
    local _, pClass = UnitClass(playerName)
    if not pClass then pClass = class end

    -- role and talents belong to the player, not to the spell: read them once per player
    local unitRole = self.LibGroupTalents:GetUnitRole(playerName)
    local pointsHeal = self:GetTalentPoints(playerName, 1, 8) or 0
    local pointsProt = self:GetTalentPoints(playerName, 2, 13) or 0
    local pointsWotN = self:GetTalentPoints(playerName, 1, 24) or 0
    local pointsImpFrost = self:GetTalentPoints(playerName, 2, 21) or 0
    local pointsWarrior = self:GetTalentPoints(playerName, 3, 17) or 0
    local pointsNatReact = self:GetTalentPoints(playerName, 2, 16) or 0

    for spellID, spellConfig in pairs(self.spells) do
        if not spellConfig.class or spellConfig.class == pClass then
            local spellProfile = self.db.profile.spells[spellID]

            local canShow = false

            if spellProfile and self:isSpellEnabled(spellID) and self:UnitHasAbility(playerName, spellID) then
                canShow = true 

                if spellProfile.tanksonly then
                    if spellID == 48792 or spellID == 48707 then
                        if unitRole ~= "tank" and pointsWotN == 0 and pointsImpFrost == 0 then
                            canShow = false
                        end
                    elseif spellID == 51271 then
                        if unitRole ~= "tank" and pointsWotN == 0 and pointsImpFrost == 0 then
                            canShow = false
                        end
                    elseif spellID == 498 then
                        if unitRole ~= "tank" and pointsProt == 0 then
                            canShow = false
                        end
                    elseif spellID == 871 then
                        if unitRole ~= "tank" and pointsWarrior == 0 then
                            canShow = false
                        end
                    elseif spellID == 22812 then
                        if unitRole ~= "tank" or pointsNatReact == 0 then
                            canShow = false
                        end
                    elseif spellID == 61336 then
                        if unitRole ~= "tank" or pointsNatReact == 0 then
                            canShow = false
                        end
                    elseif unitRole ~= "tank" then
                        canShow = false
                    end
                end

                if spellProfile.improvedloh and spellID == 48788 then
                    if pointsHeal == 0 then
                        canShow = false
                    end
                end

                if self.db.global.selfignore and playerName == UnitName("player") then
                    canShow = false
                end
            end

            if canShow then
                if not spellConfig.parent then self:setCooldown(spellID, playerName) end
            else
                self:removeCooldownFrames(playerName, spellID)
            end
        end
    end
end



function HomeCheck:UnitHasAbility(playerName, spellID)
    if self.spells[spellID].parent then
        spellID = self.spells[spellID].parent
    end

    if self.spells[spellID].trinket then
        return self:UnitTrinketEquipped(playerName, self.spells[spellID].trinket)
    end

    if self.spells[spellID].race then
        local _, playerRace = UnitRace(playerName)
        if playerRace ~= self.spells[spellID].race then
            return false
        end
    end

    -- using UnitHasTalent() as GetTalentInfo() does not return correct value right after respec
    return not self.spells[spellID].talentTab or not self.spells[spellID].talentIndex or self.LibGroupTalents:UnitHasTalent(playerName, (GetSpellInfo(spellID)))
end

function HomeCheck:saveFramePosition(groupIndex)
    local point, relativeTo, relativePoint, xOfs, yOfs = self.groups[groupIndex].anchor:GetPoint(0)
    self.db.profile[groupIndex].pos = {
        point = point,
        relativeTo = relativeTo and relativeTo:GetName(),
        relativePoint = relativePoint,
        xOfs = xOfs,
        yOfs = yOfs
    }
end

function HomeCheck:Readiness(hunterName)
    if ReadinessTimestamp[hunterName] and time() - ReadinessTimestamp[hunterName] < 100 then
        return
    end
    -- set first: resetting the bars below must never start another Readiness
    ReadinessTimestamp[hunterName] = time()

    local refreshSpellIDs = {}
    for i = 1, #self.groups do
        for j = 1, #self.groups[i].CooldownFrames do
            local spellID = self.groups[i].CooldownFrames[j].spellID
            -- every bar of the hunter, Misdirection in both forms (34477 and 35079) too:
            -- Readiness resets MD in the game ("MD, Readiness, MD again"). Only the Readiness bar itself stays.
            if self.groups[i].CooldownFrames[j].playerName == hunterName and spellID ~= 23989 then
                table.insert(refreshSpellIDs, self.groups[i].CooldownFrames[j].spellID)
            end
        end
    end

    for _, spellID in ipairs(refreshSpellIDs) do
        self:setCooldown(spellID, hunterName, 0)
    end
end

function HomeCheck:GSProc(targetName)
    local spellGroup = self:getSpellGroup(47788)
    for i = #self.groups[spellGroup].CooldownFrames, 1, -1 do
        if self.groups[spellGroup].CooldownFrames[i].spellID == 47788
                and self.groups[spellGroup].CooldownFrames[i].target == targetName
                and self.groups[spellGroup].CooldownFrames[i].CDLeft > 0 then
            self:setCooldown(47788, self.groups[spellGroup].CooldownFrames[i].playerName, 180)
            break
        end
    end
end

-- settings of the group being sorted (read once per sort instead of once per comparison)
local sortUngroup, sortDeadMode, sortByCooldown

function HomeCheck:sortFrames(groupIndex)
    if not groupIndex then
        self.sortPending = nil
        for i = 1, #self.groups do
            self:sortFrames(i)
        end
        return
    end

    local frames = self.groups[groupIndex].CooldownFrames
    local count = #frames
    if count > 1 then
        sortUngroup = self:getIProp(groupIndex, "rangeUngroup")
        sortDeadMode = self:getIProp(groupIndex, "deadSort") or "bottom"
        sortByCooldown = self:getIProp(groupIndex, "sortByCD") ~= false
        -- values of every bar once, the comparison below runs up to count * count / 2 times
        local spellProfiles = self.db.profile.spells
        for j = 1, count do
            local frame = frames[j]
            local key = self.spells[frame.spellID].parent or frame.spellID
            frame.sortKey = key
            frame.sortPriority = spellProfiles[key].priority
            frame.sortDead = self:IsFrameDead(frame)
        end

        for j = 1, count - 1 do
            for k = j + 1, count do
                if self:cooldownSorter(frames[j], frames[k]) then
                    frames[j], frames[k] = frames[k], frames[j]
                end
            end
        end
    end
    self:repositionFrames(groupIndex)
end

---cooldownSorter (uses the values prepared by sortFrames)
---@param frame1 table cooldown frame to be moved
---@param frame2 table cooldown frame to compare against
---@return boolean true if frame1 should be below frame2
function HomeCheck:cooldownSorter(frame1, frame2)
    local isDead1, isDead2 = frame1.sortDead, frame2.sortDead

    -- dead players: to the bottom (default), to the top, or keep their normal place ("none")
    if isDead1 ~= isDead2 and sortDeadMode ~= "none" then
        if sortDeadMode == "top" then
            return isDead2
        end
        return isDead1
    end

    -- "Ungroup" on: players out of range go below the players in range.
    -- Off (default): range never moves a bar, "Dim out" only changes the colour.
    if sortUngroup then
        local range1, range2 = frame1.inRange, frame2.inRange
        if sortDeadMode == "none" and (isDead1 or isDead2) then
            -- "keep normal place": the (unknown) range of a dead player does not move his bar either
            range1, range2 = 0, 0
        end
        if range1 < range2 then
            return true
        elseif range1 > range2 then
            return
        end
    end

    local spellId1, spellId2 = frame1.sortKey, frame2.sortKey

    local priority1, priority2 = frame1.sortPriority, frame2.sortPriority
    if priority1 < priority2 then
        return true
    elseif spellId1 == spellId2 then
        if sortByCooldown then
            -- "Ready bars on top" (default): ready first, then by time left
            if frame1.CDLeft > frame2.CDLeft then
                return true
            end
        elseif frame1.playerName ~= frame2.playerName then
            -- fixed order by player name, ready or on cooldown
            return frame1.playerName > frame2.playerName
        elseif frame1.spellID > frame2.spellID then
            return true
        end
    elseif priority1 == priority2 and spellId1 < spellId2 then
        return true
    end
end

function HomeCheck:getGroup(i)
    i = i or 1
    if self.groups[i] then
        return self.groups[i]
    end
    local frame = CreateFrame("Frame", nil, UIParent)
    frame:SetFrameStrata("MEDIUM")
    frame:ClearAllPoints()

    frame.anchor = CreateFrame("Frame", nil, frame)
    frame.anchor:SetClampedToScreen(true)
    frame.anchor:SetSize(20, 20)
    frame.anchor:SetPoint(self.db.profile[i].pos.point, self.db.profile[i].pos.relativeTo, self.db.profile[i].pos.relativePoint, self.db.profile[i].pos.xOfs, self.db.profile[i].pos.yOfs)
    frame.anchor:SetFrameStrata("HIGH")
    frame.anchor:SetMovable(true)
    frame.anchor:RegisterForDrag("LeftButton")
    frame.anchor:SetScript("OnDragStart", function(s) s:StartMoving() end)
    frame.anchor:SetScript("OnDragStop", function(s)
        s:StopMovingOrSizing()
        self:saveFramePosition(i)
    end)
    frame.anchor:EnableMouse(true)

    frame:SetAllPoints(frame.anchor)

    -- Create title bar
    frame.titleBar = CreateFrame("Frame", nil, frame)
    frame.titleBar:SetHeight(self:getIProp(i, "titleBarHeight"))
    frame.titleBar:SetWidth(self:getIProp(i, "frameWidth"))
    frame.titleBar:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, 0)

    -- Enable dragging on title bar
    frame.titleBar:EnableMouse(true)
    frame.titleBar:RegisterForDrag("LeftButton")
    frame.titleBar:SetScript("OnDragStart", function() frame.anchor:StartMoving() end)
    frame.titleBar:SetScript("OnDragStop", function()
        frame.anchor:StopMovingOrSizing()
        self:saveFramePosition(i)
    end)

    -- Title background
    frame.titleBar.bg = frame.titleBar:CreateTexture(nil, "BACKGROUND")
    frame.titleBar.bg:SetAllPoints(frame.titleBar)
    frame.titleBar.bg:SetTexture("Interface\\ChatFrame\\ChatFrameBackground")
    local bgColor = self:getIProp(i, "titleBackgroundColor")
    frame.titleBar.bg:SetVertexColor(bgColor[1], bgColor[2], bgColor[3], bgColor[4])

    -- Title text
    frame.titleBar.text = frame.titleBar:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    frame.titleBar.text:SetPoint("LEFT", frame.titleBar, "LEFT", 5, 0)
    frame.titleBar.text:SetJustifyH("LEFT")
    local titleText = self:getIProp(i, "titleText")
    local displayText = (titleText and titleText ~= "") and titleText or ("Group " .. i)
    frame.titleBar.text:SetText(displayText)
    frame.titleBar.text:SetTextColor(1, 1, 1, 1)
    local font, size = frame.titleBar.text:GetFont()
    frame.titleBar.text:SetFont(font, self:getIProp(i, "titleFontSize") or size)


    if not frame.refreshBtn then
        frame.refreshBtn = CreateFrame("Button", nil, frame.titleBar)
        frame.refreshBtn:SetSize(16, 16)
        frame.refreshBtn:SetPoint("RIGHT", frame.titleBar, "RIGHT", -5, 0)
        frame.refreshBtn:SetFrameLevel(frame.titleBar:GetFrameLevel() + 10)
        
        frame.refreshBtn:SetNormalTexture("Interface\\Buttons\\UI-GroupLoot-Pass-Up")
        frame.refreshBtn:SetPushedTexture("Interface\\Buttons\\UI-GroupLoot-Pass-Down")
        frame.refreshBtn:SetHighlightTexture("Interface\\Buttons\\UI-Common-MouseHilight", "ADD")
        
        frame.refreshBtn:SetScript("OnClick", function()

            local lohProfile = self.db.profile.spells[48788]
            
            if lohProfile then
                lohProfile.enable = false
                self:removeCooldownFrames(UnitName("player"), 48788)
                
                lohProfile.enable = true
                self:refreshPlayerCooldowns(UnitName("player"))
                
                print("|cffff0000[HomeCheck]|r LoH time has been corrected & Tanks-only frames resetted!")
            end
        end)
        
        frame.refreshBtn:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:SetText("Dual Spec: Fix own LoH time & Tank-only cds")
            GameTooltip:AddLine("Fix: Sync own LoH and reset Tank-only frames after changing talents via Dual Spec.", 1, 1, 1, true)
            GameTooltip:Show()
        end)
        frame.refreshBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)
    end

    if i == 1 and not frame.toggleBtn then
        frame.toggleBtn = CreateFrame("Button", nil, frame.titleBar)
        frame.toggleBtn:SetSize(16, 16)
        frame.toggleBtn:SetPoint("RIGHT", frame.refreshBtn, "LEFT", -5, 0)
        frame.toggleBtn:SetFrameLevel(frame.titleBar:GetFrameLevel() + 10)
        
        frame.toggleBtn:SetNormalTexture("Interface\\Buttons\\UI-SpellbookIcon-PrevPage-Up")
        frame.toggleBtn:SetPushedTexture("Interface\\Buttons\\UI-SpellbookIcon-PrevPage-Down")
        frame.toggleBtn:SetHighlightTexture("Interface\\Buttons\\UI-Common-MouseHilight", "ADD")
        
        frame.toggleBtn.addonHidden = false
        
        frame.toggleBtn:SetScript("OnClick", function(self)
            HomeCheck.addonHidden = not HomeCheck.addonHidden

            if HomeCheck.addonHidden then
                for g = 1, #HomeCheck.groups do
                    if HomeCheck.groups[g] and HomeCheck.groups[g].CooldownFrames and #HomeCheck.groups[g].CooldownFrames > 0 then
                        if g == 1 then
                            for f = 1, #HomeCheck.groups[g].CooldownFrames do
                                HomeCheck.groups[g].CooldownFrames[f]:Hide()
                            end
                        else
                            HomeCheck.groups[g]:Hide()
                        end
                    end
                end
                self:SetNormalTexture("Interface\\Buttons\\UI-SpellbookIcon-NextPage-Up")
                self:SetPushedTexture("Interface\\Buttons\\UI-SpellbookIcon-NextPage-Down")
            else
                for g = 1, #HomeCheck.groups do
                    if HomeCheck.groups[g] and HomeCheck.groups[g].CooldownFrames then
                        if #HomeCheck.groups[g].CooldownFrames > 0 or g == 1 then
                            if HomeCheck.db.profile[g].showTitleBar then
                                HomeCheck.groups[g]:Show()
                            end
                            for f = 1, #HomeCheck.groups[g].CooldownFrames do
                                HomeCheck.groups[g].CooldownFrames[f]:Show()
                            end
                        end
                    end
                end
                if HomeCheck.repositionFrames then
                    HomeCheck:repositionFrames()
                end
                self:SetNormalTexture("Interface\\Buttons\\UI-SpellbookIcon-PrevPage-Up")
                self:SetPushedTexture("Interface\\Buttons\\UI-SpellbookIcon-PrevPage-Down")
            end
        end)
        
        frame.toggleBtn:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:SetText("Toggle Addon Visibility")
            GameTooltip:AddLine("Click to hide or show all active cooldown frames.", 1, 1, 1, true)
            GameTooltip:Show()
        end)
        frame.toggleBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)
    end

    if self:getIProp(i, "showTitleBar") then
        frame.titleBar:Show()
    else
        frame.titleBar:Hide()
    end

    frame.CooldownFrames = {}
    frame:Hide()
    table.insert(self.groups, frame)
    return frame
end

---@param playerName string
---@param spellID number
function HomeCheck:getCDLeft(playerName, spellID)
    for i = 1, #self.groups[self:getSpellGroup(spellID)].CooldownFrames do
        if playerName == self.groups[self:getSpellGroup(spellID)].CooldownFrames[i].playerName
                and spellID == self.groups[self:getSpellGroup(spellID)].CooldownFrames[i].spellID then
            return self.groups[self:getSpellGroup(spellID)].CooldownFrames[i].CDLeft
        end
    end
    return 0
end

function HomeCheck:getTarget(playerName, spellID)
    for i = 1, #self.groups[self:getSpellGroup(spellID)].CooldownFrames do
        if playerName == self.groups[self:getSpellGroup(spellID)].CooldownFrames[i].playerName
                and spellID == self.groups[self:getSpellGroup(spellID)].CooldownFrames[i].spellID then
            return self.groups[self:getSpellGroup(spellID)].CooldownFrames[i].target
        end
    end
end

function HomeCheck:setTarget(frame, target)
    if not target or self.spells[frame.spellID].notarget then
        return
    end
    if self.spells[frame.spellID].noself and target == frame.playerName then
        return
    end
    
 
    local class = select(2, UnitClass(target))
    local color = class and RAID_CLASS_COLORS[class]
    if color then
        frame.targetFontString:SetTextColor(color.r, color.g, color.b, 1)
    else
        -- NPC / unknown: neutral grey (no class uses it), so the colour of a recycled frame never sticks
        frame.targetFontString:SetTextColor(0.6, 0.6, 0.6, 1)
    end


    if target == frame.target then
        return target
    end

    frame.target = target
    self.db.global.CDs[frame.playerName][frame.spellID].target = target
    frame.targetFontString:SetText(target)
    
    return target
end

function HomeCheck:updateRange(frame, noSort)
    -- UnitIsDeadOrGhost returns 1 or nil on 3.3.5, never false: the old "== false" check made
    -- every player count as out of range for sorting, so "Ungroup" never worked in game
    local alive = not self:IsUnitDead(frame.playerName)
    local limit = self:getIPropBySpellId(frame.spellID, "rangeLimit")
    local changed = false

    if not frame.inRange then
        if frame.testMode then
            frame.inRange = (random(1, 100) <= 80) and 1 or 0
        else
            frame.inRange = alive and self:UnitInRange(frame.playerName, limit) and 1 or 0
        end
        changed = true
    elseif not frame.testMode then
        if alive then
            if frame.inRange == 0 and self:UnitInRange(frame.playerName, limit) then
                frame.inRange = 1
                changed = true
            elseif frame.inRange == 1 and not self:UnitInRange(frame.playerName, limit) then
                frame.inRange = 0
                changed = true
            end
        elseif frame.inRange ~= 0 then
            frame.inRange = 0
            changed = true
        end
    end

    -- a range change only changes the order of the bar's own window
    -- (noSort: the 1.5 sec refresh sorts every window once afterwards)
    if changed and not noSort then
        self:sortFrames(self:getSpellGroup(frame.spellID))
    end

    self:setBarColor(frame)

    if frame.letterFontString and frame.timerFontString then
        if alive then
            frame.letterFontString:SetTextColor(0,1,0,1)
        else
            frame.letterFontString:SetTextColor(1,0,0,1)
        end

        local onCD = frame.cdActive or false
        if alive or onCD then
            frame.timerFontString:SetTextColor(1,1,0,1)
        else
            frame.timerFontString:SetTextColor(1,0,0,1)
        end
    end
end

---@param frame
function HomeCheck:setBarColor(frame)
    local playerClassColor = RAID_CLASS_COLORS[frame.class]
    local isDead = self:IsFrameDead(frame)

    -- "Show cooldown while dead" off: the whole bar is grey while the player is dead
    local deadFull = isDead and not self:getIPropBySpellId(frame.spellID, "deadTrackCD") or false
    if (frame.deadFull or false) ~= deadFull then
        frame.deadFull = deadFull
        self:updateCooldownBarProgress(frame)
    end

    if frame.testMode then
        if isDead then
            -- test mode preview of a dead player
            frame.bar.active:SetVertexColor(0.4, 0.4, 0.4, self:getIPropBySpellId(frame.spellID, "opacity"))
        elseif playerClassColor then
            frame.bar.active:SetVertexColor(playerClassColor.r, playerClassColor.g, playerClassColor.b, self:getIPropBySpellId(frame.spellID, "opacity"))
        end
        return
    end

    local inRange = self:UnitInRange(frame.playerName, self:getIPropBySpellId(frame.spellID, "rangeLimit"))

    local useDimout = self:getIPropBySpellId(frame.spellID, "rangeDimout")

    -- only touch the texture when something actually changed
    local state = isDead and "dead" or ((not useDimout or inRange) and "class" or "dim")
    local opacity = self:getIPropBySpellId(frame.spellID, "opacity")
    if frame.barColorState == state and frame.barColorOpacity == opacity and frame.barColorClass == frame.class then
        return
    end
    frame.barColorState, frame.barColorOpacity, frame.barColorClass = state, opacity, frame.class

    if isDead then

        frame.bar.active:SetVertexColor(0.4, 0.4, 0.4, self:getIPropBySpellId(frame.spellID, "opacity"))
    elseif (not useDimout or inRange) then

        if playerClassColor then
            frame.bar.active:SetVertexColor(playerClassColor.r, playerClassColor.g, playerClassColor.b, self:getIPropBySpellId(frame.spellID, "opacity"))
        end
    else

        frame.bar.active:SetVertexColor(0.2, 0.2, 0.2, self:getIPropBySpellId(frame.spellID, "opacity"))
    end
end


function HomeCheck:setTimerColor(frame)
    if not frame or not frame.timerFontString or not frame.icon then return end


    if frame.testMode then
        local _, _, spellIconPath = GetSpellInfo(frame.spellID or 0)
        frame.icon:SetTexture(spellIconPath or "Interface\\Icons\\INV_Misc_QuestionMark")

        frame.targetFontString:SetText("Test")        

        if frame.testDead then
            -- test mode preview of a dead player (skull position, red timer)
            frame.timerFontString:SetTextColor(1, 0, 0, 1)
            self:ShowSkull(frame, spellIconPath)
        else
            self:HideSkull(frame)
            if frame.timerFontString:GetText() == "R" then
                frame.timerFontString:SetTextColor(0, 1, 0, 1) -- R ist GRÜN
            else
                frame.timerFontString:SetTextColor(0.9, 0.7, 0, 1) -- Zahlen sind GELB
            end
        end
        return
    end

    local isDead = self:IsUnitDead(frame.playerName)
    

    -- only repaint when the state changes (dead / ready / running)
    local state = isDead and "dead" or (frame.CDLeft <= 0 and "ready" or "running")
    if frame.timerColorState == state then
        return
    end
    -- died or came back without a combat log event (revive, release ...): grey bar and
    -- position change together with the skull, not up to 1.5 sec later
    local deadChanged = frame.timerColorState ~= nil and (frame.timerColorState == "dead") ~= isDead
    frame.timerColorState = state

    local _, _, spellIconPath = GetSpellInfo(frame.spellID)

    if isDead then

        frame.timerFontString:SetTextColor(1, 0, 0, 1)
        self:ShowSkull(frame, spellIconPath)
    else
        self:HideSkull(frame)

        if frame.CDLeft <= 0 then
            frame.timerFontString:SetTextColor(0, 1, 0, 1)
        else
            frame.timerFontString:SetTextColor(0.9, 0.7, 0, 1)
        end
        

        if spellIconPath then
            frame.icon:SetTexture(spellIconPath)
        end
    end

    if deadChanged then
        self:setBarColor(frame)
        -- new order after the current update round (not while the ticker walks the list)
        self.sortPending = true
    end
end



-- Talent points: own character via the live Blizzard API (no cache/latency),
-- everybody else via LibGroupTalents.
function HomeCheck:GetTalentPoints(playerName, tab, index)
    if playerName == UnitName("player") then
        return select(5, GetTalentInfo(tab, index)) or 0
    end
    return select(5, self.LibGroupTalents:GetTalentInfo(playerName, tab, index)) or 0
end

function HomeCheck:getSpellCooldown(frame)
    local CDmodifier = 0
    if frame.spellID == 498 or frame.spellID == 642 then
        -- Divine Shield and Divine Protection
        CDmodifier = -30 * (self:GetTalentPoints(frame.playerName, 2, 14) or 0)
    elseif frame.spellID == 10278 then
        -- HoP
        CDmodifier = -60 * (self:GetTalentPoints(frame.playerName, 2, 4) or 0)
    elseif frame.spellID == 48788 then
        -- Lay on Hands
        local pointsLoH = self:GetTalentPoints(frame.playerName, 1, 8) or 0
        CDmodifier = -120 * pointsLoH
        if self:UnitHasGlyph(frame.playerName, 57955) then
            CDmodifier = CDmodifier - 300
        end
    elseif frame.spellID == 21169 then
        -- Reincarnation
        local talentPoints = self:GetTalentPoints(frame.playerName, 3, 3)
        if talentPoints == 1 then
            CDmodifier = -420
        elseif talentPoints == 2 then
            CDmodifier = -900
        end
    elseif frame.spellID == 10308 then
        -- Hammer of Justice
        local talentPoints = self:GetTalentPoints(frame.playerName, 2, 10) or 0        
        if talentPoints == 1 then
            CDmodifier = -10
        elseif talentPoints == 2 then
            CDmodifier = -20
        end
    elseif frame.spellID == 871 then
        -- Shield Wall
        CDmodifier = -30 * (self:GetTalentPoints(frame.playerName, 3, 13) or 0)
        if self:UnitHasGlyph(frame.playerName, 63329) then
            CDmodifier = CDmodifier - 120
        end
    elseif frame.spellID == 12975 then
        -- Last Stand
        if self:UnitHasGlyph(frame.playerName, 58376) then
            CDmodifier = CDmodifier - 60
        end
    elseif frame.spellID == 48447 then
        -- Tranquility
        local talentPoints = self:GetTalentPoints(frame.playerName, 3, 14)
        if talentPoints == 1 then
            CDmodifier = -(self.spells[frame.spellID] and self.spells[frame.spellID].cd or 0) * 0.3
        elseif talentPoints == 2 then
            CDmodifier = -(self.spells[frame.spellID] and self.spells[frame.spellID].cd or 0) * 0.5
        end
    elseif frame.spellID == 47585 then
        -- Dispersion
        if self:UnitHasGlyph(frame.playerName, 63229) then
            CDmodifier = CDmodifier - 45
        end
    elseif frame.spellID == 45438 then
        -- Ice Block
        local talentPoints = self:GetTalentPoints(frame.playerName, 3, 3)
        if talentPoints == 1 then
            CDmodifier = -(self.spells[frame.spellID] and self.spells[frame.spellID].cd or 0) * 0.07
        elseif talentPoints == 2 then
            CDmodifier = -(self.spells[frame.spellID] and self.spells[frame.spellID].cd or 0) * 0.14
        elseif talentPoints == 3 then
            CDmodifier = -(self.spells[frame.spellID] and self.spells[frame.spellID].cd or 0) * 0.2
        end
    elseif frame.spellID == 66 or frame.spellID == 12051 then
        -- Invisibility or Evocation
        CDmodifier = -(self.spells[frame.spellID] and self.spells[frame.spellID].cd or 0) * 0.15 * (self:GetTalentPoints(frame.playerName, 1, 24) or 0)
    elseif frame.spellID == 12292 then
        -- Death Wish
        CDmodifier = -(self.spells[frame.spellID] and self.spells[frame.spellID].cd or 0) * 0.11 * (self:GetTalentPoints(frame.playerName, 2, 18) or 0)
    elseif frame.spellID == 10060 or frame.spellID == 33206 then
        -- Power Infusion and Pain Suppression
        CDmodifier = -(self.spells[frame.spellID] and self.spells[frame.spellID].cd or 0) * 0.1 * (self:GetTalentPoints(frame.playerName, 1, 23) or 0)
    elseif frame.spellID == 47788 then
        -- Guardian spirit
        if frame.CDLeft > self.spells[frame.spellID].cd then
            return 180
        end
        if not self:UnitHasGlyph(frame.playerName, 63231, true) then
            return 180
        end
    elseif frame.spellID == 42650 then
        -- Army of the Dead
        CDmodifier = -120 * (self:GetTalentPoints(frame.playerName, 3, 13) or 0)
    end

    return self.spells[frame.spellID].cd + CDmodifier
end

function HomeCheck:cacheLocalizedSpellNames()
    for spellID, _ in pairs(self.spells) do
        local spellName = GetSpellInfo(spellID)
        if spellName then
            self.localizedSpellNames[spellName] = spellID
        end
    end
end

function HomeCheck:getSpellGroup(spellID)
    return self.spells[spellID].parent and self.db.profile.spells[self.spells[spellID].parent].group or self.db.profile.spells[spellID].group
end

function HomeCheck:applyGroupSettings(frame, groupIndex)
    groupIndex = groupIndex or self:getSpellGroup(frame.spellID)

    frame:SetParent(self:getGroup(groupIndex))
    -- new window or new sizes: place the bar and its skull again
    frame.posY, frame.posGroup = nil, nil
    frame.skullOffsetShown, frame.skullSizeShown, frame.timerColorState = nil, nil, nil

    self:setFrameHeight(frame, self:getIProp(groupIndex, "iconSize"))
    frame:SetWidth(self:getIProp(groupIndex, "frameWidth"))
    frame.playerNameFontString:SetFont(self.LibSharedMedia:Fetch("font", self:getIProp(groupIndex, "fontPlayer")), self:getIProp(groupIndex, "fontSize"))
    frame.targetFontString:SetFont(self.LibSharedMedia:Fetch("font", self:getIProp(groupIndex, "fontTarget")), self:getIProp(groupIndex, "fontSizeTarget"))
    frame.targetFontString:SetJustifyH(self:getIProp(groupIndex, "targetJustify") == "l" and "LEFT" or "RIGHT")
    self:setBarTexture(frame, self.LibSharedMedia:Fetch("statusbar", self:getIProp(groupIndex, "statusbar")))
    self:setBarColor(frame)
    frame.bar.inactive:SetVertexColor(unpack(self:getIProp(groupIndex, "background")))
    frame.timerFontString:SetFont(self.LibSharedMedia:Fetch("font", self:getIProp(groupIndex, "fontTimer")), self:getIProp(groupIndex, "fontSizeTimer"))
    self:setTimerPosition(frame)
end

function HomeCheck:setSpellGroupIndex(spellID, groupIndex)
    if self.db.profile.spells[spellID].group == groupIndex then
        return
    end
    self:moveFrameToGroup(spellID, self.db.profile.spells[spellID].group, groupIndex)
    self:sortFrames(self.db.profile.spells[spellID].group)
    self:sortFrames(groupIndex)
    self.db.profile.spells[spellID].group = groupIndex
end

function HomeCheck:moveFrameToGroup(spellID, sourceGroupIndex, destGroupIndex, startIndex)
    for i = startIndex or 1, #self.groups[sourceGroupIndex].CooldownFrames do
        if spellID == self.groups[sourceGroupIndex].CooldownFrames[i].spellID then
            local frame = table.remove(self.groups[sourceGroupIndex].CooldownFrames, i)
            self:updateFramesVisibility(sourceGroupIndex)
            self:applyGroupSettings(frame, destGroupIndex)
            table.insert(self.groups[destGroupIndex].CooldownFrames, frame)
            self:updateFramesVisibility(destGroupIndex)
            return self:moveFrameToGroup(spellID, sourceGroupIndex, destGroupIndex, i)
        end
    end
end

---IsUnitDead: dead or ghost (or 0 health), measured once per player per half second
function HomeCheck:IsUnitDead(name)
    local now = GetTime()
    if now - deadCacheTime > 0.5 then
        table.wipe(deadCache)
        deadCacheTime = now
    end
    local dead = deadCache[name]
    if dead == nil then
        dead = (UnitIsDeadOrGhost(name) or (UnitHealth(name) == 0 and not UnitIsGhost(name))) and true or false
        deadCache[name] = dead
    end
    return dead
end

-- false only when we know the player's class and the spell belongs to another class
-- Diagnosis: blocked wrong reports are kept in the saved variables
-- (WTF\Account\<account>\SavedVariables\HomeCheck.lua, "wrongReports"), newest last, at most 300.
function HomeCheck:RecordWrongReport(reason, spellID, caster, target)
    local global = self.db and self.db.global
    if not global then
        return
    end
    global.wrongReports = global.wrongReports or {}
    local log = global.wrongReports
    local _, casterClass = UnitClass(caster or "")
    local source
    if srcKind == "log" then
        source = string.format("combat log %s: %s -> %s, spell ID %s '%s'", tostring(srcA), tostring(srcB), tostring(srcC), tostring(srcD), tostring(srcE))
    elseif srcKind == "comm" then
        source = string.format("addon message %s from %s: %s", tostring(srcA), tostring(srcB), tostring(srcC))
    else
        source = "other"
    end
    log[#log + 1] = string.format("%s | v%s | %s | %s (%s) | %s (%s) -> %s | %s",
        date("%Y-%m-%d %H:%M:%S"), GetAddOnMetadata("HomeCheck", "Version") or "?", reason,
        tostring(spellID and GetSpellInfo(spellID)), tostring(spellID), tostring(caster), tostring(casterClass),
        tostring(target), source)
    while #log > 300 do
        table.remove(log, 1)
    end
end

function HomeCheck:PlayerClassMatches(playerName, spellID)
    local spell = spellID and self.spells[spellID]
    if not spell or not spell.class or not playerName then
        return true
    end
    local _, playerClass = UnitClass(playerName)
    return not playerClass or playerClass == spell.class
end

-- true when "caster used spellID on target" is the exact reverse of a cast from our own
-- combat log within the last `window` seconds (target used it on caster)
function HomeCheck:IsReversedReport(spellID, caster, target, window)
    if not spellID or not caster or not target or caster == target then
        return false
    end
    local seen = recentTargetedCasts[spellID .. ":" .. target .. ":" .. caster]
    return seen ~= nil and GetTime() - seen <= window
end

-- dead for colours, skull and sorting: real players by IsUnitDead, test bars by their preview flag
function HomeCheck:IsFrameDead(frame)
    if frame.testMode then
        return frame.testDead and true or false
    end
    return self:IsUnitDead(frame.playerName)
end

local SKULL_TEXTURE = "Interface\\TargetingFrame\\UI-RaidTargetingIcon_8"

-- hides / shows the spell icon under a skull that sits on it
local function setIconHidden(frame, hidden)
    if (frame.iconHidden or false) ~= hidden then
        frame.iconHidden = hidden
        frame.icon:SetAlpha(hidden and 0 or 1)
    end
end

-- Skull of a dead player. Frame settings:
--   skullShow    on / off (off: the spell icon stays, grey bar and red timer still show the death)
--   skullSize    size compared to the icon (1 = icon size)
--   skullOffset  0 = on the spell icon and hiding it; other values = moved that many pixels
--                (positive = to the right over the bar, negative = to the left), spell icon visible
-- The default (on, 100 %, 0) is exactly the old look: the skull replaces the icon texture.
function HomeCheck:ShowSkull(frame, spellIconPath)
    local spellID = frame.spellID
    if not self:getIPropBySpellId(spellID, "skullShow") then
        self:HideSkull(frame)
        if spellIconPath then
            frame.icon:SetTexture(spellIconPath)
        end
        return
    end
    local offset = self:getIPropBySpellId(spellID, "skullOffset") or 0
    local scale = self:getIPropBySpellId(spellID, "skullSize") or 1
    if offset == 0 and scale > 0.999 and scale < 1.001 then
        self:HideSkull(frame)
        frame.icon:SetTexture(SKULL_TEXTURE)
        return
    end
    if spellIconPath then
        frame.icon:SetTexture(spellIconPath)
    end
    -- on the icon (offset 0) the skull still hides the spell icon, moved away the icon shows
    setIconHidden(frame, offset == 0)
    local size = (self:getIPropBySpellId(spellID, "iconSize") or 14) * scale
    if frame.skullOffsetShown == offset and frame.skullSizeShown == size then
        return
    end
    if not frame.skullOverlay then
        -- own small frame above the bar, so the skull can also sit on top of the bar
        frame.skullOverlay = CreateFrame("Frame", nil, frame)
        local texture = frame.skullOverlay:CreateTexture(nil, "OVERLAY")
        texture:SetTexture(SKULL_TEXTURE)
        texture:SetAllPoints(frame.skullOverlay)
    end
    local overlay = frame.skullOverlay
    overlay:SetFrameLevel(frame:GetFrameLevel() + 4)
    overlay:SetWidth(size)
    overlay:SetHeight(size)
    overlay:ClearAllPoints()
    -- centred on the icon, then moved left / right
    overlay:SetPoint("CENTER", frame.icon, "CENTER", offset, 0)
    overlay:Show()
    frame.skullOffsetShown, frame.skullSizeShown = offset, size
end

function HomeCheck:HideSkull(frame)
    if frame.skullOverlay then
        frame.skullOverlay:Hide()
    end
    setIconHidden(frame, false)
    frame.skullOffsetShown, frame.skullSizeShown = nil, nil
end

-- re-applies skull and grey bar after a change in the "Dead players" settings
function HomeCheck:RefreshDeadVisuals(groupIndex)
    for j = 1, #self.groups do
        if j == groupIndex or self.db.profile[j].inherit == groupIndex then
            for k = 1, #self.groups[j].CooldownFrames do
                local frame = self.groups[j].CooldownFrames[k]
                frame.timerColorState, frame.barColorState = nil, nil
                frame.skullOffsetShown = nil
                self:setTimerColor(frame)
                self:setBarColor(frame)
            end
        end
    end
end

-- bars of one player (after his death): colours and skull now instead of with the next refresh
function HomeCheck:RefreshUnitVisuals(playerName)
    for i = 1, #self.groups do
        local frames = self.groups[i].CooldownFrames
        for j = 1, #frames do
            if frames[j].playerName == playerName then
                self:setTimerColor(frames[j])
                self:setBarColor(frames[j])
            end
        end
    end
end

-- forget the cached state of one player (death / resurrection seen in the combat log)
function HomeCheck:ForgetUnitState(name)
    if name then
        deadCache[name] = nil
        rangeCache[name] = nil
    end
end

---UnitInRange
---@param unit string player name
---@param limit number|nil max distance in yards (frame group setting "rangeLimit");
---       80 or nil = anything LibRangeCheck can still measure (original behaviour)
function HomeCheck:UnitInRange(unit, limit)
    if unit == UnitName("player") then
        return true
    end
    local now = GetTime()
    if now - rangeCacheTime > 0.5 then
        table.wipe(rangeCache)
        rangeCacheTime = now
    end
    -- the cache stores the measured upper bound (or false), so every group can apply its own limit
    local maxRange = rangeCache[unit]
    if maxRange == nil then
        maxRange = select(2, self.LibRangeCheck:GetRange(unit)) or false
        rangeCache[unit] = maxRange
    end
    if not maxRange then
        return false
    end
    return not limit or limit >= 80 or maxRange <= limit
end

function HomeCheck:updateCooldownBarProgress(frame)
    -- part of the bar that the coloured texture covers
    local fraction
    if frame.deadFull then
        -- dead and "Show cooldown while dead" off: the whole bar stays grey
        fraction = 1
    elseif self:getIPropBySpellId(frame.spellID, "invertColors") then
        fraction = frame.CDLeft / frame.CD
    else
        fraction = 1 - frame.CDLeft / frame.CD
    end

    local active = frame.bar.active
    if fraction ~= 0 then
        if not active:IsShown() then
            active:Show()
            frame.bar.inactive:SetPoint("LEFT", active, "RIGHT")
        end
        local width = (self:getIPropBySpellId(frame.spellID, "frameWidth") - self:getIPropBySpellId(frame.spellID, "iconSize")) * fraction
        local last = frame.barWidth
        -- long cooldowns grow less than half a pixel per second: only redraw when it can be seen
        if last ~= width and (not last or fraction == 1 or last - width >= 0.5 or width - last >= 0.5) then
            active:SetWidth(width)
            frame.barWidth = width
        end
    elseif active:IsShown() then
        active:Hide()
        frame.bar.inactive:SetPoint("LEFT", frame.icon, "RIGHT")
        frame.barWidth = nil
    end
end

function HomeCheck:setTimerPosition(frame)
    frame.timerFontString:ClearAllPoints()
    if self:getIPropBySpellId(frame.spellID, "timerPosition") == "l" then
        frame.timerFontString:SetPoint("LEFT", frame.icon, "RIGHT", 1, 0)
        frame.playerNameFontString:SetPoint("LEFT", frame.timerFontString, "RIGHT", 2, 0)
        frame.targetFontString:SetPoint("RIGHT", frame, "RIGHT", -2, 0)
    else
        frame.timerFontString:SetPoint("RIGHT", frame, "RIGHT", -2, 0)
        frame.playerNameFontString:SetPoint("LEFT", frame.icon, "RIGHT", 1, 0)
        frame.targetFontString:SetPoint("RIGHT", frame.timerFontString, "LEFT", -1, 0)
    end
end

function HomeCheck:getSpellAlwaysShow(spellID)
    return self.spells[spellID]
            and self.spells[spellID].parent
            and self.db.profile.spells[self.spells[spellID].parent].alwaysShow
            or self.db.profile.spells[spellID].alwaysShow
end

function HomeCheck:isSpellEnabled(spellID)
    return self.spells[spellID].parent and self.db.profile.spells[self.spells[spellID].parent].enable or self.db.profile.spells[spellID].enable
end

function HomeCheck:isSpellTanksOnly(spellID)
    return self.spells[spellID].parent and self.db.profile.spells[self.spells[spellID].parent].tanksonly or self.db.profile.spells[spellID].tanksonly
end

function HomeCheck:Rebirth(event, playerName, target)
    if event == "UNIT_SPELLCAST_SENT" then
        self.RebirthTargets[playerName] = target
    elseif event == "UNIT_SPELLCAST_FAILED" then
        self.RebirthTargets[playerName] = nil
    elseif event == "UNIT_SPELLCAST_SUCCEEDED" then
        self:setCooldown(48477, playerName, true, self.RebirthTargets[playerName])
        self.RebirthTargets[playerName] = nil
    end
end

function HomeCheck:UnitHasGlyph(unit, glyphID, default)

    if self.LibGroupTalents:UnitHasGlyph(unit, glyphID) then
        return true
    end

    local a, b, c, d, e, f = self.LibGroupTalents:GetUnitGlyphs(unit)
    

    if a == nil and b == nil and c == nil and d == nil and e == nil and f == nil then
        if unit and UnitExists(unit) and UnitAura(unit, GetSpellInfo(glyphID)) then
            return true
        end
    end


    if not default then
        return false
    end
    if a or b or c or d or e or f then
        return false
    end
    return true
end

function HomeCheck:setBarTexture(frame, texture)
    frame.bar.active:SetTexture(texture)
    frame.bar.inactive:SetTexture(texture)
end

function HomeCheck:setFrameHeight(frame, height)
    if not height then
        height = self:getIPropBySpellId(frame.spellID, "iconSize")
    end
    frame:SetHeight(height)
    frame.icon:SetSize(height, height)
    frame.bar.active:SetHeight(height)
    frame.bar.inactive:SetHeight(height)
    self:updateCooldownBarProgress(frame)
end

---getIProp
---@param frameId number frame group number
---@param propertyName string property name to get
function HomeCheck:getIProp(frameId, propertyName)
    if titleBarProperties[propertyName] then
        return self.db.profile[frameId][propertyName]
    else
        return self.db.profile[self.db.profile[frameId].inherit or frameId][propertyName]
    end
end

function HomeCheck:getIPropBySpellId(spellId, propertyName)
    return self:getIProp(self:getSpellGroup(spellId), propertyName)
end

function HomeCheck:updateFramesVisibility(groupIndex)
    if self.addonHidden then return end

    if groupIndex then
        local isSolo = not UnitInRaid("player") and GetNumPartyMembers() == 0
        local hideSolo = self.db.global.hidesolo
        local hasFrames = #self.groups[groupIndex].CooldownFrames > 0


        if hideSolo and isSolo then
            self.groups[groupIndex]:Hide()
        elseif not hasFrames then
            self.groups[groupIndex]:Hide()
        else
            self.groups[groupIndex]:Show()
        end
        return
    end


    for i = 1, #self.groups do
        self:updateFramesVisibility(i)
    end
end

function HomeCheck:setTestMode(enable)
    self.db.global.testMode = enable
    if enable then
        for spellId, _ in pairs(self.db.profile.spells) do
            if self.spells[spellId] then
                -- Create test cooldown with varying times
                local testCDLeft = random(1, 5) * 10
                self:setCooldown(spellId, "Test frame", testCDLeft, nil, nil, true)
                -- preview of the active effect display
                local testFrame = self:getCooldownFrame("Test frame", spellId)
                if testFrame and self.spells[spellId].duration then
                    self:StartActive(testFrame)
                end
            end
        end
        -- preview of dead players: every 4th test bar of a window shows the dead look
        -- (skull position, grey bar and sorting from the "Dead players" settings)
        for i = 1, #self.groups do
            local frames = self.groups[i].CooldownFrames
            for j = 1, #frames do
                if frames[j].testMode and j % 4 == 2 then
                    frames[j].testDead = true
                    frames[j].timerColorState, frames[j].barColorState = nil, nil
                    self:setTimerColor(frames[j])
                    self:setBarColor(frames[j])
                end
            end
        end
        self:sortFrames()
    else

        self:removeCooldownFrames(nil, nil, nil, nil, nil, true)
    end

    self:repositionFrames()
end

function HomeCheck:ResetAllCooldowns()
    print("|cff00ff00[HomeCheck]|r Resetting all raid cooldowns...")

    local toReset = {}
    for i = 1, #self.groups do
        for j = 1, #self.groups[i].CooldownFrames do
            local frame = self.groups[i].CooldownFrames[j]
            -- skip test bars and Soulstone (47883)
            if frame and not frame.testMode and frame.spellID ~= 47883 then
                toReset[#toReset + 1] = { frame.spellID, frame.playerName }
            end
        end
    end

    for _, entry in ipairs(toReset) do
        self:setCooldown(entry[1], entry[2], 0)
    end

    self:repositionFrames()
end

function HomeCheck:getUnit(playerName)
    if not self.units then self.units = {} end
    if not self.units[playerName] then
        self.units[playerName] = {
            dead = UnitIsDeadOrGhost(playerName),
            range = self:UnitInRange(playerName) and 1 or 0
        }
        -- Sofort-Scan für dich selbst beim Einloggen/Reload
        if playerName == UnitName("player") then
            self.units[playerName].trinket1 = GetInventoryItemID("player", 13)
            self.units[playerName].trinket2 = GetInventoryItemID("player", 14)
        end
    end
    return self.units[playerName]
end

function HomeCheck:UnitTrinketEquipped(playerName, trinketId)
    if type(trinketId) == "table" then
        for _, id in ipairs(trinketId) do
            if self:getUnit(playerName).trinket1 == id or self:getUnit(playerName).trinket2 == id then
                return true
            end
        end
    elseif self:getUnit(playerName).trinket1 == trinketId or self:getUnit(playerName).trinket2 == trinketId then
        return true
    end

    return false
end