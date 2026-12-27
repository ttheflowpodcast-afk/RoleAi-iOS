# Music Studio for iPhone

Open **Tools → Music Studio**. Simple and Node Studio read and edit the same local graph. Each queued run takes a snapshot. An edit applies to the next run. Closing the studio clears temporary renders. Use **Share** or connect **Save to library** before closing to keep audio.

## Install the music model

Choose **Download ACE-Step**. Resona requests 17 files (7.47 GB in decimal units) from the [ewchampion SFT 4-bit conversion](https://huggingface.co/ewchampion/acestep-sft-4bit/tree/9e60852d3d5cb84334b712e0c1b34aef18724b54). Allow extra space for compilation. Resona schedules missing files with a background URL session. If iOS suspends installation, reopen Music Studio and retry to use staged files after size and SHA-256 verification. Force-quitting may cancel transfers. Background processing requests for generation are subject to iOS resource limits and may expire. Keep Resona visible for workflows that need the GPU. The system can show progress on the Lock Screen and on supported devices in the Dynamic Island. Model files stay outside the IPA and source archive. Inference runs locally. Downloads send no audio, prompts or account data. The conversion is experimental. Review [ACE-Step 1.5](https://github.com/ace-step/ACE-Step-1.5), the [SFT checkpoint](https://huggingface.co/ACE-Step/acestep-v15-sft) and the conversion's terms before use or redistribution.

In Simple mode, choose **Music reference** and select an authorized audio file or a local recording. Preview or disconnect it without deleting the recording. The first 30 seconds (zero padded when shorter) go through the VAE and timbre encoder. This guides timbre, not exact melody. In Node Studio this is the Reference input of Conditioning. Personal voice uses the alternative Voice input.

The graph uses the Qwen text encoder, lyric embedding table, SFT lyric and timbre encoders, flow transformer and stereo VAE. It uses a seeded Euler solve with classifier-free guidance. The default compute preference is CPU + Neural Engine. Core ML chooses placement for the flow transformer and VAE. With CPU or CPU + Neural Engine selected, the Qwen3 stage streams all 28 layers from the original SFT package on CPU using FP32 Accelerate operations. Its log counts completed layers. Other compute preferences use the compiled text encoder. The external conditioning layers run in FP32 with Accelerate. VAE windows overlap for context. Duration is 6–60 seconds, output is stereo 48 kHz. Start with a short clip. The **Steps** control changes the number of flow iterations. No language-model planner or LoRA is required. Use a vocal language code and your own lyrics, or enter [Instrumental].

## Edit and route

- Tap a node for settings, ports and branch execution. Tap the chevron to collapse. Double-tap to focus. Pan the background or pinch to zoom. At overview scale tap a node to zoom in.
- Drag between ports, tap two ports, or use **Connections** in the inspector. A new connection to an occupied input replaces that edge. Use **Insert node** to place a compatible processor in the path.
- Long-press to select, then tap additional nodes. The selection menu supports grouping, duplication and deletion. **Fit** frames the selection or the graph. Use **Nodes** to find and inspect nodes without navigating the canvas.
- Templates open new projects. Set the input recording, target duration and edit range before extending or repainting. For extension set Start to the end of the source and End to the new duration. For a remix, Strength controls the initial noise fraction. Edits preserve unmasked source latents, with possible differences after VAE decoding.
- Personal voice uses the first available profile clip for timbre conditioning. It does not train or guarantee a match. The separate voice conversion template uses Resona's installed X-VC or Classic speech engine. Use authorized voices only.
- Audio mastering, mixing, effects and file export work without music weights. WAV and ALAC use 24-bit settings. AAC uses a 256 kb/s encoder setting. Normalize and limiter are peak-based. The spectrum view averages short windows over the left/right mix.

## Files and limits

The Workflows menu saves version 1 JSON with extension `.resonaworkflow`. It includes settings, text, notes and local asset names. Audio and weights are separate. Import requires reselecting local recordings and profiles. Review project text before sharing. Imported ComfyUI **API prompt JSON** supports LoadAudio, RecordAudio, AudioAdjustVolume, TrimAudioDuration, AudioConcat and PreviewAudio within Resona's parameter ranges. Unsupported classes or links reject the import as a whole. No Python runs on the phone.

The graph cache lasts for the current studio session. It reuses unchanged dependencies and drops heavy values under memory pressure. A single job runs at a time. On iOS, cancellation takes effect between Core ML calls. No diffusion speed, Neural Engine usage, rendered frame rate or voice similarity is guaranteed. Physical testing is required for thermal behavior, memory headroom, controls, accessibility, orientation and perceived sound quality.
