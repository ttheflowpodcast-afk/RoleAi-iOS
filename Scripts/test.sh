#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
swift -swift-version 6 -strict-concurrency=complete -warnings-as-errors Scripts/CheckModelAccess.swift
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
run_test() {
    local test="$1"
    shift
    for part in "$@"; do cat "Resona/$part.swift"; echo; done > "$tmp/$test.swift"
    if [[ "$test" == XVCTests ]]; then
        sed '/^extension XVCUpgrade/,$d' Resona/XVCUpgrade.swift >> "$tmp/$test.swift"
        sed -n '/^enum XVCReferenceRank/,$p' Resona/XVCAddon.swift >> "$tmp/$test.swift"
    fi
    cat "Tests/$test.swift" >> "$tmp/$test.swift"
    swift -swift-version 6 -strict-concurrency=complete -warnings-as-errors "$tmp/$test.swift"
}
run_test AudioReadPlanTests AudioReadPlan
run_test ReferencePathTests AudioReadPlan ReferencePath
run_test SpeechContextTests AudioReadPlan SpeechContext
run_test DynamicsTests Expression DotPose
run_test VoiceReviewTests AudioReadPlan ReferencePath VoiceReview
run_test MatchTests AudioReadPlan MatchNetwork MatchWeights MatchProfile VoiceReview RenderSelection
run_test TemporalTests AudioReadPlan TemporalWeights TemporalMatcher Portrait VoiceActivity
run_test ContextFitTests AudioReadPlan MatchNetwork MatchWeights TemporalWeights TemporalMatcher TemporalFit
run_test StorageBudgetTests AudioReadPlan StorageBudget IdleModelPool
run_test StreamTests ConversionLayout ReferenceSpan StreamBuffer SpeechDSP
run_test XVCTransferTests XVCTransfer
run_test XVCTests AudioReadPlan ModelArchive ModelDigest ModelFiles PremiumModels AdditionalModels StudioModels LabFiles XVCFiles ZipInflate ConversionLayout SpeechDSP XVCSignal XVCStream XVCPrecision XVCProbes XVCFit
echo "import Foundation" > "$tmp/catalog.swift"
sed '/^import SwiftUI/d' Resona/Language.swift >> "$tmp/catalog.swift"
cat Resona/Portrait.swift Tests/ResonaCatalogTests.swift >> "$tmp/catalog.swift"
swift -swift-version 6 -strict-concurrency=complete -warnings-as-errors "$tmp/catalog.swift"
run_test OpticsTests Optics
run_test ClipTimelineTests ClipTimeline
run_test GoogleRequestTests GoogleRequest
run_test InkGeometryTests InkGeometry
run_test InterfacePolicyTests InterfacePolicy

run_test WorkflowTests AudioReadPlan StorageBudget ModelDigest Dubbing/DubDocument Dubbing/DubRecognition Dubbing/DubCatalog WorkflowEngine/DubWorkflow WorkflowEngine/DialogueCheckpoint WorkflowEngine/WorkflowMemo WorkflowEngine/AudioRouting WorkflowEngine/WorkflowGraph WorkflowEngine/WorkflowTemplates WorkflowEngine/ComfyAudioImport WorkflowEngine/ComfyDocument
run_test StudioProgressTests StudioProgress
run_test StudioEchoTests AudioReadPlan WorkflowEngine/StudioEcho
run_test ACEQualityTests AudioReadPlan WorkflowEngine/ACEQuality
run_test DubDocumentTests AudioReadPlan Dubbing/DubDocument Dubbing/DubGrouping
run_test DubRecognitionTests AudioReadPlan ModelDigest Dubbing/DubDocument Dubbing/DubRecognition Dubbing/DubCatalog Dubbing/DubReviewRules Dubbing/DubTextCodec
swiftc -swift-version 6 -strict-concurrency=complete -warnings-as-errors -parse-as-library \
    Resona/AudioReadPlan.swift Resona/Dubbing/DubDocument.swift Resona/Dubbing/DubRecognition.swift \
    Resona/StorageBudget.swift Resona/ModelStorageTrace.swift Resona/Dubbing/DubRun.swift Resona/Dubbing/DubModelGate.swift Tests/DubRunTests.swift -o "$tmp/dub-run"
"$tmp/dub-run"
