#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
out=build/static-site
mkdir -p "$out/gooya"
rsync -a --delete --exclude='.DS_Store' --exclude='/download/' site/ "$out/gooya/"
# The transcription page offers the same language packs as the app.
cp Resources/catalog.json "$out/gooya/transcribe/"
echo -e '/gooya/*\n  X-Gooya-Site: gooya' > "$out/_headers"
