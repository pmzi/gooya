#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
out=build/website
mkdir -p "$out/gooya"
rsync -a --delete --exclude='.DS_Store' --exclude='/download/' site/ "$out/gooya/"
# Workers Static Assets has a 25 MiB per-file limit.
cat > "$out/_redirects" <<'RULES'
/gooya/download/Gooya-0.1.0.dmg https://raw.githubusercontent.com/pmzi/pmzi.dev/main/downloads/gooya/Gooya-0.1.0.dmg 302
RULES
echo -e '/gooya/*\n  X-Gooya-Site: gooya' > "$out/_headers"
