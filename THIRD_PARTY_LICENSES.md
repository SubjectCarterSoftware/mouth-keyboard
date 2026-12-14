# Third-Party License Review

This project currently resolves the following Swift Package Manager dependencies via [Package.resolved](MouthKeyboard.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved).

## Summary

- All pinned code dependencies reviewed for this pass are licensed under either `MIT` or `Apache-2.0`.
- The downloaded speech model is licensed under `CC-BY-4.0` (see Models below).
- No copyleft licenses were found in the current dependency set.
- The assistant runs through command-line tools you install and sign in to yourself (Claude Code, Codex, Antigravity). They are not bundled or redistributed with Mouth Keyboard, so their licenses and terms are between you and each vendor.

## Dependency Matrix

| Package | Version | License | Upstream |
| --- | --- | --- | --- |
| FluidAudio | 0.18.7 | Apache-2.0 | https://github.com/FluidInference/FluidAudio |
| KeyboardShortcuts | 1.17.0 | MIT | https://github.com/sindresorhus/KeyboardShortcuts |

## Models

Model weights are downloaded at runtime and are not bundled with the app.

| Model | License | Upstream |
| --- | --- | --- |
| NVIDIA Parakeet TDT 0.6B v2 (English), Core ML conversion by FluidInference | CC-BY-4.0 | https://huggingface.co/FluidInference/parakeet-tdt-0.6b-v2-coreml (original: https://huggingface.co/nvidia/parakeet-tdt-0.6b-v2) |

Attribution: Parakeet TDT 0.6B v2 is created by NVIDIA and released under the Creative Commons Attribution 4.0 International license. The Core ML build used here is published by FluidInference.
