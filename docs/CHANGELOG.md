# Changelog

## 0.1.6 (build 20) — Swap hair & body
* **Morph's hair**: the hair is separated from the morph's reference photo (person segmentation + colour
  model), brightness-matched, aligned to your head by the eyes and layered over your photo; your own hair
  is removed around it by filling from the surrounding background.
* **Morph's body shape**: Vision body pose guides a smooth warp toward the morph's Body Studio proportions
  (shoulders, chest, waist, hips; leg length on full-body photos). Camera mattes are warped with it.
* 2 new unit tests (similarity alignment, body interpolation).

## 0.1.6 (build 19) — Mirror "Photo face"
* New default Mirror render style **Photo face**: the morph's real reference photo is warped onto your
  ARKit-tracked face every frame (landmarks bound to the face mesh once at calibration, then driven at
  camera frame rate), colour-matched to your skin, edge-feathered and unlit, so it keeps a photographic look
  instead of a CG mask. Your real mouth interior shows through; "Keep my real eyes" (default on) keeps real
  blinks and gaze. 3D strand hair is off by default in Photo face. "3D avatar" keeps the previous renderer.
* Recalibrate button in the Mirror; Photo face requires the morph's authorization to be confirmed.

## 0.1.6 (build 18) — Realism pass
* Swap **Photo looks**: Natural, Cinematic (person-segmented shallow depth of field, warm filmic tone curve,
  halation bloom, vignette) and Studio (soft contrast, gentle glow).
* Swap **Real skin texture**: re-applies the photo's own pores/sensor noise over the swapped face so it is not airbrushed.
* Mirror: ARKit camera grain and motion blur on the virtual face (Balanced and above), a procedural pore normal map,
  more realistic skin roughness, reduced emission glow, and a lower default skin smoothness (0.3) for new morphs.

## 0.1.6 (build 17) — Aphrodite Swap
* **Aphrodite Swap**: on-device photo face swap. Take a photo (or pick one) and replace your face with a morph's
  reference face. Vision 76-point landmarks + forehead points, Delaunay piecewise-affine warp, L*a*b* colour
  transfer, lighting-ratio transfer, feathered mask, detail and unified grain. Optional hair recolour and
  neck/arm skin harmonisation using Apple's semantic segmentation mattes (Swap camera or HEIC with mattes).
* Before/after compare, 4:5 / 9:16 / 1:1 / 16:9 / original framing, Save / Save to Photos / Share.
* Disclosure: visible "AI-modified" badge on by default; an AI-modified note (TIFF/EXIF/IPTC, IPTC digital
  source type) is always written into exported files.
* Requires a confirmed morph authorization and confirmation that the photo is of you (or someone who agreed).
* New 4:5 aspect preset in Cinema. DisclosureStamp keeps the source image scale.
* 8 new unit tests (Delaunay, affine, hull, de-duplication, Lab round trip, colour transfer, 4:5 preset).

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
