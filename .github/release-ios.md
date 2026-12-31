## Resona · Build 120

- Reuse compatible speech components independently, including completed Whisper loads that outlive a timeout. Keep one heavy speech family at a time and use fresh state for each inference.
- Centralize local Core ML loading and compilation. Add exclusive memory reuse for eligible voice, lab and music networks. Invalidate idle handles on memory pressure or backgrounding.
- Include compute plan inspections, full offline voice conversion and app-visible storage changes during Apple translation. Private system service caches remain outside the sandbox.
- Compare before and after sizes in Settings → Storage → Model storage activity. Large cache increases on a failed load or repeated cumulative growth pause the affected cold load. Review and resume from the same screen.
- Reuse verified video exports when inputs are unchanged. Replace per-node temporary output files and finish cleanup after cancelled jobs.
- No model reinstall is required. Storage measurements are estimates for the listed folders. They cannot report physical flash writes or control system-owned caches. Verify on iPhone after signing the unsigned IPA.
