#!/bin/sh
# ./build.sh         → build/Yeti.app
# ./build.sh tests   → build/YetiTests.app, the same app plus Tests/, run by ./test.sh
set -e
cd "$(dirname "$0")"
[ "$1" = tests ] && { N=YetiTests; X="-D TESTS -Onone Tests/*.swift"; } || { N=Yeti; X="-Osize -wmo"; }
A="build/$N.app"; rm -rf "$A"; mkdir -p "$A/Contents/MacOS" "$A/Contents/Resources"
swiftc -swift-version 5 -default-isolation MainActor -target arm64-apple-macosx26.0 $X Sources/*.swift -o "$A/Contents/MacOS/Yeti"
xcrun metal -mmacosx-version-min=26.0 -Os Sources/Sheet.metal -o "$A/Contents/Resources/default.metallib"
[ "$1" = tests ] || strip -x "$A/Contents/MacOS/Yeti"
sed "s/app.yeti.browser/app.yeti.$(echo $N | tr A-Z a-z)/" Info.plist > "$A/Contents/Info.plist"
cp ../art/astra/Yeti.icns "$A/Contents/Resources/"
# SIGN="Apple Development" ./build.sh signs with your own certificate. 1Password only trusts a signed browser.
codesign -s "${SIGN:--}" --force "$A" 2>/dev/null
du -sh "$A" | cut -f1
