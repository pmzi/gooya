#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
out=build/website
mkdir -p "$out/gooya"
rsync -a --delete --exclude='.DS_Store' --exclude='/download/' site/ "$out/gooya/"
# Workers Static Assets has a 25 MiB per-file limit.
mkdir -p "$out/parts"
rm -f "$out/_redirects"
split -b 20971520 releases/Gooya-0.1.0.dmg "$out/parts/Gooya-0.1.0.dmg."
printf '{"size":%d}\n' "$(wc -c < releases/Gooya-0.1.0.dmg)" > build/installer.json
echo -e '/gooya/*\n  X-Gooya-Site: gooya' > "$out/_headers"
