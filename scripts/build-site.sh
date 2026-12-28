#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
out=build/static-site
mkdir -p "$out/gooya"
rsync -a --delete --exclude='.DS_Store' --exclude='/download/' site/ "$out/gooya/"
echo -e '/gooya/*\n  X-Gooya-Site: gooya' > "$out/_headers"
