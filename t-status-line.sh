#!/usr/bin/env bash
# t-status-line — tmux status bar helper for tses
# Shows PR status for the current pane's git branch.
# Called by tmux status-right: #(t-status-line #{pane_current_path})
# Caches results for 60s to avoid hammering the GitHub API.

pane_path="${1:-.}"
cache_dir="${TMPDIR:-/tmp}/tses-cache"
mkdir -p "$cache_dir"

# Get current branch
branch=$(git -C "$pane_path" branch --show-current 2>/dev/null) || exit 0
[[ -z "$branch" ]] && exit 0

# Cache key based on repo + branch
repo_root=$(git -C "$pane_path" rev-parse --show-toplevel 2>/dev/null) || exit 0
cache_key=$(echo "${repo_root}:${branch}" | tr '/' '_')
cache_file="$cache_dir/$cache_key"

# Return cached value if fresh (< 60s)
if [[ -f "$cache_file" ]]; then
    age=$(( $(date +%s) - $(stat -f %m "$cache_file" 2>/dev/null || stat -c %Y "$cache_file" 2>/dev/null || echo 0) ))
    if (( age < 60 )); then
        cat "$cache_file"
        exit 0
    fi
fi

# Query GitHub (best-effort, fail silently)
pr_json=$(gh pr view --repo "$repo_root" --json number,state,statusCheckRollup --jq '{n:.number,s:.state,c:(.statusCheckRollup // [] | map(.conclusion) | if length == 0 then "none" elif all(. == "SUCCESS") then "pass" else "fail" end)}' 2>/dev/null) || {
    echo -n "" > "$cache_file"
    exit 0
}

if [[ -z "$pr_json" ]]; then
    echo -n "" > "$cache_file"
    exit 0
fi

number=$(echo "$pr_json" | sed -n 's/.*"n":\([0-9]*\).*/\1/p')
state=$(echo "$pr_json" | sed -n 's/.*"s":"\([^"]*\)".*/\1/p')
checks=$(echo "$pr_json" | sed -n 's/.*"c":"\([^"]*\)".*/\1/p')

# Build compact status string
result="PR:#${number}"
case "$state" in
    MERGED) result="${result} merged" ;;
    CLOSED) result="${result} closed" ;;
    *)
        case "$checks" in
            pass) result="${result} ok" ;;
            fail) result="${result} fail" ;;
        esac
        ;;
esac

echo -n "$result" > "$cache_file"
cat "$cache_file"
