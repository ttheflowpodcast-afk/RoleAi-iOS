## Resona · Build 122

- Preserve compatible local model handles through studio dismissal and background transitions when memory and thermal conditions allow. Keep accelerator preferences after a timeout so late results can be reused.
- Reuse completed speech and review results for unchanged video projects in the dubbing graph, including after app relaunch. Store bounded, protected text checkpoints alongside the project.
- Check available space against each installed component on a cold open. Report the actual requirement and current free space. Keep the existing safeguards for installation and compilation.
- Pause repeated large cache rebuilds even when the system reclaims space between runs. Separate model changes from overlapping job totals and show reusable components, app footprint and resident memory in Settings.
- Exercise Whisper Large v3 with cold, warm and new-process predictions in the optional macOS diagnostic.

No new model download is required. The unsigned IPA requires personal signing. RAM residency and Core ML caches are managed by the OS. Device storage behavior requires iPhone verification.
