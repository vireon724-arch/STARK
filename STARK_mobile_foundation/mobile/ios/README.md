# STARK iPadOS — local-first Brain foundation

STARK's primary Brain runs inside the native iPad app process. No Python server, Codespace, Mac, or network listener is required for local inference.

## Local inference stack

- Runtime: llama.cpp through the pinned llama.swift Swift package (version 3.2.0; exact revision recorded in Package.resolved).
- Default model: ggml-org/Qwen3-1.7B-GGUF, quantization Q4_K_M.
- Model file: approximately 1.28 GB; downloaded on explicit user action and stored under Application Support, excluded from device backup.
- Integrity: SHA-256 checked against the published file digest before installation.
- Context: 2,048 tokens; output capped at 192 tokens for the initial 6 GB iPad memory budget.
- Compute: Metal/GPU layers enabled where supported; llama.cpp falls back to available CPU paths.
- After the model is installed, prompts are processed locally and the app does not need internet access.

The selected Qwen3 checkpoint is Apache-2.0 licensed. Model weights are not bundled into Git or the app binary; the user downloads them once from the model publisher. Model quality and speed on the A16 iPad must be measured on the physical device before setting final defaults.

## iPadOS lifecycle and boundaries

- The Brain is an in-process native service, not a long-running background server. iPadOS can suspend the app; generation is intended while STARK is foregrounded.
- The existing Python Mobile Gateway and WebSocket authentication foundation remain separate compatibility work. They are not required for local chat and are not started on iPad.
- Local mode has no screen, audio, accessibility, automation, or computer-control capabilities.
- Cloud/remote inference is not silently used as a fallback. The local model remains the source of responses when offline.
- The model download is an explicit user action. Streaming progress and HTTP Range/ETag resume support are implemented; keep the app open for the most reliable first download, and verify interruption recovery on the physical iPad.

## Build

The upstream llama.cpp XCFramework is device-only (no iOS Simulator slice). CI therefore resolves Swift packages and builds the generic iOS device target. Simulator builds are intentionally not used for this target. The iPad's physical install/run and performance test remains a required release gate.

## Model source and integrity

- Model: https://huggingface.co/ggml-org/Qwen3-1.7B-GGUF
- License: Apache-2.0
- Quantized file: Qwen3-1.7B-Q4_K_M.gguf
- SHA-256: d2387ca2dbfee2ffabce7120d3770dadca0b293052bc2f0e138fdc940d9bc7b5

## Not production-ready yet

**Current status (21 Dec 2026):** AppIcon generation, app privacy-manifest validation, the provisional llama framework symbol/selector audit, and exact-head iOS/macOS/Windows CI checks have passed. Native SwiftUI simulator screenshots have also been generated. Remaining release blockers are physical A16 acceptance (offline inference, download recovery, latency, memory, thermal/battery, pairing/reconnect), signing/provisioning and an installable build, actual host deployment review, signed-archive privacy report, and final accessibility/release review. STARK intentionally has no external AI API or cloud fallback. Do not describe it as production-ready until the remaining gates pass.


## Signing and physical iPad installation

The GitHub Actions workflow currently builds unsigned Debug and Release device products for inspection. These artifacts are not an installable IPA and cannot be installed on the iPad by opening the artifact alone.

A physical-device installation path needs an Apple development signing identity and a provisioning profile that includes the target device. TestFlight distribution additionally requires the appropriate paid Apple Developer Program membership and App Store Connect setup. Account Holder enrollment and legal agreements must be handled by an adult who meets Apple's age and identity requirements; do not share Apple passwords, verification codes, certificates, private keys, or provisioning profiles in chat.

This repository does not yet contain a configured signing/upload pipeline. The current developer workflow is iPad-only, so signing cannot be completed locally with Xcode on the iPad. A trusted Mac/Xcode build host or a properly secured CI signing workflow is still needed. Until that is configured and a signed artifact is produced, physical iPad acceptance is blocked. Never commit signing assets or secrets to the repository.
