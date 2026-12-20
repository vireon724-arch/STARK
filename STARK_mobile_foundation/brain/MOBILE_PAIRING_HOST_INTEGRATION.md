# STARK mobile pairing — host integration contract

Status: design contract only. This document does not expose a listener or claim that pairing is deployable.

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

## Acceptance tests required

- Ticket expiry, one-time request, approval/rejection, one-time redemption, and concurrent redemption.
- Credential confidentiality at rest, wrong-AAD decryption failure, AEAD key rotation, and database permission checks.
- Owner-only authorization for every administrative operation.
- Device credential storage and deletion on iPad; no credential in logs or persisted chat.
- Fresh challenge, replay denial, session binding, revocation during an active session, and reconnect denial.
- Negative tests proving the public listener remains unavailable when the authority or production AEAD provider is missing.

## Current boundary

The SQLite authority and HMAC session-authentication building blocks exist. The owner-authenticated host admin API, native iPad pairing UI, production AEAD/key-management provider, credential redemption transport, and end-to-end deployment are not yet integrated. Do not enable a public Gateway listener until those gates pass.
