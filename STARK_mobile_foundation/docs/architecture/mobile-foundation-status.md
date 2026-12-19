# STARK mobile foundation — implementation status

## Decisions
- iPadOS/iOS first; Android follows.
- Hybrid Brain: local host + remote host + future Auto selection.
- Preserve the existing Python Brain and desktop clients.
- Public release target: Apple App Store and Google Play.
- Mobile starts in dry-run and never executes desktop computer commands.

## Implemented in this foundation
- New isolated SwiftUI app source under `mobile/ios/`.
- v1 WebSocket envelope handling for session creation and text input.
- UI display for assistant speech, task updates, and errors.
- Explicit rejection of unsupported computer commands.
- Endpoint validation: plaintext WebSocket restricted to loopback.

## Not implemented yet
- Secure WSS gateway and device pairing.
- Brain owner-token HMAC proof for paired devices.
- LAN discovery and remote/local failover.
- iOS audio capture/playback.
- iOS screen capture.
- Android client.
- App Store / Play Store release assets and compliance review.

## Safety invariant
The mobile client advertises an empty capability list and rejects every `computer.commands` batch. Do not enable execution until a separately reviewed, OS-supported capability backend exists.
