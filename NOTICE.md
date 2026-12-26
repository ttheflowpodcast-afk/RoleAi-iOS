# Third-party notices

The GPL-3.0-only license covers original RoleAi code. The Xcode source tree excludes model packs, personal recordings and voice profiles. Downloadable weights and their synthetic test vectors are distributed separately. Retain all notices in the relevant pack. The source license does not relicense model parameters.

| Project | Use | Terms |
| --- | --- | --- |
| [X-VC](https://github.com/Jerrister/X-VC) | Model architecture and optional export tooling | [MIT](Engineering/xvc/X-VC-LICENSE) |
| [GLM-4-Voice tokenizer](https://huggingface.co/zai-org/glm-4-voice-tokenizer) | Tokenizer configuration and semantic features | [GLM terms](Engineering/xvc/GLM-LICENSE) |
| [GTCRN](https://github.com/Xiaobin-Rong/gtcrn) | Optional noise suppression | [MIT](Engineering/xvc/hybrid/GTCRN-LICENSE) |
| [SpeechBrain ECAPA](https://huggingface.co/speechbrain/spkrec-ecapa-voxceleb) | Optional speaker embeddings | [Apache 2.0](Engineering/xvc/Apache-2.0.txt) |
| [WavLM](https://github.com/microsoft/unilm/tree/master/wavlm) | Classic layer 6 features | Microsoft and Fairseq MIT notices in Models |
| [kNN-VC](https://github.com/bshall/knn-vc) and [HiFi-GAN](https://github.com/jik876/hifi-gan) | Classic prematched waveform synthesis | MIT notices in Models |
| [Silero VAD](https://github.com/snakers4/silero-vad) | Speech activity in Classic V4 and V5 | MIT notice in Models |
| [WeSpeaker](https://huggingface.co/Wespeaker/wespeaker-voxceleb-resnet34) | Converted ResNet34 embedding network | Apache 2.0 and notice in Speaker ZIP |
| [MeanVC2](https://huggingface.co/ASLP-lab/MeanVC2) | Static converter step for diagnostics | Apache 2.0 and notice in MeanStep ZIP |

**Built with glm-4.** The [X-VC generator](https://huggingface.co/chenxie95/X-VC) was adapted to static Core ML programs for iOS. X-VC incorporates components derived from GLM-4 Voice Tokenizer, Whisper, ERes2Net and Descript Audio Codec. Check the upstream model terms, including commercial registration requirements, before deploying or distributing weights. Apple frameworks are supplied by the platform.

## Google sign-in

The Google sign-in image comes from the [official iOS button assets](https://developers.google.com/identity/branding-guidelines). Google and its logo are trademarks of Google LLC. The project license does not grant rights to Google branding.
