# RoleAi Connect (experimental)
 
The sender is part of RoleAi 0.15.0, not a system microphone.
 
1. Start RoleAi Connect Receiver on Android, on the same private Wi-Fi.
2. In RoleAi on iPhone choose Studio → Live → RoleAi Connect.
3. Enter the receiver IPv4 address and its fresh 32-character hexadecimal pairing key.
4. Confirm permission from the voice owner and disclosure to listeners.
5. Tap **Send test tone**. A two-second, 440 Hz tone should appear on the receiver. No model or microphone is used by the test. A successful sender status means it transmitted audio, not that the receiver necessarily played it.
6. Install/select a local model and an authorized reference voice, then start live conversion. Only model output is sent; no raw mic fallback, no local monitor output, no saved stream. Keep both apps foreground. Stop immediately if unwanted sound or excessive delay develops.
 
Without a compatible input accessory or app-specific integration, Android cannot route another ordinary app's received audio as the WhatsApp microphone; Connect does not circumvent system audio restrictions.
 
## Transport v1
 
TCP, port 8765; the Android receiver generates a fresh random 16-byte challenge per TCP connection. Sender returns a fresh random 16-byte salt. Session key = HMAC-SHA256(pairing secret bytes, challenge || sender salt). Before any audio, the receiver returns a 32-byte HMAC-SHA256 over UTF-8 literal `RoleAiConnect/receiver/v1` keyed with the derived key; the sender validates it and aborts on failure. Each packet is exactly 656 bytes (AES-256-GCM encrypted 640-byte PCM frame + 16-byte tag), 16,000 Hz, 16-bit signed little-endian mono, 320 samples/20 ms. Nonce = four zero bytes + big-endian UInt64 sequence starting at zero. No AAD. Independent key, challenge and sender salt on each connection; both random contributions are required. The pairing secret must not be shared publicly. The sender validates a private IPv4 address, requires Wi-Fi, caps backlog at four seconds, and sends at most one frame every 20 ms. The receiver authenticates each frame; protocol v1 does not return a playback acknowledgement. The stream uses app transport, not voice-call injection. No cloud relay or audio storage.
 
Portable checks: Scripts/test.sh. CryptoKit reference-vector checks on macOS: Scripts/test-connect.sh.
