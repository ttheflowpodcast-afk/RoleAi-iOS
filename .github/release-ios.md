## Resona · Build 114

- Open Tools → Dubbing Studio → AI models. Download full Whisper Large v3 (3.09 GB) or OmniASR CTC 1B INT8 (978 MB) separately. Background transfers support pause, resumable downloads when provided by iOS, SHA-256 verification and retry. No existing music or voice model needs reinstalling.
- Auto uses installed Whisper for supported languages, otherwise Apple Speech. Select Whisper + OmniASR in project Languages for a second opinion on uncertain passages. Review suggestions before accepting them. Apple manages supported offline translation pairs.
- Open Music Studio → ComfyUI Studio for local speech, translation, subtitle export and timed narration workflows. Inspect the output node to share SRT, WebVTT or ASS. Audio graph inputs are limited to five minutes. Use Dubbing Studio for long videos.
- Resona speech nodes are local extensions. The app does not run Python, arbitrary plug-ins or remote ComfyUI jobs. Hardware scheduling, accuracy and background completion depend on the device. Physical-device validation is still required.

Use SideStore to sign the unsigned IPA. See DUBBING.md for installation and validation details.
