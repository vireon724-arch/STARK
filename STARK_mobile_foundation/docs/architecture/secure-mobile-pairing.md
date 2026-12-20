# STARK secure mobile pairing — design gate

Status: design proposal only. No remote connection or credential provisioning is enabled by this document.

## Why a separate mobile role is required

The upstream Freefall Brain can be started in owner-only mode. Its owner token is a process-start secret: the token itself is not sent over WebSocket, and the Brain accepts only a client that proves possession with a fresh nonce and role-separated HMAC. A random remote client must not be allowed to become the owner.

STARK mobile therefore must not reuse or impersonate the desktop app's owner identity. A paired iPad needs a distinct, restricted device identity recognized by the Brain host.

## Proposed trust flow

1. The user explicitly opens Pair a device on the trusted Brain host.
2. The host creates a one-time pairing ticket with at least 256 bits of randomness, a short expiry (target: 60 seconds), and single-use server-side state.
3. The host displays a QR code containing only the gateway's HTTPS/WSS origin, a non-secret pairing identifier, and the one-time ticket. Do not put a long-lived Brain owner token in the QR code.
4. STARK scans the QR code and exchanges the ticket over HTTPS after validating the server's TLS certificate. The host shows the device name and asks the user to approve it.
5. After approval, the host issues a unique per-device credential. The credential is stored in iOS Keychain with device-only accessibility; it is never written to logs, URLs, analytics, or chat history.
6. On every WSS session, the device proves possession using a fresh server challenge and role-separated HMAC. Challenges are single-use and expire quickly. Replayed challenges, expired credentials, revoked devices, and invalid proofs are rejected.
7. The gateway authorizes the device as mobile_dry_run, not as the desktop owner. It may relay text-only dry-run sessions and may not change owner settings or access owner-only control channels.
8. The host can revoke a device. Revocation invalidates its credential and active sessions.

## Verified upstream Brain constraints

Reviewed upstream Freefall server source at pinned commit
`67d375713405aab12cea4bc5eadab121d822af71` (`src/freefall/server/__init__.py`
and `src/freefall/server/session.py`). The current server has these security
semantics:

- If `FREEFALL_OWNER_TOKEN` is configured, `Hub.owner_only` is true and
  unproven sessions are rejected before `Session.create`.
- A successful desktop owner proof sets `Session.owner = true` and returns a
  role-separated brain proof in `session.created`.
- Only `Session.owner` may turn confirmations off; Drive consent and custom
  Live-provider selection also have owner/config restrictions.
- The existing local control channel can address an active session and is not
  a mobile pairing interface.

### Required host integration shape

- Do not weaken or replace `Hub.owner_proof`, `owner_only`, or desktop owner
  semantics. Keep existing desktop owner proof vectors and owner-only tests.
- Add a separate mobile-device authentication verifier and explicit session
  role (for example, `mobile_device`). A valid mobile proof must never set
  `Session.owner` or populate `Session.owner_proof`.
- Authenticate the device before accepting its session payload. Server-side
  policy must force `mode=dry-run`, `modes=[dry-run]`, `confirmations=true`,
  no Drive consent, no target app, and an empty capability set; do not rely on
  client-supplied restrictions.
- Keep mobile sessions out of the owner-only local control channel. Mobile
  authorization must not grant access to desktop settings, owner-only APIs,
  MCP control, or other sessions.
- Prefer a separate authenticated gateway route/adapter for mobile WSS rather
  than exposing the existing raw Brain WebSocket. The gateway must bind the
  authenticated device identity to exactly one session and enforce revocation
  for active connections.
- If the host cannot enforce these restrictions end-to-end, reject mobile
  pairing rather than falling back to desktop owner authentication.

## Mandatory controls before enabling remote WSS

- TLS 1.2+ (prefer TLS 1.3), valid hostname and system trust evaluation; no user-facing certificate bypass.
- Per-device random credentials; never share the desktop owner token with the iPad.
- Short-lived, single-use pairing tickets and replay-resistant challenge/response.
- Server-side device registry, explicit host approval, revocation, and session authorization.
- Rate limits for pairing attempts and authentication failures.
- Strict origin/host allow-list, request size limits, connection limits, and idle/session timeouts.
- Redacted security logs; no tokens, proofs, pairing tickets, or private message contents in logs.
- The gateway must not expose the Brain's raw WebSocket port directly to the public internet.
- Default mobile session remains dry-run, capabilities: []; reject every computer.commands event.
- Audio, screen, accessibility, automation, and computer-input features remain out of scope until separately designed and reviewed.

## Required tests

- Valid pairing succeeds only after explicit host approval.
- Expired, reused, malformed, or guessed tickets fail closed.
- A device proof cannot be replayed for a different nonce, device, role, or session.
- A revoked device cannot reconnect; active sessions are closed.
- A mobile device cannot claim owner role, alter owner settings, or access owner-only control.
- TLS hostname/certificate failures stop the connection.
- Authentication failure rate limits and log redaction are verified.
- Mobile protocol fixtures continue to validate against the pinned Freefall v1 schema.

## Current implementation boundary

BrainOwnerProof.swift implements only the existing Freefall owner HMAC primitive and compatibility tests. BrainDeviceCredentialStore.swift now provides device-only iOS Keychain storage for a credential of at least 256 bits; it is a storage primitive, not a provisioning or pairing flow. No mobile credential is issued, no gateway is contacted, and remote WSS remains blocked. The next implementation must add the distinct mobile-device authorization path on the Brain host and a reviewed gateway; until then BrainConnection must continue rejecting remote WSS.
