#!/bin/bash
# Claude Code statusline. Needs jq.
# model | effort | style › cwd | (branch)  <flex>  ctx%  +added -removed  $cost
in=$(cat)
j() { jq -r "$1 // empty" <<<"$in"; }

style=$(j .output_style.name)
cwd=$(j '.workspace.current_dir // .cwd')
ctx=$(jq -r '(.context_window.current_usage // empty) | ((.input_tokens // 0) + (.cache_creation_input_tokens // 0) + (.cache_read_input_tokens // 0))' <<<"$in")
[ -z "$ctx" ] || [ "$ctx" = 0 ] && ctx=$(jq -r '(.context_window.context_window_size // 0) as $w | (.context_window.used_percentage // empty) | . * $w / 100 | floor' <<<"$in")
model=$(j '.model.id // .model.display_name')
add=$(j .cost.total_lines_added)
del=$(j .cost.total_lines_removed)
cost=$(j .cost.total_cost_usd)

branch=$(git -C "$cwd" branch --show-current 2>/dev/null)
if [ -z "$branch" ] && [ -e "$cwd/.jj" ] || { [ -z "$branch" ] && jj root -R "$cwd" >/dev/null 2>&1; }; then
  branch=$(jj -R "$cwd" --ignore-working-copy log -r 'latest(::@ & bookmarks())' --no-graph -T 'local_bookmarks.map(|b| b.name()).join(" ")' 2>/dev/null | awk '{print $1}')
fi
[ -z "$branch" ] && branch=$(git -C "$cwd" rev-parse --short HEAD 2>/dev/null)
full=$branch
[ ${#branch} -gt 64 ] && branch="${branch:0:63}…"

WHITE=$'\e[97m'; R=$'\e[0m'; DIM=$'\e[2m'; ITAL=$'\e[3m'
BLUE=$'\e[38;2;122;162;247m'; GREEN=$'\e[38;2;158;206;106m'
RED=$'\e[38;2;247;118;142m'; YELLOW=$'\e[38;2;224;175;104m'

left="${WHITE}${cwd##*/}${R}"
[ -n "$style" ] && [ "$style" != "default" ] && left+=" ${DIM}|${R} ${ITAL}${WHITE}${style}${R}"

ticket=$(grep -oE '[A-Z][A-Z0-9]+-[0-9]+' <<<"$branch" | head -1)
link() { printf '\e]8;;%s\a%s\e]8;;\a' "$1" "$2"; }
PURPLE=$'\e[38;2;187;154;247m'
icons=""
if [ -n "$branch" ]; then
  # Jira ticket -> icon on the right (opens the issue)
  [ -n "$ticket" ] && icons+="$(link "https://jira.inpost.pl/browse/${ticket}" " ${WHITE}${R} ")"
  # GitLab MR icon coloured by state (open green, merged purple, closed red); cached glab lookup, hidden if no MR
  repo=$(git -C "$cwd" remote get-url origin 2>/dev/null | sed -E 's#^(git@|https?://)[^:/]+[:/]##; s#\.git$##')
  if [ -n "$repo" ]; then
    mrurl=""; mrcol=$BLUE
    cdir=~/.cache/claude-statusline; mkdir -p "$cdir"
    cf="$cdir/$(md5 -qs "$repo|$full")"
    if [ -s "$cf" ]; then
      IFS=$'\t' read -r u iid st <"$cf"
      if [ "${u:0:4}" = http ]; then
        mrurl=$u
        case "$st" in merged) mrcol=$PURPLE;; opened) mrcol=$GREEN;; closed) mrcol=$RED;; esac
      fi
    fi
    if [ ! -f "$cf" ] || [ -n "$(find "$cf" -mmin +5 2>/dev/null)" ]; then
      ( r=$(glab api "projects/${repo//\//%2F}/merge_requests?source_branch=${full//\//%2F}&order_by=updated_at&per_page=1" 2>/dev/null | jq -r '.[0] | "\(.web_url)\t\(.iid)\t\(.state)"' 2>/dev/null)
        case "$r" in http*) printf '%s\n' "$r" > "$cf";; *) echo "-" > "$cf";; esac ) >/dev/null 2>&1 &
    fi
    [ -n "$mrurl" ] && icons+="$(link "$mrurl" " ${mrcol}${R} ")"
  fi
  left+=" ${BLUE} @@BR@@${R}"
fi

# right block: ctx tokens | +added -removed | $cost
right=""
if [ -n "$ctx" ]; then
  if [ "$ctx" -ge 100000 ]; then tok="$((ctx / 1000))k"
  elif [ "$ctx" -ge 1000 ]; then tok="$((ctx / 1000)).$((ctx % 1000 / 100))k"
  else tok="$ctx"; fi
  right+="${WHITE}${tok}${R}"
fi
if [ -n "$add$del" ]; then
  [ -n "$right" ] && right+=" ${DIM}|${R}"
  [ -n "$add" ] && right+=" ${GREEN}+${add}${R}"
  [ -n "$del" ] && right+=" ${RED}-${del}${R}"
fi
[ -n "$cost" ] && right+=" ${DIM}|${R} ${YELLOW}\$$(printf '%.2f' "$cost")${R}"
[ -n "$icons" ] && right+=" ${DIM}|${R}${icons}"
right="${right# }"

# Opus warning: ⚠ at both ends
case "$model" in
  *opus*|*Opus*) left="${YELLOW}⚠${R} ${left}"; right+=" ${YELLOW}⚠${R}";;
esac

# flex spacer: fill to terminal width, min 4 spaces
cols=${COLUMNS:-0}
[ "$cols" -eq 0 ] && cols=$({ stty size </dev/tty; } 2>/dev/null | awk '{print $2}')
cols=${cols:-0}
strip() { sed -e $'s/\e\\[[0-9;]*m//g' -e $'s/\e]8;;[^\a]*\a//g' <<<"$1"; }
used=$(( $(strip "$left" | LC_ALL=en_US.UTF-8 wc -m) - 6 + $(strip "$right" | LC_ALL=en_US.UTF-8 wc -m) ))
# fit the branch into whatever width is left (min 4 pad + 4 margin)
if [ "$cols" -gt 0 ]; then
  avail=$(( cols - 8 - used ))
  [ $avail -lt 12 ] && avail=12
  [ ${#branch} -gt $avail ] && branch="${branch:0:$((avail-1))}…"
fi
left=${left//@@BR@@/$branch}
used=$(( used + ${#branch} ))
pad=$(( cols - used - 4 )); [ $pad -lt 4 ] && pad=4

printf '%s%*s%s\n' "$left" "$pad" "" "$right"
