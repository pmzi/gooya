#!/bin/sh
# Fetches TinyASR at a pinned commit, builds its static library and unpacks the v1 models.
set -eu
cd "$(dirname "$0")/.."
REV=39021c5
[ -d vendor/tinyasr ] || git clone https://github.com/dkaraush/tinyasr vendor/tinyasr
git -C vendor/tinyasr checkout -q "$REV"
MACOSX_DEPLOYMENT_TARGET=14.0 cargo build --release --features c-api --manifest-path vendor/tinyasr/Cargo.toml
mkdir -p vendor/lib vendor/models
cp vendor/tinyasr/target/release/libtinyasr.a vendor/lib/
cp vendor/tinyasr/include/tinyasr.h Sources/CTinyASR/
for f in en-es-it-pt.tzf fa.tzf silero_vad.onnx; do
  gunzip -c "vendor/tinyasr/models/$f.gz" > "vendor/models/$f"
done
