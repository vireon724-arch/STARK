# STARK iOS privacy-manifest audit checkpoint

Date: 21 Dec 2026  
Audited source head before lockfile commit: `abcc6e18e5a1c9b5509a6fc70a0088bd258d51e0`  
Successful exact-head iOS CI: [run #50816159216](https://github.com/vireon724-arch/STARK/actions/runs/50816159216).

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
