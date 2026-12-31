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
                builder       = 'Steps',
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
                id         = 'prepared_flourish',
                label      = 'Prepared Flourish',
                shortLabel = 'Prepared',
                type       = 'status',
                style      = 'pill',
                serverKey  = 'prepared',
                format     = function(st)
                    if st.current == 454 then return 'Deflecting' end
                    if st.current == 208 then return 'Whirling' end
                    return 'Pair Steps'
                end,
                color      = 0xFFDD88CC,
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
                    return 'No shield'
                end,
                color      = 0xFFE0B060,
                compact    = true,
            },
        },
    })
end
