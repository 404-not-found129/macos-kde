#!/usr/bin/env bash
#
# Launches the GUI installer (gui/install_gui.py). Only handles getting
# PySide6 on the system — the actual install logic still lives in
# install.sh, run from a real terminal window by the GUI itself.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

command -v python3 >/dev/null 2>&1 || {
    echo "python3 is required to run the GUI installer." >&2
    exit 1
}

if ! python3 -c "import PySide6" >/dev/null 2>&1; then
    echo "Installing PySide6 (GUI toolkit)..."
    sudo pacman -S --needed pyside6
fi

exec python3 "$SCRIPT_DIR/gui/install_gui.py"
