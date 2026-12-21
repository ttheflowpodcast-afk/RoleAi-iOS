# RoleAi

**On-device voice conversion for iPhone** · Swift 6 · SwiftUI · Core ML · GPL-3.0-only

RoleAi lets you record a take, select an authorized voice reference, and listen to a converted version on your iPhone. The same engine can monitor microphone input through headphones. Audio processing stays on the device.

[Download the Appwright project](Downloads/RoleAi-Appwright.zip) · [Build model packs](Engineering/xvc/README.md) · [Contribute](CONTRIBUTING.md) · [Privacy and security](SECURITY.md)

> **Beta.** Recording and playback work independently of the model packs. Neural conversion needs separately prepared Core ML models. The app does not replace the system microphone in calls or other apps.

## Try the recorder

1. Install [Appwright](https://github.com/blackpaw-studio/appwright) with support for Swift 6 and the iOS 27.3 SDK specified by this project.
2. Save **RoleAi-Appwright.zip** from the link above. Use **Import Zip** in Appwright, then build and run. The full repository archive includes additional developer tools and tests.
3. In **Studio**, allow microphone access and record a short sentence. Open **Recordings** to listen, seek or share the take.
4. In **Voices**, record or import at least five seconds of clear speech from a single consenting speaker. Use headphones for monitoring.

The public build uses its own bundle identifier (`org.roleai.open.ios`) and does not migrate recordings from other installations. English is the default on a fresh install. Arabic and right-to-left navigation are available in Settings. Some low-level errors are still in Arabic.

## Convert a take

Follow the [model guide](Engineering/xvc/README.md) to create the five X-VC archives and a matching app ZIP. Each build pins the model files it will accept. Install the matching app, choose **Import X-VC parts** in Settings, and keep the app open until validation completes. Select a reference in Voices, then convert a saved recording before trying Live.

| Component | Purpose | Required for conversion |
| --- | --- | --- |
| X-VC base | Speech encoding, reference conditioning and waveform synthesis | Yes |
| Hybrid | Mixed precision with per-stage FP32 recovery | No |
| ECAPA-TDNN | Rank reference clips and evaluate candidate voice settings | Only for voice fitting |
| GTCRN | Mix a denoised signal into the input and reference | No |

### How voice fitting works

**Fit voice from a take** renders two separate passages with different reference excerpts and speaker conditioning strengths. The app keeps a change only when both passages improve under ECAPA and pass energy and timing checks. It saves the excerpt selection and settings locally. The base neural network stays frozen. Similarity scores cannot establish who spoke or guarantee a convincing result.

### Audio and inference

```mermaid
flowchart LR
    A[Mic or file] --> B[16 kHz mono]
    B --> C[Semantic encoder]
    B --> D[Acoustic encoder]
    C --> E[Feature fusion]
    D --> E
    F[Reference voice] --> G[Speaker and Mel features]
    E --> H[Converter]
    G --> H
    H --> I[Waveform decoder]
    I --> J[Overlap and output protection]
```

Live adapts the block size to processing time and queue pressure. Bluetooth routing, temperature and device capabilities affect the delay. Core ML chooses devices per operation. The compute plan reports preferred and supported devices, without measuring runtime utilization.

## Developer checks

Use Bash, Swift 6.1 and Python 3.11 or newer for the portable checks.

```bash
swiftc -frontend -parse -swift-version 6 RoleAi/*.swift
bash Scripts/test.sh
python3 Scripts/package.py
```

The tests cover audio read limits, ring buffers, streaming boundaries, import cancellation, precision recovery and fit persistence. A device build is still needed to check SwiftUI, Bluetooth routing, Core ML compilation and thermal behavior.

## License and attribution

Original RoleAi code is licensed under [GPL-3.0-only](LICENSE). External projects and model parameters retain their own terms. See [third-party notices](NOTICE.md). **Built with glm-4.** Use only voices you own or have permission to use, and disclose synthetic audio when sharing it.
