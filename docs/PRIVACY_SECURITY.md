# Privacy & Security

* **No remote AI inference.** Face/hand/body tracking (ARKit, Vision), rendering (SceneKit/Metal),
  voice DSP (AVAudioEngine), segmentation (Vision), J.A.R.V.I.S. (Apple on-device model) all run locally.
  No Claude, OpenAI or other AI API is called at runtime. No telemetry or analytics SDKs.
* **Network use** is limited to: websites you browse, Twilio API (after you connect), model
  downloads you start, and share targets you pick. See Settings › Network permission transparency.
* **Storage encryption:** profiles, reference photos, media, SMS cache, J.A.R.V.I.S. memory and dating
  notes are written with `NSFileProtectionComplete` (encrypted when the device is locked).
* **Credentials:** Twilio API key in the Keychain with `WhenUnlockedThisDeviceOnly`; never in the IPA.
* **Browser isolation:** no `WKScriptMessageHandler` or JavaScript bridge is registered — websites cannot
  reach native functions. Private tabs use a non-persistent data store. Creator profiles use separate
  `WKWebsiteDataStore` identifiers.
* **Face ID lock** (LocalAuthentication) with a privacy cover when the app is inactive.
* **Clipboard:** copied codes are local-only and expire after 2 minutes.
* **Notifications:** SMS previews off by default; codes hidden on lock screen by default.
* **Strict offline mode** disables browsing, downloads and telecom.
* **Permanent deletion:** Settings › Erase all Aphrodite data (files, Keychain, website data, settings).
* **Permissions** are requested on first use only: camera, microphone, photos (add-only for saving),
  Face ID, notifications.
* **Responsible use:** authorization record per morph, AI disclosure stamped on transformed media by
  default, no verification bypasses, no deceptive dating personas, no system-wide camera spoofing.
