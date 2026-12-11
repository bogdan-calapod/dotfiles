local settings = require("settings")
local colors = require("colors")
local icons = require("icons")

local HELPERS = "/Users/bogdan/repos/misc/dotfiles/config/sketchybar/helpers/"
local HELPER = HELPERS .. "next_event.sh"
-- Work (Outlook) events: the homelab outlook-sync container (headless Claude
-- Code + the claude.ai Microsoft 365 connector) uploads them to Nextcloud; the
-- Mac pulls that JSON into a cache and a fast reader prints it for the bar.
local OUTLOOK_PULL = HELPERS .. "outlook_pull.sh"
local OUTLOOK_EVENTS = "/usr/bin/python3 " .. HELPERS .. "outlook_events.py"
-- Asks the homelab to sync now (SSH trigger) and waits for the fresh JSON.
local OUTLOOK_REFRESH = HELPERS .. "outlook_refresh.sh"

local SOON_MINUTES = 10
local POPUP_SLOTS = 8
-- The homelab syncs every 30 minutes; two missed runs means something's wrong.
local STALE_SECONDS = 70 * 60

-- Calendar/clock widget, styled like the media widget:
--   [icon] [event time (top, dim)]
--          [event title (bottom, scrolls if long)]
-- The clock (HH:MM) is shown as the title when there is no upcoming event.
-- Left click joins the shown event's Zoom meeting (if any); right click opens a
-- popup with the upcoming work events and a refresh row. When the work data is
-- stale the calendar icon turns into a ⚠; clicking it (or the refresh row)
-- triggers a homelab sync.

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
	popup = { align = "right" },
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

-- Popup: a fixed pool of rows for upcoming work events, plus a refresh row.
local popup_rows = {}
local popup_urls = {}
for i = 1, POPUP_SLOTS do
	local row = sbar.add("item", "calendar.popup." .. i, {
		position = "popup." .. cal_icon.name,
		drawing = false,
		icon = {
			string = "",
			font = { family = settings.calendarfont, size = 12 },
			color = colors.with_alpha(colors.white, 0.6),
			width = 90,
			padding_left = 10,
		},
		label = {
			string = "",
			font = { family = settings.calendarfont, size = 12 },
			color = colors.white,
			max_chars = 40,
			padding_right = 10,
		},
	})
	row:subscribe("mouse.clicked", function()
		local url = popup_urls[i]
		if url and url ~= "" then
			sbar.exec("open '" .. url .. "'")
			cal_icon:set({ popup = { drawing = false } })
		end
	end)
	popup_rows[i] = row
end

local popup_refresh = sbar.add("item", "calendar.popup.refresh", {
	position = "popup." .. cal_icon.name,
	icon = {
		string = "↻",
		font = { family = settings.calendarfont, size = 12 },
		color = colors.with_alpha(colors.white, 0.6),
		width = 90,
		padding_left = 10,
	},
	label = {
		string = "Refresh work calendar",
		font = { family = settings.calendarfont, size = 12 },
		color = colors.with_alpha(colors.white, 0.6),
		padding_right = 10,
	},
})

-- URL of the event currently shown on the bar (used by left click).
local shown_url = ""
-- Manual refresh state. outlook_refresh.sh runs detached and reports through a
-- status file (passed on by outlook_events.py), so nothing here waits on it.
local REFRESH_TIMEOUT = 180 -- a "running" status older than this counts as failed
local REFRESH_FAILED_SHOWN = 60 -- how long a failure stays visible
local refreshing = false -- derived from the status file on every update
local refresh_clicked_at = 0 -- shows ↻ right away, before the script writes
-- When set, replaces the calendar icon: { string, color }. Used for stale work
-- data (⚠), a refresh in progress (↻) and a failed refresh (red ⚠).
local icon_override = nil
local refresh_now -- defined below, used by the icon click handler

local function format_age(seconds)
	if seconds < 60 then
		return "just now"
	elseif seconds < 3600 then
		return math.floor(seconds / 60) .. " min ago"
	end
	return string.format("%dh %02dm ago", math.floor(seconds / 3600), math.floor(seconds % 3600 / 60))
end

-- Refresh row in the popup + the icon override for stale data.
-- refresh is { state = "running"|"ok"|"failed", at = epoch } or nil.
local function update_freshness(fetched_at, refresh, now)
	local age = fetched_at and (now - fetched_at) or nil
	local stale = age == nil or age > STALE_SECONDS

	local state, since = nil, nil
	if refresh then
		state, since = refresh.state, now - refresh.at
	end
	-- Clicked, but the script hasn't written its status yet.
	local pending = now - refresh_clicked_at < 10 and (not refresh or refresh.at < refresh_clicked_at)
	refreshing = pending or (state == "running" and since < REFRESH_TIMEOUT)
	local failed = not refreshing
		and (
			(state == "failed" and since < REFRESH_FAILED_SHOWN)
			or (state == "running" and since < REFRESH_TIMEOUT + REFRESH_FAILED_SHOWN)
		)

	if refreshing then
		icon_override = { string = "↻", color = colors.white }
	elseif failed then
		icon_override = { string = "⚠", color = colors.red }
	elseif stale then
		icon_override = { string = "⚠", color = colors.orange }
	else
		icon_override = nil
	end

	local text, color = nil, colors.with_alpha(colors.white, 0.6)
	if refreshing then
		text = "Refreshing…"
	elseif failed then
		text, color = "Refresh failed, click to retry", colors.red
	elseif age then
		text = "Updated " .. format_age(age)
		if stale then
			color = colors.orange
		end
	else
		text, color = "No work calendar data, click to refresh", colors.orange
	end
	popup_refresh:set({ label = { string = text, color = color } })
end

-- Calendar icon: the override when set, otherwise the regular icon.
local function set_icon(color)
	if icon_override then
		cal_icon:set({ icon = { string = icon_override.string, color = icon_override.color } })
	else
		cal_icon:set({ icon = { string = icons.calendar, color = color } })
	end
end

local function hm_to_minutes(hm)
	local h, m = (hm or ""):match("^(%d+):(%d+)")
	if not h then
		return nil
	end
	return tonumber(h) * 60 + tonumber(m)
end

-- Personal event from next_event.sh --parts: "KIND|HH:MM-HH:MM|TITLE".
local function parse_personal(result, now_minutes)
	result = (result or ""):gsub("%s+$", "")
	local kind, ev_time, title = result:match("^([^|]*)|([^|]*)|(.*)$")
	if not title or title == "" then
		return nil
	end
	local start_min = hm_to_minutes(ev_time)
	if not start_min then
		return nil
	end
	if kind == "tomorrow" then
		start_min = start_min + 1440
	end
	return {
		title = title,
		time = ev_time,
		delta = start_min - now_minutes,
		tomorrow = kind == "tomorrow",
		url = "",
	}
end

-- Work events from outlook_events.py: an optional "!STATE EPOCH" refresh status
-- line, a "#FETCHED_AT" line, then "START|END|URL|TITLE" per event.
-- Returns events, fetched_at (or nil), refresh status (or nil).
local function parse_work(result, now)
	local events, fetched_at, refresh = {}, nil, nil
	for line in (result or ""):gmatch("[^\n]+") do
		local s, e, url, title = line:match("^(%d+)|(%d+)|([^|]*)|(.*)$")
		local stamp = line:match("^#(%d+)$")
		local state, state_at = line:match("^!(%a+) (%d+)$")
		if state then
			refresh = { state = state, at = tonumber(state_at) }
		elseif stamp and tonumber(stamp) > 0 then
			fetched_at = tonumber(stamp)
		elseif s then
			s, e = tonumber(s), tonumber(e)
			events[#events + 1] = {
				title = title,
				time = os.date("%H:%M", s) .. "-" .. os.date("%H:%M", e),
				start = s,
				delta = math.floor((s - now) / 60),
				tomorrow = os.date("%Y%m%d", s) ~= os.date("%Y%m%d", now),
				url = url,
			}
		end
	end
	return events, fetched_at, refresh
end

-- Pick what to show: a meeting starting within SOON_MINUTES beats an ongoing
-- one (e.g. a long focus block); among ongoing events prefer one with a join
-- link, then the most recently started; otherwise the next upcoming event.
local function pick(candidates)
	local soon, current, upcoming
	for _, c in ipairs(candidates) do
		if c.delta > 0 and c.delta <= SOON_MINUTES then
			if not soon or c.delta < soon.delta then
				soon = c
			end
		elseif c.delta <= 0 then
			if
				not current
				or (c.url ~= "" and current.url == "")
				or ((c.url ~= "") == (current.url ~= "") and c.delta > current.delta)
			then
				current = c
			end
		elseif not upcoming or c.delta < upcoming.delta then
			upcoming = c
		end
	end
	return soon or current or upcoming
end

local function update_popup(work)
	local n = 0
	for _, ev in ipairs(work) do
		if n >= POPUP_SLOTS then
			break
		end
		n = n + 1
		local when = ev.tomorrow and (os.date("%a ", ev.start) .. os.date("%H:%M", ev.start))
			or ev.time
		popup_urls[n] = ev.url
		popup_rows[n]:set({
			drawing = true,
			icon = { string = when },
			label = {
				string = (ev.url ~= "" and "📹 " or "") .. ev.title,
				color = ev.delta <= 0 and colors.green or colors.white,
			},
		})
	end
	for i = n + 1, POPUP_SLOTS do
		popup_urls[i] = nil
		popup_rows[i]:set({ drawing = false })
	end
end

local function render(ev, current_time)
	if not ev then
		shown_url = ""
		-- No event: show the date on top and the clock on the (bottom) title line.
		set_icon(colors.white)
		cal_time:set({
			drawing = true,
			label = { string = os.date("%a %d %b"), width = "dynamic" },
		})
		cal_title:set({
			drawing = true,
			label = { string = current_time, color = colors.white, width = "dynamic" },
		})
		return
	end

	shown_url = ev.url
	local time_line, title_color, icon_color = ev.time, colors.white, colors.white
	if ev.delta <= 0 then
		time_line = "🔴 " .. ev.time
	elseif ev.delta <= SOON_MINUTES then
		time_line = "in " .. ev.delta .. "m · " .. ev.time
		title_color = colors.yellow
		icon_color = colors.yellow
	elseif ev.tomorrow then
		time_line = "→ " .. ev.time
	end
	if ev.url ~= "" and icon_color == colors.white then
		icon_color = colors.blue
	end

	set_icon(icon_color)
	cal_time:set({
		drawing = true,
		label = { string = current_time .. " | " .. time_line, width = "dynamic" },
	})
	cal_title:set({
		drawing = true,
		label = { string = ev.title, color = title_color, width = "dynamic" },
	})
end

local function update_calendar()
	local current_time = os.date("%H:%M")
	sbar.exec(HELPER .. " --parts", function(personal_result)
		sbar.exec(OUTLOOK_EVENTS, function(work_result)
			local now = os.time()
			local now_minutes = tonumber(os.date("%H")) * 60 + tonumber(os.date("%M"))
			local work, fetched_at, refresh = parse_work(work_result, now)
			update_popup(work)
			update_freshness(fetched_at, refresh, now)

			local candidates = {}
			for _, ev in ipairs(work) do
				candidates[#candidates + 1] = ev
			end
			local personal = parse_personal(personal_result, now_minutes)
			if personal then
				candidates[#candidates + 1] = personal
			end
			render(pick(candidates), current_time)
		end)
	end)
end

local function pull_work(on_done)
	sbar.exec(OUTLOOK_PULL .. " >/dev/null 2>&1", function()
		update_calendar()
		if on_done then
			on_done()
		end
	end)
end

local function on_click(env)
	if env.BUTTON == "left" and env.NAME == cal_icon.name and icon_override then
		-- The icon is showing ⚠/↻: clicking it asks for a sync instead.
		refresh_now()
	elseif env.BUTTON == "left" and shown_url ~= "" then
		sbar.exec("open '" .. shown_url .. "'")
	else
		cal_icon:set({ popup = { drawing = "toggle" } })
	end
end

-- While a refresh runs, re-read its status every 5s so the bar reacts quickly.
-- Nothing depends on these callbacks: the 30s routine update reads the same
-- status file, so a lost callback only delays the update.
local function watch_refresh(ticks)
	sbar.exec("sleep 5", function()
		update_calendar()
		if ticks > 1 and (refreshing or os.time() - refresh_clicked_at < 15) then
			watch_refresh(ticks - 1)
		end
	end)
end

-- Ask the homelab to sync now. The script runs detached and reports through
-- its status file (see update_freshness).
function refresh_now()
	if refreshing then
		return
	end
	refresh_clicked_at = os.time()
	update_calendar()
	sbar.exec("nohup " .. OUTLOOK_REFRESH .. " >/dev/null 2>&1 &")
	watch_refresh(40)
end

popup_refresh:subscribe("mouse.clicked", refresh_now)

-- Hidden ticker that pulls the work calendar JSON from Nextcloud every 2 minutes.
local outlook_ticker = sbar.add("item", "calendar.outlook_pull", {
	drawing = false,
	update_freq = 120,
})
outlook_ticker:subscribe({ "routine", "system_woke" }, function()
	pull_work()
end)

cal_icon:subscribe({ "forced", "routine", "system_woke" }, update_calendar)
for _, item in ipairs({ cal_icon, cal_time, cal_title }) do
	item:subscribe("mouse.clicked", on_click)
end
cal_icon:subscribe("mouse.exited.global", function()
	cal_icon:set({ popup = { drawing = false } })
end)

update_calendar()
pull_work()
