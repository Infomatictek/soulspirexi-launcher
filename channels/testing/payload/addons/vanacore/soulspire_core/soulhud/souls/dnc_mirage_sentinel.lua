-- DNC Dervish Soul Registration
return function(registry)
    registry.registerSoul({
        key         = 'miragesentinel',
        name        = 'Dervish',
        jobId       = 19,
        jobAbr      = 'DNC',
        branchId    = 3,
        accentColor = 0xFFDD88CC, -- Rose/Violet ABGR
        resources   = {
            {
                id            = 'finishing_moves',
                label         = 'Finishing Moves',
                shortLabel    = 'FM',
                type          = 'stack',
                style         = 'segmented',
                min           = 0,
                max           = 5,
                serverKey     = 'fm',
                builder       = 'Steps / Sword skills',
                spender       = 'Flourishes',
                warnThreshold = 0,
                warnMode      = 'low',
                color         = 0xFFDD88CC,
                warnColor     = 0xFF5566EE,
                compact       = true,
            },
            {
                id         = 'fan_dance_dt',
                label      = 'Fan Dance Mitigation',
                shortLabel = 'Fan DT',
                type       = 'gauge',
                style      = 'bar',
                min        = 0,
                max        = 25,
                serverKey  = 'fan_dt',
                activeKey  = 'fan_act',
                format     = function(st)
                    return st.active and string.format('-%d%% DT', st.current or 0) or 'Inactive'
                end,
                color      = 0xFF66CC77,
                compact    = true,
            },
            {
                id         = 'deflecting_flourish',
                label      = 'Deflecting Flourish',
                shortLabel = 'Deflect',
                type       = 'cooldown',
                style      = 'radial',
                duration   = 15,
                recastId   = 152,
                format     = function(st)
                    if (st.remaining or 0) > 0 then
                        return string.format('%ds', math.ceil(st.remaining))
                    end
                    return 'READY'
                end,
                color      = 0xFF44BBEE,
                compact    = true,
            },
            {
                id         = 'flourish_shield',
                label      = 'Aegis Waltz Shield',
                shortLabel = 'Shield',
                type       = 'gauge',
                style      = 'bar',
                min        = 0,
                max        = 1000,
                serverKey  = 'aegis_hp',
                timerKey   = 'aegis_rem',
                format     = function(st)
                    local hp = tonumber(st.current) or 0
                    local rem = tonumber(st.remaining) or 0
                    if hp > 0 and rem > 0 then
                        return string.format('%d HP (%ds)', hp, math.ceil(rem))
                    end
                    return 'No Shield'
                end,
                color      = 0xFFE0B060,
                compact    = true,
            },
        },
    })
end
