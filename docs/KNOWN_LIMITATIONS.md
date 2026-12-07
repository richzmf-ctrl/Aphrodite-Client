# Known Limitations (V0.1.6)

1. **Not tested on a physical iPhone by the developer.** It compiles for arm64 and passes unit tests on the
   iOS Simulator (see the release notes for exact results). Camera, ARKit, audio and signing flows need
   device testing.
2. **WAN X is not Wan2.2-Animate.** Live mode replaces the face with a tracked, deformable morph mesh plus
   simulated hair and garment; it is not photoreal neural full-body re-synthesis. Cinema performs
   segmentation-aware stylisation, or an imported Core ML image-to-image model.
3. **Reference-photo face texture** uses a frontal crop mapped to ARKit's face UV layout; alignment needs
   manual scale/offset tuning and is marked experimental.
4. **Hand interaction** uses 2D Vision joints placed at head depth — no true hand depth, occluded fingers
   unreliable. Pinch-grab is experimental. Front-camera mapping orientation may need the *Flip* calibration.
5. **Garment (Cloth-X) in the Mirror** appears only when Vision detects shoulders; it is a simulated
   drape, not a fitted garment. Full-body rear-camera rendering is a capsule rig (experimental).
6. **Formant shifting is EQ-approximated.** Neural speech-to-speech is planned, not implemented.
7. **Recording captures the Mirror screen** (ReplayKit in-app capture) including the small overlay UI.
8. **J.A.R.V.I.S.** needs iOS 26 + Apple Intelligence; otherwise only an offline help index is available.
9. **SMS background push (Mode B)** needs your own webhook + APNs server — not active.
10. **System-wide virtual camera/mic** for FaceTime, Tinder, Instagram, TikTok is impossible on iOS;
    publishing is via Share Sheet / Photos / ReplayKit broadcast services.
11. Unsigned IPA must be re-signed (Signulous etc.); free-account signatures expire after 7 days.
14. **Swap hair & body** are image warps, not generative: hair separation is colour-based and works best
    when hair, skin, clothing and background differ in colour; big differences in hair volume can leave
    blurred background fill where your hair was. Body reshape warps nearby background too (straight lines
    near the body may bend) and does not change clothing or skin details.
13. **Mirror Photo face** is a landmark warp of one reference photo, not a neural face-swap model: the
    morph's skin follows your expressions but large head turns (beyond ~35°) stretch the photo, lighting is
    baked into the reference, and your own hair stays visible unless 3D hair is enabled.
12. **Aphrodite Swap** is a classic landmark warp, not Wan2.2 or another generative model: best with front-facing
    faces, similar head angle and lighting to the morph reference and a closed mouth; teeth, glasses, heavy
    occlusion and profile views blend poorly. Photos only (no video/live swap). Hair recolour and skin
    harmonise need Apple's segmentation mattes (Swap camera or a HEIC that contains them).
