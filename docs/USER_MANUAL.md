# APHRODITE CLIENT V0.1.6 — User Manual

## Home
The dashboard links every department. The floating rose-gold **Mirror** icon (bottom right on
every tab, and in the browser toolbar) opens Aphrodite's Mirror.

## Aphrodite Swap
Home › **Aphrodite Swap** (also the **Swap** button in Photos & Videos).
1. Pick a morph that has a reference image (add a clear, front-facing one in the Morph Library) and confirm
   its authorization.
2. **Take photo** (front TrueDepth or rear camera; captures hair/skin mattes) or pick from **Library**,
   then confirm the photo is of you or someone who agreed.
3. Tap **Swap face**. Tune strength, skin colour match, lighting match, edge feather, detail, grain,
   hair recolour and skin harmonise; changes re-render automatically. Choose 4:5 (Instagram feed) or 9:16
   (TikTok/Reels/Stories).
   **Photo look** – Cinematic gives a film-still look with a blurred background; Studio gives a clean portrait.
   **Real skin texture** keeps your photo's pores and camera noise on the new face.
4. Drag the compare slider, then **Save**, **Save to Photos** or **Share**.
The "AI-modified" badge is on by default; the AI note is always kept in the file metadata. When you post
to Instagram or TikTok, also turn on the platform's AI label. Don't use swapped photos on dating apps or
anywhere people will think it is your real face.

## Aphrodite's Mirror (Morph Studio / WAN X Live)
* **Render: Photo face / 3D avatar** – Photo face (default) warps the morph's reference photo onto your face.
  Look straight at the camera for a moment to calibrate (the status line shows progress); tap the target
  button to recalibrate. Needs a confirmed morph authorization and a sharp, front-facing reference photo.
* **Profile chips** – choose the appearance morph. **Clone mode** – Original / Halfway 1:1 / Full Clone.
* **Voice menu** – choose the voice profile independently (Full Clone uses the morph's own voice).
* **Vox-X** toggle – live voice conversion through the speaker/headphones (use headphones).
* **Switch camera** – front (face, hair, hands, garment) or rear (experimental full-body).
* **Shutter** – photo; **red button** – video with converted voice; **person button** (hold) –
  compare original vs morph (disabled while recording or LIVE so the original feed is never exposed unexpectedly).
* **Rehearsal** – private practice; capture and LIVE are disabled.
* **STOP** – emergency stop: camera, microphone, recording and broadcast halt immediately.
* Top bar: measured FPS, tracking state, thermal state, battery, effective performance mode.
* If the face is lost in a morph mode the output switches to a neutral placeholder.
* Settings (sliders icon): quality mode, hair quick edits, wind, hand-point display and
  calibration flip, ring-light enhancement for Original mode, capture options.

Tips: even frontal light, phone at eye level, 30–60 cm away. Add a frontal reference photo
to a morph to use it as the face texture; tune scale/offset in the morph editor.

## Morph Library
Create, edit, duplicate (swipe), delete, export (swipe right), import `.aphmorph` or Windows JSON,
back up everything. Each morph holds identity, authorization record, reference photos,
face/body geometry, hair, skin, voice, wardrobe, creator links, media and history.

## Hair Studio
Length, texture, style (loose, ponytail, side part, over shoulder, tucked behind ear), colour,
highlights, density, hairline, physics (gravity, stiffness, damping, bounce, wind), collisions.
The 3D preview runs the same engine as the Mirror: drag to turn, *Shake head*, *Nod*, or enable the
hand tool and drag through the hair.

## Body Studio & Wardrobe
Presentation, height, shoulders, chest, waist, hips, limb lengths, skin; face geometry; dance
loop preview. Wardrobe: add garments (category, material, pattern, colours, length, physics),
equip one per category, import a fabric texture or a USDZ asset (swipe a garment).

## Voice Studio
Start Vox-X, monitor, record processed voice locally, design the voice (pitch in cents,
formant, resonance, warmth, breathiness, grit, noise reduction), create synthetic voice-overs
(including Apple Personal Voice if you authorise it).

## Social Studio (Photos & Videos / Cinema)
Import from Photos, edit photos and videos: aspect 9:16 / 1:1 / 16:9, grade, morph skin tone on the
segmented person, skin smoothing, background preservation/blur, captions, timed subtitles, trim,
AI-disclosure badge. Render on-device, save to library, Apple Photos, or share via the Share Sheet.

## Browser
Address bar, tabs, private tabs, back/forward/reload, home with shortcuts (Tinder, Instagram, TikTok,
YouTube, Twitch, Bumble, Hinge…), bookmarks, history, downloads (Files › Aphrodite › Downloads),
per-site camera/mic permissions, cookie management, separate creator profiles (isolated cookies),
full-screen, J.A.R.V.I.S. sidebar (can read the current page text when you allow it).

## J.A.R.V.I.S.
Twelve departments with separate conversations plus project memory. Runs only on Apple's on-device
model (iOS 26 + Apple Intelligence). Otherwise it states the requirement and offers an offline help index.

## Aphrodite Connect (Virtual Phone Number)
See `VIRTUAL_NUMBER_GUIDE.md`.

## Dating Assistant
Profile bio writer, photo ranker (on-device), openers & replies, practice chat, date planner,
local reminders, private notes, scam check. You approve and send everything yourself.

## Model Manager / Performance Center / Settings
See `MODEL_INSTALLATION.md`, `HARDWARE_COMPATIBILITY.md`, `PRIVACY_SECURITY.md`.
