# STARK mobile gateway integration — implementation plan

Status: host-side gateway handler and route dispatcher implemented on the pinned source seam. A SQLite persistence core now exists, but its production AEAD/key provider, pairing API/UI, credential delivery, deployed host wiring, and remote WSS are not enabled.

## Pinned upstream and verified seam

- Upstream: `walidboulanouar/freefall`
- Pinned commit: `67d375713405aab12cea4bc5eadab121d822af71`
- Runtime: Python 3.11+, `websockets==15.0.1`; upstream package is `freefall` 0.3.0.
- Relevant files: `src/freefall/server/__init__.py` and `src/freefall/server/session.py`.

The existing `Hub.websocket(ws)` performs this order:

1. Require path `/v1/session`.
2. Receive the first JSON envelope and require `session.create`.
3. Consume desktop owner fields through `Hub.owner_proof()`.
4. If the Hub has `FREEFALL_OWNER_TOKEN`, reject every client that did not prove that desktop owner token.
5. Set `Session.owner` / `Session.owner_proof`, call `Session.create()`, add the session to `Hub.sessions`, and process events until disconnect.

A mobile HMAC is not a desktop owner proof. A reverse proxy that merely forwards a mobile-authenticated socket to the existing owner-only route will still be rejected; converting the mobile proof into a desktop owner proof is prohibited.

## Recommended integration seam

Implement a distinct mobile WebSocket handler on the pinned host-side Freefall fork (or a small maintained patch against that exact upstream revision). Keep the existing desktop `Hub.websocket`, `Hub.owner_proof`, and `Hub.owner_only` path unchanged.

The mobile handler must:

1. Be mounted on a separate route, e.g. `/v1/mobile-session`; never make the raw Brain listener public.
2. Complete TLS, host/origin allow-list, request-size and connection-limit checks before authentication.
3. Receive only a bounded authentication prelude; validate the device ID, session ID, fresh nonce, and proof using the mobile-device registry/authorizer.
4. Consume the challenge exactly once. Check expiry and revocation before any session is created.
5. Ignore the client-supplied session payload. Construct the server-owned allowlisted payload with `mobile_session_payload()`.
6. Construct a normal Freefall `Session(cfg, ws, task_ids=hub.task_ids)`, explicitly set `owner = False` and `owner_proof = None`, then call `await session.create(server_payload)`.
7. Track it in a dedicated `hub.mobile_sessions` collection, not `hub.sessions`. The latter is used by the desktop local control channel; mixing the collections could let mobile sessions appear in owner-local control selection.
8. Reuse a single shared, reviewed session event-loop/cleanup helper with the desktop handler. Do not fork subtly different exception handling or disconnect cleanup.
9. On disconnect, remove the session from `mobile_sessions`, close it, and release its device/session binding. On device revocation, close every active session bound to that device.
10. Never expose mobile sessions through the desktop owner control channel, MCP control, owner settings, or desktop owner proof response.

The separate collection is a security boundary, not merely bookkeeping. Tests must prove a mobile session is invisible to the existing `Hub.control()` selection logic even when a desktop session is also active.

## Implemented host-side adapter

- The exact upstream Freefall commit is pinned as the `vendor/freefall` Git submodule; CI checks out and verifies that exact commit.
- `brain/mobile_gateway.py` implements a separate `/v1/mobile-session` handler. It creates a real upstream `Session` only after mobile proof verification, then explicitly sets `owner=False` and `owner_proof=None` before calling `Session.create()` with the server-generated restricted payload.
- Mobile sessions are tracked in `MobileGateway.mobile_sessions`, never inserted into `Hub.sessions`; the desktop `Hub.control()` selection set therefore remains separate.
- The handler uses a three-step auth exchange (start, challenge/proof, session.create), 10-second handshake timeout, 300-second idle timeout, bounded messages, and a text-only post-auth event allowlist. Binary media, screen/audio, client state, arbitrary event types, and computer-command events are rejected.
- Device revocation invalidates future challenges and closes the active mobile socket. A route dispatcher preserves the upstream `/v1/session` desktop handler and denies the mobile route when no gateway is explicitly supplied.
- CI verifies the pinned upstream source contract and tests non-owner enforcement, restricted payload, route separation, forbidden event rejection, and active-session revocation.

This is a host-side adapter and persistence foundation, not a production deployment. The in-memory pairing authority remains test/prototype-only; a separate SQLite-backed persistence core has since been added, but it is not yet a production-ready encrypted registry. The iOS client handshake and host approval/rejection primitives have since been implemented, but the route dispatcher is not wired into a deployed Freefall host process and there is no network pairing request endpoint, operator UI, or secure credential transfer. Do not expose this handler publicly until a persistent transactional device registry, explicit host approval/provisioning UI, credential rotation, rate limiting, TLS/WSS termination, strict host/origin allow-list, connection limits, redacted audit logs, and end-to-end host tests are complete.

## Required tests before enabling the route

- Existing desktop owner proof and owner-only tests remain unchanged and pass.
- A desktop owner session remains owner; a mobile session is always non-owner with no owner proof.
- A mobile proof cannot satisfy the desktop owner challenge and vice versa.
- Invalid, expired, replayed, unapproved, or revoked devices fail before `Session.create()`.
- Every mobile payload is server-generated: dry-run only, confirmations on, no Drive consent, no target app, no displays, empty capabilities, app notes off.
- Client attempts to inject owner fields, drive/background modes, capture, displays, capabilities, platform, or target app have no effect.
- Mobile sessions are absent from `hub.sessions` and invisible to `Hub.control()` / MCP control.
- Device revocation closes already-active sessions, not only future reconnects.
- Disconnect and shutdown remove and close sessions without leaking tasks.
- Pairing/auth rate limits, TLS hostname validation, origin allow-list, bounded messages, connection limits, idle timeouts, and redacted logs are tested.
- Remote WSS remains disabled until all of the above pass in CI and the host deployment is reviewed.

## Current safe behavior

The iOS app remains dry-run-only. Remote WSS/LAN connection, pairing UI, credential issuance, audio, screen capture, accessibility, automation, and computer input remain disabled. Physical iPad testing is not required for this host-side design milestone.

## iOS proof interoperability checkpoint (2026-12-20)

- Added `BrainMobileAuth.swift` to the iOS app target. It implements the exact mobile role prefix and message binding used by the Python verifier: role, device ID, session ID, and fresh nonce.
- Added a fixed cross-language HMAC-SHA256 test vector shared with the Python implementation, plus negative checks for short credentials, invalid nonce, and session-ID substitution.
- This is only the cryptographic proof primitive. It does not yet implement the iOS three-message WebSocket handshake, secure credential provisioning, pairing UI, or production host integration. At that earlier checkpoint the iOS client handshake had not yet been wired; the later iOS mobile-handshake checkpoint below supersedes that historical note. Remote WSS remains blocked.
- GitHub Actions runs #71 and #72 both completed successfully on 2026-12-20. Run #72 includes the cross-language mobile proof vector and passed all Python security tests, Swift endpoint/owner-proof/Keychain/transport/lifecycle tests, localhost WebSocket smoke test, and iOS Simulator build. [Run #71](https://github.com/vireon724-arch/STARK/actions/runs/50633169693) · [Run #72](https://github.com/vireon724-arch/STARK/actions/runs/50633174274).

## iOS mobile handshake and host approval primitives (2026-12-20)

- `BrainMobileAuth.swift` now computes the same HMAC-SHA256 mobile-role proof as `mobile_device_auth.py`: prefix `stark mobile device\\n`, then device ID, session ID, and nonce separated by newlines. A fixed cross-language test vector is included in CI.
- `BrainConnection` now starts with `auth.start`, validates the host's `auth.challenge` against its pending session, loads only the per-device iOS Keychain credential, sends `auth.proof`, and only then sends `session.create`. It connects only to loopback `ws://…/v1/mobile-session`; remote WSS/LAN remains blocked.
- A stable non-secret device identifier is generated locally and stored in `UserDefaults`. The HMAC credential remains in the device-only, non-synchronizable Keychain. Missing credentials fail closed before proof or session creation.
- The host pairing authority now exposes lock-protected pending-request summaries plus explicit approve/reject operations by opaque request ID. Host summaries do not reveal pairing tickets or credentials; approval generates a 256-bit credential, and the existing approved-credential retrieval remains single-use.
- CI coverage now includes Swift/Python proof interoperability, full client challenge-response sequencing, unpaired-device rejection, and host approval/rejection tests.

**Important limitation:** the host authority is still in-memory and has no network pairing-request endpoint, operator UI, persistent encrypted device registry, or secure one-time credential transfer to the iPad. The iOS app cannot self-pair yet; a credential must already be provisioned into its Keychain by a future reviewed pairing flow. The route dispatcher is still not installed into a deployed host process. Therefore this milestone implements the client authentication handshake and host approval primitives, not an end-to-end deployable pairing product. Keep public WSS/LAN disabled.


## Persistent host registry foundation (2026-12-20)

- Added `brain/persistent_mobile_pairing.py`, a SQLite-backed implementation of the pairing-authority contract. Pairing tickets are stored only as SHA-256 digests; approval/rejection and one-time credential retrieval use transactional updates; challenges are stored as nonce hashes and consumed exactly once; revocation and pending requests survive process restart.
- Device credentials are encrypted before entering SQLite. The class requires caller-supplied `encrypt(plaintext, associated_data)` and `decrypt(ciphertext, associated_data)` callbacks; associated data binds ciphertext to the device ID and schema version. It deliberately refuses to invent or persist a master key.
- **Security gate:** this is a persistence core, not yet a deployable encrypted registry. The host must provide a reviewed AEAD implementation backed by an OS keychain/KMS/HSM, including key creation, access control, rotation, backup/recovery, and migration. The tests use a clearly marked test-only authenticated envelope and do not establish production cryptographic suitability.
- SQLite is configured with foreign keys, WAL, full synchronous commits, busy timeout, owner-only database-file permissions on POSIX, and `BEGIN IMMEDIATE` around state transitions. Tests cover restart persistence, single-use credential retrieval, expiry, rejection, revocation, and fail-closed decryption; a fresh CI run after the transaction-mode fix is still pending.
- The authorizer now accepts either the in-memory test authority or the persistent implementation through the same interface. The gateway still requires an explicitly constructed authority and is not automatically deployed.

**Not yet implemented:** host operator UI/API, device pairing request transport, secure one-time credential delivery to iPad, platform-backed AEAD/key management, TLS/WSS deployment, rate limits, and end-to-end provisioning. Do not enable remote WSS or copy credentials manually into logs, chat, URLs, or source control.
