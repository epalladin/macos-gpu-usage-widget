#!/bin/bash
set -eu
cd "$(dirname "$0")"
app="build/GPU Memory.app"
mkdir -p "$app/Contents/MacOS"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>GPUMemory</string>
<key>CFBundleIdentifier</key><string>local.ec2.GPUMemory</string>
<key>CFBundleName</key><string>GPU Memory</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSUIElement</key><true/>
</dict></plist>
PLIST
swiftc Appearance.swift Dashboard.swift Polling.swift Monitor.swift main.swift -o "$app/Contents/MacOS/GPUMemory"
codesign --force --sign - "$app"
