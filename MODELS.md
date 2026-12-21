# Model downloads and setup

[Appwright source ZIP](https://github.com/ttheflowpodcast-afk/RoleAi-iOS/raw/refs/heads/main/Downloads/RoleAi-Appwright.zip) · [Installation](README.md#try-the-recorder) · [Licenses](NOTICE.md) · [Rebuild X-VC](Engineering/xvc/README.md)

**Choose one engine to start.** For X-VC download all five base ZIPs. For Classic download only V5. With both installed, use **Settings → Engine** to switch between X-VC and Classic. Recording and playback need neither. Download models to **On My iPhone** and keep them zipped. The app reads the files locally, so cloud-only placeholders must finish downloading first.

## 1. glm-4 X-VC · base

**Built with glm-4.** Review the [GLM-4 Voice license](Engineering/xvc/GLM-LICENSE), including commercial registration requirements. The five parts contain about 2.25 GB before ZIP compression. Budget additional storage for downloads, installation and compiled models. The installer checks for at least 1.5 GB free before each new part.

| Download | Contents | What they do |
| --- | --- | --- |
| [1 of 5 · 455 MB][r1] | Reference, Head, Layer0–1, Codes, synthetic tests | Extract the reference conditioning, begin speech encoding and produce semantic codes from the final layer. |
| [2 of 5 · 472 MB][r2] | Layer2–4 | Process speech in context to represent the words and sounds. |
| [3 of 5 · 472 MB][r3] | Layer5–7 | Complete the contextual encoding used by Codes. |
| [4 of 5 · 466 MB][r4] | Adapt, Acoustic, Fuse | Align semantic features with acoustic features from the input and combine them. |
| [5 of 5 · 381 MB][r5] | Convert, Wave | Condition the combined features on the reference and synthesize a waveform. |

Sizes above are decimal, before compression. The numbers indicate package order. The actual inference graph is shown in the [architecture diagram](README.md#audio-and-inference).

1. In RoleAi open **Settings → Import X-VC parts**. Select the ZIPs. Repeat for any missing parts until the counter reaches 5/5. Keep the app open while Core ML compiles each model.
2. Let validation finish. **Check accuracy and time** repeats the check. The app checks file digests and compares model outputs with synthetic reference vectors.
3. In **Voices**, select clean recordings of one consenting speaker and create a profile. Use at least five seconds of speech. Prefer several clear takes over a longer recording with music, overlapping speakers or clipping.
4. Record a different sentence in **Studio**. Open **Recordings**, convert that take and listen for missing words, changes in rhythm and noise. Test with an unfamiliar sentence as well.
5. For **Live**, connect headphones, select your voice and start monitoring in Studio. Wait for the first block. Bluetooth microphone mode can reduce bandwidth. Start with a saved take if live processing falls behind.

## 2. Hybrid · optional X-VC upgrade

Keep all five base parts installed. Download [1 · Layer1–3][h1], [2 · Layer4–7][h2] and [3 · Adapt, Fuse, Convert][h3] (826 MB total before compression). Use **Import Hybrid upgrade** and wait for 3/3. The upgrade replaces selected computations with mixed precision. Reference, Head, Layer0, Codes, Acoustic and Wave stay in FP32.

If waveform validation fails, the app uses intermediate probes to retry sensitive stages in FP32. Use **Retry Hybrid validation** after a failed attempt. If it still fails, keep FP32. **Remove upgrade only** preserves the base. A CPU + ANE request does not guarantee ANE placement.

## 3. Local add-ons

Import each ZIP separately in **Settings → Local add-ons**. Enable only what you need.

| Download | Import action | Purpose and use |
| --- | --- | --- |
| [GTCRN · 3.2 MB][gt] | Import GTCRN or ECAPA | Enable **Denoise** for noisy X-VC input or reference audio. Start with a low mix and check consonants before increasing it. Adds processing time. |
| [ECAPA-TDNN · 84 MB][ec] | Import GTCRN or ECAPA | Enable **Reference selection** to rank excerpts for speaker consistency. In Voices choose **Fit voice from a take** and select at least five seconds of your natural voice. Two passages must improve before a setting is saved. |
| [WeSpeaker · 28 MB][ws] | Import Speaker or MeanStep | Review the consistency of samples in Voices. Classic can use **Compare offline renders** to evaluate up to three settings on the beginning of a take. |
| [MeanStep · 70 MB][ms] | Import Speaker or MeanStep | Benchmark a single MeanVC2 flow step with fixed input. The diagnostic reports the median of three attempts. This component cannot convert a recording by itself. |

Fitting saves local settings. It leaves network weights unchanged. A speaker embedding comparison is unsuitable for identity verification.

## 4. Classic · WavLM and kNN-VC

[Download Classic V5][v5] (about 444 MB unpacked). Select **Import Classic ZIP** or **Import models from ZIP**, depending on which engine is installed. Choose Classic, run **Quick check**, then convert a saved take. The ZIP contains shared weights and reconstruction data. Do not manually assemble the fragments.

WavLM-Large layer 6 extracts 1,024 features every 20 ms at 16 kHz. The matcher retrieves similar reference frames and combines neighbors. Prematched HiFi-GAN turns the retrieved features into audio. Silero VAD helps distinguish speech from pauses. Optional matching and context networks ship in the app source.

| Archive | Layout and intended use |
| --- | --- |
| [V5][v5] | Studio and Live, wider context, speech gating and an optional long Pro recording path. Recommended Classic installation. |
| [V4][v4] | Studio, Live, Wide and speech gating. |
| [V3][v3] | Pro for longer recorded context and Fast for short live blocks. |
| [V2][v2] | Separate Studio and Live graphs. |
| [V1][v1] | Original fixed-window recording pipeline. |

V1–V4 are historical alternatives for reproducing earlier configurations. They are not patches. Avoid stacking different Classic versions. Use a separate installation for legacy tests.

## Troubleshooting and measurement

- **Nothing imports** — choose a model ZIP inside RoleAi. Appwright accepts the app ZIP. GitHub's default source archive is a developer checkout.
- **Missing part or SHA-256 failure** — download that part again. Do not extract, combine or recompress archives. Check free storage and use the matching app revision.
- **Large NRMSE** — this measures numerical deviation on a fixed input. It cannot tell you how similar two voices sound. Check the selected precision and repeat with the FP32 base.
- **Slow first run** — record model load time separately from warm inference. Pipeline time excludes the full acoustic path. Measure microphone-to-headphone delay separately. Include the device, OS, route, thermal state and precision when reporting performance.
- **Arabic and Darija** — listen for preserved emphatic consonants, vowel length, names and switches between Arabic and French. The interface supports Arabic. Voice fidelity across languages still needs listening tests.

Use only authorized voices. Do not attach recordings, voice features or personal logs to public issues.

[r1]: https://github.com/ttheflowpodcast-afk/RoleAi-iOS/archive/refs/heads/glm-4-xvc-r1-1.zip
[r2]: https://github.com/ttheflowpodcast-afk/RoleAi-iOS/archive/refs/heads/glm-4-xvc-r1-2.zip
[r3]: https://github.com/ttheflowpodcast-afk/RoleAi-iOS/archive/refs/heads/glm-4-xvc-r1-3.zip
[r4]: https://github.com/ttheflowpodcast-afk/RoleAi-iOS/archive/refs/heads/glm-4-xvc-r1-4.zip
[r5]: https://github.com/ttheflowpodcast-afk/RoleAi-iOS/archive/refs/heads/glm-4-xvc-r1-5.zip
[h1]: https://github.com/ttheflowpodcast-afk/RoleAi-iOS/archive/refs/heads/glm-4-xvc-h1-1.zip
[h2]: https://github.com/ttheflowpodcast-afk/RoleAi-iOS/archive/refs/heads/glm-4-xvc-h1-2.zip
[h3]: https://github.com/ttheflowpodcast-afk/RoleAi-iOS/archive/refs/heads/glm-4-xvc-h1-3.zip
[v1]: https://github.com/ttheflowpodcast-afk/RoleAi-iOS/archive/refs/heads/classic-v1.zip
[v2]: https://github.com/ttheflowpodcast-afk/RoleAi-iOS/archive/refs/heads/classic-v2.zip
[v3]: https://github.com/ttheflowpodcast-afk/RoleAi-iOS/archive/refs/heads/classic-v3.zip
[v4]: https://github.com/ttheflowpodcast-afk/RoleAi-iOS/archive/refs/heads/classic-v4.zip
[v5]: https://github.com/ttheflowpodcast-afk/RoleAi-iOS/archive/refs/heads/classic-v5.zip
[gt]: https://github.com/ttheflowpodcast-afk/RoleAi-iOS/archive/refs/heads/roleai-gtcrn-1.zip
[ec]: https://github.com/ttheflowpodcast-afk/RoleAi-iOS/archive/refs/heads/roleai-ecapa-1.zip
[ws]: https://github.com/ttheflowpodcast-afk/RoleAi-iOS/raw/refs/heads/lab-v1/RoleAi-Speaker-v1.zip
[ms]: https://github.com/ttheflowpodcast-afk/RoleAi-iOS/raw/refs/heads/lab-v1/RoleAi-MeanStep-v1.zip

## For developers

The X-VC reference graph accepts 81,920 samples (5.12 seconds at 16 kHz). It produces a 192-element embedding and a 128 × 257 Mel representation. Longer reference material provides more excerpts to select from. The live conversion graph uses a sliding 38,400-sample input. The app does not retrain X-VC during fitting.

The FP32 validation limits are 0.001 NRMSE for both reference and waveform. Hybrid permits up to 0.01 for the waveform and retains the same reference limit. Passing these checks demonstrates numerical agreement on the test signal only.

See [pack verification](CONTRIBUTING.md#reviewing-a-model-change) and the [X-VC export guide](Engineering/xvc/README.md).
