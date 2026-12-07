# Model Installation & Licenses

## Language model (J.A.R.V.I.S.)
J.A.R.V.I.S. uses **Apple's on-device foundation model** via the `FoundationModels` framework.
* Requirements: iOS 26 or later, an Apple Intelligence–capable device (iPhone 16 Pro qualifies),
  Apple Intelligence turned on in Settings, model downloaded by iOS.
* Licence: provided by Apple as part of iOS under the iOS software licence; usage is subject to
  Apple's acceptable-use requirements for the Foundation Models framework.
* Nothing is downloaded by Aphrodite for this and no remote model is ever called. If unavailable,
  the app shows the exact reason reported by iOS.

## Core ML models (Model Manager)
Supported formats: `.mlmodel`, `.mlpackage` (compiled on-device), `.mlmodelc`.

Install from Files: Model Manager › *Import from Files* (choose a category first).
Download: Model Manager › catalogue entry or custom HTTPS URL (+ optional published SHA-256).
Downloads are disabled in Strict Offline Mode and require acknowledging the licence.

Each install: SHA-256 recorded (verified if you supply the published hash), compiled, test-loaded on
this device, inputs/outputs listed. Compute units (ANE/GPU/CPU) can be changed per model.

| Catalogue entry | Category | Source | Licence |
|---|---|---|---|
| DeepLabV3 | Segmentation | Apple Core ML models page | Per original authors (see Apple's page) |
| FCRN Depth (FP16) | Depth | Apple Core ML models page | Per original authors (see Apple's page) |

The catalogue URLs are those published on Apple's Core ML models page; they were not verified
from the build environment. Always review licences yourself.

### Cinema image-to-image models
Category *Cinema*: a model taking an image and returning an image (e.g. a style-transfer network).
When installed, *Use imported Cinema model* in the Social Studio applies it to the segmented person.

### Not supported on iPhone
Wan2.2-Animate-14B (≈14 B parameters) cannot fit in iPhone memory and is **not** run by this app.
