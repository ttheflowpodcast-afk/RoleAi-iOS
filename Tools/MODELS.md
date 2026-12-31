A native Resona conversion of the full OpenAI Whisper large-v3 checkpoint, distributed under the [OpenAI MIT license](https://github.com/openai/whisper/blob/86098128c0b4f24f0e2aa2994de830614b474227/LICENSE). Copyright © 2022 OpenAI.

The encoder, cross-attention projections, incremental decoder and vocabulary projection use static ML Programs. Resona requests CPU and Neural Engine execution, with actual device scheduling determined by Core ML. This release does not contain a translation engine or a synthesized voice.

Install with the model manager in the new Resona app. Each binary is named by its SHA-256 digest. Catalog.json maps these files to the compiled bundles and includes per-component parity results on deterministic test inputs. These checks do not measure transcription accuracy, translation quality or iPhone performance.
