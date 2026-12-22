# STARK — Skydive capability parity roadmap

This roadmap tracks the major user-facing capabilities requested for STARK. It is a capability-parity target, not a claim that every feature is already implemented. STARK is iPad-first and must use public iPadOS APIs; it cannot promise unrestricted desktop-style control of other apps.

## Delivery order

### 0. Stabilize the build and existing foundation
- Keep PRs stacked and unmerged until exact-head CI passes.
- Require iOS device Debug and Release builds, host tests, cloud-gateway tests where applicable, privacy-manifest checks, and a final physical iPad acceptance pass.
- Distinguish CI success from installation and physical-device verification.

### 1. Live Screen Understanding
- User-started ReplayKit broadcast through Apple's system broadcast picker.
- A dedicated Broadcast Upload Extension with explicit start/stop state.
- Bounded frame dimensions, frame rate, memory, and processing time.
- On-device OCR with normalized text bounding boxes and temporal throttling.
- UI-region and visual-element understanding; later multimodal model integration for non-text visuals.
- No background capture, silent recording, or frame persistence. Any network transfer must be separately opted into and protected by short-lived authorization and TLS.
- User-visible stop/revoke control and safe handling of interruptions, app backgrounding, lock screen, and network loss.

**Current implementation in the ReplayKit PR:** a user-started Broadcast Upload Extension receives ReplayKit video sample buffers and performs on-device Vision OCR at no more than one frame per second. It shares only the latest bounded OCR result through the private App Group container; it does not persist or upload screen images. The user can explicitly add the extracted text to the chat draft.

**Visual-grounding milestone started in PR #6:** OCR results are now represented as bounded text regions with normalized screen coordinates and recognition confidence. The extension writes a versioned JSON snapshot capped at 8 KB, 32 regions, and 4,000 text characters. The app validates and reads the snapshot, shows a small set of region previews, and preserves the existing explicit “Add to draft” action. Coordinates describe text locations only; they do not create tap targets or trigger actions.

**Still requires verification:** exact-head iOS Debug/Release builds including the extension, App Group capability registration and signing on the chosen Apple development team, actual ReplayKit broadcast on a physical iPad, and lifecycle/privacy edge-case tests. Protected content may not be capturable. No semantic understanding of icons or controls, no visual overlays, and no automated interaction are claimed at this stage.
### 2. Real-time multimodal voice and vision
- Combine user speech, screen context, and text instructions within a single session.
- Explicit microphone and broadcast controls; show which inputs are active.
- Interruption, pause, resume, and user takeover.
- Keep Local Brain as the default. Cloud inference remains optional, separately consented, and unavailable until its adult-supervised backend setup and privacy gates pass.

### 3. Safe interaction and action execution
- Begin with only user-confirmed Open HTTPS Link and Copy Text actions.
- Display the exact action and data before execution; require a direct confirmation tap.
- Short-lived, single-use approval, local audit history, cancellation, and a global stop control.
- Add only actions that are supported by iPadOS public APIs and have a clear permission model.
- No arbitrary shell/script execution, hidden automation, credential entry, purchases, messages, destructive actions, or unrestricted cross-app control.

### 4. Visual guidance and annotations
- Screen-relative pointers, highlights, circles, and explanatory overlays.
- Ensure overlays do not intercept system UI or pretend to control other apps.
- User can dismiss or stop guidance at any time.

### 5. Personalization and session controls
- Custom instructions and user-controlled preferences.
- Session history and clear/delete controls with transparent local/cloud retention boundaries.
- Pause, stop, interruption, handoff, and reconnect behavior.

### 6. Performance and reliability
- Measure latency, frame drops, memory, thermal behavior, and battery use on iPad A16.
- Adaptive frame sampling and graceful fallback when resources are constrained.
- Reconnect and session recovery tests.
- Never report performance as verified before physical-device measurements.

## Platform constraints
- iPadOS does not provide unrestricted cross-app UI automation or desktop-style global mouse/keyboard control to ordinary apps.
- ReplayKit capture must be user-initiated and system-visible.
- App extensions have separate lifecycle and memory constraints; frame sharing must be bounded and designed around supported extension APIs.
- Some app content may be protected or unavailable to screen capture.
- Any cloud analysis requires an explicit user action, a secure backend, short-lived authorization, clear destination disclosure, and guardian-supervised account/billing setup for an under-18 user.

## Status vocabulary
- **Implemented:** code is present.
- **CI-verified:** exact current commit passes the relevant automated checks.
- **Device-verified:** tested on a physical iPad.
- **Release-ready:** all required signing, privacy, security, and acceptance gates pass.

Never promote a feature to a stronger status without evidence.