local icons = require("icons")
local colors = require("colors")
local settings = require("settings")
local app_icons = require("helpers.app_icons")

local THRESHOLD = 50

-- Rate-limit the expensive `ps` scan. `cpu_update` fires every ~2s, but a full
-- sorted process-table scan every tick amplifies/sustains high-CPU spikes
-- (the widget only fires when load > THRESHOLD, i.e. exactly when we don't want
-- extra load). Only re-scan every Nth qualifying tick (~10s at a 2s cadence).
local SCAN_EVERY = 5
local ticks_since_scan = SCAN_EVERY -- scan on the first qualifying tick

local IGNORE = {
    kernel_task = true,
    WindowServer = true,
    fileproviderd = true,
}

local ncpu = 1
sbar.exec("sysctl -n hw.ncpu", function(r)
    local n = tonumber(r:match("%d+"))
    if n then ncpu = n end
end)

local offender = sbar.add("item", "widgets.cpu_offender", {
    position = "left",
    drawing = false,
    icon = {
        -- Uses nerd-font app glyphs (helpers/app_icons), so keep nerd_font here.
        font = {
            family = settings.nerd_font,
            style = settings.font.style_map["Regular"],
            size = 14.0,
        },
    },
    label = {
        font = {
            family = settings.font.numbers,
            size = 14.0,
        },
    },
    padding_right = settings.paddings + 6,
})

offender:subscribe("cpu_update", function(env)
    local total = tonumber(env.total_load)
    if not total or total <= THRESHOLD then
        offender:set({ drawing = false })
        ticks_since_scan = SCAN_EVERY -- rescan immediately next time we cross the threshold
        return
    end

    -- Throttle: only run the full `ps` scan every SCAN_EVERY ticks. Between
    -- scans we leave the last offender label in place (still drawing).
    ticks_since_scan = ticks_since_scan + 1
    if ticks_since_scan < SCAN_EVERY then
        return
    end
    ticks_since_scan = 0

    sbar.exec("ps -Aceo pcpu,comm -r", function(r)
        local pp, comm
        for line in r:gmatch("[^\n]+") do
            if not line:match("^%%CPU") then
                local p, c = line:match("^%s*([%d.]+)%s+(.+)")
                if p and c and not IGNORE[c] then
                    pp, comm = tonumber(p), c
                    break
                end
            end
        end

        if not pp or not comm then
            offender:set({ drawing = false })
            return
        end

        local pct = math.floor((pp / ncpu) + 0.5)

        local color = colors.yellow
        if pct > 30 then
            if pct < 60 then
                color = colors.yellow
            elseif pct < 80 then
                color = colors.orange
            else
                color = colors.red
            end
        end

        -- app_icons are nerd-font glyphs; use a nerd-font cpu fallback (not the
        -- SF Symbols icons.cpu, which wouldn't render in the nerd font here).
        local glyph = app_icons[comm] or ""

        offender:set({
            drawing = true,
            icon = { string = glyph, color = color },
            label = { string = comm .. " " .. pct .. "%", color = color },
        })
    end)
end)

offender:subscribe("mouse.clicked", function()
    sbar.exec("open -a 'Activity Monitor'")
end)

sbar.add("bracket", "widgets.cpu_offender.bracket", { offender.name }, {
    background = {
        color = colors.transparent,
        border_color = colors.transparent,
        border_width = 1,
    },
})

sbar.add("item", "widgets.cpu_offender.padding", {
    position = "left",
    width = settings.group_paddings,
})

-- Hidden on compact (low-res) displays.
require("helpers.compact_hide").register("widgets.cpu_offender", "widgets.cpu_offender.bracket", "widgets.cpu_offender.padding")
