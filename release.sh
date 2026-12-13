#!/bin/sh
# Builds the public release of DL24 Control: dist/DL24-Control-<version>-macOS.zip and its .sha256.
#
#   ./release.sh 0.1.0
#
# - Universal (arm64 and x86_64) when the toolchain can, else this Mac's architecture.
# - Build paths mapped to "." and symbols stripped, so no local path ends up in the binary.
# - Signed ad hoc: no developer certificate (whose name carries an email and team id) in the bundle.
#   Not notarized: macOS asks once before the first launch (see the release notes).
# - Before zipping, scans every file of the bundle for this Mac's user name, full name, home path,
#   git email and signing identities, and stops if any turns up.
set -eu
cd "$(dirname "$0")"
version="${1:?usage: ./release.sh VERSION}"
root="$(pwd)"
dist="$root/dist"
rm -rf "$dist"
mkdir -p "$dist"

map="-Xswiftc -file-prefix-map -Xswiftc $root=. -Xswiftc -debug-prefix-map -Xswiftc $root=."
if swift build -c release --arch arm64 --arch x86_64 $map; then
    built="$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)/DL24Control"
else
    echo "universal build failed; building for $(uname -m) only" >&2
    swift build -c release $map
    built="$(swift build -c release --show-bin-path)/DL24Control"
fi
cp "$built" "$dist/DL24Control"
strip -S -x "$dist/DL24Control"

DL24_BINARY="$dist/DL24Control" DL24_OUT="$dist" DL24_VERSION="$version" DL24_SIGN_IDENTITY=- \
    ./build-app.sh
rm "$dist/DL24Control"
app="$dist/DL24 Control.app"

# Personal-data scan of the bundle. Patterns come from this Mac, so none is written in this file.
pats="$dist/.patterns"
{
    echo "$HOME"
    echo "/Users/"
    id -un
    id -F 2>/dev/null || true
    git config user.email 2>/dev/null || true
    git config --global user.email 2>/dev/null || true
    security find-identity -p codesigning -v 2>/dev/null | sed -n 's/.*"\(.*\)".*/\1/p'
    security find-identity -p codesigning -v 2>/dev/null | awk '{print $2}' | grep -E '^[0-9A-F]{40}$' || true
    echo "Apple Development"
    echo "Developer ID"
} | sed '/^$/d' | sort -u > "$pats"
# Raw bytes, not `strings`: macOS strings skips the code signature, where a certificate name lives.
found=0
for f in $(find "$app" -type f | sed 's/ /%20/g'); do
    f=$(echo "$f" | sed 's/%20/ /g')
    if LC_ALL=C grep -a -q -F -i -f "$pats" "$f"; then
        echo "personal data in $f" >&2
        found=1
    fi
done
rm "$pats"
if [ "$found" -ne 0 ]; then
    echo "release.sh: stopped, the bundle holds personal data" >&2
    exit 1
fi
codesign -dv "$app" 2>&1 | grep -q 'Signature=adhoc' || { echo "release.sh: not ad hoc signed" >&2; exit 1; }
echo "scan clean; signature ad hoc; architectures: $(lipo -archs "$app/Contents/MacOS/DL24Control")"

zip="$dist/DL24-Control-$version-macOS.zip"
(cd "$dist" && ditto -c -k --norsrc --noextattr --noqtn --keepParent "DL24 Control.app" "$(basename "$zip")")
(cd "$dist" && shasum -a 256 "$(basename "$zip")" > "$(basename "$zip").sha256")
cat "$zip.sha256"
