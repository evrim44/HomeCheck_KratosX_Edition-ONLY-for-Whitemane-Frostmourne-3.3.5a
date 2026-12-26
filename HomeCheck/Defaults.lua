HomeCheck.defaults = {
    global = {
        CDs = {
            ['*'] = {
                ['*'] = {}
            }
        },
        comms = {
            oRA3 = true,
            BLT = true,
            oRA = true,
            CTRA = true,
            RCD2 = true,
            FRCD3S = true,
            HomeCheck = true,
            FRCD3 = true
        },
        link = true,
        selfignore = false,
        hidesolo = false,
        testMode = false
    },
    profile = {
        ['*'] = {
            frameWidth = 155,
            iconSize = 14,
            fontSize = 9,
            padding = 0,
            fontSizeTarget = 9,
            fontSizeTimer = 9,
            pos = {
                point = "CENTER",
                relativeTo = "UIParent",
                relativePoint = "CENTER",
                xOfs = 0,
                yOfs = 0
            },
            fontPlayer = "Friz Quadrata TT",
            fontTarget = "Friz Quadrata TT",
            fontTimer = "Friz Quadrata TT",
            statusbar = "Armory",
            opacity = 0.65,
            background = { 0.14, 0.14, 0.14, 0.6 },
            timerPosition = "r",
            targetJustify = "r",
            inherit = 1,
            rangeDimout = true,
            rangeUngroup = false, -- off: range never moves bars (Dim out still greys them)
            rangeLimit = 80, -- yards; 80 = farthest LibRangeCheck can measure (original behaviour)
            activeStyle = "off", -- active effect display: off / spiral / strip / both
            activeNumber = false, -- remaining active seconds on the icon
            deadSort = "bottom", -- bars of dead players: "bottom" / "top" / "none" (keep normal place)
            deadTrackCD = true, -- dead players: grey bar keeps showing the cooldown (false = whole bar grey)
            skullShow = true, -- skull for dead players on / off
            skullSize = 1, -- skull size compared to the icon (1 = 100 %)
            skullOffset = 0, -- skull of dead players: 0 = on the spell icon (hides it), else moved by x pixels
            sortByCD = true, -- same spell: ready bars on top, used ones move down (false = fixed order by name)
            invertColors = false,
            -- Title bar settings (per-group, not inherited)
            showTitleBar = true,
            titleText = "",
            titleBarHeight = 18,
            titleFontSize = 9,
            titleBackgroundColor = { 0.1, 0.1, 0.1, 0.8 }
        },
        spells = {
            ["**"] = {
                group = 2,
                priority = 100,
                healsonly = false,
                tanksonly = false,
                activeDuration = true, -- "Show active duration" for this spell (if the frame has it enabled)
            },
            -- Divine Guardian (Divine Sacrifice talent effect on the raid)
            [53530] = {
                enable = true,
                alwaysShow = true,
                group = 1,
                priority = 194
            },
            -- DSac
            [64205] = {
                enable = true,
                alwaysShow = true,
                group = 1,
                priority = 195
            },
            -- Lay on Hands
            [48788] = {
                enable = true,
                improvedloh = false,
                group = 1,
                priority = 150
            },
            -- Shield Block
            [2565] = {
                enable = true,
                tanksonly = true,
                group = 1,
                priority = 190
            },
            -- Unbreakable Armor
            [51271] = {
                enable = true,
                tanksonly = true,
                group = 1,
                priority = 170
            },
            -- Sac
            [6940] = {
                enable = true,
                alwaysShow = true,
                group = 1,
                priority = 185
            },
            -- PS
            [33206] = {
                enable = true,
                alwaysShow = true,
                group = 1,
                priority = 190
            },
            -- Rebirth
            [48477] = {
                enable = true,
                alwaysShow = true,
                group = 2,
                priority = 175
            },
            -- Innervate
            [29166] = {
                enable = true,
                alwaysShow = true,
                group = 2,
                priority = 170
            },
            -- MD
            [35079] = {
                enable = true,
                group = 2,
                priority = 160
            },
            -- ToT
            [59628] = {
                enable = true,
                group = 2,
                priority = 160
            },
            -- Reincarnation
            [21169] = {
                priority = 174,
                enable = true
            },
            -- HoF
            [1044] = {
                enable = true
            },
            -- Hand of Salvation
            [1038] = {
                enable = true
            },
            -- Heroism
            [16190] = {
                enable = true
            },
            -- Bloodlust
            [2825] = {
                enable = true
            },
            -- Army of the Dead
            [42650] = {
                enable = true
            },
            -- Holy Wrath
            [48817] = {
                enable = true
            },
            -- Hysteria
            [49016] = {
                enable = true
            },
            -- PI
            [10060] = {
                enable = true
            },
            -- Divine Protection
            [498] = {
                tanksonly = true
            },
            -- Vampiric Blood
            [55233] = {
                tanksonly = true
            },
            -- Icebound Fortitude
            [48792] = {
                tanksonly = true
            },
            -- Shield Wall
            [871] = {
                tanksonly = true
            },
            -- Last Stand
            [12975] = {
                tanksonly = true
            },
            -- Enraged Regeneration
            [55694] = {
                tanksonly = true
            },
            -- Barkskin
            [22812] = {
                tanksonly = true
            },
            -- Survival Instincts
            [61336] = {
                tanksonly = true
            },
            -- Frenzied Regeneration
            [22842] = {
                tanksonly = true
            }
        }
    }
}