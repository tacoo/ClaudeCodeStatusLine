#!/bin/bash
# CWD@branch | tokens | %used | %remain | cache Xm | 5h bar in Xh | 7d bar in Xd
# One line; wraps onto more lines when the terminal (COLUMNS) is too narrow

set -f  # disable globbing

VERSION="1.0.5"

if [ "$1" = "--update" ]; then
    old_version="$VERSION"
    tmp=$(mktemp)
    if curl -fsSL https://raw.githubusercontent.com/tacoo/ClaudeCodeStatusLine/main/statusline.sh -o "$tmp"; then
        new_version=$(grep '^VERSION=' "$tmp" | head -1 | cut -d'"' -f2)
        cp "$tmp" "$0" && chmod +x "$0"
        rm -f "$tmp"
        echo "Updated: $0 ($old_version -> ${new_version:-unknown})"
        exit 0
    fi
    rm -f "$tmp"
    echo "Update failed." >&2
    exit 1
fi

input=$(cat)

if [ -z "$input" ]; then
    printf "Claude"
    exit 0
fi

if [ "$1" = "--dump" ]; then
    timestamp=$(date +%Y%m%d%H%M%S)
    script_dir=$(cd "$(dirname "$0")" && pwd)
    dump_file="${script_dir}/statusline.${timestamp}.json"
    printf "%s" "$input" | jq . > "$dump_file" 2>/dev/null
fi

# ANSI colors matching oh-my-posh theme
orange='\033[38;2;255;176;85m'
green='\033[38;2;0;160;0m'
cyan='\033[38;2;46;149;153m'
red='\033[38;2;255;85;85m'
yellow='\033[38;2;230;200;0m'
white='\033[38;2;220;220;220m'
dim='\033[2m'
reset='\033[0m'

# Format token counts (e.g., 50k / 200k)
format_tokens() {
    local num=$1
    if [ "$num" -ge 1000000 ]; then
        awk "BEGIN {printf \"%.1fm\", $num / 1000000}"
    elif [ "$num" -ge 1000 ]; then
        awk "BEGIN {printf \"%.0fk\", $num / 1000}"
    else
        printf "%d" "$num"
    fi
}

# Build a colored progress bar
# Usage: build_bar <pct> <width>
build_bar() {
    local pct=$1
    local width=$2
    [ "$pct" -lt 0 ] 2>/dev/null && pct=0
    [ "$pct" -gt 100 ] 2>/dev/null && pct=100

    local filled=$(( pct * width / 100 ))
    local empty=$(( width - filled ))

    # Color based on usage level
    local bar_color
    if [ "$pct" -ge 90 ]; then bar_color="$red"
    elif [ "$pct" -ge 70 ]; then bar_color="$yellow"
    elif [ "$pct" -ge 50 ]; then bar_color="$orange"
    else bar_color="$green"
    fi

    local filled_str="" empty_str=""
    for ((i=0; i<filled; i++)); do filled_str+="●"; done
    for ((i=0; i<empty; i++)); do empty_str+="○"; done

    printf "${bar_color}${filled_str}${dim}${empty_str}${reset}"
}

# Format remaining time from epoch seconds
format_remaining() {
    local reset_epoch=$1
    [ -z "$reset_epoch" ] || [ "$reset_epoch" = "0" ] || [ "$reset_epoch" = "null" ] && return

    local now_epoch diff
    now_epoch=$(date +%s)
    diff=$(( reset_epoch - now_epoch ))

    if [ "$diff" -le 0 ]; then
        printf "0m"
        return
    fi

    local days=$(( diff / 86400 ))
    local hours=$(( (diff % 86400) / 3600 ))
    local mins=$(( (diff % 3600) / 60 ))

    if [ "$days" -gt 0 ]; then
        printf "%dd%dh" "$days" "$hours"
    elif [ "$hours" -gt 0 ]; then
        printf "%dh%dm" "$hours" "$mins"
    else
        printf "%dm" "$mins"
    fi
}

# ===== Extract data from JSON =====

# Context window
size=$(echo "$input" | jq -r '.context_window.context_window_size // 200000')
[ "$size" -eq 0 ] 2>/dev/null && size=200000

# Pre-computed percentages
pct_used=$(echo "$input" | jq -r '(.context_window.used_percentage // 0) | round')
pct_remain=$(echo "$input" | jq -r '(.context_window.remaining_percentage // 100) | round')

# Token counts for display
input_tokens=$(echo "$input" | jq -r '.context_window.current_usage.input_tokens // 0')
cache_create=$(echo "$input" | jq -r '.context_window.current_usage.cache_creation_input_tokens // 0')
cache_read=$(echo "$input" | jq -r '.context_window.current_usage.cache_read_input_tokens // 0')
current=$(( input_tokens + cache_create + cache_read ))

# Claude Code may compute used_percentage against a smaller effective limit
# than context_window_size (e.g. ~400k while the size says 1M). Derive the
# limit from the percentage so tokens and % agree. Keep context_window_size
# when it is consistent with the (rounded) percentage; otherwise round the
# derived limit to the nearest 50k.
eff_size=$(echo "$input" | jq -r --argjson cur "$current" --argjson size "$size" '
    (.context_window.used_percentage // 0) as $p
    | if $p > 0 and $cur > 0 then
        ($cur * 100 / ($p + 0.5)) as $lo
        | (if $p > 0.5 then $cur * 100 / ($p - 0.5) else infinite end) as $hi
        | if $size >= $lo and $size <= $hi then $size
          else ([((($cur * 100 / $p) / 50000) | round) * 50000, 50000] | max) as $e
               | [$e, $size] | min
          end
      else $size end')
[ -z "$eff_size" ] || [ "$eff_size" = "null" ] && eff_size=$size

used_tokens=$(format_tokens $current)
total_tokens=$(format_tokens $eff_size)

# ===== Build segments =====
segments=()
sep=" ${dim}|${reset} "

# Current working directory
cwd=$(echo "$input" | jq -r '.cwd // empty')
if [ -n "$cwd" ]; then
    display_dir="${cwd##*/}"
    git_branch=$(git -C "${cwd}" rev-parse --abbrev-ref HEAD 2>/dev/null)
    seg="${cyan}${display_dir}${reset}"
    if [ -n "$git_branch" ]; then
        seg+="${dim}@${reset}${green}${git_branch}${reset}"
    fi
    segments+=("$seg")
fi

segments+=("${orange}${used_tokens}/${total_tokens}${reset}")
segments+=("${green}${pct_used}%${reset} ${dim}used${reset}")
segments+=("${cyan}${pct_remain}%${reset} ${dim}remain${reset}")

# Prompt cache (context) timeout in minutes
cache_expires=$(echo "$input" | jq -r '.prompt_cache.expires_at // empty | floor')
if [ -n "$cache_expires" ]; then
    cache_diff=$(( cache_expires - $(date +%s) ))
    if [ "$cache_diff" -gt 0 ]; then
        cache_mins=$(( (cache_diff + 59) / 60 ))
        cache_color="$green"
        [ "$cache_mins" -le 1 ] && cache_color="$yellow"
        segments+=("${dim}cache${reset} ${cache_color}${cache_mins}m${reset}")
    else
        segments+=("${dim}cache${reset} ${red}cold${reset}")
    fi
fi

# Preferred line break when everything does not fit on one line
segments+=("BREAK")

# ===== Rate limits from status line JSON =====
bar_width=6

# 5-hour limit
five_hour_pct=$(echo "$input" | jq -r '.rate_limits.five_hour.used_percentage // empty | if . then round else empty end')
if [ -n "$five_hour_pct" ]; then
    five_hour_reset=$(echo "$input" | jq -r '.rate_limits.five_hour.resets_at // 0')
    five_hour_remaining=$(format_remaining "$five_hour_reset")
    five_hour_bar=$(build_bar "$five_hour_pct" "$bar_width")

    seg=" ${five_hour_bar} ${cyan}${five_hour_pct}%${reset}"
    [ -n "$five_hour_remaining" ] && seg+=" ${dim}in ${five_hour_remaining}${reset}"
    segments+=("$seg")
fi

# 7-day limit
seven_day_pct=$(echo "$input" | jq -r '.rate_limits.seven_day.used_percentage // empty | if . then round else empty end')
if [ -n "$seven_day_pct" ]; then
    seven_day_reset=$(echo "$input" | jq -r '.rate_limits.seven_day.resets_at // 0')
    seven_day_remaining=$(format_remaining "$seven_day_reset")
    seven_day_bar=$(build_bar "$seven_day_pct" "$bar_width")

    seg=" ${seven_day_bar} ${cyan}${seven_day_pct}%${reset}"
    [ -n "$seven_day_remaining" ] && seg+=" ${dim}in ${seven_day_remaining}${reset}"
    segments+=("$seg")
fi

# Version
version=$(echo "$input" | jq -r '.version // empty')
if [ -n "$version" ]; then
    segments+=("${dim}v${version}${reset}")
fi

# ===== Join segments, wrapping to more lines when the terminal is narrow =====
# Claude Code passes the terminal width in COLUMNS; keep 4 columns for its padding.
max_width=0
[[ "$COLUMNS" =~ ^[0-9]+$ ]] && max_width=$(( COLUMNS - 4 ))

sep_len=3

# Visible width of a segment: drop color codes (literal \033 or real ESC from
# build_bar), count each bar dot as one column.
esc=$(printf '\033')
visible_len() {
    local s="$1"
    s=$(printf '%s' "$s" | sed -e 's/\\033\[[0-9;]*m//g' -e "s/${esc}\[[0-9;]*m//g")
    s="${s//●/x}"
    s="${s//○/x}"
    seg_len=${#s}
}

# Does everything fit on one line?
wrap=0
if [ "$max_width" -gt 0 ]; then
    total=0
    for seg in "${segments[@]}"; do
        [ "$seg" = "BREAK" ] && continue
        visible_len "$seg"
        [ "$total" -gt 0 ] && total=$(( total + sep_len ))
        total=$(( total + seg_len ))
    done
    [ "$total" -gt "$max_width" ] && wrap=1
fi

out=""
line_len=0
force_break=0
for seg in "${segments[@]}"; do
    if [ "$seg" = "BREAK" ]; then
        [ "$wrap" -eq 1 ] && force_break=1
        continue
    fi
    visible_len "$seg"
    if [ -z "$out" ]; then
        out="${seg# }"
        visible_len "$out"
        line_len=$seg_len
    elif [ "$force_break" -eq 1 ] || { [ "$wrap" -eq 1 ] && [ $(( line_len + sep_len + seg_len )) -gt "$max_width" ]; }; then
        seg="${seg# }"
        visible_len "$seg"
        out+="\n${seg}"
        line_len=$seg_len
    else
        out+="${sep}${seg}"
        line_len=$(( line_len + sep_len + seg_len ))
    fi
    force_break=0
done

printf "%b" "$out"

exit 0
