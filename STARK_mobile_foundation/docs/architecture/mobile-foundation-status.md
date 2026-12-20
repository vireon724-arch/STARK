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
- iOS `BrainConnection` challenge-response sequence (`auth.start` → `auth.challenge` → `auth.proof` → `session.create`) using only the per-device Keychain credential; unpaired devices fail closed.
- Host pairing authority operations to list pending requests without exposing ticket/credential values, explicitly approve or reject by opaque request ID, and issue a one-time retrievable 256-bit device credential.
- Server-side mobile session policy helper that forces dry-run, no Drive consent, confirmations on, no target app/screen capture, empty capabilities, and app notes off.
- Unit tests for proof role separation, device/nonce/session binding, malformed inputs, policy override, privilege-escalation attempts, revocation, ticket expiry/single-use, and challenge expiry/replay.
- CI compatibility vectors for app and Brain proof roles, Keychain tests, transport integration, lifecycle, WebSocket smoke, and iOS Simulator build.
- Pinned Freefall v1 `SessionCreate` contract fixture (upstream commit `67d375713405aab12cea4bc5eadab121d822af71`) plus a standard-library contract test that checks the server-owned mobile payload against its allowed fields and safe values.

## Verification snapshot
- GitHub Actions runs #52, #53, and #54 completed successfully on 2026-12-20. Run #54 included the new pinned Freefall v1 contract test and passed the Python suite, endpoint validation, owner-proof compatibility, Keychain, transport integration, lifecycle, localhost WebSocket smoke test, and iOS Simulator build.
- Follow-up schema-reference checks were committed in `a92350f2f1a2fec537006b63fa738df36e8a1559`. GitHub Actions run #56 completed successfully on 2026-12-20. The subsequent authorization hardening tests were committed in `15832bac5c8737e57b3bd312b7caad6c5a84ef54`; run #57 also completed successfully on 2026-12-20. Its full Python test suite (including privilege-escalation and revoked-device checks), Swift endpoint/owner-proof/Keychain/transport/lifecycle tests, localhost WebSocket smoke test, and iOS Simulator build all passed. [Run #57](https://github.com/vireon724-arch/STARK/actions/runs/50631827457).

## Not implemented yet
- End-to-end pairing flow: network pairing request endpoint, host operator approval UI, secure one-time credential transfer/provisioning, and credential rotation.
- Persistent encrypted device registry and production revocation/audit operations.
- Wiring the mobile gateway route into a deployed Freefall host process with TLS/WSS, host/origin allow-list, rate limits, and connection limits.
- LAN discovery and remote/local failover.
- iOS audio capture/playback.
- iOS screen capture.
- Android client.
- App Store / Play Store release assets and compliance review.

## Verified upstream integration constraint
The pinned upstream Freefall server was inspected at commit `67d375713405aab12cea4bc5eadab121d822af71`. When `FREEFALL_OWNER_TOKEN` is configured, `Hub.owner_only` rejects any first `session.create` message that does not prove the desktop owner token, before `Session.create` runs. A mobile proof cannot simply be passed to the existing Hub, and must never be translated into an owner proof. The next host-side milestone is therefore a separate authenticated mobile gateway/adapter that creates a non-owner, mobile-restricted session while leaving the desktop Hub and local owner control channel unchanged. If this cannot be enforced end-to-end, mobile pairing must fail closed. The upstream `Session.create` accepts the pinned safe payload shape; `capture=app` without `target_app` captures nothing.

## Security boundary
The owner proof primitive is not a mobile pairing credential. The mobile HMAC and client challenge-response are now wired into the iOS connection path; the host gateway consumes the proof using the prototype in-memory pairing authority. Host pending-request review/approval/rejection methods exist, but there is no network pairing endpoint, operator UI, secure credential transfer, or persistent device registry. Challenge expiry, single-use proof checks, and revocation are covered in the in-memory prototype; production persistence and audit controls remain outstanding. STARK does not store or transmit a desktop owner token, and remote WSS remains blocked. Do not expose the existing Brain WebSocket directly to the public internet. See docs/architecture/secure-mobile-pairing.md for the proposed trust flow and mandatory controls.

## Safety invariant
The mobile client advertises an empty capability list and rejects every computer.commands batch. Do not enable execution until a separately reviewed, OS-supported capability backend exists.


## Mobile gateway integration investigation (2026-12-20)

The pinned upstream handler and runtime contract were inspected directly. A mobile-authenticated reverse proxy cannot forward into the existing owner-only `/v1/session` route: the Hub checks the desktop owner proof before it calls `Session.create()`. A mobile proof must not be translated into that proof.

The reviewed integration seam is a distinct host-side mobile route/handler. It must create a normal Freefall `Session` with `owner=False` and `owner_proof=None`, use only the server-generated restricted payload, and track mobile sessions in a separate `hub.mobile_sessions` collection. This separation is required because the existing `Hub.control()` selects from `hub.sessions`; mobile sessions must never appear in desktop owner-local control or MCP selection.

Implementation is intentionally not wired yet: this repository has a `freefall-main.zip` archive, but no extracted/importable pinned Freefall package in the CI runtime. The next code step is to vendor/package upstream commit `67d375713405aab12cea4bc5eadab121d822af71` reproducibly, then implement the handler against the real `Hub` and `Session` classes with end-to-end tests. A placeholder adapter without those real runtime tests would falsely imply integration.

Detailed seam, lifecycle requirements, and test gates: [mobile-gateway-integration.md](mobile-gateway-integration.md). Remote WSS/LAN remains disabled. No physical iPad test is needed for this host-side design milestone.


## Mobile gateway adapter implementation (2026-12-20)

- Pinned the exact upstream Freefall commit `67d375713405aab12cea4bc5eadab121d822af71` as `vendor/freefall` Git submodule; CI checks out and verifies it.
- Added `brain/mobile_gateway.py`: separate `/v1/mobile-session` authentication handler and route dispatcher preserving the desktop `/v1/session` handler. The mobile route fails closed when no gateway is configured.
- The handler authenticates a paired device before creating a real upstream `Session`, forces non-owner state (`owner=False`, `owner_proof=None`), applies the server-owned dry-run policy, tracks sessions outside `Hub.sessions`, accepts only bounded text input, rejects binary/screen/audio/arbitrary/computer-command events, and supports active-session closure on device revocation.
- Added tests for gateway authorization, non-owner role, session separation, text-only event allowlist, revocation, desktop route preservation, and pinned upstream source assumptions.
- GitHub Actions run #70 completed successfully on commit `e690598ba75c66efdc3fdcc152131ea377959847`. The pinned submodule verification, full Python suite (including gateway tests), endpoint validation, owner-proof compatibility, Keychain, transport integration, lifecycle, localhost WebSocket smoke test, and iOS Simulator build all passed. [Run #70](https://github.com/vireon724-arch/STARK/actions/runs/50632783485).

### Remaining production gates

The adapter is not a live deployed service. The in-memory pairing authority is prototype-only; there is no persistent transactional device registry, pairing/provisioning UI, mobile iOS auth-handshake implementation, credential rotation, rate limiting, TLS/WSS deployment, strict host/origin allow-list, or production audit-log pipeline. The route dispatcher has not been wired into a deployed Freefall host process. Keep remote WSS/LAN and computer control disabled. Physical iPad testing is not needed until the client handshake and host route are integrated end-to-end.

## Latest continuation checkpoint — 2026-12-20

- Host-side `MobileGateway` adapter and its test suite are present under `STARK_mobile_foundation/brain/`; the pinned Freefall source is a submodule at `vendor/freefall`. CI run #70 passed on the gateway implementation commit.
- Added iOS `BrainMobileAuth.swift` using the exact Python mobile role prefix and binding device ID, session ID, and nonce. Added a fixed Python/Swift HMAC-SHA256 interoperability vector and negative validation checks.
- GitHub Actions runs #71 and #72 both completed successfully. Run #72 includes the Swift/Python cross-language mobile proof vector and passed the full Python security suite, Swift endpoint/owner-proof/Keychain/transport/lifecycle tests, localhost WebSocket smoke test, and iOS Simulator build. [Run #71](https://github.com/vireon724-arch/STARK/actions/runs/50633169693) · [Run #72](https://github.com/vireon724-arch/STARK/actions/runs/50633174274).
- Remaining blockers are still production-grade: the iOS WebSocket auth handshake is not wired into `BrainConnection`; there is no host pairing/provisioning UI or persistent transactional device registry; the gateway router is not installed into a deployed host process; WSS/TLS termination, origin/host allow-list, rate limiting, connection limits, credential rotation, redacted audit logs, and end-to-end deployment tests remain unimplemented. Keep remote WSS/LAN disabled.
- The iPad physical test remains deferred until a real host pairing flow and iOS client handshake exist. Desktop owner authentication and owner-local control must remain unchanged.

## iPad authentication handshake + host pairing checkpoint (2026-12-20)

- Added `BrainMobileAuth.swift` with a cross-language HMAC-SHA256 vector matching the Python verifier.
- Wired `BrainConnection` to the separate `/v1/mobile-session` route and the three-message authentication exchange. The app reads only its mobile-device Keychain item; it never reads or sends the desktop owner token. A missing credential prevents proof and session creation.
- Updated the iPad connection screen to use the mobile route. The device ID is a non-secret local identifier; the credential remains device-only and non-synchronizable in Keychain.
- Added host-side pending request listing, explicit approval/rejection, and tests. The request list exposes only an opaque request ID and device display name.
- GitHub Actions run #86 completed successfully on commit `9e7b8272b7a27e18880b94f8c0233190dd6ebb2c`. It passed the full Python security/pairing/gateway suite, Swift endpoint validation, cross-language HMAC vector, owner-proof and Keychain tests, complete iOS mobile auth handshake integration (including unpaired-device fail-closed behavior), lifecycle tests, localhost WebSocket smoke test, and iOS Simulator build. [Run #86](https://github.com/vireon724-arch/STARK/actions/runs/50633647184).

### Still blocked / not production-ready

- Pairing authority is in-memory only; no persistent encrypted registry, pairing request network route, operator approval UI, credential provisioning/rotation, or secure one-time credential transfer to iPad.
- The mobile gateway route dispatcher is not installed into a deployed host process. There is no TLS/WSS deployment, host/origin allow-list, rate limiting, connection limits, or redacted audit-log pipeline.
- Remote WSS/LAN and all computer-control capabilities remain disabled. Physical iPad testing is deferred until the host route and approved credential provisioning are integrated end-to-end.


## Persistent host pairing registry checkpoint (2026-12-20)

- Added `PersistentMobilePairingAuthority` backed by SQLite. Tickets are stored as hashes; device credentials are stored only as ciphertext through injected AEAD callbacks; challenges are stored as hashes and consumed once; approval, retrieval, challenge consumption, and revocation use explicit transactions.
- The registry survives process restart and revocation survives restart. `MobileSessionAuthorizer` now accepts the persistent authority through the same interface as the in-memory test authority.
- The first CI run #88 exposed an SQLite transaction-mode bug (`cannot start a transaction within a transaction`). The connection was corrected to explicit autocommit mode with explicit `BEGIN IMMEDIATE` transitions. A test that inspected the main database file directly was also corrected to inspect the credential ciphertext column, because WAL data may reside in the WAL file before checkpoint.
- **Verification is pending:** the first run #88 failed, and the subsequent fixes have not yet been validated by a new GitHub Actions run. Do not mark this milestone CI-passed.
- Production key management is still not supplied: the host must inject a reviewed AEAD implementation backed by an OS keychain/KMS/HSM. The test cipher is test-only. Host approval UI/API, secure one-time iPad provisioning, TLS/WSS deployment, and actual host integration remain outstanding.
