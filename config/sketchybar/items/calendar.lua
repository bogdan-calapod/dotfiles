local settings = require("settings")
local colors = require("colors")
local icons = require("icons")

local cal = sbar.add("item", "calendar", {
	icon = {
		string = icons.calendar,
		color = colors.white,
		padding_left = 0,
		padding_right = 4,
		-- Sized to roughly match the media album-art view (~25px).
		font = {
			family = settings.sf_font,
			size = 22.0,
		},
	},
	label = {
		color = colors.white,
		padding_right = 8,
		align = "right",
		font = {
			family = settings.calendarfont,
			size = 12.0,
		},
	},
	position = "e",
	update_freq = 30,
	padding_left = 0,
	padding_right = 1,
	background = {
		color = colors.transparent,
		border_color = colors.transparent,
		border_width = 1,
	},
})

-- Double border for calendar using a single item bracket
-- sbar.add("bracket", { cal.name }, {
--   background = {
--     color = colors.transparent,
--     height = 30,
--     border_color = colors.grey,
--   }
-- })

-- Padding item required because of bracket
sbar.add("item", {
	position = "e",
	width = settings.group_paddings,
})

cal:subscribe({ "forced", "routine", "system_woke" }, function()
	-- Get current time
	local current_time = os.date("%H:%M")

	-- Get next event from helper script (async to avoid blocking)
	sbar.exec("/Users/bogdan/repos/misc/dotfiles/config/sketchybar/helpers/next_event.sh", function(next_event)
		next_event = next_event or ""
		next_event = string.gsub(next_event, "%s+$", "") -- trim trailing whitespace

		-- Format label: time + event (if any)
		local label_text = current_time
		if next_event ~= "" then
			label_text = current_time .. " • " .. next_event
		end

		cal:set({
			icon = icons.calendar,
			label = label_text,
		})
	end)
end)
