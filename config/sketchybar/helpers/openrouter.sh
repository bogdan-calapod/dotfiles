#!/bin/bash

# Fetch OpenRouter credit usage.
# Output format (single line): USED|TOTAL
# Where USED is total_usage and TOTAL is total_credits, both formatted to
# 2 decimals (e.g. "87.10|100.00"). Emits "|" on failure with no cache.

KEY_FILE="$HOME/.config/sketchybar/.openrouter_key"
CACHE_FILE="${TMPDIR:-/tmp}/sketchybar_openrouter_cache"
CACHE_TTL=300 # seconds (5 min) — separate from sketchybar update_freq

emit_empty() {
  # Keep stale cache visible if we have one; otherwise emit empty
  if [[ -f "$CACHE_FILE" ]]; then
    cat "$CACHE_FILE"
  else
    echo "|"
  fi
  exit 0
}

# Serve from cache if fresh
if [[ -f "$CACHE_FILE" ]]; then
  age=$(($(date +%s) - $(stat -f %m "$CACHE_FILE" 2>/dev/null || echo 0)))
  if [[ $age -lt $CACHE_TTL ]]; then
    cat "$CACHE_FILE"
    exit 0
  fi
fi

# Read and trim the API key
[[ -f "$KEY_FILE" ]] || emit_empty
KEY=$(tr -d '[:space:]' <"$KEY_FILE")
[[ -n "$KEY" ]] || emit_empty

RESPONSE=$(curl -fsS --max-time 5 \
  "https://openrouter.ai/api/v1/credits" \
  -H "Authorization: Bearer $KEY" 2>/dev/null)

[[ -n "$RESPONSE" ]] || emit_empty

# Parse total_usage and total_credits.
USED=""
TOTAL=""
if command -v jq >/dev/null 2>&1; then
  USED=$(echo "$RESPONSE" | jq -r '.data.total_usage // empty' 2>/dev/null)
  TOTAL=$(echo "$RESPONSE" | jq -r '.data.total_credits // empty' 2>/dev/null)
fi

# Fallback to grep/sed if jq missing or returned nothing
if [[ -z "$USED" ]]; then
  USED=$(echo "$RESPONSE" | grep -o '"total_usage"[[:space:]]*:[[:space:]]*[0-9.]*' | sed 's/.*:[[:space:]]*//')
fi
if [[ -z "$TOTAL" ]]; then
  TOTAL=$(echo "$RESPONSE" | grep -o '"total_credits"[[:space:]]*:[[:space:]]*[0-9.]*' | sed 's/.*:[[:space:]]*//')
fi

# Require at least a usage value; bail to cache/empty otherwise
[[ -n "$USED" ]] || emit_empty

# Format to 2 decimals (printf tolerates ints and floats)
USED=$(printf '%.2f' "$USED" 2>/dev/null || echo "$USED")
if [[ -n "$TOTAL" ]]; then
  TOTAL=$(printf '%.2f' "$TOTAL" 2>/dev/null || echo "$TOTAL")
fi

OUT="$USED|$TOTAL"
echo "$OUT" | tee "$CACHE_FILE"
