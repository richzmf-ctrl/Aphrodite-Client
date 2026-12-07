# Morph Profile Exchange Format (`aphrodite.morph` v1)

Shared by the Windows and iOS editions. A package is one UTF-8 JSON file, extension `.aphmorph`.

```json
{
  "format": "aphrodite.morph",
  "formatVersion": 1,
  "appVersion": "0.1.6",
  "platform": "iOS",
  "exportedAt": "2026-12-07T10:00:00Z",
  "profiles": [
    {
      "profile": { "id": "UUID", "morphID": "APH-VENUS", "name": "Venus", "face": {...}, "body": {...},
                   "hair": {...}, "voice": {...}, "wardrobe": {"items": [...], "equipped": ["UUID"]},
                   "creatorLinks": [...], "rendering": {...}, "authorization": {...}, "history": [...] },
      "assets": [ { "name": "ref-1a2b.jpg", "role": "reference|faceTexture|asset", "sha256": "hex", "data": "base64" } ]
    }
  ]
}
```

Import rules:
* Every asset's SHA-256 is verified; any mismatch cancels the import.
* `formatVersion` newer than supported is rejected with a clear message.
* Missing fields fall back to defaults, so minimal Windows profiles import.
* Accepted aliases: `characterName` → `name`, `morphId` → `morphID`.
* A bare profile object, an array of profiles, or `{"characters": [...]}` / `{"collection": [...]}` are accepted.
* Colours may be `{"r":0.5,"g":0.4,"b":0.3,"a":1}` or `"#RRGGBB"`.
* Imported profiles receive new local ids; built-in flags are cleared; history records the source.
