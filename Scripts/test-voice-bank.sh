#!/usr/bin/env bash
# Exercise the production Accelerate implementation on macOS, without media.
set -euo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
{
    echo 'import Foundation'
    echo 'import Accelerate'
    sed -n '/^struct VoiceBank {/,/^struct ClipInfo {/ { /^struct ClipInfo {/!p; }' Resona/Signal.swift
} > "$tmp/VoiceBank.swift"
echo "import Foundation" > "$tmp/main.swift"
cat Tests/TemporalBankTests.swift >> "$tmp/main.swift"
echo >> "$tmp/main.swift"
cat Tests/BankFitTests.swift >> "$tmp/main.swift"
swiftc -O -whole-module-optimization -swift-version 6 -strict-concurrency=complete \
  Resona/{AudioReadPlan,MatchNetwork,MatchWeights,ReferencePath,TemporalFit,TemporalMatcher,TemporalWeights}.swift \
  "$tmp/VoiceBank.swift" "$tmp/main.swift" -o "$tmp/bank"
"$tmp/bank"
