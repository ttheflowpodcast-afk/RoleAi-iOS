#!/bin/bash
set -euo pipefail
rustc --edition=2021 --test DSP/window.rs -o "$RUNNER_TEMP/window-test"
"$RUNNER_TEMP/window-test"
rustup target add aarch64-apple-ios
rustc --edition=2021 -O --crate-type staticlib --target aarch64-apple-ios DSP/window.rs -o "$RUNNER_TEMP/libresona.a"
bash Scripts/ffmpeg.sh
