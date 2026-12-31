## Resona · Build 118

- Address the Whisper AudioEncoder restart failure. Full Large v3 now defaults to CPU, with independent CPU + Neural Engine switches for the two large components. Reuse one set of loaded models while memory allows. A cancelled native open has a bounded grace period and a separate status.
- Add Settings → Storage and a matching shortcut under AI models. Inspect local files by category. Remove optional compiled ACE-Step copies only after confirmation and SHA-256 checks. CPU and CPU + ANE continue using the original weights.
- Avoid eager compilation of music transformers and repeated compilation of installed review models. Skip unchanged project saves. Automatic speech recovery does not initiate an Apple language download.
- Cap new render caches at 512 MiB by default and provide a no-new-cache option. Keep existing settings and files. Storage checks for large model downloads and cache admission aim to leave 4 GB free.
- No model reinstall is required. CPU recognition can take longer. Core ML controls physical memory residency and system caching. Verify on device after signing the unsigned IPA with SideStore.
