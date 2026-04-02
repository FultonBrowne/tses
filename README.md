# tses

A terminal-native tmux workspace manager with git worktree orchestration. Inspired by tools like T3 Code and Conductor, but built for people who live in the terminal.

Two tools:
- **`tses`** — project session switcher (fzf to pick a repo, opens a tmux session)
- **`t`** — worktree manager (create/switch/manage isolated branches, each with its own tmux session)

Each new session automatically opens three windows:
1. **nvim** — editor
2. **claude** — Claude Code CLI
3. **empty terminal** — for running commands

## Dependencies

- [tmux](https://github.com/tmux/tmux)
- [fzf](https://github.com/junegunn/fzf)
- [Neovim](https://neovim.io/) (launched automatically in window 1)
- [Claude Code](https://claude.ai/claude-code) (launched automatically in window 2)
- [GitHub CLI](https://cli.github.com/) (optional, for PR features)

## Install

```bash
./install.sh
```

This will:
- Copy `tmux.conf` to `~/.tmux.conf`
- Install `tses`, `t`, and `t-status-line` to `~/.local/bin/`
- Ensure `~/.local/bin` is on your `PATH`

## Usage

### Project switching (`tses`)

```bash
# Interactive — pick a project with fzf
tses

# Direct — open a specific directory
tses ~/code/myproject
```

### Worktree management (`t`)

```bash
# Create or switch to a branch worktree (fzf picker if no name given)
t branch fix-login
t branch

# List all worktrees, fzf to switch
t list

# Show status of all worktrees (branch, session, PR state)
t status

# Create or view PR for current branch
t pr

# Remove a worktree + its tmux session
t rm fix-login

# Clean up worktrees for branches already merged into main
t clean
```

Each worktree gets its own tmux session with the full 3-window layout. Worktrees are stored in `<repo>/.worktrees/` and automatically added to `.gitignore`.

### Project config (`.tses.conf`)

Optional file in your repo root to configure worktree setup:

```bash
# Files to copy into new worktrees
copy=.env
copy=.env.local

# Commands to run after worktree creation
setup=npm install
```

### tmux status bar

The status bar shows the current git branch and PR status (if any) alongside the time. PR status is cached for 60 seconds to avoid API rate limits.
