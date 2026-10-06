#!/bin/sh
# Package Follower Utils into dist/follower-utils.zip for OpenMW's Data Files.
#
# The generated ESP (topic + companion condition) is included at the archive
# root so a single zip installs everything; the launcher picks up the .esp
# from inside the content folder.
set -e
cd "$(dirname "$0")"

MANIFEST=follower-utils.omwscripts

# Every script referenced by the manifest must exist before packaging.
for path in $(grep -E '^[A-Z][A-Z ]*:' "$MANIFEST" | sed 's/^[^:]*:[[:space:]]*//'); do
    if [ ! -f "$path" ]; then
        echo "manifest references missing file: $path" >&2
        exit 1
    fi
done

# Stage a clean archive root: manifest, scripts, l10n, generated ESP.
DIST="$PWD/dist"
mkdir -p "$DIST"
STAGE=$(mktemp -d)
trap 'rm -rf "$STAGE"' EXIT
cp "$MANIFEST" "$STAGE"/
cp -r scripts l10n "$STAGE"/
python3 tools/make_esp.py "$STAGE/FollowerUtils.esp"

rm -f "$DIST/follower-utils.zip"
( cd "$STAGE" && zip -qr "$DIST/follower-utils.zip" * )

echo "wrote $DIST/follower-utils.zip:"
unzip -l "$DIST/follower-utils.zip"
