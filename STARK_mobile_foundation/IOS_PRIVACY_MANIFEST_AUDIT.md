# STARK iOS privacy-manifest audit checkpoint

Date: 21 Dec 2026  
Audited source head: `835afc6ef94631d8d2e924bbaaf69eb4bf9ad319`  
Successful exact-head iOS CI: [run #50821440600](https://github.com/vireon724-arch/STARK/actions/runs/50821440600). The same commit's Windows host acceptance run [#50821440535](https://github.com/vireon724-arch/STARK/actions/runs/50821440535) also passed.

## App-owned privacy manifest

The successful Debug and Release `STARK.app` bundles both contain `PrivacyInfo.xcprivacy`. The manifest declares:

- `NSPrivacyAccessedAPICategoryFileTimestamp` with reason `C617.1`.
- `NSPrivacyAccessedAPICategoryUserDefaults` with reason `CA92.1`.

The app-source inventory maps these to app-private file metadata/attributes and `UserDefaults` use. CI validates the manifest in both configurations.

## Exact resolved llama.swift dependency

The successful CI job log records `llama.swift` version `3.2.0`. Its upstream tag resolves to commit `9861a4eff0d3f492f878139312c1fbc2fc68678b`. A SwiftPM `Package.resolved` lockfile has now been committed at:

`STARK_mobile_foundation/mobile/ios/STARK.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved`

The upstream `llama.swift` 3.2.0 package manifest declares the `llama-cpp` binary target as the llama.cpp `b13368` XCFramework, with checksum:

`00ecc2c07b9f3c8fbbc428015e11757b431eec126ef8761b5f67dc18fa40fef6`

The pinned llama.cpp `b13368` source tree has no tracked `PrivacyInfo.xcprivacy`. The built app's embedded `llama.framework` also has no framework-level privacy manifest in either Debug or Release. The binary is present as `org.ggml.llama` / `llama` and targets iOS 16.4.

A basic strings scan of the embedded binary did not find the app's specific `UserDefaults` / Foundation file timestamp identifiers. This scan is only supporting evidence; it is not a complete binary API-use analysis and cannot prove absence of every required-reason API.

## Audit conclusion

- App-owned manifest: **verified in both build configurations**.
- Dependency identity/version/revision: **captured and locked**.
- Upstream source-tree manifest inventory: **no manifest found**.
- Embedded framework manifest: **no manifest found**.
- Third-party binary required-reason API assessment: **not conclusively closed**. The upstream binary-only XCFramework limits source-level inspection; a strings scan is not sufficient to certify the binary's complete API usage. Do not invent an app-level declaration on behalf of the third-party framework. If Apple or the SDK publisher confirms that this framework uses required-reason APIs, obtain a corrected framework distribution with its own valid manifest before release.

## Release boundary

The CI build is unsigned. This audit does not establish signing, installability, physical iPad acceptance, host deployment acceptance, or App Store readiness.

## Apple policy cross-check — 21 Dec 2026

The current Apple documentation distinguishes two cases:

1. A third-party SDK must include its own manifest if it is on Apple's mandatory SDK list, or if it uses required-reason APIs, collects covered data, enables the app to collect such data, or contacts tracking domains.
2. If a required-reason API is used by the third-party SDK, the SDK's own manifest must declare it; the containing app's manifest cannot substitute for the SDK's declaration.

Apple's current mandatory SDK list does not name `llama.swift`, `llama.cpp`, or `ggml` (checked against the published list on 21 Dec 2026). Therefore, the framework's missing manifest alone does not establish a violation of the named-SDK-list rule. It also does not prove that the framework is exempt: the required-reason API and data-collection criteria still apply.

References:
- Apple, Privacy manifest files: https://developer.apple.com/documentation/bundleresources/privacy-manifest-files
- Apple, Describing use of required reason API: https://developer.apple.com/documentation/bundleresources/describing-use-of-required-reason-api
- Apple, Third-party SDK requirements and current mandatory SDK list: https://developer.apple.com/support/third-party-sdk-requirements/

## Remaining evidence needed to close this audit

- Obtain an upstream/vendor statement or a source/build-level API inventory for the exact `llama.cpp b13368` XCFramework that establishes whether it uses any required-reason API or collects covered data.
- If it does, obtain an upstream-corrected XCFramework containing its own valid manifest (and required signature if applicable), then rebuild and inspect the embedded framework bundle.
- If it does not, retain the vendor/source evidence and repeat the archive privacy report on the signed release archive.

**Current disposition: conditional / not release-cleared.** Do not add an empty or speculative framework manifest merely to make the bundle appear complete; Apple advises that a framework which does not require a manifest should not receive an empty one. The exact binary's behavior remains the unresolved evidence item.
