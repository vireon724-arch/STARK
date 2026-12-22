# STARK finalization work plan

This document is the acceptance ledger for the agreed iPad-first final development scope. It does not mark a feature complete merely because source code exists; each item must have implementation evidence and a defined verification gate.

## 1. On-device Local AI Brain

- [x] Explicit model download and installation with SHA-256 integrity verification and low-storage protection are implemented. Downloads now stream to a protected partial file, resume with HTTP Range plus a matching ETag validator, expose accessible progress, and verify the complete SHA-256 before installation. The latest iOS CI workflow passed on source commit `22c04d40bd2fa8e0bd2e71a19c63006d1c3cb958` (run #234), including local chat retry/recovery tests and unsigned iOS Debug/Release builds; physical download/recovery behavior still requires iPad verification.
- [x] Model lifecycle controls: load, manual unload, reload without another download, unload on app background, and memory-pressure handling during preparation/generation are implemented with deferred safe unload. Failed llama.cpp initialization now releases the backend so retry does not double-initialize it. A restart now detects a trailing user message without an assistant reply and offers a manual “Retry last message” action. Recovery selection is extracted into a deterministic helper with tests for empty, unanswered, completed, and multiple-turn histories; recovery boundary tests also cover whitespace-only, oversized, and padded turns. The current PR-head workflows #50650538090 (push) and #50650544355 (PR) passed all Python/Swift checks, package resolution, unsigned iOS Debug/Release builds, and artifact upload on `7f9dcf547d22f8f914e516f169a7dad3b08f67a2`; physical device verification remains open.
- [x] Offline inference path is implemented in the in-process llama.cpp engine; network access is used only by the explicit first-time model download. No cloud fallback is present.
- [x] Conversation history is bounded and actual token count is checked against the model context window before inference.
- [ ] Device-only verification on the target iPad: first download, airplane-mode response, response latency, peak memory, thermal behavior, battery impact, and repeated load/unload.

## 2. Native Brain / Gateway

- [x] Native owner pairing administration UI: owner-token Keychain setup, ticket creation, pending request listing, exact-device approve/reject, device revocation, and key rotation/retirement controls.
- [x] Production AES-256-GCM envelope provider with macOS Keychain / Windows Credential Manager key storage, per-database key namespaces, transactional re-encryption on rotation, safe rollback, and guarded retirement. Real host OS acceptance remains open.
- [x] Purpose-bound owner authorization: fresh one-use challenges, HMAC domain separation, exact action/resource binding, replay rejection, and private bounded audit log.
- [x] Pairing request and one-time credential redemption route, device-ID binding, separate iPad owner/mobile Keychain stores, and client-side credential validation before reporting success.
- [x] Host composition wrapper routes desktop, mobile, owner-admin, and enrollment traffic; loopback default, remote TLS/Origin opt-in, per-IP connection limits, and active mobile-session cap.
- [x] Remote Brain client screen and bounded reconnect policy with fresh session/challenge per retry; policy close/revocation and manual disconnect stop retries; app background pauses the session and foreground resumes with fresh authentication.
- [ ] Verify all new Python/Swift tests and iOS Debug/Release builds on the exact latest PR head.
- [ ] Verify real host Keychain/Credential Manager behavior and the opt-in host wrapper on supported host OSes.
- [ ] Physical iPad pairing, redemption, revocation, reconnect, background/foreground, and offline-model acceptance.

## 3. Complete STARK Assistant

- [x] Durable, local-first chat history with bounded storage, device-only Application Support storage with complete file protection while the iPad is locked, backup exclusion, and clear/delete control is implemented. File-protection and backup-exclusion setup now fails closed instead of silently ignoring errors; save/clear failures are surfaced in the UI. Context-window budgeting is implemented with an 8-message recent-history cap, a 4 KiB history budget, and an actual model-token limit. Storage, recovery, and default-deny permission tests passed in current PR-head workflow #250.
- [x] Explicit optional Remote Brain screen; remote host connection is user-initiated, requires WSS off-loopback, and remains text-only/dry-run. Local model inference continues without network access.
- [x] Default-deny tool permission broker, one-time single-use approval tokens, and a permissions overview screen are implemented. All tool capabilities remain disabled until reviewed executors are added; action audit history remains open.
- [ ] No computer-control, screen, audio, or accessibility action execution in this release unless separately reviewed and explicitly approved.
- [ ] Recoverable offline errors, automatic interrupted-generation continuation remains open; resumable Range/ETag download and visible progress are now implemented. A relaunched app detects a trailing unanswered user turn and offers a safe manual retry; app backgrounding and memory-pressure unload requests are implemented, and in-flight inference is allowed to finish before unload.

## 4. Final app quality

- [x] First-run local Brain onboarding and a tool-permissions overview are implemented. Chat deletion now requires destructive confirmation; oversized messages are blocked before submission; the Brain status exposes an accessibility label/value and preserves inference errors. Full iPad layout, accessibility audit, and complete loading/error states remain open.
- [x] Code-level security review documented in SECURITY_REVIEW.md, including local data, Keychain, network boundaries, model provenance, prompt/tool boundaries, and explicit release blockers. Penetration testing and deployment review remain open.
- [ ] Performance review for memory pressure, responsiveness, storage, and thermal behavior.
- [x] CI automated regression workflow across Python gateway/authentication and Swift client code. Current PR-head runs #50650538090 (push) and #50650544355 (PR) passed restricted mobile authentication, endpoint validation, host/client HMAC compatibility, owner-proof compatibility, Keychain credential tests, transport and lifecycle tests, localhost WebSocket smoke test, local chat storage/recovery/default-deny permission tests, iOS package resolution, unsigned Debug/Release device builds, and artifact upload on `7f9dcf547d22f8f914e516f169a7dad3b08f67a2`. This is not the final consolidated regression pass because native pairing integration, device acceptance, and other release blockers remain.
- [ ] Physical iPad acceptance pass; simulator/CI results are not substitutes for device measurements.
- [ ] Add the production AppIcon asset catalog and complete the Apple privacy-manifest / required-reason API audit before App Store submission. The current iOS project tree has no app asset catalog or AppIcon set; do not invent privacy declarations without checking the final linked APIs and dependencies.

## Release gates and constraints

- The local model currently selected in the implementation is Qwen3 1.7B Q4_K_M; its compatibility and real performance must be measured on the target iPad before release claims are made.
- Production AES-256-GCM and OS-keystore adapters, purpose-bound owner admin, iPad approval/rejection UI, enrollment/redemption, and host route composition are implemented. Exact-head CI and real host OS acceptance remain release gates.
- The stock Freefall `serve` entry point is unchanged. Use the explicit `stark_pairing_host_cli.py` wrapper only after host configuration review. It defaults to loopback; remote binding requires `--allow-remote`, TLS, and an exact Origin allowlist.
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
- [x] Production AEAD provider, OS-backed key management, key rotation/rollback/retirement, owner-authenticated administration, native approval/rejection UI, device-bound redemption, revocation, and Gateway reconnect code are present.
- [ ] Exact latest-head CI verification, real macOS/Windows keystore acceptance, host-wrapper runtime validation, and physical iPad acceptance.
- [ ] Physical iPad A16 acceptance measurements, full final regression pass, signing/distribution, and release review.

This checkpoint does not change the release boundary: no public/LAN Gateway, no remote tool execution, no production pairing claim, and no PR merge. `main` remains untouched.


## Latest production-pairing implementation checkpoint

- [x] Production AES-256-GCM envelope provider using the pinned `cryptography` dependency, random 96-bit nonces, authenticated associated data, embedded key IDs, and strict envelope validation.
- [x] macOS Keychain and Windows Credential Manager host key stores, per-database key namespaces, exclusive host-process lock, transactional credential re-encryption, rollback on migration failure, and guarded old-key retirement.
- [x] Owner-authenticated administration for ticket creation, pending request listing, exact-device approval/rejection, active-device inventory, device revocation, and encryption-key rotation/retirement.
- [x] Native iPad pairing administration UI, separate owner/mobile Keychain stores, device-bound ticket request/redemption, one-time credential delivery, Keychain persistence checks, and failure cleanup.
- [x] Host composition and CLI wrapper for desktop, mobile, owner-admin, and enrollment routes. Loopback is the default; remote WSS requires explicit opt-in, TLS, and exact Origin allowlisting. Per-IP connection limits, bounded message/session limits, private state paths, and rotated audit logging are present.
- [x] Remote Brain client UI and bounded exponential reconnect with fresh session/challenge on retry, policy-close/revocation stop, manual cancellation, and background/foreground suspend/resume.
- [x] End-to-end host-router tests cover ticket creation, request, owner listing/approval, credential redemption/replay rejection, active-device listing, revocation/socket closure, and re-pairing after revocation. Additional tests cover key rotation/rollback, host process locking, per-IP rate limiting, and reconnect/background lifecycle.
- [ ] Exact latest-head CI verification for all Python/Swift tests, iOS package resolution, and Debug/Release builds.
- [ ] Real macOS Keychain and Windows Credential Manager acceptance, host-wrapper runtime validation, TLS certificate/Origin/firewall review, and deployment security review.
- [ ] Physical iPad A16 acceptance for pairing, redemption, revocation, WSS, background/foreground reconnect, offline inference, memory, heat, and battery.

The five requested workstreams have implementation code in place, but they are not release-verified until the remaining CI, host-platform, and physical-device gates pass. No merge or change to `main` has been made.


## Exact-head CI checkpoint — 21 Dec 2026

- [x] Commit a04b990534654e0e015e1f4fa1702755ef31df4a passed the latest iOS workflow run #50772056281: endpoint/auth compatibility, owner proof, pairing admin and enrollment clients, transport/lifecycle, local storage/permissions, localhost WebSocket smoke test, package resolution, iPadOS Keychain simulator tests, iOS device Debug and Release builds, and unsigned build artifact upload.
- [x] The same source head passed Windows host acceptance run #50772062627, including Windows Credential Manager persistence, host pairing module compilation, and the full Python host/pairing test suite.
- [x] The macOS host job passed on the same source head, including the isolated login-Keychain acceptance test and host module compilation.
- [ ] Actual owner-controlled host installation and operational configuration review remain required; CI runner acceptance is not the same as validating the user's deployed host.
- [ ] Physical iPad A16 acceptance remains required for offline inference, memory/thermal/battery behavior, Keychain, pairing/redemption/revocation, and background/foreground reconnect.

The exact-head automated CI gate is now green. This does not make the app production-ready, create a signed IPA, authorize remote Gateway deployment, or authorize merging PR #2. main remains untouched.


## Latest exact-head CI checkpoint — 21 Dec 2026 (commit 99b551b90b1624063b26453687f4756087ebfe5e)

- [x] The PR-triggered iOS workflow run #50774173435 completed successfully. It passed BrainEndpoint validation, mobile HMAC compatibility, owner-proof compatibility, pairing administration/enrollment client tests, BrainConnection transport/lifecycle tests, localhost WebSocket smoke test, local storage/permission tests, iOS package resolution, iPadOS Keychain simulator tests, unsigned iOS device Debug build, unsigned iOS device Release build, and unsigned build artifact upload.
- [x] The same exact-head PR run passed the macOS host login-Keychain acceptance job.
- [x] Windows host workflow run #50774173224 passed on the same exact source commit.
- [x] Push-triggered iOS run #50774166227 was cancelled by the workflow's `cancel-stale` job because the PR-triggered run for the same branch/commit was active. This was intentional duplicate-run cancellation, not a build failure. The PR run completed green.
- [ ] Actual host deployment/configuration validation, remote WSS deployment review, and physical iPad A16 acceptance remain open.
- [ ] Signed distribution and App Store release preparation remain open.

No merge was performed and `main` remains untouched. CI outputs are unsigned and do not constitute an installable IPA.


## Latest exact-head CI checkpoint — 21 Dec 2026 (commit bb41934df3bcac621bd97bbf7f44727d6fdb1514)

- [x] iOS workflow #50777263413 completed successfully on this exact commit. Both jobs passed: macOS host module compilation and isolated login-Keychain acceptance; iOS endpoint/authentication, owner-proof, pairing admin/enrollment, BrainConnection transport/lifecycle, localhost WebSocket, local storage/permission, and iPadOS Keychain simulator tests; iOS device Debug and Release builds; unsigned build artifact upload.
- [x] Windows host workflow #50777263520 completed successfully on the same exact commit, including Windows Credential Manager acceptance and the full Python host/pairing test suite.
- [x] The unsigned iOS build artifact `stark-unsigned-ios-builds` was uploaded (10,298,321 bytes). It is an inspection artifact, not a signed/installable IPA.
- [ ] Physical iPad A16 acceptance remains required: install/signing path, first model download and SHA-256 verification, fully offline inference, pairing/approval/redemption/revocation, reconnect/background/foreground, memory, thermal, and battery measurements.
- [ ] Actual host installation/configuration and deployment-specific security review remain required. Windows CI verifies Credential Manager behavior but does not independently certify the deployed Windows state-directory/file ACLs. Remote WSS remains disabled for deployment until certificate/hostname, firewall, Origin, and operational review are complete.
- [ ] Signing, distribution, and App Store release review remain open.

PR #2 remains open and unmerged; `main` remains untouched. Green CI is not physical-device acceptance or release approval.


## Host filesystem security hardening — 21 Dec 2026 (commit c88188fdd55e86fa8ae7918d2e82a7ee676abaae)

- [x] Added a shared fail-closed host filesystem security helper. POSIX paths enforce current-user ownership and 0700 directories / 0600 files.
- [x] Windows paths now receive a protected DACL and current-user ownership. Allowed principals are limited to the current user, LocalSystem, and local Administrators; unexpected ACEs fail closed.
- [x] Applied protection to the host state directory, pairing SQLite database and existing/new WAL/SHM sidecars, process lock, audit log and rotated backups, and TLS private-key file.
- [x] Windows host workflow #50782135487 passed the full 84-test host/pairing suite, including the Windows DACL and inheritance test.
- [x] In iOS workflow #50782135546, the macOS host job passed compilation, POSIX private-file permission tests, and isolated login-Keychain acceptance.
- [ ] The iOS build job in #50782135546 is still running its iPadOS Keychain simulator test and device Debug/Release builds; do not mark those checks complete until the run concludes.
- [ ] Physical iPad A16 acceptance and actual user-host installation/configuration remain required. CI does not certify the user's deployed filesystem, Windows profile ACL inheritance, backup policy, or certificate lifecycle.


## Latest exact-head CI and host hardening checkpoint — 21 Dec 2026 (commit ea784999b0e7901f1089d01a96e9b5948e3f2f43)

- [x] iOS workflow #50782596641 passed on exact head `ea784999b0e7901f1089d01a96e9b5948e3f2f43`: all Swift/Python compatibility, pairing administration/enrollment, transport/lifecycle, local storage/permission, iPadOS Keychain simulator tests, iOS device Debug and Release builds, and unsigned artifact upload.
- [x] Windows workflow #50782596714 passed on the same exact head, including compilation, Windows Credential Manager acceptance, and the full STARK host/pairing suite.
- [x] Host filesystem hardening now applies protected Windows DACLs to the private state directory and sensitive files, and POSIX ownership/mode enforcement to host state paths. Exact-head macOS POSIX permission and isolated login-Keychain tests passed.
- [ ] Physical iPad A16 acceptance remains open: model download/resume, offline inference, real pairing/approval/redemption/revocation, reconnect/background/foreground, memory, thermal, and battery.
- [ ] Actual user-host installation/configuration, deployment-specific WSS certificate/hostname/firewall review, signing, and distribution remain open. CI artifacts are unsigned and are not an installable IPA.

PR #2 remains open and unmerged; `main` is untouched. Google account login is intentionally out of scope; STARK's current secure device pairing is a separate authentication mechanism.

## Latest verified status — 21 Dec 2026 (exact PR head a0bdb874cb2b0d3acb2c0c5e192b93a43bce880a)

- [x] iOS workflow #50802189531 passed on this exact head: macOS host compile/permission/login-Keychain checks, Swift/Python compatibility and pairing tests, iPadOS Keychain simulator tests, iOS device Debug and Release builds, and unsigned build artifact upload.
- [x] Windows workflow #50802189497 passed on the same exact head: host module compilation, Windows Credential Manager acceptance, and the full host/pairing test suite.
- [x] The finalization, security review, and host-integration documentation are present on the current PR branch.
- [x] The PR remains open and unmerged; its base is stark/reliability-v0.2-test. The main branch has not been changed.
- [ ] A signed, installable iPad build is not available from the current CI workflow. The uploaded .app outputs are unsigned inspection artifacts; signing requires a valid Apple signing identity and provisioning setup. Do not treat a successful unsigned build as installable.
- [ ] Physical iPad A16 acceptance remains open: install/launch, model download and resume, SHA-256 verification, airplane-mode inference, response latency, peak memory, thermal/battery impact, repeated load/unload, native pairing/enrollment/approval/revocation, and reconnect/background/foreground behavior.
- [ ] Owner-controlled host installation and configuration remain open. Do not enable remote WSS until certificate/hostname, exact Origin, firewall, key provisioning, audit retention, and deployment threat review are complete.
- [ ] Release-quality accessibility/layout review, privacy/App Store metadata, signing/distribution, and final security review remain open.

This checkpoint supersedes earlier CI checkpoints above. Automated CI is green on the exact current PR head, but STARK is not yet device-verified, installable through the current artifact, or release-ready. No merge, public/LAN Gateway enablement, or modification of main is authorized by this checkpoint.


## Final exact-head checkpoint — 21 Dec 2026 (PR head c1cfdd764b2720aedc7b2635afbb122e35b500ca)

- [x] iOS PR workflow #50810109576 passed on the exact PR head. Both jobs completed successfully: macOS host compilation, POSIX private-path tests, isolated login-Keychain acceptance, Swift/Python compatibility and pairing tests, iPadOS Keychain simulator tests, unsigned iOS device Debug and Release builds, privacy-manifest bundle validation, and artifact upload.
- [x] Windows PR workflow #50810109562 passed on the exact same PR head, including host compilation, Windows Credential Manager acceptance, and the full host/pairing suite.
- [x] Latest source fix c1cfdd7 corrected the SwiftUI confirmation state reference. The exact-head iOS and Windows workflows are green.
- [ ] The Xcode project currently has no AppIcon asset catalog or AppIcon build setting. A real icon asset set still needs to be created and verified in the built app.
- [ ] The privacy manifest is syntactically bundled and CI-validated, but its declared required-reason API categories/reasons still need a source + dependency API inventory audit. Do not treat plist validation as proof that declarations are complete or correct.
- [ ] Physical iPad A16 acceptance is still open: signed installation, first model download/resume and hash verification, airplane-mode inference, latency, peak memory, thermal/battery behavior, repeated load/unload, pairing/enrollment/approval/revocation, and background/foreground reconnect.
- [ ] Actual host deployment/configuration and target-machine OS keystore/filesystem acceptance remain open. Remote WSS deployment requires a separate certificate/hostname, Origin, firewall, key-provisioning, audit-retention, and threat review.
- [ ] A signed installable IPA, Apple signing/provisioning, distribution, App Store metadata, and release review are not provided by the current unsigned CI pipeline.

PR #2 remains open and unmerged, based on stark/reliability-v0.2-test. No merge or main-branch change was performed. These automated CI results do not constitute physical-device acceptance or production/release approval.


## Privacy manifest source inventory — 21 Dec 2026

- [x] The app's Swift sources were inventoried for Required Reason API usage. `BrainConnection.swift` uses `UserDefaults.standard` only for the app-private generated mobile device identifier; the declared `NSPrivacyAccessedAPICategoryUserDefaults` / `CA92.1` reason matches Apple's app-only defaults reason.
- [x] `LocalBrainRuntime.swift` and `LocalChatHistoryStore.swift` read app-container file metadata/size using `FileManager` file attributes. The declared `NSPrivacyAccessedAPICategoryFileTimestamp` / `C617.1` reason covers metadata access inside the app container.
- [x] No additional Required Reason API categories were found in the inspected app Swift sources. The current app manifest's two categories/reasons match the app-source inventory and are bundled/validated by CI.
- [ ] The resolved third-party Swift package and any embedded XCFramework privacy manifests still need inspection from the completed Xcode package-resolution output before App Store submission. Do not infer SDK privacy declarations solely from app-source inventory.
- [ ] Re-run the final app-bundle privacy validation after any dependency or source change and complete App Store privacy disclosures separately.

Apple references: Required Reason API categories/reasons and their allowed uses are defined in Apple's [NSPrivacyAccessedAPIType](https://developer.apple.com/documentation/bundleresources/app-privacy-configuration/nsprivacyaccessedapitypes/nsprivacyaccessedapitype) and [NSPrivacyAccessedAPITypeReasons](https://developer.apple.com/documentation/bundleresources/app-privacy-configuration/nsprivacyaccessedapitypes/nsprivacyaccessedapitypereasons) documentation. Apple requires each executable/SDK that uses a required-reason API to declare its own usage in a valid privacy manifest.


## Latest exact-head checkpoint — 21 Dec 2026 (AppIcon + dependency lock)

- [x] Added a generated 1024×1024 AppIcon asset set and configured the Xcode target to use `AppIcon` in Debug and Release.
- [x] Exact-head iOS workflow #50816159216 passed AppIcon generation, Swift/Python tests, iPadOS Keychain simulator tests, iOS device Debug/Release builds, app privacy-manifest validation, and unsigned artifact upload.
- [x] Downloaded and inspected the exact-head artifact: both Debug and Release app bundles contain the app privacy manifest and compiled AppIcon entries; both embed `llama.framework`.
- [x] CI logs identify the resolved `llama.swift` version as 3.2.0. The exact tag revision `9861a4eff0d3f492f878139312c1fbc2fc68678b` is now recorded in the Xcode workspace `Package.resolved` file.
- [x] Added an iOS CI assertion to reject an unexpected `llama.swift` package version/revision.
- [x] Updated iOS setup documentation and recorded the dependency privacy-manifest findings in `IOS_PRIVACY_MANIFEST_AUDIT.md`.
- [ ] Third-party binary privacy assessment is not conclusively closed: the pinned llama.cpp source tree and embedded framework have no `PrivacyInfo.xcprivacy`; a basic binary strings scan is not a complete API-use proof. Obtain vendor/Apple confirmation or a framework distribution with a valid manifest if required.
- [ ] Physical iPad A16 acceptance remains open. CI/simulator checks cannot prove offline inference, download recovery, thermal/memory/battery performance, or real-device pairing/reconnect.
- [ ] Apple signing/provisioning and a signed installable IPA remain open. Current CI outputs are unsigned; the iPad-only development setup has no local Xcode signing host.
- [ ] Actual user-controlled host deployment and deployment-specific security acceptance remain open. macOS and Windows CI acceptance passed, but that does not verify a deployed host or remote WSS configuration.
- [ ] Re-run iOS and Windows CI on the latest PR head after the dependency-lock and CI guard changes.

PR #2 remains open and unmerged. No change to `main`, no public/LAN Gateway enablement, and no release-readiness claim is made.


## Exact-head CI checkpoint — 21 Dec 2026 (PR head f0c5ad5b22032ece8942a778fd77f506d7472bf6)

- [x] Workflow-dispatch iOS run [#50838612582](https://github.com/vireon724-arch/STARK/actions/runs/50838612582) completed successfully on this exact PR head. Both jobs passed: macOS host compilation, POSIX private-path tests, isolated login-Keychain acceptance, Swift endpoint/authentication/owner-proof/pairing/transport/lifecycle/local-storage tests, localhost WebSocket smoke test, iPadOS Keychain simulator tests, unsigned iOS device Debug and Release builds, app privacy-manifest validation, and the embedded llama framework symbol/selector audit.
- [x] Windows host workflow run [#50838367096](https://github.com/vireon724-arch/STARK/actions/runs/50838367096) completed successfully on the same exact PR head, including Windows Credential Manager acceptance and the full host/pairing Python test suite.
- [x] The iOS unsigned inspection artifact `stark-unsigned-ios-builds` was uploaded successfully (12,407,248 bytes; SHA-256 `c4fb5abc0286236c21fa5f0b7f8db93db57318934d94533ed0a8310cb0e3ac55`). It expires 28 Dec 2026 and is not a signed/installable IPA.
- [x] The PR-triggered iOS run #50838366922 (run #737) was cancelled; it is not a build failure. The separate workflow-dispatch run above completed the same iOS workflow successfully on the exact same source head.
- [ ] Physical iPad A16 acceptance remains open: signed installation, model download/resume and SHA-256 verification, airplane-mode inference, latency, peak memory, thermal/battery behavior, pairing/enrollment/approval/revocation, and background/foreground reconnect.
- [ ] Apple signing/provisioning and a signed installable IPA remain open. Current artifacts are unsigned; no signing assets or secrets are committed. TestFlight or Ad Hoc distribution still requires an eligible adult-managed Apple Developer Program account and secure signing setup.
- [ ] Actual owner-controlled host installation/configuration, deployment-specific security review, and final signed-archive privacy report remain open. Do not enable public/LAN Gateway deployment or claim release readiness before these gates pass.

PR #2 remains open and unmerged, targeting `stark/reliability-v0.2-test`; `main` remains unchanged. No external AI API, cloud fallback, or new API key was added. CI success is not physical-device acceptance or release approval.


## Latest exact-head verification — 21 Dec 2026 (commit 0046bb06ce4914163a8f81b58dcd020afcbd8853)

- [x] iOS workflow [#50845225287](https://github.com/vireon724-arch/STARK/actions/runs/50845225287) passed on the exact current PR head. AppIcon generation; Swift endpoint, authentication, owner-proof, pairing admin/enrollment, transport/lifecycle, and local storage/permission tests; localhost WebSocket smoke test; iPadOS Keychain simulator tests; unsigned device Debug/Release builds; app privacy-manifest validation; and embedded llama framework symbol/selector audit all passed.
- [x] The same iOS workflow's macOS host job passed host compilation, POSIX private-path tests, and isolated login-Keychain acceptance.
- [x] Windows workflow [#50845225278](https://github.com/vireon724-arch/STARK/actions/runs/50845225278) passed on the same exact head, including Windows Credential Manager acceptance and the host/pairing test suite.
- [x] Native SwiftUI simulator preview [#50845225289](https://github.com/vireon724-arch/STARK/actions/runs/50845225289) passed on the same exact head. It built/launched the simulator-only preview fixture and captured onboarding and home-screen PNGs; artifact `stark-native-swiftui-preview` expires 28 Dec 2026. The fixture does not run the local model or validate physical-device behavior.
- [x] Exact-head unsigned iOS artifact `stark-unsigned-ios-builds` was uploaded (12,407,248 bytes; SHA-256 `a6902bda5fbca257d0b63a2929881e69473f41b10c2230e87cb9bbe44c93b`). It is not an installable IPA.
- [ ] Physical iPad A16 acceptance: install, download/resume/hash verification, airplane-mode inference, latency, peak memory, thermal/battery behavior, repeated load/unload, pairing/enrollment/approval/revocation, and background/foreground reconnect.
- [ ] Apple signing/provisioning and signed installable build. Signing must be handled through a valid adult-managed Apple developer account and secure signing host/CI; no signing credentials belong in the repository or chat.
- [ ] Actual owner-controlled host installation/configuration and deployment-specific security review. Keep remote WSS disabled until certificate/hostname, firewall, exact Origin, certificate lifecycle, rate limits, audit retention, and threat review are complete.
- [ ] Final signed-archive privacy report and any remaining accessibility/release review.

PR #2 remains open and unmerged. `main` is unchanged. No external AI API, cloud fallback, or API key has been added. CI-verified is not device-verified or release-ready.
