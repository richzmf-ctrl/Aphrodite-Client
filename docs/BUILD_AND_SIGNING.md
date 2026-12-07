# Building & Signing APHRODITE CLIENT V0.1.6

## No Mac? Use the automatic build (recommended)

Every push to this repository is compiled on a GitHub-hosted **macOS** runner with Xcode
(`.github/workflows/build-ipa.yml`). The workflow:

1. selects the newest Xcode on the runner (Xcode 26 if present, so the on-device
   FoundationModels SDK for J.A.R.V.I.S. is compiled in),
2. generates `Aphrodite.xcodeproj` from `project.yml` with XcodeGen,
3. builds a **Release, arm64, unsigned** app and packages it as `APHRODITE_CLIENT_V0.1.6.ipa`,
4. runs the XCTest suite on an iOS Simulator,
5. publishes the IPA, its SHA-256, test results and a zipped Xcode project as the GitHub
   Release `v0.1.6`.

Stable download link:
`https://github.com/richzmf-ctrl/Aphrodite-Client/releases/download/v0.1.6/APHRODITE_CLIENT_V0.1.6.ipa`

## Building on a Mac yourself

```bash
brew install xcodegen
./scripts/build_ipa.sh          # → build/APHRODITE_CLIENT_V0.1.6.ipa (unsigned) + .sha256
./scripts/run_tests.sh          # XCTest on a simulator → build/test-results.txt
open Aphrodite.xcodeproj        # to run on a device with your own team
```

To sign in Xcode instead: open the project, select the *Aphrodite* target › Signing &
Capabilities › choose your Team, change the bundle id if needed, and Product › Archive ›
Distribute App (Ad Hoc / Development).

## Signing with Signulous (no computer needed)

The IPA is **unsigned on purpose** — Signulous re-signs it with your registered device
certificate.

1. Download `APHRODITE_CLIENT_V0.1.6.ipa` from the Release link on your iPhone (Safari › Downloads).
2. Open the Signulous app/website › **My Apps** › **Upload IPA** and pick the file from
   Files › Downloads.
3. Sign and tap **Install**. Then Settings › General › VPN & Device Management if iOS asks
   you to trust the profile (and enable Developer Mode on iOS 16+ if prompted).

Compatibility notes (as designed — not yet verified on a physical device by the developer):

* No special entitlements are required (the entitlements file is empty), so any standard
  development/ad-hoc certificate can sign it. No App Groups, iCloud, push, or private entitlements.
* Signulous may change the bundle identifier; the app does not depend on it (Keychain uses the
  default access group).
* Push notifications (Mode B SMS) are not used by this build.
* Minimum iOS 17.0. J.A.R.V.I.S. conversations need iOS 26 + Apple Intelligence enabled.

Other signers that accept unsigned IPAs: Sideloadly, AltStore, ESign/Feather with your own
certificate.
