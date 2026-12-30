#!/bin/sh
# Rebuilds Yeti.icns, icon.png and yeti.svg from the shape in app/Sources/Yeti.swift.
set -e
cd "$(dirname "$0")"; T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
swiftc -swift-version 5 -default-isolation MainActor -target arm64-apple-macosx26.0 main.swift $(ls ../../app/Sources/*.swift | grep -v /main.swift) -o "$T/mark"
"$T/mark" "$T"; iconutil -c icns "$T/Yeti.iconset" -o Yeti.icns; cp "$T/icon.png" "$T/yeti.svg" .
