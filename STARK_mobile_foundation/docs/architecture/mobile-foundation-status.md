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
- Device-only iOS Keychain credential storage primitive (save/load/delete; minimum 256-bit credential).
- Separate mobile-role HMAC proof primitive bound to device ID, fresh challenge nonce, and session ID.
- Server-side mobile session policy helper that forces dry-run, no Drive consent, confirmations on, no target app/screen capture, empty capabilities, and app notes off.
- Unit tests for proof role separation, device/nonce/session binding, malformed inputs, policy override, privilege-escalation attempts, revocation, ticket expiry/single-use, and challenge expiry/replay.
- CI compatibility vectors for app and Brain proof roles, Keychain tests, transport integration, lifecycle, WebSocket smoke, and iOS Simulator build.
- Pinned Freefall v1 `SessionCreate` contract fixture (upstream commit `67d375713405aab12cea4bc5eadab121d822af71`) plus a standard-library contract test that checks the server-owned mobile payload against its allowed fields and safe values.

## Verification snapshot
- GitHub Actions runs #52, #53, and #54 completed successfully on 2026-12-20. Run #54 included the new pinned Freefall v1 contract test and passed the Python suite, endpoint validation, owner-proof compatibility, Keychain, transport integration, lifecycle, localhost WebSocket smoke test, and iOS Simulator build.
- Follow-up schema-reference checks were committed in `a92350f2f1a2fec537006b63fa738df36e8a1559`. GitHub Actions run #56 completed successfully on 2026-12-20. The subsequent authorization hardening tests were committed in `15832bac5c8737e57b3bd312b7caad6c5a84ef54`; run #57 also completed successfully on 2026-12-20. Its full Python test suite (including privilege-escalation and revoked-device checks), Swift endpoint/owner-proof/Keychain/transport/lifecycle tests, localhost WebSocket smoke test, and iOS Simulator build all passed. [Run #57](https://github.com/vireon724-arch/STARK/actions/runs/50631827457).

## Not implemented yet
- Per-device mobile identity and host-approved pairing.
- Secure WSS gateway and device credential issuance/provisioning/rotation/revocation.
- Wiring the mobile proof and policy helpers into a separate authenticated Brain gateway/session adapter (not yet integrated; desktop owner-only behavior must remain unchanged).
- LAN discovery and remote/local failover.
- iOS audio capture/playback.
- iOS screen capture.
- Android client.
- App Store / Play Store release assets and compliance review.

## Verified upstream integration constraint
The pinned upstream Freefall server was inspected at commit `67d375713405aab12cea4bc5eadab121d822af71`. When `FREEFALL_OWNER_TOKEN` is configured, `Hub.owner_only` rejects any first `session.create` message that does not prove the desktop owner token, before `Session.create` runs. A mobile proof cannot simply be passed to the existing Hub, and must never be translated into an owner proof. The next host-side milestone is therefore a separate authenticated mobile gateway/adapter that creates a non-owner, mobile-restricted session while leaving the desktop Hub and local owner control channel unchanged. If this cannot be enforced end-to-end, mobile pairing must fail closed. The upstream `Session.create` accepts the pinned safe payload shape; `capture=app` without `target_app` captures nothing.

## Security boundary
The owner proof primitive is not a complete pairing system. The new mobile HMAC/policy helpers are standalone and are not yet called by the Brain server. They do not implement pairing tickets, host approval, persistent device registry, challenge expiry/replay storage, revocation, or active-session teardown. STARK does not store or transmit an owner token, and remote WSS remains blocked. Do not expose the existing Brain WebSocket directly to the public internet. See docs/architecture/secure-mobile-pairing.md for the proposed trust flow and mandatory controls.

## Safety invariant
The mobile client advertises an empty capability list and rejects every computer.commands batch. Do not enable execution until a separately reviewed, OS-supported capability backend exists.
