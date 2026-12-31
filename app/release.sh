#!/bin/sh
# ./release.sh 0.3   → build/release/{Yeti.zip,update.json}, ready for a GitHub release named v0.3
# ./release.sh key   → once: makes the key that signs updates, keeps it in this Mac's keychain and prints the public half
# The key never touches the disk. Without it nobody can publish an update that installed copies accept, not even with the repository.
set -e
cd "$(dirname "$0")"; T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
cat > "$T/sign.swift" <<'S'
import CryptoKit
import Foundation
let a = CommandLine.arguments
if a[1] == "key" { let k = Curve25519.Signing.PrivateKey(); print(k.rawRepresentation.base64EncodedString(), k.publicKey.rawRepresentation.base64EncodedString()); exit(0) }
let k = try! Curve25519.Signing.PrivateKey(rawRepresentation: Data(base64Encoded: readLine()!)!), hash = SHA256.hash(data: try! Data(contentsOf: URL(fileURLWithPath: a[5]))).map { String(format: "%02x", $0) }.joined()
let (build, version, minimum, url) = (Int(a[1])!, a[2], a[3], a[4])
let s = try! k.signature(for: Data("yeti-update\n\(build)\n\(version)\n\(minimum)\n\(hash)\n\(url)".utf8)).base64EncodedString()
let j = try! JSONSerialization.data(withJSONObject: ["build": build, "version": version, "minimum": minimum, "url": url, "sha256": hash, "signature": s], options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
print(String(decoding: j, as: UTF8.self))
S
swiftc -O "$T/sign.swift" -o "$T/sign" 2>/dev/null
N="Yeti updates"
if [ "$1" = key ]; then
  security find-generic-password -s "$N" >/dev/null 2>&1 && { echo "there is a key already"; exit 1; }
  set -- $("$T/sign" key); security add-generic-password -s "$N" -a ed25519 -w "$1"; echo "$2"; exit 0
fi
V=$1; [ -n "$V" ] || { echo "which version?"; exit 1; }
B=$(git rev-list --count HEAD); sed -i '' -E "s|(CFBundleShortVersionString</key><string>)[^<]*|\1$V|; s|(CFBundleVersion</key><string>)[^<]*|\1$B|" Info.plist
SIGN=- ./build.sh; O=build/release; rm -rf $O; mkdir -p $O; ditto -c -k --norsrc --keepParent build/Yeti.app $O/Yeti.zip
security find-generic-password -s "$N" -w | "$T/sign" "$B" "$V" 26.0 "https://github.com/zontaggio/yeti/releases/download/v$V/Yeti.zip" $O/Yeti.zip > $O/update.json
cat $O/update.json; echo "now: git commit, git tag v$V, gh release create v$V $O/Yeti.zip $O/update.json"
