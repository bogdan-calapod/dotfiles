function dump(o)
    if type(o) == 'table' then
        local s = '{ '
        for k, v in pairs(o) do
            if type(k) ~= 'number' then
                k = '"' .. k .. '"'
            end
            s = s .. '[' .. k .. '] = ' .. dump(v) .. ','
        end
        return s .. '} '
    else
        return tostring(o)
    end
end

function explode(div, str)
    if (div == '') then
        return false
    end
    local pos, arr = 0, {}
    for st, sp in function()
        return string.find(str, div, pos, true)
    end do
        table.insert(arr, string.sub(str, pos, st - 1))
        pos = sp + 1
    end
    table.insert(arr, string.sub(str, pos))
    return arr
end

function parse_string_to_table(s)
    local result = {}
    for line in s:gmatch("([^\n]+)") do
        table.insert(result, line)
    end
    return result
end

-- Run a command and return its stdout, or "" if the process can't be spawned
-- or returns nothing. Guards against aerospace not being up yet (e.g. during a
-- restart / on wake), which previously let a nil result reach the parsers.
function popen_read(cmd)
    local file = io.popen(cmd)
    if not file then
        return ""
    end
    local result = file:read("*a")
    file:close()
    return result or ""
end

function get_workspaces()
    return parse_string_to_table(popen_read("aerospace list-workspaces --all"))
end

function get_current_workspace()
    return parse_string_to_table(popen_read("aerospace list-workspaces --focused"))[1]
end

function get_monitors()
    return parse_string_to_table(popen_read("aerospace list-monitors | awk '{print $1}'"))
end

function get_workspaces_on_monitor(monitor)
    return parse_string_to_table(popen_read("aerospace list-workspaces --monitor " .. monitor), "\n")
end

function get_visible_workspace_on_monitor(monitor)
    return parse_string_to_table(popen_read("aerospace list-workspaces --monitor " .. monitor .. " --visible"))[1]
end

-- Reads display geometry from sketchybar itself.
--
-- This is deliberately not derived from `displayplacer`, `system_profiler` or
-- monitor arrangement: sketchybar's `display=` property indexes into SkyLight's
-- managed display list (see `display_arrangement` in sketchybar's display.c),
-- which is *not* ordered by arrangement origin. Asking sketchybar directly is
-- the only way to get indices that are correct by construction.
--
-- `frame` is CGDisplayBounds, i.e. points rather than native pixels, so the
-- dimensions here are the scaled/logical resolution. That is the right unit:
-- the bar is laid out in points, so a HiDPI panel that "looks like" 1512x982
-- has 1512 points of room for items regardless of its physical pixel count.
--
-- Rotation needs no special handling either, since a rotated display reports
-- already-swapped bounds (a 2560x1440 panel at 90 degrees reads as 1440x2560).
function read_displays()
	local displays = sbar.query("displays")
	if type(displays) ~= "table" then
		return {}
	end
	return displays
end

-- Sorts display indices into the three ways the spaces widget can be rendered.
-- The checks are ordered so the classes stay mutually exclusive: portrait wins
-- over the low-resolution rule.
function classify_displays(displays)
	local classes = { full = {}, compact = {}, hidden = {} }

	for _, d in ipairs(displays or {}) do
		local id = d["arrangement-id"]
		local frame = d.frame

		if id and frame and frame.w and frame.h then
			local class
			if frame.w < frame.h then
				class = "hidden" -- portrait / rotated: no spaces widget at all
			elseif frame.h <= 1080 then
				class = "compact" -- low-res: just the focused workspace number
			else
				class = "full"
			end
			-- %d, not tostring(): the JSON decoder hands back a float, which
			-- would otherwise stringify as "1.0" and never match a display.
			table.insert(classes[class], string.format("%d", id))
		end
	end

	for _, indices in pairs(classes) do
		table.sort(indices, function(a, b)
			return tonumber(a) < tonumber(b)
		end)
	end

	return classes
end

-- Returns a comma-separated display index string of monitors that show any form
-- of the spaces widget (full or compact). Portrait displays are excluded.
-- Falls back to "active" if the query yields nothing, so we never end up
-- hiding the widget on every display.
function get_spaces_display_filter(classes)
	classes = classes or classify_displays(read_displays())

	local allowed = {}
	for _, idx in ipairs(classes.full) do
		table.insert(allowed, idx)
	end
	for _, idx in ipairs(classes.compact) do
		table.insert(allowed, idx)
	end

	if #allowed == 0 then
		return "active"
	end

	table.sort(allowed, function(a, b)
		return tonumber(a) < tonumber(b)
	end)
	return table.concat(allowed, ",")
end

-- Returns a comma-separated display index string of the FULL monitors only
-- (large landscape displays). Compact (low-res) AND portrait displays are both
-- excluded, so widgets registered as "hide on compact" also stay hidden on
-- portrait screens. Returns "" when there are no full displays (callers should
-- treat "" as "draw nowhere").
function get_noncompact_display_filter(classes)
	classes = classes or classify_displays(read_displays())

	local allowed = {}
	for _, idx in ipairs(classes.full) do
		table.insert(allowed, idx)
	end

	table.sort(allowed, function(a, b)
		return tonumber(a) < tonumber(b)
	end)
	return table.concat(allowed, ",")
end

function is_workspace_selected(workspace)
    local available_monitors = get_monitors()
    -- print("Checking: " .. workspace .. " Available monitors: " .. dump(available_monitors))
    for _, monitor in ipairs(available_monitors) do
        local visible_workspace = get_visible_workspace_on_monitor(monitor)
        -- print('types' .. type(visible_workspace) .. ' - ' .. type(workspace))
        -- print("Checking: " .. workspace .. " On Monitor: " .. monitor .. " Result: " .. visible_workspace .. ' - ', (visible_workspace == workspace))
        if visible_workspace == workspace then
            return true
        end
    end

    return false
end

