# STARK mobile gateway integration — implementation plan

Status: source-level integration design; no gateway route or remote listener is enabled.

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

## Why integration is not being wired into the current app yet

The STARK repository currently contains the mobile auth/pairing prototypes and a `freefall-main.zip` archive, but not an extracted, importable, pinned Freefall Python package with a verified build/install path. The current CI tests the prototypes and iOS foundation; it does not import the actual upstream `Hub` or `Session`.

Do not create a fake adapter that claims to be integrated while it cannot run against the real pinned Freefall classes. First vendor or package the exact upstream revision reproducibly, document its license and update procedure, and add it to the Python CI environment. Then implement and test the handler against those real classes.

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
