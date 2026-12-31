## Resona · Build 117

- Address Whisper Large v3 startup stalls at TextDecoder (2/4). Text decoding defaults to CPU, while audio encoding requests CPU + Neural Engine. The full model is retained. AI models offers an optional ANE decoder switch.
- Bound speech and review model loading. Stop discards late results and a blocked native open cannot start a duplicate. The system can continue finishing that open after cancellation.
- Show elapsed loading time and requested compute settings. Recover through installed OmniASR when possible or local Apple Speech when available. Recovered transcripts identify the engine. Review partial dialogue if a downstream node fails.
- Verify installed speech and review files against pinned SHA-256 digests and download only damaged files. Healthy packs need no reinstall. Apple Speech may require a language download.
- Sign the unsigned IPA with SideStore. Check cold starts, recognition quality, cancellation and memory on a physical device.
