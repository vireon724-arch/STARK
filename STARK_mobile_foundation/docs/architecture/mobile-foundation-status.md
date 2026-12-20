# STARK mobile foundation — implementation status

## Decisions
- iPadOS/iOS first; Android follows.
- Hybrid Brain: local host + remote host + future Auto selection.
- Preserve the existing Python Brain and desktop clients.
- Public release target: Apple App Store and Google Play.
- Mobile starts in dry-run and never executes desktop computer commands.

## Implemented in this foundation
- New isolated SwiftUI app source under mobile/ios/.
- v1 WebSocket envelope handling for session creation and text input.
- UI display for assistant speech, task updates, and errors.
- Explicit rejection of unsupported computer commands.
- Endpoint validation: plaintext WebSocket restricted to loopback.
- Freefall-compatible owner HMAC proof primitive using CryptoKit.
- Secure random nonce generation and role-separated proof verification.
- CI compatibility vectors for app and Brain proof roles.

## Not implemented yet
- Per-device mobile identity and host-approved pairing.
- Secure WSS gateway and device credential provisioning/revocation.
- Brain-side authorization for a restricted mobile-device role.
- iOS Keychain credential storage primitive (save/load/delete; device-only accessibility; minimum 256-bit credential) with CI tests.
- LAN discovery and remote/local failover.
- iOS audio capture/playback.
- iOS screen capture.
- Android client.
- App Store / Play Store release assets and compliance review.

## Security boundary
The owner proof primitive is not a complete pairing system. STARK does not store or transmit an owner token, and remote WSS remains blocked. Do not expose the existing Brain WebSocket directly to the public internet. See docs/architecture/secure-mobile-pairing.md for the proposed trust flow and mandatory controls.

## Safety invariant
The mobile client advertises an empty capability list and rejects every computer.commands batch. Do not enable execution until a separately reviewed, OS-supported capability backend exists.
