#!/bin/sh
# Fetches TinyASR at a pinned commit, builds its static library and unpacks the bundled models.
set -eu
cd "$(dirname "$0")/.."
REV=39021c5372df3d311c9968583c60331e03ab097b
[ -d vendor/tinyasr ] || git clone https://github.com/dkaraush/tinyasr vendor/tinyasr
git -C vendor/tinyasr checkout -q "$REV"
# The website's transcription page serves TinyASR's own single-threaded WebAssembly builds from this commit.
cp vendor/tinyasr/web/tinyasr.wasm vendor/tinyasr/web/tinyasr-relaxed.wasm site/transcribe/
chmod 644 site/transcribe/*.wasm
MACOSX_DEPLOYMENT_TARGET=14.0 cargo build --release --features c-api --manifest-path vendor/tinyasr/Cargo.toml
rm -rf vendor/models
mkdir -p vendor/lib vendor/models
cp vendor/tinyasr/target/release/libtinyasr.a vendor/lib/
cp vendor/tinyasr/include/tinyasr.h vendor/tinyasr/include/tinylid.h Sources/CTinyASR/
for f in en-es-it-pt.tzf silero_vad.onnx tinylid.bin; do
  gunzip -c "vendor/tinyasr/models/$f.gz" > "vendor/models/$f"
done
