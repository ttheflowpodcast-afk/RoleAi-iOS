# RoleAi Connect HQ (experimental)
 
The sender is part of RoleAi 0.16.1, not a system microphone. Requires the matching v2 Android receiver; v1 is not compatible.

1. Start RoleAi Connect HQ Receiver on Android on the same private Wi-Fi.
2. In RoleAi on iPhone choose Studio → Live → RoleAi Connect HQ, enter the Android IPv4 address, then confirm permission from the voice owner and disclosure to listeners.
3. Tap **Send test tone** or start live conversion. Both phones display a freshly derived four-digit comparison code. Compare their screens directly, then confirm on BOTH only if identical. If either differs, cancel. Never send the code over an untrusted channel. The comparison expires 60 seconds after the codes appear; TCP and fixed handshake records have their own 20-second stage deadlines; no automatic retry or legacy fallback.
4. The test sends a native 48 kHz two-second, 440 Hz tone without microphone or model. Successful transmission intentionally closes the two-second test session and is not a playback acknowledgement. Tap live streaming when you want continuous converted audio. A connection status report contains only stage names and fixed error categories, never the LAN address, code, payload or credentials.
5. Install/select a local model and an authorized reference voice, then start live conversion. Only converted model output is sent. The engine currently produces 16 kHz mono speech; a stateful band-limited 3x resampler transports it at 48 kHz without lossy compression or sample-boundary resets. Upsampling cannot produce absent source bandwidth. No raw microphone fallback, local output, saved stream, or cloud relay. Keep iPhone app open.

Without an input accessory or an app-specific integration, Android cannot substitute the ordinary app's received audio as WhatsApp or telephone microphone. Connect respects system audio restrictions, and the network, model processing, interruptions and hardware still affect continuity.

## Transport v2
 
TCP, port 8765. Both sides commit to fresh ephemeral P256 public keys and 16-byte salts before revealing either. Receiver sends SHA256("RoleAiConnect/v2/receiver-commit" || P_r || R_r); sender sends analogous sender-commit over P_s || R_s. Receiver then reveals 65-byte uncompressed P_r || R_r, sender verifies commitment and reveals P_s || R_s. Both verify commitment and validate curve public key. Derive shared P256 ECDH secret (32-byte x-coordinate), then HKDF-SHA256 master=32 bytes with salt SHA256("RoleAiConnect/v2/transcript" || C_r || C_s || P_r || R_r || P_s || R_s), info "RoleAiConnect/v2/session". Four-digit code is unsigned big-endian first 4 bytes of HMAC-SHA256(master,"RoleAiConnect/v2/sas") modulo 10000. The comparison code is not a password and only provides limited (approximately 1 in 10,000 per fully compared attempt) active-attack protection; decline mismatches, use trusted private Wi-Fi. Both local users explicitly approve. Sender sends HMAC-SHA256(master,"RoleAiConnect/v2/sender-confirm"); receiver responds with HMAC-SHA256(master,"RoleAiConnect/v2/receiver-confirm") after local approval. Each verifies peer proof before streaming. Separate audio key=HMAC-SHA256(master,"RoleAiConnect/v2/audio").
 
Each packet uses 48,000 Hz signed little-endian mono PCM16, exactly 960 samples / 20 ms / 1920 bytes plus AES-GCM 16-byte tag. Nonce = four zero bytes plus uint64 big-endian sequence starting zero. No AAD. Sender validates private IPv4, requires Wi-Fi, caps queue at four seconds and paces against monotonic deadlines, with late-delivery rebasing. No retry/downgrade. No playback acknowledgement.
 
Portable test: Scripts/test.sh. CryptoKit independent P256/HKDF/SAS/audio vector check on macOS: Scripts/test-connect.sh.
