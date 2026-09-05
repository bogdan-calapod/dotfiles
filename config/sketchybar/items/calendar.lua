local settings = require("settings")
local colors = require("colors")
local icons = require("icons")

local HELPER = "/Users/bogdan/repos/misc/dotfiles/config/sketchybar/helpers/next_event.sh"

-- Calendar/clock widget, styled like the media widget:
--   [icon] [event time (top, dim)]
--          [event title (bottom, scrolls if long)]
-- The clock (HH:MM) is shown as the title when there is no upcoming event.

-- Calendar icon (left), sized to roughly match the media album-art view.
local cal_icon = sbar.add("item", "calendar.icon", {
	position = "e",
	icon = {
		string = icons.calendar,
		color = colors.white,
		padding_left = 0,
		padding_right = 4,
		font = {
			family = settings.sf_font,
			size = 22.0,
		},
	},
	label = { drawing = false },
	padding_left = 0,
	padding_right = 2,
	update_freq = 30,
	background = {
		color = colors.transparent,
		border_color = colors.transparent,
		border_width = 1,
	},
})

-- Top line: event time (like media.artist).
local cal_time = sbar.add("item", "calendar.time", {
	position = "e",
	icon = { drawing = false },
	label = {
		string = "",
		font = { family = settings.calendarfont, size = 9 },
		color = colors.with_alpha(colors.white, 0.6),
		max_chars = 20,
		y_offset = 6,
		padding_right = 8,
	},
	background = { border_width = 0 },
	padding_left = 0,
	padding_right = 0,
	width = 0,
})

-- Bottom line: event title / clock (like media.title). Scrolls when truncated.
local cal_title = sbar.add("item", "calendar.title", {
	position = "e",
	icon = { drawing = false },
	label = {
		string = "",
		font = { family = settings.calendarfont, size = 12 },
		color = colors.white,
		max_chars = 22,
		y_offset = -5,
		padding_right = 8,
	},
	background = { border_width = 0 },
	padding_left = 0,
	padding_right = 0,
	width = 0,
})

-- Padding after the group
sbar.add("item", "calendar.padding", {
	position = "e",
	width = settings.group_paddings,
})

local function update_calendar()
	local current_time = os.date("%H:%M")

	sbar.exec(HELPER .. " --parts", function(result)
		result = (result or ""):gsub("%s+$", "")

		-- Parse "KIND|TIME|TITLE"
		local kind, ev_time, ev_title = result:match("^([^|]*)|([^|]*)|(.*)$")
		kind = kind or ""
		ev_time = ev_time or ""
		ev_title = ev_title or ""

		if ev_title ~= "" then
			-- Prefix hint for tomorrow / current so the time line reads well.
			local time_line = ev_time
			if kind == "tomorrow" then
				time_line = "→ " .. ev_time
			elseif kind == "current" then
				time_line = "🔴 " .. ev_time
			end

			cal_time:set({
				drawing = true,
				label = { string = current_time .. " | " .. time_line, width = "dynamic" },
			})
			cal_title:set({
				drawing = true,
				label = { string = ev_title, width = "dynamic" },
			})
		else
			-- No event: show the date on top and the clock on the (bottom) title line.
			local current_date = os.date("%a %d %b")
			cal_time:set({
				drawing = true,
				label = { string = current_date, width = "dynamic" },
			})
			cal_title:set({
				drawing = true,
				label = { string = current_time, width = "dynamic" },
			})
		end
	end)
end

cal_icon:subscribe({ "forced", "routine", "system_woke" }, update_calendar)

update_calendar()
