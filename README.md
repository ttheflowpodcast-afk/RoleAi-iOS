<img src="Resources/Assets.xcassets/AppIcon.appiconset/Resona-Dark.png" alt="Resona" width="90">

# Resona · iPhone voice studio

[Releases](https://github.com/ttheflowpodcast-afk/RoleAi-iOS/releases) · [Model downloads](MODELS.md) · [Builds](https://github.com/ttheflowpodcast-afk/RoleAi-iOS/actions/workflows/ios.yml?query=branch%3Aresona) · [Privacy](SECURITY.md)

Resona is a native Swift 6 app for recording speech, creating local voice profiles and converting a take on iPhone. The interface has a fluid side drawer, an audio-reactive character for each voice, a quiet recording screen and a separate conversion workspace. This branch shares model formats and signal processing code with RoleAi. It has its own Xcode target, app identifier and storage.

The new introduction uses an interactive magnifying lens, a procedurally textured jade surface, and a synchronized Core Haptics pattern. After the reveal, drag over the objects to inspect them. From Home, swipe toward the center to reveal recent projects. Open **More** for the full tool list.

[![Optical welcome motion study](Media/Motion.jpg)](https://raw.githubusercontent.com/ttheflowpodcast-afk/RoleAi-iOS/resona/Media/Resona-Motion-Study.mp4)

[Watch the 11-second design animation](https://raw.githubusercontent.com/ttheflowpodcast-afk/RoleAi-iOS/resona/Media/Resona-Motion-Study.mp4). Rendered using the animation coordinates from `Optics.swift`. Live typography, lights and controls differ on device.

## Try it

1. Install **Resona-unsigned.ipa** from a Resona release with SideStore and your own signing identity. Requires iOS 26 or newer. The IPA cannot be installed directly from Safari.
2. Pick a language on the intro screen. **Skip** and **Get started** both open a local session. No sign-in or account is required.
3. Tap the microphone to start a recording and tap again to stop. Use **+** for an existing recording. Tap the fuzzy Dot or open **Voices** to manage references.
   In **Tools**, search by name or hold a tool to pin the middle tab. In **Studio**, tap the glass to start and stop, then scrub the saved take. In **Voice conversion**, the source picker can open Files, use a recording, or record a new take. The audio timeline always advances left to right.
4. Import at least five seconds of clear, authorized speech. Select the samples, name a profile, and pick a Dot, contour, character or local photo. Choose one speaker per profile.
5. Open the menu → **Settings → Models and processing**. Import all five X-VC ZIPs, then optionally import Hybrid, GTCRN and ECAPA. Keep the ZIPs intact and wait for device validation. [Detailed instructions and Classic V5 alternative](MODELS.md).
6. Open **More → Voice conversion**, choose the source and the reference, then convert. Listen in **Recordings** before trying live monitoring with headphones in **Studio**.

### What runs locally

- X-VC uses fixed Core ML programs and a contiguous 5.12-second reference. Rust checks 20 ms frames for digital dropouts inside active speech and near-clipping. Swift penalizes damaged windows and strong edge energy during selection. The model weights remain unchanged.
- Optional ECAPA ranks reference segments and evaluates two passages when fitting a voice. GTCRN reduces noise. Hybrid keeps selected stages in FP32 and uses numerical checks to restore precision where needed. Core ML decides actual hardware placement.
- The home composer and **Text to speech** use installed Apple speech voices. **Images** exports a rendered Dot as a PNG. A generative image model is not bundled.
- **Settings → Call audio** shares a previously converted clip after confirmation on supported calls. Enable **Accessibility → Audio & Visual → Add Audio in Calls** in iOS first. Both parties may hear the sample alongside microphone input. Live monitoring stays local.
- Main navigation supports English, Arabic, French, Simplified Chinese, Spanish, Portuguese, German and Japanese. Advanced controls and some errors use English or Arabic.

Recordings, models and profiles from other app installations are not imported automatically. Keep previous apps installed until you have exported anything you need. Only share authorized, clearly disclosed synthetic speech.

## Build and review

```sh
git clone --single-branch --branch resona https://github.com/ttheflowpodcast-afk/RoleAi-iOS.git Resona
cd Resona
open Resona.xcodeproj
```

Use Xcode 26 or later and select your signing team. A local build uses the Swift version of reference screening. The GitHub device workflow runs the Rust tests, cross-compiles the scoring function, links the static library, builds the Release target and checks the unsigned ARM64 payload. Both implementations use the same thresholds. The simulator demonstration is enabled only in simulator builds with the RecordPreview argument.

Portable checks use Bash and Swift 6.1 or newer.

```sh
swiftc -frontend -parse -swift-version 6 Resona/*.swift
bash Scripts/test.sh
rustc --edition=2021 --test DSP/window.rs -o /tmp/resona-tests && /tmp/resona-tests
```

The project welcomes [contributions](CONTRIBUTING.md). Original code is licensed under [GPL-3.0-only](LICENSE). Model parameters have [separate terms](NOTICE.md). **Built with glm-4.**
