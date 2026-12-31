# Build 121 engineering checks

## Reproduction

- Run `bash Scripts/test.sh` with Swift 6.1 or later. This includes the model access boundary, graph validation, render cache, DSP reference comparisons and speech cancellation tests.
- Run `bash Scripts/test-dubbing.sh` and `rustc --edition=2021 --test DSP/window.rs -o /tmp/resona-tests && /tmp/resona-tests` with Rust and Swift installed.
- Run `bash Scripts/test-voice-bank.sh` on macOS with Accelerate. The harness extracts the production VoiceBank and uses synthetic features.
- Run `bash Scripts/test-lab.sh /path/to/fixtures` with RoleAi-Speaker-v1.zip and RoleAi-MeanStep-v1.zip from the original lab-v1 model release. An optional wrong.zip must contain a modified SpeakerPrintIn.f32. Keep these files outside the checkout.
- The iOS workflow offers a separate macOS CPU test of the three pinned Whisper components with zero-valued tensors. Check all twelve StorageProbe records in the log. The independent ACE workflow exercises local generation, PCM round-trip and reference encoding on a clean Mac. Both use downloaded model assets. Neither requires a personal recording.

## Layout benchmark

Build an optimized executable from the checkout with the following Bash command. For the baseline, use WorkflowGraph.swift from d7de65b in place of the current file.

```bash
swiftc -O -whole-module-optimization -swift-version 6 Resona/AudioReadPlan.swift \
  Resona/Dubbing/{DubDocument,DubRecognition}.swift Resona/WorkflowEngine/WorkflowGraph.swift \
  Tests/WorkflowBenchmark.swift -o /tmp/resona-layout
/tmp/resona-layout
```

Linux x86_64 with Swift 6.1.2. Median of three alternating baseline and revised runs. Each run takes the median of 15 batches of ten layouts. Synthetic linear chains of gain nodes use the same final coordinate checksums. Microseconds per layout are sensitive to host contention.

| Nodes | Build 120 (µs) | Build 121 (µs) |
| ---: | ---: | ---: |
| 10 | 35.5 | 14.3 |
| 25 | 97.7 | 39.3 |
| 50 | 255.8 | 132.4 |
| 100 | 546.3 | 219.5 |
| 200 | 959.8 | 547.7 |
| 512 | 3062.4 | 1454.2 |

The benchmark covers validation and automatic positioning only. The previous wet buffer for 300 seconds at 48 kHz needed 57,600,000 bytes per processed channel. The current wet buffer uses at most 16,384 bytes plus the feedback rings. This calculation excludes the input, output and allocator overhead. Whole-buffer reference tests compare Float bit patterns across 132 cases.

## Device verification still required

Run a cold project, two repeats, a cancellation and a subsequent restart on iPhone. Inspect the storage activity report and OS memory pressure, thermal state and frame traces. Test route changes during recording, real authentication, switching editing modes, RTL gestures, background expiry and VoiceOver. App-visible directory changes do not measure physical NAND writes. A CPU test on a Mac cannot establish ANE placement or device performance.
