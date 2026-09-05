local colors = require("colors")
local settings = require("settings")

-- Note: the custom "timew_change" event is registered in openrouter.lua (loaded
-- earlier), so subscribers exist before this widget triggers it. We only trigger
-- it here; we do not re-add it (re-adding can drop existing subscribers).

local PARSER = "~/repos/misc/dotfiles/tools/timew-parser.sh"

-- Two-line stacked widget, styled like the media / calendar widgets:
--   [icon] [current time (top, dim)]
--          [tracking info (bottom, scrolls if long)]
--
-- Right-position items render left->right in add-order (first-added is leftmost),
-- so the icon is added first to sit at the left of the group.

local timew_icon = sbar.add("item", "widgets.timew", {
	position = "right",
	update_freq = 30,
	-- Keep updating even while hidden (no-tracking) so it can reveal itself when
	-- tracking resumes.
	updates = true,
	icon = {
		string = "⌚",
		font = {
			family = settings.font.text,
			style = settings.font.style_map["Bold"],
			size = 14.0,
		},
		color = colors.blue,
		padding_left = 8,
		padding_right = 4,
	},
	label = { drawing = false },
	background = {
		height = 22,
		color = { alpha = 0 },
		border_color = { alpha = 0 },
		drawing = true,
	},
	padding_right = 2,
})

-- Top line: current wall-clock time (like calendar.time / media.artist).
local timew_time = sbar.add("item", "widgets.timew.time", {
	position = "right",
	icon = { drawing = false },
	label = {
		string = "",
		font = { family = settings.font.text, size = 9 },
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

-- Bottom line: current tracking info (like calendar.title / media.title).
-- This item carries the real width for the stacked group so neighboring widgets
-- don't overlap; the time line above overlays it with zero width.
local timew_info = sbar.add("item", "widgets.timew.info", {
	position = "right",
	icon = { drawing = false },
	label = {
		string = "",
		font = { family = settings.font.text, size = 12 },
		color = colors.white,
		max_chars = 24,
		y_offset = -5,
		padding_right = 8,
	},
	background = { border_width = 0 },
	padding_left = 0,
	padding_right = 0,
	width = "dynamic",
})

-- Function to update timew display
local function update_timew()
	sbar.exec(PARSER, function(result)
		local output = result:gsub("%s+", " "):gsub("^%s*(.-)%s*$", "%1") -- trim whitespace

		-- Publish the current tracking text so dependent widgets can react.
		sbar.trigger("timew_change", { text = output })

		if output == "🕑" then
			-- No active time tracking -> hide the whole widget.
			timew_icon:set({ drawing = false })
			timew_time:set({ drawing = false, label = { string = "", width = 0 } })
			timew_info:set({ drawing = false, label = { string = "", width = 0 } })
		else
			-- Active time tracking. The parser emits "<duration>  <task info>",
			-- e.g. "1:15:48  🔧 Miscellaneous Planning". Show the tracked duration
			-- on the top line and the task info on the bottom.
			local duration, task = output:match("^(%S+)%s+(.*)$")
			if not duration then
				duration = output
				task = ""
			end

			timew_icon:set({ drawing = true, icon = { string = "⌚", color = colors.green } })
			timew_time:set({
				drawing = true,
				label = { string = duration, width = "dynamic" },
			})
			timew_info:set({
				drawing = true,
				label = { string = task, color = colors.white, width = "dynamic" },
			})
		end
	end)
end

-- Subscribe to routine event (triggered by update_freq) and other standard events
timew_icon:subscribe({ "routine", "forced" }, function(env)
	update_timew()
end)

-- Initial update
update_timew()

-- Click to open timewarrior in a terminal
timew_icon:subscribe("mouse.clicked", function(env)
	sbar.exec("open -a Terminal && sleep 0.5 && osascript -e 'tell application \"Terminal\" to do script \"timew\"'")
end)

-- Padding after the timew group
sbar.add("item", "widgets.timew.padding", {
	position = "right",
	width = settings.group_paddings,
})
