#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
run_test() {
    local test="$1"
    shift
    for part in "$@"; do cat "RoleAi/$part.swift"; echo; done > "$tmp/$test.swift"
    if [[ "$test" == XVCTests ]]; then
        sed '/^extension XVCUpgrade/,$d' RoleAi/XVCUpgrade.swift >> "$tmp/$test.swift"
        sed -n '/^enum XVCReferenceRank/,$p' RoleAi/XVCAddon.swift >> "$tmp/$test.swift"
    fi
    cat "Tests/$test.swift" >> "$tmp/$test.swift"
    swift -swift-version 6 -strict-concurrency=complete -warnings-as-errors "$tmp/$test.swift"
}
run_test AudioReadPlanTests AudioReadPlan
run_test StreamTests ConversionLayout ReferenceSpan StreamBuffer SpeechDSP
run_test XVCTransferTests XVCTransfer
run_test XVCTests AudioReadPlan ModelArchive ModelDigest ModelFiles PremiumModels AdditionalModels StudioModels LabFiles XVCFiles ZipInflate ConversionLayout SpeechDSP XVCSignal XVCStream XVCPrecision XVCProbes XVCFit

run_test CallPermissionPreflightTests CallPermissionPreflight

run_test GoogleCallbackPreflightTests GoogleCallbackPreflight

run_test CallPermissionJournalTests CallPermissionJournal

run_test ConnectPCMTests AudioReadPlan ConnectWire
