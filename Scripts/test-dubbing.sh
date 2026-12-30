#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
dir="$(mktemp -d)"
trap 'rm -r "$dir"' EXIT
rustc --edition=2021 -O --crate-type staticlib DSP/window.rs -o "$dir/libwindow.a"
swiftc -swift-version 6 -strict-concurrency=complete -D RESONA_RUST -import-objc-header DSP/Window.h \
  Resona/AudioReadPlan.swift Resona/Dubbing/DubDocument.swift Tests/DubBridgeTests.swift \
  "$dir/libwindow.a" -o "$dir/bridge"
"$dir/bridge"
