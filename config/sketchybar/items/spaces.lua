local colors = require("colors")
local icons = require("icons")
local settings = require("settings")
local app_icon_map = require("helpers.app_icon_map")

local spaces = {}

-- Resolve an app name to a sketchybar-app-font ligature (":name:") which the
-- app font renders as the app's brand glyph. Unknown apps -> ":default:".
local function get_app_icon(app_name)
	return app_icon_map.get(app_name)
end

local workspaces = get_workspaces()
local current_workspace = get_current_workspace()

-- Currently focused workspace index, kept up to date so empty-space hiding can
-- always keep the focused space visible.
local focused_index = tonumber(current_workspace)

-- Tracks whether each workspace currently has any windows, so visibility can be
-- recomputed when focus changes without re-querying aerospace.
local space_has_windows = {}

-- Show/hide a workspace based on whether it has windows, always keeping the
-- focused workspace visible. This only toggles `drawing`; it deliberately does
-- NOT touch `display`, so the portrait/compact/hot-plug routing in
-- apply_display_layout() stays authoritative.
local function apply_space_visibility(i)
	local visible = space_has_windows[i] or (focused_index == i)
	sbar.set("item." .. i, { drawing = visible })
	sbar.set("item." .. i .. "padding", { drawing = visible })
end

-- Initial display classification, so items are created with the right `display`
-- straight away instead of being moved on the first refresh.
local display_classes = classify_displays(read_displays())
local spaces_display = get_spaces_display_filter(display_classes)
local function split(str, sep)
	local result = {}
	local regex = ("([^%s]+)"):format(sep)
	for each in str:gmatch(regex) do
		table.insert(result, each)
	end
	return result
end

-- Trim helper
local function trim(s)
	return (s:gsub("^%s*(.-)%s*$", "%1"))
end

-- Refresh every workspace's app-icon strip using a SINGLE aerospace call.
--
-- Previously each refresh spawned one `aerospace list-windows --workspace N`
-- subprocess per workspace (10x) on every front_app_switched event, which was
-- the main source of lag. Here we make one `--all` call and partition the
-- results by workspace in Lua.
local refresh_in_flight = false
local refresh_again = false

local function refresh_all_spaces()
	-- Coalesce: if a refresh is already running, mark that we need another pass
	-- when it finishes, instead of launching a second overlapping query.
	if refresh_in_flight then
		refresh_again = true
		return
	end
	refresh_in_flight = true

	sbar.exec("aerospace list-windows --all --format '%{workspace}|%{app-name}'", function(result)
		result = result or ""

		-- Build per-workspace icon strips.
		local strips = {}
		for line in result:gmatch("[^\r\n]+") do
			local ws, app = line:match("^%s*(%d+)%s*|(.*)$")
			if ws then
				ws = tonumber(ws)
				app = trim(app)
				if app ~= "" then
					strips[ws] = (strips[ws] or "") .. "  " .. get_app_icon(app)
				end
			end
		end

		for i, _ in ipairs(workspaces) do
			local strip = strips[i]
			local has_windows = strip ~= nil
			space_has_windows[i] = has_windows
			apply_space_visibility(i)

			if spaces[i] then
				spaces[i]:set({ label = has_windows and strip or " " })
			end
		end

		refresh_in_flight = false
		if refresh_again then
			refresh_again = false
			refresh_all_spaces()
		end
	end)
end

-- Debounced entry point. Rapid events (e.g. a burst of front_app_switched during
-- a workspace switch) collapse into a single refresh ~DEBOUNCE_MS later.
local DEBOUNCE_MS = 120
local debounce_token = 0
local function schedule_refresh()
	debounce_token = debounce_token + 1
	local my_token = debounce_token
	sbar.delay(DEBOUNCE_MS / 1000, function()
		-- Only the most recent scheduled call runs; earlier ones are superseded.
		if my_token == debounce_token then
			refresh_all_spaces()
		end
	end)
end

-- Update all workspace icons (single call, debounced).
local function update_all_workspace_icons()
	schedule_refresh()
end

for i, workspace in ipairs(workspaces) do
	local selected = workspace == current_workspace
	local space = sbar.add("item", "item." .. i, {
		display = spaces_display,
		icon = {
			font = {
				family = settings.font.numbers,
				size = 9.0,
			},
			string = i,
			padding_left = settings.items.padding.left,
			padding_right = settings.items.padding.left,
			color = settings.items.default_color(i),
			highlight_color = settings.items.highlight_color(i),
			highlight = selected,
		},
		label = {
			padding_left = 8,
			padding_right = 15,
			color = settings.items.default_color(i),
			highlight_color = settings.items.highlight_color(i),
			-- App brand glyphs come from the sketchybar-app-font (:name: ligatures).
			-- This font only ships a "Regular" style, so set it explicitly;
			-- inheriting the default label style (Medium) breaks the ligatures.
			font = { family = settings.app_font, style = "Regular", size = 14.0 },
			y_offset = 0,
			highlight = selected,
		},
		padding_right = 1,
		padding_left = 1,
		background = {
			color = settings.items.colors.background,
			border_width = 0,
			height = settings.items.height,
			border_color = selected and settings.items.highlight_color(i) or settings.items.default_color(i),
		},
		popup = {
			background = {
				border_width = 5,
				border_color = colors.black,
			},
		},
	})

	spaces[i] = space

	-- Initial icons are populated by a single batched refresh_all_spaces() call
	-- after the loop (see below), instead of one aerospace call per workspace.

	-- Padding space between each item
	sbar.add("item", "item." .. i .. "padding", {
		display = spaces_display,
		script = "",
		width = settings.items.gap,
	})

	-- Item popup
	local space_popup = sbar.add("item", {
		position = "popup." .. space.name,
		padding_left = 5,
		background = {
			drawing = true,
			image = {
				corner_radius = 9,
				scale = 0.2,
			},
		},
	})

	space:subscribe("aerospace_workspace_change", function(env)
		-- Compare workspace index (i) with focused workspace
		-- env.FOCUSED_WORKSPACE comes as string from shell trigger
		local focused_ws = tonumber(env.FOCUSED_WORKSPACE)
		local prev_ws = tonumber(env.PREV_WORKSPACE)
		local selecteds = focused_ws == i
		space:set({
			icon = {
				highlight = selecteds,
				padding_right = 5,
			},
			label = {
				highlight = selecteds,
			},
			background = {
				border_color = selecteds and settings.items.highlight_color(i) or settings.items.default_color(i),
			},
		})

		-- Keep the focused index current so empty-space hiding always keeps the
		-- focused workspace visible, then re-apply visibility for the spaces
		-- whose focus state just changed. Highlight above is instant; icon
		-- strips are refreshed once via the debounced observer below.
		if focused_ws then
			focused_index = focused_ws
		end
		if focused_ws == i or (prev_ws == i and prev_ws ~= focused_ws) then
			apply_space_visibility(i)
		end
	end)

	space:subscribe("mouse.clicked", function(env)
		local SID = split(env.NAME, ".")[2]
		if env.BUTTON == "other" then
			space_popup:set({
				background = {
					image = "item." .. SID,
				},
			})
			space:set({
				popup = {
					drawing = "toggle",
				},
			})
		else
			sbar.exec("aerospace workspace " .. SID)
		end
	end)

	space:subscribe("mouse.exited", function(_)
		space:set({
			popup = {
				drawing = false,
			},
		})
	end)
end

-- Populate all workspace icons once at startup (single batched call).
refresh_all_spaces()

local space_window_observer = sbar.add("item", {
	drawing = false,
	updates = true,
})

-- One debounced icon refresh per workspace switch (instead of 10 per-space
-- handlers each firing their own). Highlight is handled instantly per-space.
space_window_observer:subscribe("aerospace_workspace_change", function(_)
	schedule_refresh()
end)

-- Handles the small icon indicator for spaces / menus changes
local spaces_indicator = sbar.add("item", {
	display = spaces_display,
	padding_left = 0,
	padding_right = 0,
	icon = {
		padding_left = 0,
		padding_right = 0,
		color = colors.red,
		string = icons.switch.on,
	},
	label = {
		width = 0,
		padding_left = 0,
		padding_right = 8,
		string = "Spaces",
		color = colors.bg1,
	},
	background = {
		color = colors.with_alpha(colors.grey, 0.0),
		border_color = colors.with_alpha(colors.bg1, 0.0),
	},
})

-- front_app_switched is a built-in sketchybar event that fires when any app gains/loses
-- focus, which covers window open, close, and focus changes. Update all workspaces to
-- catch windows appearing or disappearing on any space.
space_window_observer:subscribe("front_app_switched", function(env)
	update_all_workspace_icons()
end)

spaces_indicator:subscribe("swap_menus_and_spaces", function(env)
	local currently_on = spaces_indicator:query().icon.value == icons.switch.on
	spaces_indicator:set({
		icon = currently_on and icons.switch.off or icons.switch.on,
	})
end)

spaces_indicator:subscribe("mouse.entered", function(env)
	sbar.animate("tanh", 30, function()
		spaces_indicator:set({
			background = {
				color = {
					alpha = 1.0,
				},
				border_color = {
					alpha = 1.0,
				},
			},
			icon = {
				color = colors.bg1,
			},
			label = {
				width = "dynamic",
			},
		})
	end)
end)

spaces_indicator:subscribe("mouse.exited", function(env)
	sbar.animate("tanh", 30, function()
		spaces_indicator:set({
			background = {
				color = {
					alpha = 0.0,
				},
				border_color = {
					alpha = 0.0,
				},
			},
			icon = {
				color = colors.grey,
			},
			label = {
				width = 0,
			},
		})
	end)
end)

spaces_indicator:subscribe("mouse.clicked", function(env)
	sbar.trigger("swap_menus_and_spaces")
end)

-- Compact space number (shown on low-resolution monitors only)
local compact_space = sbar.add("item", "compact_space", {
	icon = {
		string = current_workspace,
		font = { family = settings.font.numbers, size = 12.0 },
		padding_right = 4,
		color = colors.red,
	},
	label = { drawing = false },
})

compact_space:subscribe("aerospace_workspace_change", function(env)
	compact_space:set({ icon = { string = env.FOCUSED_WORKSPACE } })
end)

-- Routes each widget variant to the monitors it belongs on:
--   full spaces widget -> landscape monitors taller than 1080px
--   compact number     -> landscape monitors at or below 1080px
--   nothing            -> portrait monitors
--
-- Always sets `drawing` alongside `display` so this is fully idempotent. That
-- matters on hot-plug: hiding an item has to be reversible when the monitor
-- that justified hiding it comes back.
local function apply_display_layout(classes)
	local function target(indices)
		if #indices > 0 then
			return table.concat(indices, ","), true
		end
		-- Keep a valid display index and rely on `drawing` to hide the item.
		return "1", false
	end

	local full_display, full_drawing = target(classes.full)
	local compact_display, compact_drawing = target(classes.compact)

	for i, _ in ipairs(workspaces) do
		-- Set the display routing first. When the full widget is shown, defer the
		-- per-space `drawing` to apply_space_visibility so empty spaces stay
		-- hidden; when routing hides the widget, force everything off.
		spaces[i]:set({ display = full_display })
		sbar.set("item." .. i .. "padding", { display = full_display })
		if full_drawing then
			apply_space_visibility(i)
		else
			spaces[i]:set({ drawing = false })
			sbar.set("item." .. i .. "padding", { drawing = false })
		end
	end

	spaces_indicator:set({ display = full_display, drawing = full_drawing })
	compact_space:set({ display = compact_display, drawing = compact_drawing })
end

apply_display_layout(display_classes)

-- `monitor_change` is fired by ~/.config/aerospace/monitor-watch.sh when the
-- display topology changes (connect, disconnect, rotate, resolution change).
-- The built-in `display_change` event is not usable here: it fires when the
-- *active* display changes, not when displays are added or removed.
sbar.add("event", "monitor_change")

local monitor_observer = sbar.add("item", {
	drawing = false,
	updates = true,
})

monitor_observer:subscribe({ "monitor_change", "system_woke", "forced" }, function()
	-- read_displays is a mach round-trip to sketchybar, not a subprocess, so
	-- it's cheap enough to run inline on the event loop.
	apply_display_layout(classify_displays(read_displays()))
end)
