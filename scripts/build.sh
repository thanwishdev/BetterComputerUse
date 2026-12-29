#!/bin/zsh
# Builds dist/BetterComputerUse.app. Signs with your Apple Development certificate if you have one, so macOS keeps the permissions after a rebuild.
set -e; cd "${0:h}/.."
swift build -c release 2>&1 | grep -E "error:|Build" | tail -3
A=dist/BetterComputerUse.app; rm -rf "$A"; mkdir -p "$A/Contents/MacOS"; cp .build/release/bcu "$A/Contents/MacOS/bcu"
cat > "$A/Contents/Info.plist" <<P
<?xml version="1.0" encoding="UTF-8"?><!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd"><plist version="1.0"><dict><key>CFBundleIdentifier</key><string>local.bettercomputeruse.helper</string><key>CFBundleName</key><string>BetterComputerUse</string><key>CFBundleExecutable</key><string>bcu</string><key>CFBundlePackageType</key><string>APPL</string><key>CFBundleShortVersionString</key><string>1.0</string><key>CFBundleVersion</key><string>1</string><key>LSMinimumSystemVersion</key><string>27.0</string><key>LSUIElement</key><true/></dict></plist>
P
ID=$(security find-identity -v -p codesigning | awk '/Apple Development/{print $2; exit}')
codesign --force --sign "${ID:--}" "$A" 2>&1 | grep -v "replacing existing" || true
codesign --verify "$A" && echo "built $A"
[ -n "$ID" ] || echo "No Apple Development certificate found: macOS will ask for the permissions again after each build."
