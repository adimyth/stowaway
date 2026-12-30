#!/bin/bash
# Rebuilds Vendor/TinyASR.xcframework and unpacks the models into Models/ from a TinyASR checkout.
#   scripts/build_tinyasr.sh [path to tinyasr checkout, default ../vendor/tinyasr]
# Needs rustup with: rustup target add aarch64-apple-ios aarch64-apple-ios-sim
set -euo pipefail
cd "$(dirname "$0")/.."
SRC="${1:-../vendor/tinyasr}"
export PATH="$HOME/.cargo/bin:$PATH"
export IPHONEOS_DEPLOYMENT_TARGET=16.0
for target in aarch64-apple-ios aarch64-apple-ios-sim; do
    (cd "$SRC" && cargo build --release --features c-api --target "$target")
done
mkdir -p Vendor/include Models
cp "$SRC/include/tinyasr.h" "$SRC/include/tinylid.h" Vendor/include/
rm -rf Vendor/TinyASR.xcframework
xcodebuild -create-xcframework \
    -library "$SRC/target/aarch64-apple-ios/release/libtinyasr.a" -headers Vendor/include \
    -library "$SRC/target/aarch64-apple-ios-sim/release/libtinyasr.a" -headers Vendor/include \
    -output Vendor/TinyASR.xcframework
for model in en-ru-uk hi-mr-ur zh; do
    gunzip -c "$SRC/models/$model.tzf.gz" > "Models/$model.tzf"
done
gunzip -c "$SRC/models/silero_vad.onnx.gz" > Models/silero_vad.onnx
gunzip -c "$SRC/models/tinylid.bin.gz" > Models/tinylid.bin
