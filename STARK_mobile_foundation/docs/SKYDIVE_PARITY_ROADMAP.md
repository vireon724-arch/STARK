# STARK — Skydive capability parity roadmap

This roadmap tracks the user-facing capabilities requested for STARK. It is a capability-parity target, not a claim that every feature is already implemented. STARK is iPad-first and must use public iPadOS APIs; it cannot promise unrestricted desktop-style control of other apps.

## Delivery order

### 0. Stabilize the build and existing foundation
- Keep PRs stacked and unmerged until exact-head CI passes.
- Require iOS device Debug and Release builds, host tests, cloud-gateway tests where applicable, privacy-manifest checks, and a final physical iPad acceptance pass.
- Distinguish CI success from installation and physical-device verification.

### 1. Live Screen Understanding
- User-started ReplayKit broadcast through Apple's system broadcast picker.
- Dedicated Broadcast Upload Extension with explicit start/stop state.
- Bounded frame dimensions, frame rate, memory, and processing time.
- On-device OCR with normalized text bounding boxes and temporal throttling.
- UI-region and visual-element understanding; later multimodal model integration for non-text visuals.
- No background capture, silent recording, or frame persistence.
- User-visible stop/revoke control and safe handling of interruptions, app backgrounding, lock screen, and network loss.

Current implementation in PR #5/#6: user-started ReplayKit broadcast, on-device Vision OCR at <=1 frame/sec, and a bounded versioned JSON snapshot containing up to 32 text regions with normalized coordinates/confidence. Only the latest OCR snapshot is shared through the private App Group; no screen images are persisted or uploaded. The user explicitly adds extracted text to the chat draft. Semantic icon/control recognition and visual overlays are not yet implemented. Physical-device ReplayKit/App Group verification remains pending.

### 2. Multistep task execution and app handoff
**Implemented in PR #8 (pending CI/device verification):**
- Open a validated HTTPS universal link. iPadOS may route it to an associated app if that app declares support for the link; otherwise it opens a browser.
- Search the web by converting a bounded natural-language query into a browser search URL after preview and confirmation.
- Share exact text through Apple's system share sheet. The user selects the destination app and completes sending there.
- Copy exact text to the system clipboard.
- All actions require request-bound, single-use, 30-second approvals and a visible review screen.
- No silent messaging, arbitrary cross-app typing/tapping, or bypass of app permissions.

**In-app browser workspace added in PR #9 (pending CI/device verification):**
- User-visible WKWebView workspace with HTTPS-only navigation, search, back/forward/reload, and session-only website storage.
- User-triggered extraction of visible document body text only, bounded to 8 KB. It does not read form values, password fields, hidden page data, or cookies.
- Extracted page text is labeled untrusted, shown for review, and only enters the chat draft after the user taps Add to chat.

**Next milestones:**
- Add review-before-fill form assistance that only targets visible, non-sensitive fields and requires per-field confirmation.
- Add structured task plans (steps, preconditions, expected outcomes, user approvals) and verify each step before proceeding.
- Add supported App Intents/Shortcuts integrations where target apps expose them, with per-action user confirmation.
- Add task pause, cancel, retry, and clear execution history.

**Siri and Shortcuts handoff added in PR #12 (pending CI/device verification):**
- Adds App Intents for preparing a bounded web search or HTTPS link.
- Adds App Shortcuts phrases for Siri/Shortcuts discovery.
- The intent stages the user-provided payload locally and opens STARK; the app routes it into the same exact-payload, single-use approval screen used by chat commands.
- The intent itself does not open the link or perform the search. The user must review and confirm inside STARK.
- App Intents discovery, cold-launch handoff, and physical iPad behavior require exact-head CI and device verification.

**Bounded multi-step plans added in PR #11 (pending CI/device verification):**
- The chat composer accepts `plan:` followed by 2–5 supported action commands, one per line.
- The parser rejects unknown commands or plans outside the step limit; it does not ask the model to invent executable actions.
- The plan screen shows each exact payload, requires separate per-step review, and supports pause, resume, cancel, and retry of a failed step.
- Steps unlock sequentially only after the previous action is accepted by the local executor or system handoff. A share step only prepares Apple's share sheet; the user must still choose the destination and complete any send.
- This is bounded task sequencing, not autonomous arbitrary-app control. End-to-end behavior remains subject to CI and physical iPad verification.

**Chat command routing added in PR #10 (pending CI/device verification):**
- Recognizes explicit chat prefixes: "search web for …", "search for …", "open https://…", "copy text: …", and "share text: …" / "send text: …".
- Routes matching requests to the same visible, exact-payload approval screen; no action is executed from model-generated text.
- Other messages continue to Local Brain normally. This is an initial deterministic command router, not general autonomous planning or arbitrary app control.

### 3. Real-time multimodal voice and vision
- Combine user speech, screen context, and text instructions within a single session.
- Explicit microphone and broadcast controls; show which inputs are active.
- Interruption, pause, resume, and user takeover.
- Keep Local Brain as the default. Cloud inference remains optional, separately consented, and unavailable until adult-supervised backend setup and privacy gates pass.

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
- Any cloud analysis requires explicit user action, a secure backend, short-lived authorization, clear destination disclosure, and guardian-supervised account/billing setup for an under-18 user.

## Status vocabulary
- **Implemented:** code is present.
- **CI-verified:** exact current commit passes relevant automated checks.
- **Device-verified:** tested on a physical iPad.
- **Release-ready:** all required signing, privacy, security, and acceptance gates pass.

Never promote a feature to a stronger status without evidence.
