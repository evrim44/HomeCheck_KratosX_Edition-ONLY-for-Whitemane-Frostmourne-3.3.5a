HomeCheck.spells = {
    -- Unbreakable Armor
    [51271] = {
        cd = 60,
        duration = 20, -- seconds the effect stays active
        class = "DEATHKNIGHT",
        talentTab = 2,
        talentIndex = 24,
        tanksonly = true
    },
    -- PS
    [33206] = {
        cd = 180,
        duration = 8, -- seconds the effect stays active
        class = "PRIEST",
        talentTab = 1,
        talentIndex = 25
    },
    -- Shield Block
    [2565] = {
        cd = 40,
        duration = 10, -- seconds the effect stays active
        class = "WARRIOR",
        tanksonly = true
    },
    -- Time Warp
    [80989] = {
        cd = 300,
        class = "MAGE",
    },
    -- Divine Guardian (Protection talent: when Divine Sacrifice is used, the raid takes
    -- 20% less damage for 6 sec; shares the Divine Sacrifice cooldown)
    [53530] = {
        cd = 120,
        duration = 6, -- seconds the effect stays active
        class = "PALADIN",
        talentTab = 2,
        talentIndex = 9,
        notarget = true
    },
    -- DSac
    [64205] = {
        cd = 120,
        duration = 10, -- seconds the effect stays active
        class = "PALADIN",
        talentTab = 2,
        talentIndex = 6,
        notarget = true
    },
    -- GS
    [47788] = {
        cd = 70,
        duration = 10, -- seconds the effect stays active
        class = "PRIEST",
        talentTab = 2,
        talentIndex = 27
    },
    -- Hand of Sacrifice
    [6940] = {
        cd = 120,
        duration = 12, -- seconds the effect stays active
        class = "PALADIN"
    },
    -- HoF
    [1044] = {
        cd = 25,
        duration = 6, -- seconds the effect stays active
        class = "PALADIN"
    },
    -- Starfall
    [53201] = {
        cd = 60,
        class = "DRUID",
        talentTab = 1,
        talentIndex = 28,
        notarget = true
    },
    -- Rebirth
    [48477] = {
        cd = 600,
        class = "DRUID"
    },
    -- Innervate
    [29166] = {
        cd = 180,
        duration = 10, -- seconds the effect stays active
        class = "DRUID"
    },
    -- Misdirection initial cast
    [34477] = {
        cd = 60,
        class = "HUNTER",
        parent = 35079,
        noself = true
    },
    -- Misdirection
    [35079] = {
        cd = 30,
        class = "HUNTER",
        noself = true
    },
    -- Tricks of the Trade initial cast
    [57934] = {
        cd = 60,
        class = "ROGUE",
        parent = 59628,
        noself = true
    },
    -- Tricks of the Trade
    [59628] = {
        cd = 30,
        class = "ROGUE",
        noself = true
    },
    -- Divine Shield
    [642] = {
        cd = 300,
        duration = 12, -- seconds the effect stays active
        class = "PALADIN",
        tanksonly = true
    },
    -- HoP
    [10278] = {
        cd = 300,
        duration = 10, -- seconds the effect stays active
        class = "PALADIN"
    },
    -- Divine Protection
    [498] = {
        cd = 180,
        duration = 12, -- seconds the effect stays active
        class = "PALADIN",
        tanksonly = true
    },
    -- Lay on Hands
    [48788] = {
        cd = 1200,
        duration = 15, -- Improved Lay on Hands: target takes less physical damage for 15 sec
        activeTalent = {1, 8}, -- only shown for paladins with Improved Lay on Hands
        activeAuraSpell = 20235, -- the buff carries the talent's name
        class = "PALADIN",
        improvedloh = true
    },
    -- Hysteria
    [49016] = {
        cd = 180,
        class = "DEATHKNIGHT",
        talentTab = 1,
        talentIndex = 19
    },
    -- Reincarnation
    --20608?
    [21169] = {
        cd = 1800,
        class = "SHAMAN"
    },
    -- Aura Mastery
    [31821] = {
        cd = 120,
        duration = 6, -- seconds the effect stays active
        class = "PALADIN",
        talentTab = 1,
        talentIndex = 6,
        notarget = true
    },
    -- Fear Ward
    [6346] = {
        cd = 180,
        class = "PRIEST"
    },
    -- Hymn of Hope
    [64901] = {
        cd = 360,
        duration = 8, -- seconds the effect stays active
        class = "PRIEST",
        notarget = true
    },
    -- Divine Hymn
    [64843] = {
        cd = 480,
        duration = 8, -- seconds the effect stays active
        class = "PRIEST",
        notarget = true
    },
    -- Eyes of Twilight (normal)
    [75490] = {
        cd = 120,
        parent = 75495
    },
    -- Eyes of Twilight (heroic)
    [75495] = {
        cd = 120,
        trinket = {54573, 54589}
    },
    -- Mana Tide Totem
    [16190] = {
        cd = 300,
        class = "SHAMAN",
        talentTab = 3,
        talentIndex = 17
    },
    -- Heroism
    [32182] = {
        cd = 300,
        class = "SHAMAN"
    },
    -- Bloodlust
    [2825] = {
        cd = 300,
        class = "SHAMAN"
    },
    -- Vampiric Blood
    [55233] = {
        cd = 60,
        duration = 10, -- seconds the effect stays active
        class = "DEATHKNIGHT",
        talentTab = 1,
        talentIndex = 23,
        tanksonly = true
    },
    -- Icebound Fortitude
    [48792] = {
        cd = 120,
        duration = 12, -- seconds the effect stays active
        class = "DEATHKNIGHT",
        tanksonly = true
    },
    -- Anti-Magic Shell
    [48707] = {
        cd = 45,
        duration = 5, -- seconds the effect stays active
        class = "DEATHKNIGHT",
        tanksonly = true
    },
    -- Blood Armor (4T10)
    [70654] = {
        cd = 60,
        duration = 10, -- seconds the effect stays active
        class = "DEATHKNIGHT"
    },
    -- Aegis of Dalaran (normal)
    [71635] = {
        cd = 60,
        duration = 10, -- seconds the effect stays active
        parent = 71638
    },
    -- Aegis of Dalaran (heroic)
    [71638] = {
        cd = 60,
        duration = 10, -- seconds the effect stays active
        trinket = {50361, 50364}
    },
    -- Army of the Dead
    [42650] = {
        cd = 600,
        duration = 4, -- channel time: the death knight takes reduced damage while channeling
        class = "DEATHKNIGHT",
        notarget = true
    },
    -- Mark of Blood
    [49005] = {
        cd = 180,
        duration = 20, -- seconds the effect stays active
        class = "DEATHKNIGHT",
        talentTab = 1,
        talentIndex = 15
    },
    -- Holy Wrath
    [48817] = {
        cd = 30,
        class = "PALADIN",
        notarget = true
    },
    -- Hand of Salvation
    [1038] = {
        cd = 120,
        duration = 10, -- seconds the effect stays active
        class = "PALADIN"
    },
    -- Ardent Defender
    [66233] = {
        cd = 120,
        class = "PALADIN",
        talentTab = 2,
        talentIndex = 18
    },
    -- Stoneform
    [20594] = {
        cd = 120,
        duration = 8, -- seconds the effect stays active
        race = "Dwarf",
        tanksonly = true
    },
    -- Shield Wall
    [871] = {
        cd = 300,
        duration = 12, -- seconds the effect stays active
        class = "WARRIOR",
        tanksonly = true
    },
    -- Last Stand
    [12975] = {
        cd = 180,
        duration = 20, -- seconds the effect stays active
        class = "WARRIOR",
        talentTab = 3,
        talentIndex = 6,
        tanksonly = true
    },
    -- Enraged Regeneration
    [55694] = {
        cd = 180,
        duration = 10, -- seconds the effect stays active
        class = "WARRIOR",
        tanksonly = true
    },
    -- Barkskin
    [22812] = {
        cd = 60,
        duration = 12, -- seconds the effect stays active
        class = "DRUID",
        tanksonly = true
    },
    -- Survival Instincts
    [61336] = {
        cd = 180,
        duration = 20, -- seconds the effect stays active
        class = "DRUID",
        talentTab = 2,
        talentIndex = 7,
        tanksonly = true
    },
    -- Typhoon
    [61384] = {
        cd = 20,
        class = "DRUID",
        talentTab = 1,
        talentIndex = 24
    },
    -- Tranquility
    [48447] = {
        cd = 480,
        duration = 8, -- seconds the effect stays active
        class = "DRUID",
        notarget = true
    },
    -- Frenzied Regeneration
    [22842] = {
        cd = 180,
        duration = 10, -- seconds the effect stays active
        class = "DRUID",
        tanksonly = true
    },
    -- Dispersion
    [47585] = {
        cd = 120,
        duration = 6, -- seconds the effect stays active
        class = "PRIEST",
        talentTab = 3,
        talentIndex = 27
    },
    -- Ice Block
    [45438] = {
        cd = 300,
        duration = 10, -- seconds the effect stays active
        class = "MAGE"
    },
    -- Every Man for Himself
    [59752] = {
        cd = 120,
        race = "Human"
    },
    -- Invisibility
    [66] = {
        cd = 180,
        class = "MAGE"
    },
    -- Evocation
    [12051] = {
        cd = 240,
        class = "MAGE"
    },
    -- Divine Intervention
    [19752] = {
        cd = 600,
        class = "PALADIN"
    },
    -- Death Wish
    [12292] = {
        cd = 180,
        class = "WARRIOR",
        talentTab = 2,
        talentIndex = 14
    },
    -- PI
    [10060] = {
        cd = 120,
        class = "PRIEST",
        talentTab = 1,
        talentIndex = 19
    },
    -- Readiness
    [23989] = {
        cd = 180,
        class = "HUNTER",
        talentTab = 2,
        talentIndex = 14,
        notarget = true
    },
    -- Dismantle
    [51722] = {
        cd = 60,
        class = "ROGUE"
    },
    -- Disarm
    [676] = {
        cd = 60,
        class = "WARRIOR"
    },
    -- Soulstone Resurrection buff
    [47883] = {
        cd = 900,
        class = "WARLOCK"
    },
    -- PvP Trinket
    [42292] = {
        cd = 120,
        trinket = {51377, 51378}
    },
    -- Repentance
    [20066] = {
        cd = 60,
        duration = 60, -- incapacitate on NPCs, ends early on damage
        pvpDuration = 6, -- only 6 sec on players
        class = "PALADIN",
        talentTab = 3,
        talentIndex = 18
    },
    -- Tranquilizing Shot
    [19801] = {
        cd = 8,
        class = "HUNTER"
    },
    -- Hammer of Justice
    [10308] = {
        cd = 60,
        duration = 6, -- stun on the target
        class = "PALADIN"
    },
    -- Petrified Twilight Scale (normal)
    [75477] = {
        cd = 45,
        parent = 75480
    },
    -- Petrified Twilight Scale (heroic)
    [75480] = {
        cd = 45,
        trinket = {54571, 54591}
    }
}