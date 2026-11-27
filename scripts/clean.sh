#!/bin/bash
# Delete Seashell's build output in ~/Library/Caches/Seashell: the build
# folders, the built app and release zips. Nothing else cleans it up. The next
# build starts from scratch and takes a few minutes.
set -euo pipefail

OUT="$HOME/Library/Caches/Seashell"

if [[ ! -d $OUT ]]; then
    echo "Nothing to delete: $OUT doesn't exist"
    exit 0
fi
du -sh "$OUT"
rm -rf "$OUT"
echo "Deleted $OUT"
