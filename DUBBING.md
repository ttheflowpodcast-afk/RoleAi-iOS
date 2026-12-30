# On-device Dubbing Studio

**Entry point** — Tools → Dubbing Studio. Choose a video in Files, import plain timed dialogue in SRT, WebVTT or standard ASS Events order, or start a standalone project. Choose source and target languages in the toolbar. A video and captions may be attached in either order. Importing new lines over existing dialogue requires confirmation. The editor reads UTF-8 and BOM-marked UTF-16. Styling, fonts, karaoke tags, drawings and comments are not a lossless part of plain text interchange.

**Processing** — A local copy of the video stays in the project directory under Application Support, excluded from backups. The source track is retained for final mixing. A 16 kHz mono analysis file needs about 230 MB/hour. The waveform stores a 50 ms RMS envelope. SpeechAnalyzer streams final and volatile results. Only final text and time ranges supplied by the recognizer are stored. A silence gate and the optional installed Silero model reject sustained non-speech. Availability varies by locale. Apple's language assets may require a download. The app does not send dialogue to a cloud model. Translation checkpoints commit each completed batch. The optional local Foundation Models path uses adjacent lines and a reading budget. Review all output.

**Editing** — Edit speaker names, text, system voices and optional authorized Resona X-VC profiles by tapping a line. The line menu plays a cached or newly rendered take. In Languages, optional WeSpeaker or ECAPA models suggest a speaker label per utterance. This uses online cosine clustering of three-second speech windows, not speaker identification. The similarity thresholds are heuristics. Check short turns, overlaps and scene changes. Vectors are never written to disk. GTCRN can denoise the analysis track before ASR. Both options are available with the corresponding Resona models installed. The app does not infer an isolated background or reconstruct original speaker emotion. Changing the source text invalidates its old translation and word timing. When no translation exists, audio uses the source text. The waveform uses physical left-to-right time in all languages. Audio cache keys include text, time allowance, speaker assets and voice selection. Delete a project from the projects list to remove its private media and cache.

**Render** — Speech is synthesized one line at a time. Dialogue uses a gated K-weighted -18 LUFS target at 48 kHz with bounded gain and sample peak protection. This is not final-program loudness or true-peak certification. WSOLA compresses to at most 1.6×. Shorter lines leave air. Split lines longer than 60 seconds. Up to eight voices may overlap. Ducking attenuates the complete original track. It does not remove the original voice. To preserve a separate music/effects bed, attach a full-length background stem from Files, then choose Mix with background stem. The alternate-track MOV stores a dub mix and the original sound as selectable AAC tracks. Video passthrough preserves supported source frame sizes and timing. Burning text re-encodes using AVFoundation. Large projects may need extra free storage. Run foreground jobs through completion. On-device checks are required for each codec, localization, HDR, 4K, sync and thermal behavior.

## Reproduce the release

Use Xcode 26 on macOS and the Rust stable iOS arm64 target. Execute the following from the repository root before opening the project for a device build.

```bash
export RUNNER_TEMP="$(mktemp -d)"
bash Scripts/rust.sh
xcodebuild -project Resona.xcodeproj -scheme Resona -configuration Release \
  -destination 'generic/platform=iOS' SWIFT_ACTIVE_COMPILATION_CONDITIONS=RESONA_RUST \
  SWIFT_OBJC_BRIDGING_HEADER=DSP/Window.h OTHER_LDFLAGS="$RUNNER_TEMP/libresona.a" \
  CODE_SIGNING_ALLOWED=NO build
```

Scripts/ffmpeg.sh downloads the pinned FFmpeg source, verifies SHA-256, builds a restricted static arm64 XCFramework and exposes it through the local ResonaContainers Swift package. Scripts/av-options.sh lists the features. LocalAV.xcframework is generated, excluded from source control, and device only. Remove the generated framework before a clean rebuild or simulator-only native import. Native-only debug builds without Rust cannot interchange captions or compress speech. The iOS 26 target does not provide an older-OS recognizer.

FFmpeg 8.1.4 © the FFmpeg developers, LGPL v2.1 or later. Unmodified upstream source and license are available at https://ffmpeg.org/releases/ffmpeg-8.1.4.tar.xz and https://ffmpeg.org/legal.html. Resona remains GPLv3. No external codecs, FFmpegKit, network protocols, or Python runtime are embedded. The local adapter tries AVFoundation first, then remuxes a supported video stream from selected containers with AAC/ALAC copy or supported speech-audio decoding to PCM. A container extension is not proof of hardware decode support. Selected legacy streams that require a new video codec enter a separate FFmpeg decoder and a hardware-only H.264 VideoToolbox encoder. This path accepts bounded 8-bit planar YUV 4:2:0. Other profiles fail explicitly. Hardware encoding, the ProMotion opt-in and the adaptive iPad layout still need physical testing.
Host checks with Swift and Rust installed can be run with `bash Scripts/test.sh`, `bash Scripts/test-dubbing.sh` and `rustc --edition=2021 --test DSP/window.rs -o /tmp/windows && /tmp/windows`.
