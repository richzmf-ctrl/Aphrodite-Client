# Changelog

## 0.1.6 — WAN X: Living Character Replacement (iPhone standalone edition)
* New native iOS app (Swift/SwiftUI), arm64, iOS 17+, no third-party dependencies.
* WAN X Live: ARKit face tracking → deformable morph face mesh, PBR skin, procedural skin/lip/brow texture
  or reference-photo texture, morph eyes, skull occluder, light estimation, neutral placeholder on tracking loss.
* Hair-X: persistent Verlet guide-strand hair (gravity, inertia, damping, bounce, wind, shape memory,
  skull/shoulder/hand collisions, pinch-grab), styles incl. ponytail/over-shoulder/tucked, render-time waves/curls.
* Touch-X: Vision hand (21 joints, 2 hands) + body pose, gesture classifier, hand colliders.
* Cloth-X/Body-X: Verlet garment on tracked shoulders; rear-camera body tracking rig; Body Studio mannequin.
* Vox-X: AVAudioEngine pitch/formant-approx/resonance/texture DSP, Apple voice processing noise reduction,
  monitoring, local recording, synthetic voice-overs, Personal Voice.
* Mirror: clone modes, independent appearance/voice, compare, photo/video (A/V-synced), rehearsal, LIVE
  (ReplayKit), FPS/thermal/battery HUD, emergency stop.
* Morph Library with versioned `aphrodite.morph` exchange format compatible with Windows JSON profiles.
* Browser (WKWebView): tabs, private, bookmarks, history, downloads, permissions, cookies, creator profiles,
  shortcuts, J.A.R.V.I.S. sidebar, Mirror and Phone toolbar icons.
* Social Studio + WAN X Cinema: segmentation-aware photo/video transformation, aspect presets, captions,
  subtitles, AI disclosure, Photos & Share Sheet export.
* Aphrodite Connect: Twilio numbers, SMS inbox (foreground), code copy, pricing + confirmed purchase,
  release, local notifications with code hiding, labelled test messages.
* J.A.R.V.I.S.: 12 departments on Apple's on-device model, project memory, honest unavailability.
* Model Manager, Performance Center (adaptive thermal/memory governor, measured benchmarks), Settings
  (Face ID lock, strict offline, transparency, export, erase).
* XCTest suite and GitHub Actions macOS build producing an unsigned IPA release.
