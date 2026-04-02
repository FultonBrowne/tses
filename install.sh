#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BIN_DIR="$HOME/.local/bin"

echo "Installing tses..."

# Install tmux config
if [[ -f "$HOME/.tmux.conf" ]]; then
    echo "Backing up existing ~/.tmux.conf to ~/.tmux.conf.bak"
    cp "$HOME/.tmux.conf" "$HOME/.tmux.conf.bak"
fi
cp "$SCRIPT_DIR/tmux.conf" "$HOME/.tmux.conf"
echo "Installed tmux.conf -> ~/.tmux.conf"

# Install scripts
mkdir -p "$BIN_DIR"
cp "$SCRIPT_DIR/tses.sh" "$BIN_DIR/tses"
chmod +x "$BIN_DIR/tses"
echo "Installed tses -> $BIN_DIR/tses"

cp "$SCRIPT_DIR/t.sh" "$BIN_DIR/t"
chmod +x "$BIN_DIR/t"
echo "Installed t -> $BIN_DIR/t"

cp "$SCRIPT_DIR/t-status-line.sh" "$BIN_DIR/t-status-line"
chmod +x "$BIN_DIR/t-status-line"
echo "Installed t-status-line -> $BIN_DIR/t-status-line"

# Check PATH
if [[ ":$PATH:" != *":$BIN_DIR:"* ]]; then
    echo ""
    echo "NOTE: $BIN_DIR is not on your PATH."
    echo "Add this to your shell profile (~/.zshrc or ~/.bashrc):"
    echo ""
    echo "  export PATH=\"\$HOME/.local/bin:\$PATH\""
fi

echo ""
echo "Done! Run 'tses' to get started."
