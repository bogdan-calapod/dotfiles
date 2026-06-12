local colors = require("colors")
local icons = require("icons")
local settings = require("settings")

local asryx = sbar.add("item", "widgets.asryx", {
	position = "right",
	icon = {
		string = icons.asryx.default,
		drawing = false,
		color = colors.red,
		font = {
			style = settings.font.style_map["Regular"],
			size = 16.0,
		},
	},
	label = {
		drawing = false,
	},
	update_freq = 1,
})

local asryx_padding = sbar.add("item", "widgets.asryx.padding", {
	position = "right",
	width = 0,
})

local function check_asryx_status()
	sbar.exec("asryx status 2>/dev/null", function(result)
		local status = (result or ""):gsub("^%s+", ""):gsub("%s+$", "")

		if status == "" or status == "idle" then
			asryx:set({
				icon = { drawing = false },
			})
			asryx_padding:set({ width = 0 })
			return
		end

		local icon_string = icons.asryx.default
		local icon_color = colors.red

		if status == "recording" then
			icon_string = icons.asryx.recording
			icon_color = colors.red
		elseif status:match("transcrib") or status:match("processing") then
			icon_string = icons.asryx.transcribing
			icon_color = colors.yellow
		end

		asryx:set({
			icon = {
				string = icon_string,
				color = icon_color,
				drawing = true,
			},
		})
		asryx_padding:set({ width = settings.group_paddings })
	end)
end

check_asryx_status()

asryx:subscribe({ "routine", "forced", "system_woke" }, check_asryx_status)

asryx:subscribe("mouse.clicked", function(env)
	-- Left click toggles recording, mirrors running `asryx` from CLI
	sbar.exec("asryx >/dev/null 2>&1 &", function()
		check_asryx_status()
	end)
end)

return asryx
