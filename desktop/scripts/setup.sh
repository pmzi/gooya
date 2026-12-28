#!/bin/sh
# Fetches TinyASR at the pinned commit and unpacks the bundled models, on Windows (Git Bash) and Linux.
set -eu
cd "$(dirname "$0")/../.."
REV=39021c5372df3d311c9968583c60331e03ab097b
if [ ! -d vendor/tinyasr ]; then
  git init -q vendor/tinyasr
  git -C vendor/tinyasr fetch -q --depth 1 https://github.com/dkaraush/tinyasr "$REV"
  git -C vendor/tinyasr checkout -q FETCH_HEAD
fi
mkdir -p vendor/models
for f in en-es-it-pt.tzf silero_vad.onnx tinylid.bin; do
  gunzip -c "vendor/tinyasr/models/$f.gz" > "vendor/models/$f"
done
