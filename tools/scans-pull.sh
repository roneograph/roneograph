#!/bin/sh
# Usage: scans-pull.sh <bundle identifier> <destination> [device]
# Copies the scans (photos, flattened pages, previews, scan.json) from the app on the iPhone, the ones kept after leaving the app too,
# one folder per scan, to tune detection and cleanup on real pages.
set -eu

bundle=$1
destination=$2
device=$(sh "$(dirname "$0")/iphone.sh" "${3:-}")
folder="Library/Application Support"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

if ! xcrun devicectl device info files --device "$device" --domain-type appDataContainer --domain-identifier "$bundle" \
    --subdirectory "$folder" -q --json-output "$tmp/files.json" >/dev/null 2>"$tmp/error"; then
    cat "$tmp/error" >&2
    echo "Cannot reach the iPhone: unlock it and keep it on the same Wi-Fi as the Mac, or plug it in." >&2
    exit 1
fi
jq -r '.result.files[] | select(.resources.isDirectory == false) | .relativePath
    | select(startswith("Scans/") or startswith("Kept Scans/"))' "$tmp/files.json" | while read -r file; do
    target="$destination/${file#*/}"
    mkdir -p "$(dirname "$target")"
    [ -f "$target" ] && [ "$(basename "$file")" != scan.json ] || xcrun devicectl device copy from --device "$device" --domain-type appDataContainer \
        --domain-identifier "$bundle" -q --source "$folder/$file" --destination "$target" >/dev/null
done
echo "Copied to $destination"
