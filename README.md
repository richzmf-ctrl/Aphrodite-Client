# APHRODITE CLIENT V0.1.6 — WAN X: Living Character Replacement (iPhone)

Native iOS (Swift / SwiftUI) edition of APHRODITE CLIENT, built for the iPhone 16 Pro (arm64, iOS 17+).
All AI processing runs on the iPhone — no cloud AI, no paid AI APIs, no telemetry.

## Download
**IPA (unsigned, for Signulous / Sideloadly / AltStore):**
https://github.com/richzmf-ctrl/Aphrodite-Client/releases/download/v0.1.6/APHRODITE_CLIENT_V0.1.6.ipa

The release page also contains the SHA-256, unit-test results and the zipped Xcode project.

## What's inside
| Area | Tech |
|---|---|
| WAN X Live (Mirror) | ARKit face tracking, SceneKit/Metal, morph face mesh, light estimation |
| Hair-X / Cloth-X / Touch-X | Custom Verlet physics, Vision hand + body pose |
| Vox-X | AVAudioEngine DSP, Apple voice processing, ReplayKit A/V recording |
| WAN X Cinema / Social Studio | Vision person segmentation, Core Image, AVFoundation export, optional Core ML |
| J.A.R.V.I.S. | Apple on-device foundation model (FoundationModels, iOS 26+) |
| Browser | WKWebView: tabs, private, downloads, profiles |
| Aphrodite Connect | Twilio REST (scoped API keys in Keychain) |
| Morph Library | Versioned JSON exchange format shared with Windows |

## Build
No Mac needed: GitHub Actions builds the IPA on macOS for every push (`.github/workflows/build-ipa.yml`).
On a Mac: `brew install xcodegen && ./scripts/build_ipa.sh`.

## Documentation
* [Build & signing / Signulous](docs/BUILD_AND_SIGNING.md)
* [User manual](docs/USER_MANUAL.md)
* [Virtual number guide](docs/VIRTUAL_NUMBER_GUIDE.md)
* [Model installation & licences](docs/MODEL_INSTALLATION.md)
* [Privacy & security](docs/PRIVACY_SECURITY.md)
* [Dependencies](docs/DEPENDENCIES.md)
* [Hardware compatibility](docs/HARDWARE_COMPATIBILITY.md)
* [Known limitations](docs/KNOWN_LIMITATIONS.md)
* [Feature implementation report & test results](docs/FEATURE_REPORT.md)
* [Morph exchange format](docs/MORPH_EXCHANGE_FORMAT.md)
* [Changelog](docs/CHANGELOG.md)
