## Resona · Build 116

- Dubbing Studio and ComfyUI AI now identify speech loading, the current Whisper component, audio windows and decoder activity. Only measured progress is shown. The meter reports both app footprint and the current iOS memory allowance remaining during processing.
- Load Whisper components once per run. Preserve full Large v3 weights, word timing, CPU preprocessing and CPU + Neural Engine model settings. Check memory between large loads and keep the model lease until native work unwinds.
- Stop closes the decoder callback, clears queued work and rejects late results. A 150-second inactivity limit covers transcription, neural review and graph translation. iOS may still need time to finish a native call before a new speech job can start.
- Fit simple project chains vertically on phones. Existing manually positioned workflows remain intact. Flag individual lines for review when speech recognition did not assign confidence.
- No model reinstall required. Sign the unsigned IPA with SideStore. Verify cold starts, cancellation, memory and audio on your device.
