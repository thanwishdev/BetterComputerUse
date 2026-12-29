#!/bin/zsh
# Builds, copies the app to ~/Applications and adds it to Claude Code. Remove everything again: scripts/install.sh --remove
set -e; cd "${0:h}/.."; A="$HOME/Applications/BetterComputerUse.app"
if [ "$1" = "--remove" ]; then claude mcp remove -s user better-computer-use || true; pkill -f "$A/Contents/MacOS/bcu" || true; rm -rf "$A"; echo "removed"; exit; fi
scripts/build.sh
mkdir -p "$HOME/Applications"; pkill -f "$A/Contents/MacOS/bcu" || true; sleep 0.5; rm -rf "$A"; cp -R dist/BetterComputerUse.app "$A"
claude mcp remove -s user better-computer-use >/dev/null 2>&1 || true
claude mcp add -s user better-computer-use -- "$A/Contents/MacOS/bcu" mcp
open "$A"      # asks macOS for the two permissions
echo "Installed. Now allow two things for BetterComputerUse in System Settings > Privacy & Security: System & App Protection Override (add it with +, choose Override System Protections) and Screen & System Audio Recording. Then open a new Claude Code session."
