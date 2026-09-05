local settings = require("settings")
local colors = require("colors")
local icons = require("icons")

-- Ensure the timew_change event exists before we subscribe. timew.lua also adds
-- it, but this widget is loaded first; adding an event twice is harmless.
sbar.add("event", "timew_change")

local openrouter = sbar.add("item", "widgets.openrouter", {
	position = "left",
	drawing = false,
	-- Always receive events even while hidden; otherwise a "when_shown" hidden
	-- item never gets the timew_change event that would reveal it.
	updates = true,
	icon = {
		string = icons.openrouter,
		color = colors.green,
		padding_left = 8,
		padding_right = 4,
		font = {
			family = settings.nerd_font,
			size = 14.0,
		},
	},
	label = {
		color = colors.white,
		padding_right = 4,
		font = {
			family = settings.calendarfont,
			size = 14.0,
		},
	},
	update_freq = 1800, -- 30 min
	padding_left = 1,
	padding_right = 1,
	background = {
		color = colors.transparent,
		border_color = colors.transparent,
		border_width = 1,
	},
	click_script = "open https://openrouter.ai/credits",
})

-- Cached state so we can re-evaluate visibility on timew changes without
-- re-fetching credits (the helper itself caches, but this also avoids spawning
-- a shell on every timew tick).
local last_credit = nil -- { label = "...", color = <color> } or nil when no data
local timew_has_appgram = false

-- Decide whether the widget should be visible: requires BOTH active "AppGram"
-- time tracking AND usable credit data.
local function refresh()
	if timew_has_appgram and last_credit then
		openrouter:set({
			drawing = true,
			icon = { color = last_credit.color },
			label = { string = last_credit.label },
		})
	else
		openrouter:set({ drawing = false })
	end
end

-- Fetch credits and cache the parsed result, then refresh visibility.
local function fetch_credits()
	sbar.exec("/Users/bogdan/repos/misc/dotfiles/config/sketchybar/helpers/openrouter.sh", function(result)
		result = result or ""
		result = result:gsub("%s+$", "") -- trim trailing whitespace

		local used, total = result:match("([^|]*)|(.*)")
		used = used or ""
		total = total or ""

		if used == "" then
			last_credit = nil
			refresh()
			return
		end

		-- Build label: "$used / $total" (omit total if unknown)
		local label_text = "$" .. used
		if total ~= "" then
			label_text = label_text .. " / $" .. total
		end

		-- Tint by usage fraction when total is known
		local color = colors.green
		local used_n = tonumber(used)
		local total_n = tonumber(total)
		if used_n and total_n and total_n > 0 then
			local frac = used_n / total_n
			if frac >= 0.95 then
				color = colors.red
			elseif frac >= 0.80 then
				color = colors.orange
			elseif frac >= 0.60 then
				color = colors.yellow
			end
		end

		last_credit = { label = label_text, color = color }
		refresh()
	end)
end

-- Refresh credits on the slow cadence / wake.
openrouter:subscribe({ "forced", "routine", "system_woke" }, function()
	fetch_credits()
end)

-- React to timew tracking state: show only while "AppGram" is being tracked.
openrouter:subscribe("timew_change", function(env)
	local text = (env and env.text) or ""
	timew_has_appgram = text:lower():find("appgram") ~= nil
	refresh()
end)

-- Padding so the widget sits visually next to neighbouring left items
sbar.add("item", "widgets.openrouter.padding", {
	position = "left",
	width = settings.group_paddings,
})

-- Hidden on compact (low-res) displays.
require("helpers.compact_hide").register("widgets.openrouter", "widgets.openrouter.padding")

return openrouter
