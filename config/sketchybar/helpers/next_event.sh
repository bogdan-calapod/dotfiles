#!/bin/bash

# Output modes:
#   (default)  -> "PREFIX TITLE (TIME)" single formatted string (legacy)
#   --parts    -> "PREFIX|TIME|TITLE"     machine-parseable, un-truncated title
#
# PREFIX is "current" for an ongoing event, "next" for a later event today,
# "tomorrow" for an event tomorrow, or "" when there is no event.
PARTS_MODE=false
[[ "$1" == "--parts" ]] && PARTS_MODE=true

# The "PDQ" calendar mirrors the work (Outlook) events; calendar.lua reads those
# straight from the outlook_events cache (with join links), so skip the mirror.
EXCLUDED_CALENDARS="PDQ"

# Clean an event title for parts output: strip ANSI escapes, control chars, and
# any leading symbol/emoji/whitespace prefix (e.g. icalbuddy's "🗓️ ") so the
# title starts with real text.
clean_title() {
  printf '%s' "$1" | python3 -c '
import sys, re, unicodedata
s = sys.stdin.read()
s = re.sub(r"\x1b\[[0-9;]*m", "", s)               # ANSI color codes
s = "".join(c for c in s if unicodedata.category(c)[0] != "C")  # control chars
# Drop a leading run of symbols/punctuation/emoji + spaces.
s = re.sub(r"^[\s\W\uFE0F]+", "", s)
print(s.strip())
'
}

# Get next event from icalbuddy with proper error handling
get_next_event() {
  # Get current time in minutes since midnight for comparison
  local current_hour=$(date +%H)
  local current_minute=$(date +%M)
  # Force base-10 so leading-zero values (e.g. "08") aren't parsed as octal.
  local current_minutes=$((10#$current_hour * 60 + 10#$current_minute))
  
  # Try to get events for today first
  local events_today=$(icalbuddy -ec "$EXCLUDED_CALENDARS" -ea -nc -n -f -tf "%H:%M" eventsToday 2>/dev/null)

  if [[ -n "$events_today" ]]; then
    local event_title=""
    local best_event=""
    local best_time=""
    local best_start_minutes=99999
    local is_current=false
    
    while IFS= read -r line; do
      # Check if this is an event title line (has • but exclude phone numbers)
      if [[ $line =~ •.*$ ]] && [[ ! $line =~ \+[0-9].* ]]; then
        event_title=$(echo "$line" | sed 's/.*• //' | sed 's/\[[0-9;]*m//g' | sed 's/^[[:space:]]*//' | sed 's/[[:space:]]*$//')
      # Check if this is a time line
      elif [[ $line =~ [0-9][0-9]:[0-9][0-9].*-.*[0-9][0-9]:[0-9][0-9] ]]; then
        local time_match=$(echo "$line" | grep -o '[0-9][0-9]:[0-9][0-9] - [0-9][0-9]:[0-9][0-9]')
        if [[ -n "$time_match" ]]; then
          local start_time=$(echo "$time_match" | cut -d' ' -f1)
          local end_time=$(echo "$time_match" | cut -d' ' -f3)
          
          # Convert times to minutes for comparison.
          # Force base-10 (10#) so leading-zero hours/minutes like "08"/"09"
          # are not misread as invalid octal.
          local start_hour=${start_time%:*}
          local start_minute=${start_time#*:}
          local start_minutes=$((10#$start_hour * 60 + 10#$start_minute))
          
          local end_hour=${end_time%:*}
          local end_minute=${end_time#*:}
          local end_minutes=$((10#$end_hour * 60 + 10#$end_minute))
          
          # Check if this event is currently happening
          if [[ $start_minutes -le $current_minutes && $current_minutes -lt $end_minutes ]]; then
            # Current ongoing event - this takes priority
            best_event="$event_title"
            best_time="$start_time-$end_time"
            is_current=true
            break
          # Check if this event is upcoming and better than our current best
          elif [[ $start_minutes -gt $current_minutes && $start_minutes -lt $best_start_minutes ]]; then
            best_event="$event_title"
            best_time="$start_time-$end_time"
            best_start_minutes=$start_minutes
            is_current=false
          fi
        fi
      fi
    done <<< "$events_today"
    
    # Format the result if we found an event
    if [[ -n "$best_event" && -n "$best_time" ]]; then
      if [[ $PARTS_MODE == true ]]; then
        local kind="next"
        [[ $is_current == true ]] && kind="current"
        printf '%s|%s|%s\n' "$kind" "$best_time" "$(clean_title "$best_event")"
        return
      fi

      local prefix=""
      if [[ $is_current == true ]]; then
        prefix="🔴 "  # Red circle for current event
      fi
      
      local result="$prefix$best_event ($best_time)"
      
      # Limit total length to fit in status bar
      if [[ ${#result} -gt 50 ]]; then
        local title_limit=$((45 - ${#best_time} - ${#prefix}))
        best_event="${best_event:0:$title_limit}..."
        result="$prefix$best_event ($best_time)"
      fi
      
      echo "$result"
      return
    fi
  fi

  # If no events today, try tomorrow
  local events_tomorrow=$(icalbuddy -ec "$EXCLUDED_CALENDARS" -nc -f -tf "%H:%M" eventsFrom:tomorrow to:tomorrow 2>/dev/null)
  if [[ -n "$events_tomorrow" ]]; then
    local event_title=""
    local event_time=""
    
    while IFS= read -r line; do
      if [[ $line =~ •.*$ ]] && [[ ! $line =~ \+[0-9].* ]]; then
        event_title=$(echo "$line" | sed 's/.*• //' | sed 's/\[[0-9;]*m//g' | sed 's/^[[:space:]]*//' | sed 's/[[:space:]]*$//')
      elif [[ $line =~ [0-9][0-9]:[0-9][0-9].*-.*[0-9][0-9]:[0-9][0-9] ]]; then
        local time_match=$(echo "$line" | grep -o '[0-9][0-9]:[0-9][0-9] - [0-9][0-9]:[0-9][0-9]')
        if [[ -n "$time_match" ]]; then
          event_time=$(echo "$time_match" | sed 's/ - /-/')
          break  # Take the first event tomorrow
        fi
      fi
    done <<< "$events_tomorrow"
    
    if [[ -n "$event_title" && -n "$event_time" ]]; then
      if [[ $PARTS_MODE == true ]]; then
        printf 'tomorrow|%s|%s\n' "$event_time" "$(clean_title "$event_title")"
        return
      fi

      local result="→ $event_title ($event_time)"
      
      if [[ ${#result} -gt 40 ]]; then
        local title_limit=$((35 - ${#event_time}))
        event_title="${event_title:0:$title_limit}..."
        result="→ $event_title ($event_time)"
      fi
      
      echo "$result"
      return
    fi
  fi

  # No events found
  if [[ $PARTS_MODE == true ]]; then
    printf '||\n'
  else
    echo ""
  fi
}

# Execute and return result
get_next_event