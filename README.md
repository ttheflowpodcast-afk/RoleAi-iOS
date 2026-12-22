# RoleAi for iOS

[![Swift checks](https://github.com/ttheflowpodcast-afk/RoleAi-iOS/actions/workflows/checks.yml/badge.svg?branch=main)](https://github.com/ttheflowpodcast-afk/RoleAi-iOS/actions/workflows/checks.yml)
[![License: GPL v3](https://img.shields.io/badge/code-GPL--3.0--only-315987)](LICENSE)

**On-device voice conversion for iPhone** · Swift 6 · SwiftUI · Core ML · GPL-3.0-only

RoleAi lets you record a take, select an authorized voice reference, and listen to a converted version on your iPhone. The same engine can monitor microphone input through headphones. Audio processing stays on the device.

[Download the Appwright project](https://github.com/ttheflowpodcast-afk/RoleAi-iOS/raw/refs/heads/main/Downloads/RoleAi-Appwright.zip) · [Download models](MODELS.md) · [Rebuild X-VC](Engineering/xvc/README.md) · [Contribute](CONTRIBUTING.md) · [Privacy and security](SECURITY.md)

> **Beta.** Recording and playback work independently of the model packs. Neural conversion needs separately prepared Core ML models. The app does not replace the system microphone in calls or other apps.

## Choose your starting point

| Goal | What to install |
| --- | --- |
| Record, play back or export a take | Appwright project only |
| Convert speech using a reference | [Five glm-4 X-VC base parts](MODELS.md#1-glm-4-x-vc--base) or [Classic V5](MODELS.md#4-classic--wavlm-and-knn-vc) |
| Try mixed precision with numerical checks | X-VC base plus [three Hybrid parts](MODELS.md#2-hybrid--optional-x-vc-upgrade) |
| Clean noisy input or fit a voice profile | [GTCRN or ECAPA](MODELS.md#3-local-add-ons) with X-VC |

The app uses native audio and Core ML. You can disconnect after installation. There is no account, hosted inference endpoint or recording upload in the app.

## Try the recorder

1. Install [Appwright](https://github.com/blackpaw-studio/appwright) with support for Swift 6 and the iOS 27.3 SDK specified by this project.
2. Save **RoleAi-Appwright.zip** from the link above. Use **Import Zip** in Appwright, then build and run. The full repository archive includes additional developer tools and tests.
3. In **Studio**, allow microphone access and record a short sentence. Open **Recordings** to listen, seek or share the take.
4. In **Voices**, record or import at least five seconds of clear speech from a single consenting speaker. Use headphones for monitoring.

The public build uses its own bundle identifier (`org.roleai.open.ios`) and does not migrate recordings from other installations. English is the default on a fresh install. Arabic and right-to-left navigation are available in Settings. Some low-level errors are still in Arabic.

## Convert a take

For X-VC, save the [five base archives](MODELS.md) to Files without extracting them. Each build pins the model files it will accept. Open RoleAi, choose **Import X-VC parts** in Settings, and keep the app open until validation completes. Select a reference in Voices, then convert a saved recording before trying Live.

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

### Streaming design

The X-VC source graph sees 38,400 samples (2.4 seconds). A sliding window reuses past input, so the app can emit smaller blocks. At 16 kHz the live scheduler selects a hop between 160 and 1,600 ms, with 240 ms of lookahead and 40 ms of overlap. These are buffer settings. End-to-end delay also depends on inference, buffering and audio hardware. The project makes no sub-150 ms latency claim.

### Where to read the code

- [Live scheduling](RoleAi/XVCStream.swift) adjusts block size while preserving the sample timeline.
- [Precision recovery](RoleAi/XVCPrecision.swift) chooses which Hybrid stages to restore to FP32 after a validation failure.
- [Fit storage](RoleAi/XVCFit.swift) stores sample identifiers and settings without copying voice embeddings into the recipe.
- [Classic matching](RoleAi/MatchNetwork.swift) learns weights for combining real reference frames.

## Developer checks

Clone only the app branch to avoid fetching several gigabytes of model history.

```bash
git clone --single-branch --branch main https://github.com/ttheflowpodcast-afk/RoleAi-iOS.git
cd RoleAi-iOS
```

Use Bash, Swift 6.1 and Python 3.11 or newer for the portable checks.

```bash
swiftc -frontend -parse -swift-version 6 RoleAi/*.swift
bash Scripts/test.sh
python3 Scripts/package.py
```

The tests cover audio read limits, ring buffers, streaming boundaries, import cancellation, precision recovery and fit persistence. A device build is still needed to check SwiftUI, Bluetooth routing, Core ML compilation and thermal behavior.

## License and attribution

Original RoleAi code is licensed under [GPL-3.0-only](LICENSE). External projects and model parameters retain their own terms. See [third-party notices](NOTICE.md). **Built with glm-4.** Use only voices you own or have permission to use, and disclose synthetic audio when sharing it.


## Optional Google account (iOS v0.14)

RoleAi offers Google Sign-In via Firebase Authentication; choose **Skip · Continue as guest** to use the entire local audio studio without a Google account or internet connection. A guest can sign in later under Settings → Account. Signed-in users can sign out or delete their Firebase account there without deleting their local recordings. Firebase Auth is used only for account identity; this version does not upload or synchronize audio, models, or recordings. It does not include Analytics.

The registered application identifier is `org.roleai.open.ios`. Keep it and the Google OAuth URL scheme unchanged when building or signing if your signing workflow supports it. The free Firebase Spark project is used only for authentication. The bundled GoogleService-Info.plist contains public mobile-client identifiers; never bundle a server/service-account private key. Real-device Google sign-in after sideloading requires verification.

### Call audio permission

The app checks the installed usage description before requesting call-audio permission, prevents overlapping requests, and updates the interface on the main actor after the system callback. If the installed IPA is missing the description, it displays a reinstall message instead of requesting a permission that can terminate the process. Users can also open the accessibility settings explicitly. These checks do not grant permission or bypass iOS restrictions; a compatible call and participant consent are still required for audio sharing.
