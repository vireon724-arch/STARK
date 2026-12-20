# STARK finalization work plan

This document is the acceptance ledger for the agreed iPad-first final development scope. It does not mark a feature complete merely because source code exists; each item must have implementation evidence and a defined verification gate.

## 1. On-device Local AI Brain

- [x] Explicit model download and installation with SHA-256 integrity verification and low-storage protection are implemented. Downloads now stream to a protected partial file, resume with HTTP Range plus a matching ETag validator, expose accessible progress, and verify the complete SHA-256 before installation. The latest iOS CI workflow passed on source commit `22c04d40bd2fa8e0bd2e71a19c63006d1c3cb958` (run #234), including local chat retry/recovery tests and unsigned iOS Debug/Release builds; physical download/recovery behavior still requires iPad verification.
- [x] Model lifecycle controls: load, manual unload, reload without another download, unload on app background, and memory-pressure handling during preparation/generation are implemented with deferred safe unload. Failed llama.cpp initialization now releases the backend so retry does not double-initialize it. A restart now detects a trailing user message without an assistant reply and offers a manual “Retry last message” action. Recovery selection is extracted into a deterministic helper with tests for empty, unanswered, completed, and multiple-turn histories; recovery boundary tests also cover whitespace-only, oversized, and padded turns. The current PR-head workflows #50650538090 (push) and #50650544355 (PR) passed all Python/Swift checks, package resolution, unsigned iOS Debug/Release builds, and artifact upload on `7f9dcf547d22f8f914e516f169a7dad3b08f67a2`; physical device verification remains open.
- [x] Offline inference path is implemented in the in-process llama.cpp engine; network access is used only by the explicit first-time model download. No cloud fallback is present.
- [x] Conversation history is bounded and actual token count is checked against the model context window before inference.
- [ ] Device-only verification on the target iPad: first download, airplane-mode response, response latency, peak memory, thermal behavior, battery impact, and repeated load/unload.

## 2. Native Brain / Gateway

- [ ] Native pairing request and explicit approval/rejection UI.
- [ ] Pairing authority integrated with the host deployment; no public listener until owner authorization, TLS, origin, rate-limit, and deployment review requirements are met.
- [x] Per-device credentials stored in iPad Keychain with device-only accessibility; both iOS Keychain and host HMAC proof validation now enforce exactly 32 bytes (256 bits), non-synchronizable, device-only storage. Pairing transport and redemption remain open.
- [ ] Persistent credential issuance, redemption, revocation, and reconnect behavior. The SQLite authority, one-time redemption, device-bound challenges, and serialized proof/revocation transaction exist; the production AES-GCM/OS-keystore factory is now implemented. Owner-authenticated host transport and the full iPad-to-host redemption/revocation lifecycle are not integrated.
- [ ] End-to-end authentication, replay prevention, session creation/closure, and revoked-device denial.

## 3. Complete STARK Assistant

- [x] Durable, local-first chat history with bounded storage, device-only Application Support storage with complete file protection while the iPad is locked, backup exclusion, and clear/delete control is implemented. File-protection and backup-exclusion setup now fails closed instead of silently ignoring errors; save/clear failures are surfaced in the UI. Context-window budgeting is implemented with an 8-message recent-history cap, a 4 KiB history budget, and an actual model-token limit. Storage, recovery, and default-deny permission tests passed in current PR-head workflow #250.
- [ ] Explicit local-versus-remote provider selection; remote use must be opt-in and disclose when data leaves the iPad.
- [x] Default-deny tool permission broker, one-time single-use approval tokens, and a permissions overview screen are implemented. All tool capabilities remain disabled until reviewed executors are added; action audit history remains open.
- [ ] No computer-control, screen, audio, or accessibility action execution in this release unless separately reviewed and explicitly approved.
- [ ] Recoverable offline errors, automatic interrupted-generation continuation remains open; resumable Range/ETag download and visible progress are now implemented. A relaunched app detects a trailing unanswered user turn and offers a safe manual retry; app backgrounding and memory-pressure unload requests are implemented, and in-flight inference is allowed to finish before unload.

## 4. Final app quality

- [x] First-run local Brain onboarding and a tool-permissions overview are implemented. Chat deletion now requires destructive confirmation; oversized messages are blocked before submission; the Brain status exposes an accessibility label/value and preserves inference errors. Full iPad layout, accessibility audit, and complete loading/error states remain open.
- [x] Code-level security review documented in SECURITY_REVIEW.md, including local data, Keychain, network boundaries, model provenance, prompt/tool boundaries, and explicit release blockers. Penetration testing and deployment review remain open.
- [ ] Performance review for memory pressure, responsiveness, storage, and thermal behavior.
- [x] CI automated regression workflow across Python gateway/authentication and Swift client code. Current PR-head runs #50650538090 (push) and #50650544355 (PR) passed restricted mobile authentication, endpoint validation, host/client HMAC compatibility, owner-proof compatibility, Keychain credential tests, transport and lifecycle tests, localhost WebSocket smoke test, local chat storage/recovery/default-deny permission tests, iOS package resolution, unsigned Debug/Release device builds, and artifact upload on `7f9dcf547d22f8f914e516f169a7dad3b08f67a2`. This is not the final consolidated regression pass because native pairing integration, device acceptance, and other release blockers remain.
- [ ] Physical iPad acceptance pass; simulator/CI results are not substitutes for device measurements.

## Release gates and constraints

- The local model currently selected in the implementation is Qwen3 1.7B Q4_K_M; its compatibility and real performance must be measured on the target iPad before release claims are made.
- The SQLite pairing authority now has a production AES-256-GCM provider and macOS Keychain / Windows Credential Manager adapters. Real OS-keystore acceptance, key lifecycle review, owner-admin transport, and deployment integration remain release gates. The test cipher remains test-only.
- The mobile gateway is a host integration component, not a deployed public service. Remote/LAN access remains disabled until authenticated WSS deployment is reviewed.
- CI builds configured with code signing disabled produce unsigned build products, not an installable IPA.
- App Store distribution requires a valid signing/distribution setup. Physical-device testing and signing/distribution are separate gates.
- Do not merge the draft pull requests or modify `main` without explicit user approval.

## Status vocabulary

- **Implemented**: code is present and reviewed.
- **CI-verified**: relevant automated checks passed on the current commit.
- **Device-verified**: measured on the target physical iPad.
- **Release-ready**: all applicable implementation, security, CI, device, signing, and privacy gates passed.

A feature must not be called complete based on implementation alone.


## Latest development checkpoint — 20 Dec 2026

- [x] Persistent pairing proof verification is serialized with challenge consumption and revocation in one SQLite write transaction; revoked devices are rejected in that transaction.
- [x] Regression coverage added for concurrent challenge verification (exactly one verifier succeeds) and session-bound challenge consumption (wrong-session verification cannot consume the valid challenge).
- [x] Latest source commit `5354b3c2c5280d614ae95e04ae4b1f826753f144` passed push workflow #50655223443 and PR workflow #50655226583. Both completed the mobile auth/gateway, Swift transport/lifecycle, local assistant storage/permission, iOS package resolution, unsigned Debug/Release build, and artifact-upload steps.
- [ ] Production AEAD provider and stable key-management integration; no test cipher may be used in production.
- [ ] Owner-authenticated pairing administration, native pairing approval UI, credential redemption transport, and end-to-end host deployment.
- [ ] Physical iPad A16 acceptance measurements, full final regression pass, signing/distribution, and release review.

This checkpoint does not change the release boundary: no public/LAN Gateway, no remote tool execution, no production pairing claim, and no PR merge. `main` remains untouched.


## Latest production-pairing implementation checkpoint

- [x] Added a versioned AES-256-GCM envelope provider using the pinned `cryptography` dependency, random 96-bit nonces, authenticated associated data, and embedded key IDs.
- [x] Added macOS Keychain and Windows Credential Manager key-store adapters, active-key creation, key rotation, and explicit retirement. Unsupported platforms fail closed.
- [x] Added `PersistentMobilePairingAuthority.from_platform_keystore(...)` to wire the persistent authority to the production AEAD/key-store implementation.
- [x] Added tests for ciphertext/header tampering, wrong associated data, missing keys, fresh nonces, key rotation, key-store lifecycle, and the production authority factory.
- [ ] Verify the new tests on the exact latest PR head; the initial CI attempt exposed macOS PEP 668 restrictions and the workflow was updated to install dependencies inside an isolated virtual environment.
- [ ] Complete owner-purpose-bound admin authentication, owner-only request listing/approval/rejection, native iPad approval/rejection UI, one-time credential redemption transport, and active-session revocation/reconnect integration.
