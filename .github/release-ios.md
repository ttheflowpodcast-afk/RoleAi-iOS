## Resona · Build 121

- Run the selected audio branch and its actual inputs. Unused model branches no longer load their weights. Inserting a node on a connection now takes one undo action.
- Index links during automatic layout. Preserve authored graph positions and the existing workflow format.
- Coordinate render storage across Music and Dubbing, avoid rewriting identical tensors and repair corrupted intermediates without double-counting space. Reclaim superseded temporary audio between jobs while preserving current previews.
- Invalidate dialogue results after edits to text, timing, speaker settings or analysis audio.
- Use bounded, cancellable delay and reverb buffers. Check time, pitch and combined clip bounds before expensive processing.
- Expand automated checks for voice matching, local adaptation, subtitles, storage and graph execution.

No model download or project migration is required. The unsigned IPA requires personal signing. Device-specific performance, audio routes, background execution and Core ML specialization need verification on a physical iPhone.
