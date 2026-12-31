#!/usr/bin/env bash
# Offline verification of the original SpeakerPrint and MeanStep archives.
set -euo pipefail
cd "$(dirname "$0")/.."
fixtures="${1:-Downloads}"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
ln -s "$(cd "$fixtures" && pwd)" "$tmp/Downloads"
sed '/^extension XVCUpgrade/,$d' Resona/XVCUpgrade.swift > "$tmp/UpgradeFiles.swift"
printf 'import Foundation\n' > "$tmp/main.swift"
cat Tests/LabInstallTests.swift >> "$tmp/main.swift"
swiftc -O -swift-version 6 -strict-concurrency=complete -warnings-as-errors \
  Resona/{AudioReadPlan,ModelDigest,ModelArchive,ModelFiles,PremiumModels,StudioModels,AdditionalModels,LabFiles,ModelInstall,ZipInflate,WeightAssembly,XVCFiles}.swift \
  "$tmp/UpgradeFiles.swift" "$tmp/main.swift" -o "$tmp/verify"
(cd "$tmp" && ./verify)
