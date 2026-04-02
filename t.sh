#!/usr/bin/env bash
set -euo pipefail

# t — tses worktree manager
# Creates and manages git worktrees as independent sibling directories,
# each with a dedicated tmux session (nvim + claude + terminal).

usage() {
    cat <<'EOF'
Usage: t <command> [args]

Commands:
  branch [name]   Create/switch to a worktree for a branch (fzf if no name)
  main            Switch back to the main repo session
  list            List all worktrees, fzf to switch
  rm [name]       Remove worktree + tmux session
  clean           Remove worktrees for merged branches
  status          Show status of all worktrees
  pr              Create or view PR for current branch

If no command given, defaults to 'list'.
EOF
}

# --- Helpers ---

# Always resolve to the main repo root, even when called from a linked worktree.
# The first entry in `git worktree list` is always the main worktree.
main_repo_root() {
    git worktree list --porcelain 2>/dev/null | head -1 | sed 's/^worktree //' || {
        echo "Not in a git repo" >&2; exit 1
    }
}

repo_name() {
    basename "$(main_repo_root)"
}

main_branch() {
    local mb
    mb=$(git -C "$(main_repo_root)" symbolic-ref refs/remotes/origin/HEAD 2>/dev/null | sed 's|refs/remotes/origin/||')
    echo "${mb:-main}"
}

sanitize_branch() {
    echo "$1" | tr '/' '-'
}

session_name() {
    local repo="$1" branch="$2"
    echo "${repo}_wt_${branch}"
}

# Worktrees live as siblings: <repo>.worktrees/<branch>/
worktree_base() {
    echo "$(main_repo_root).worktrees"
}

switch_or_attach() {
    local session="$1"
    if [[ -n "${TMUX:-}" ]]; then
        tmux switch-client -t "$session"
    else
        tmux attach-session -t "$session"
    fi
}

# Create a tmux session rooted in the given directory.
# The global after-new-session hook fires but its new-window calls land in $HOME
# because there's no pane context in a detached session. So we kill the
# hook-created windows and recreate them with an explicit -c.
create_session() {
    local session="$1" dir="$2"
    tmux new-session -ds "$session" -c "$dir"
    # Hook created windows :2 and :3 in wrong dir. Kill them.
    # (renumber-windows is on, so after killing :2, old :3 becomes :2)
    tmux kill-window -t "${session}:2" 2>/dev/null || true
    tmux kill-window -t "${session}:2" 2>/dev/null || true
    # Recreate with correct working directory
    tmux new-window -t "$session" -c "$dir" claude
    tmux new-window -t "$session" -c "$dir"
    tmux select-window -t "${session}:2"
}

# Read .tses.conf from the main repo and apply to a new worktree
apply_config() {
    local root="$1" wt_path="$2"
    local conf="$root/.tses.conf"
    [[ -f "$conf" ]] || return 0

    while IFS='=' read -r key value; do
        [[ -z "$key" || "$key" == \#* ]] && continue
        case "$key" in
            copy)
                if [[ -e "$root/$value" ]]; then
                    cp -r "$root/$value" "$wt_path/$value"
                    echo "  Copied $value"
                fi
                ;;
            setup)
                echo "  Running: $value"
                (cd "$wt_path" && eval "$value")
                ;;
        esac
    done < "$conf"
}

# List all linked worktrees (everything except the main worktree). Output: path\tbranch
list_worktrees() {
    local main_root
    main_root="$(main_repo_root)"
    git worktree list --porcelain | awk -v main="$main_root" '
        /^worktree / { path = substr($0, 10) }
        /^branch /   { branch = substr($0, 8); sub("refs/heads/", "", branch) }
        /^$/ {
            if (path != main && path != "") {
                print path "\t" branch
            }
            path = ""; branch = ""
        }
        END {
            if (path != "" && path != main && branch != "") {
                print path "\t" branch
            }
        }
    '
}

# --- Commands ---

cmd_main() {
    local repo root session
    repo="$(repo_name)"
    root="$(main_repo_root)"
    session="$repo"

    if tmux has-session -t="$session" 2>/dev/null; then
        switch_or_attach "$session"
    else
        create_session "$session" "$root"
        switch_or_attach "$session"
    fi
}

cmd_branch() {
    local root repo branch sanitized wt_path session

    root="$(main_repo_root)"
    repo="$(repo_name)"

    if [[ $# -ge 1 ]]; then
        branch="$1"
    else
        # fzf picker: local + remote branches, excluding main
        local mb
        mb="$(main_branch)"
        branch=$(
            {
                git branch --format='%(refname:short)'
                git branch -r --format='%(refname:short)' | sed 's|^origin/||' | grep -v '^HEAD$'
            } | sort -u | grep -v "^${mb}$" | fzf --prompt="branch> " --height=40%
        ) || exit 0
    fi

    # If they picked main, just go there
    if [[ "$branch" == "$(main_branch)" ]]; then
        cmd_main
        return
    fi

    sanitized="$(sanitize_branch "$branch")"
    wt_path="$(worktree_base)/$sanitized"
    session="$(session_name "$repo" "$sanitized")"

    # If worktree already exists, just switch to its session
    if [[ -d "$wt_path" ]]; then
        if ! tmux has-session -t="$session" 2>/dev/null; then
            create_session "$session" "$wt_path"
        fi
        switch_or_attach "$session"
        return
    fi

    # Create the worktree directory
    mkdir -p "$(worktree_base)"

    echo "Creating worktree for branch '$branch' at $wt_path..."

    # Fetch latest so we branch from up-to-date origin/main
    git -C "$root" fetch --quiet origin 2>/dev/null || true

    local mb
    mb="$(main_branch)"

    # If branch exists locally or on remote, check it out; otherwise create from origin/main
    if git -C "$root" show-ref --verify --quiet "refs/heads/$branch" 2>/dev/null; then
        git -C "$root" worktree add "$wt_path" "$branch"
    elif git -C "$root" show-ref --verify --quiet "refs/remotes/origin/$branch" 2>/dev/null; then
        git -C "$root" worktree add "$wt_path" "$branch"
    else
        git -C "$root" worktree add -b "$branch" "$wt_path" "origin/$mb"
    fi

    # Apply project config (copy .env, run setup commands, etc.)
    apply_config "$root" "$wt_path"

    echo "Creating tmux session '$session'..."
    create_session "$session" "$wt_path"

    switch_or_attach "$session"
}

cmd_list() {
    local repo worktrees selection branch sanitized session wt_path

    repo="$(repo_name)"
    worktrees="$(list_worktrees)"

    if [[ -z "$worktrees" ]]; then
        echo "No worktrees found."
        return
    fi

    # Show path\tbranch\tstatus for fzf, keep path so we can resolve any worktree location
    selection=$(
        echo "$worktrees" | while IFS=$'\t' read -r path branch; do
            sanitized="$(sanitize_branch "$branch")"
            session="$(session_name "$repo" "$sanitized")"
            if tmux has-session -t="$session" 2>/dev/null; then
                echo "$path	$branch  [active]"
            else
                echo "$path	$branch  [no session]"
            fi
        done | fzf --prompt="worktree> " --height=40% --with-nth=2.. --delimiter=$'\t'
    ) || return 0

    # Extract the real path and branch from selection
    wt_path="${selection%%	*}"
    branch="${selection#*	}"
    branch="${branch%%  *}"
    sanitized="$(sanitize_branch "$branch")"
    session="$(session_name "$repo" "$sanitized")"

    if ! tmux has-session -t="$session" 2>/dev/null; then
        create_session "$session" "$wt_path"
    fi
    switch_or_attach "$session"
}

cmd_rm() {
    local root repo branch sanitized wt_path session

    root="$(main_repo_root)"
    repo="$(repo_name)"

    if [[ $# -ge 1 ]]; then
        branch="$1"
    else
        local worktrees
        worktrees="$(list_worktrees)"
        if [[ -z "$worktrees" ]]; then
            echo "No worktrees to remove."
            return
        fi
        branch=$(echo "$worktrees" | awk -F'\t' '{print $2}' | fzf --prompt="remove> " --height=40%) || return 0
    fi

    sanitized="$(sanitize_branch "$branch")"
    wt_path="$(worktree_base)/$sanitized"
    session="$(session_name "$repo" "$sanitized")"

    # Kill tmux session if running
    if tmux has-session -t="$session" 2>/dev/null; then
        echo "Killing tmux session '$session'..."
        tmux kill-session -t "$session"
    fi

    # Remove worktree
    if [[ -d "$wt_path" ]]; then
        echo "Removing worktree at $wt_path..."
        git -C "$root" worktree remove --force "$wt_path"
    fi

    # Offer to delete the local branch
    if git -C "$root" show-ref --verify --quiet "refs/heads/$branch"; then
        read -rp "Delete local branch '$branch'? [y/N] " yn
        if [[ "$yn" =~ ^[Yy]$ ]]; then
            git -C "$root" branch -D "$branch"
            echo "Deleted branch '$branch'."
        fi
    fi

    echo "Done."
}

cmd_clean() {
    local root repo mb cleaned=0

    root="$(main_repo_root)"
    repo="$(repo_name)"
    mb="$(main_branch)"

    local worktrees
    worktrees="$(list_worktrees)"

    if [[ -z "$worktrees" ]]; then
        echo "No worktrees to clean."
        return
    fi

    echo "$worktrees" | while IFS=$'\t' read -r path branch; do
        if git -C "$root" branch --merged "$mb" | grep -qw "$branch"; then
            local sanitized session
            sanitized="$(sanitize_branch "$branch")"
            session="$(session_name "$repo" "$sanitized")"

            echo "Cleaning '$branch' (merged into $mb)..."

            if tmux has-session -t="$session" 2>/dev/null; then
                tmux kill-session -t "$session"
            fi

            git -C "$root" worktree remove --force "$path"
            git -C "$root" branch -D "$branch" 2>/dev/null || true
            cleaned=$((cleaned + 1))
        fi
    done

    echo "Cleaned $cleaned worktree(s)."
}

cmd_status() {
    local repo root
    repo="$(repo_name)"
    root="$(main_repo_root)"

    local worktrees
    worktrees="$(list_worktrees)"

    if [[ -z "$worktrees" ]]; then
        echo "No worktrees."
        return
    fi

    printf "%-25s %-12s %-10s %-15s\n" "BRANCH" "PATH" "SESSION" "PR"
    printf "%-25s %-12s %-10s %-15s\n" "------" "----" "-------" "--"

    echo "$worktrees" | while IFS=$'\t' read -r path branch; do
        local sanitized session sess_status pr_info dir_name
        sanitized="$(sanitize_branch "$branch")"
        session="$(session_name "$repo" "$sanitized")"
        dir_name="$(basename "$path")"

        if tmux has-session -t="$session" 2>/dev/null; then
            sess_status="active"
        else
            sess_status="-"
        fi

        pr_info=$(gh pr list --repo "$root" --head "$branch" --json number,state --jq '.[0] | "#\(.number) \(.state)"' 2>/dev/null) || pr_info="-"
        [[ -z "$pr_info" ]] && pr_info="-"

        printf "%-25s %-12s %-10s %-15s\n" "$branch" "$dir_name" "$sess_status" "$pr_info"
    done
}

cmd_pr() {
    local branch
    branch=$(git branch --show-current 2>/dev/null)

    if [[ -z "$branch" ]]; then
        echo "Not on a branch." >&2
        exit 1
    fi

    local pr_url
    pr_url=$(gh pr view --json url --jq '.url' 2>/dev/null) || true

    if [[ -n "$pr_url" ]]; then
        echo "PR exists: $pr_url"
        gh pr view
    else
        echo "No PR found for branch '$branch'. Creating one..."
        gh pr create
    fi
}

# --- Main ---

cmd="${1:-list}"
shift 2>/dev/null || true

case "$cmd" in
    branch|br) cmd_branch "$@" ;;
    main) cmd_main "$@" ;;
    list|ls) cmd_list "$@" ;;
    rm|remove) cmd_rm "$@" ;;
    clean) cmd_clean "$@" ;;
    status|st) cmd_status "$@" ;;
    pr) cmd_pr "$@" ;;
    help|-h|--help) usage ;;
    *) echo "Unknown command: $cmd" >&2; usage; exit 1 ;;
esac
