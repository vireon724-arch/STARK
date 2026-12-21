# STARK mobile pairing — host integration and security contract

Status: implementation present and exact-head automated CI passed on source commit a04b990534654e0e015e1f4fa1702755ef31df4a (iOS, macOS host, and Windows host workflows). The explicit opt-in host wrapper and native iPad administration/enrollment UI are implemented. This document remains the security and deployment acceptance contract; CI success does not mean a user host is deployed or physical iPad acceptance is complete.

## Required actors

- **iPad client:** creates a random device identifier locally, scans or enters a short-lived pairing ticket, requests pairing with a user-visible device name, and stores only the issued 32-byte device credential in the iOS Keychain using device-only accessibility.
- **Host administrator:** authenticated local owner session that creates the ticket, reviews pending requests, and explicitly approves or rejects each request.
- **Pairing authority:** `PersistentMobilePairingAuthority`, backed by SQLite and an externally supplied production AEAD provider. The test cipher must never be used outside tests.

## Required state sequence

1. Host creates a one-time ticket with a short expiry. Only a hash of the ticket is persisted.
2. iPad submits the ticket, its locally generated device ID, and a bounded display name. The ticket transitions from `issued` to `pending` once and binds the request to that device ID.
3. Host administrator sees the pending device name and explicitly approves or rejects it. Approval creates a random 32-byte credential, encrypts it with reviewed AEAD, and binds the ciphertext to the device ID and schema version.
4. The iPad redeems the same ticket once over an authenticated, encrypted channel. The response contains the device ID and credential only after approval; the ticket transitions to `consumed`.
5. The iPad stores the credential in Keychain with `WhenUnlockedThisDeviceOnly`, non-synchronizable. It must never be written to preferences, logs, URLs, QR codes, or chat history.
6. On every reconnect, the host issues a fresh, short-lived challenge bound to device ID and session ID. The challenge is consumed once whether proof succeeds or fails.
7. Revocation marks the device inactive, invalidates outstanding challenges, and closes any active mobile session. Reconnect must fail closed.

## Security requirements before any HTTP/UI wiring

- Pairing-ticket creation, pending-request listing, approval, rejection, redemption, and revocation are **owner-only administrative operations**. A mobile device must not be able to approve itself or list other requests.
- Administrative routes must use the existing authenticated owner boundary, CSRF/origin protections appropriate to the host, strict request-size/rate limits, and audit records that never contain tickets, credentials, proofs, or ciphertext plaintext.
- Redemption must be protected against ticket guessing, replay, concurrent redemption, and cross-device credential delivery. Return generic failures that do not disclose whether a ticket or device exists.
- The host must inject a reviewed AEAD implementation with key versioning and a stable key held by an OS keychain/KMS/HSM. No file-based master key and no test cipher.
- The WebSocket route remains disabled by default. Before remote use, require WSS, certificate validation, explicit origin/host allowlists, rate limits, connection limits, and deployment-specific threat review.
- Mobile sessions remain non-owner, text-only, dry-run sessions. Never translate mobile proof into a desktop owner proof or expose computer, audio, screen, accessibility, or arbitrary tool execution.
- Credential rotation and backup/restore semantics must be defined before production. Database backups must not make revoked credentials usable again.

## Pinned Freefall owner-authentication compatibility

The pinned Freefall source at `67d375713405aab12cea4bc5eadab121d822af71` exposes an owner-token proof boundary in `freefall.server.Hub`:

- The raw owner token is read once from the host process environment and removed from the environment; it must never be sent over a socket or written to logs/files.
- The owner app proves possession with HMAC-SHA256 over a fresh nonce and the `freefall owner app\\n` role label. The brain's response uses a distinct `freefall owner brain\\n` label.
- Nonces are one-use. The Hub consumes an accepted nonce and removes owner proof fields from the session-create payload before session data is processed.
- A Hub started with an owner token rejects non-owner WebSocket clients before creating a session. A manually started Hub without an owner token has no owner at all.
- The existing owner-only local control channel is a separate IPC boundary; its POSIX socket directory is required to be private (0700), while Windows uses loopback plus a per-run token.

Any future pairing-admin transport must be integrated inside the same trusted host process and must use a fresh owner-role proof or an authenticated owner session derived from that boundary. It must not reuse a mobile-device HMAC proof, accept the raw owner token from a mobile device, or treat a mobile session as an owner. The existing `Hub.owner_proof` behavior is session-create oriented; do not call it from an unreviewed route without defining nonce storage, replay behavior, rate limits, and the response proof lifecycle for that route.

## Acceptance tests required

- Ticket expiry, one-time request, approval/rejection, one-time redemption, and concurrent redemption.
- Credential confidentiality at rest, wrong-AAD decryption failure, AEAD key rotation, and database permission checks.
- Owner-only authorization for every administrative operation.
- Device credential storage and deletion on iPad; no credential in logs or persisted chat.
- Fresh challenge, replay denial, session binding, revocation during an active session, and reconnect denial.
- Negative tests proving the public listener remains unavailable when the authority or production AEAD provider is missing.

## Current implementation and acceptance boundary

The SQLite authority, owner-authenticated admin API, native iPad pairing UI, production AES-256-GCM provider with macOS Keychain/Windows Credential Manager adapters, ticket-bound enrollment/redemption transport, mobile-session Gateway, revocation, and host composition wrapper are implemented. Exact-head automated iOS/macOS/Windows CI passed. The wrapper is opt-in and defaults to loopback; remote binding requires explicit opt-in, TLS, and an exact Origin allowlist. The host wrapper has not yet been accepted in the user's actual installation, and the target iPad has not yet completed physical pairing, offline inference, reconnect, memory, thermal, or battery acceptance. Do not enable a public Gateway listener or claim production deployment until those remaining gates pass.


## Exact-head CI update — 21 Dec 2026

The latest source commit `99b551b90b1624063b26453687f4756087ebfe5e` passed PR iOS workflow #50774173435, including the iOS device Debug and Release builds, iPadOS Keychain simulator tests, pairing/client regression tests, and unsigned artifact upload. The macOS host Keychain job passed in the same workflow, and Windows host workflow #50774173224 passed. The separate push-triggered run #50774166227 was intentionally cancelled by the workflow's stale-run guard while the same branch's PR run was active; the PR run completed green. This does not validate a real host deployment or physical iPad behavior. Remote Gateway remains loopback-only by default and is not approved for remote deployment pending certificate/hostname, firewall, and deployment-specific security review.


## Latest exact-head CI update — 21 Dec 2026 (commit bb41934df3bcac621bd97bbf7f44727d6fdb1514)

- iOS workflow #50777263413 passed on the exact commit: pairing/admin/enrollment and transport/lifecycle tests, local storage/permission tests, iPadOS Keychain simulator tests, iOS device Debug/Release builds, and unsigned artifact upload. The macOS host job also passed its isolated login-Keychain acceptance test.
- Windows host workflow #50777263520 passed on the same commit, including Credential Manager acceptance and the full Python host/pairing suite.
- The artifact `stark-unsigned-ios-builds` is unsigned and cannot be treated as an installable IPA.
- Actual host deployment/configuration and state-file permissions remain to be checked on the intended host. In particular, the current Windows CI pass does not certify deployed DACLs for the state directory, SQLite database, lock, audit log, or TLS private key.
- Physical iPad A16 pairing, redemption, revocation, offline inference, reconnect, memory/thermal/battery acceptance, signing, and distribution remain open. Remote Gateway remains loopback-only by default and is not approved for remote deployment.

PR #2 remains open and unmerged; `main` remains untouched.


## Exact-head host and iPad CI checkpoint — 21 Dec 2026 (commit ea784999b0e7901f1089d01a96e9b5948e3f2f43)

- iOS workflow #50782596641 passed on this exact source head: pairing/admin/enrollment clients, transport/lifecycle, local storage/permission tests, iPadOS Keychain simulator tests, unsigned iOS device Debug/Release builds, and artifact upload.
- Windows host workflow #50782596714 passed on the same source head, including the full host/pairing suite and Windows Credential Manager acceptance.
- The macOS host job passed POSIX private-path permission tests and isolated login-Keychain acceptance.
- Host filesystem protections are implemented for POSIX permissions and Windows protected DACLs, including state directory, database/WAL/SHM, lock, audit log/backups, and TLS private-key paths.
- CI does not validate the user's actual host installation or physical iPad. Pairing, credential redemption/revocation, offline inference, reconnect, memory, thermal, battery, host deployment, remote TLS/firewall review, signing, and distribution remain acceptance gates.

Keep the host loopback-only by default. Do not enable remote WSS or claim production deployment until the actual host and deployment are reviewed. PR #2 remains open/unmerged; `main` is untouched.