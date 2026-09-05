local icons = require("icons")
local colors = require("colors")
local settings = require("settings")

-- Execute the event provider binary which provides the event "cpu_update" for
-- the cpu load data, which is fired every 2.0 seconds.
sbar.exec("killall cpu_load >/dev/null; $CONFIG_DIR/helpers/event_providers/cpu_load/bin/cpu_load cpu_update 10.0")

local THRESHOLD = 50 -- only show the cpu widget when load exceeds this

local cpu = sbar.add("graph", "widgets.cpu", 42, {
	position = "left",
	drawing = false, -- hidden until load > THRESHOLD
	updates = true, -- must keep receiving cpu_update while hidden to un-hide itself
	graph = {
		color = colors.blue,
	},
	background = {
		height = 22,
		color = {
			alpha = 0,
		},
		border_color = {
			alpha = 0,
		},
		drawing = true,
	},
	icon = {
		string = icons.cpu,
		font = {
			family = settings.sf_font,
			size = 14.0,
		},
	},
	label = {
		string = "cpu ??%",
		font = {
			family = settings.font.numbers,
			style = settings.font.style_map["Bold"],
			size = 8.0,
		},
		align = "right",
		padding_right = 0,
		width = 0,
		y_offset = 4,
	},
	padding_right = settings.paddings + 6,
})

cpu:subscribe("cpu_update", function(env)
	-- Also available: env.user_load, env.sys_load
	local load = tonumber(env.total_load)

	-- Only show the widget when load is high; hide it otherwise.
	if not load or load <= THRESHOLD then
		cpu:set({ drawing = false })
		return
	end

	cpu:push({ load / 100. })

	local color = colors.blue
	if load > 30 then
		if load < 60 then
			color = colors.yellow
		elseif load < 80 then
			color = colors.orange
		else
			color = colors.red
		end
	end

	cpu:set({
		drawing = true,
		graph = {
			color = color,
		},
		label = "cpu " .. env.total_load .. "%",
	})
end)

cpu:subscribe("mouse.clicked", function(env)
	sbar.exec("open -a 'Activity Monitor'")
end)

-- Background around the cpu item
sbar.add("bracket", "widgets.cpu.bracket", { cpu.name }, {
	background = {
		color = colors.transparent,
		border_color = colors.transparent,
		border_width = 1,
	},
})

-- Background around the cpu item
sbar.add("item", "widgets.cpu.padding", {
	position = "left",
	width = settings.group_paddings,
})

-- Hidden on compact (low-res) displays.
require("helpers.compact_hide").register("widgets.cpu", "widgets.cpu.bracket", "widgets.cpu.padding")
