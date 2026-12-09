# VOID X — Closed-source ipa hardening

What ships to buyers after this branch:

```
Payload/NexoraPanel.app/
├── NexoraPanel        ← compiled Swift binary (strip --all applied)
├── Info.plist         ← no unusual entries
├── Assets.car         ← compiled app icon
└── assets.vault       ← AES-GCM encrypted bundle of index.html + assets
```

Note what's missing: no `www/` folder, no `index.html`, no plain-text HTML
anywhere. A buyer who `unzip`s the .ipa gets the vault and nothing that
reads as source.

## Files added on this branch

| file | purpose |
|---|---|
| `NexoraPanel/AssetVault.swift`     | AES-GCM-256 decryption of `assets.vault` in memory |
| `NexoraPanel/VXSchemeHandler.swift` | WKURLSchemeHandler that serves `voidx://` from the decrypted vault + sends a hard CSP |
| `NexoraPanel/IntegrityGuard.swift`  | `ptrace(PT_DENY_ATTACH)`, debugger / jailbreak / Frida / dylib-insertion checks |
| `NexoraPanel/SessionKey.swift`      | Fetches the vault decryption key from `/api/attest` on the Railway backend; Keychain cache with TTL |
| `NexoraPanel/ViewController.swift`  | Rewritten to boot through the vault + scheme handler, with anti-screenshot overlay |
| `NexoraPanel/AppDelegate.swift`     | `IntegrityGuard.lockDown()` runs before any UI |
| `tools/encrypt-assets.py`           | Build-time packer: minifies, AES-GCM encrypts every file under `www/` into `assets.vault` |
| `tools/remove-www.sh`               | Build-time stripper: deletes the raw `www/` from the built `.app` bundle |

## One-time Xcode config

1. **Add the four new Swift files to the Nexora target** (drag them into Xcode).
2. **Add two Run Script Build Phases** to the Nexora target, in this order,
   both AFTER "Copy Bundle Resources":
   - **Encrypt panel assets**
     ```sh
     python3 "${SRCROOT}/../tools/encrypt-assets.py" \
       --in  "${SRCROOT}/NexoraPanel/www" \
       --out "${BUILT_PRODUCTS_DIR}/${UNLOCALIZED_RESOURCES_FOLDER_PATH}/assets.vault" \
       --key "${VOIDX_BUILD_KEY}"
     ```
     Add `pip3 install cryptography` to your machine once.
   - **Strip raw www/ from .app**
     ```sh
     bash "${SRCROOT}/../tools/remove-www.sh"
     ```
3. **Define `VOIDX_BUILD_KEY`** as a per-user build setting: a hex-encoded
   32-byte random secret you generate once and keep in a password manager.
   `openssl rand -hex 32`. Don't commit it.
4. **Release build settings:**
   - `SWIFT_OPTIMIZATION_LEVEL = -O`
   - `GCC_OPTIMIZATION_LEVEL = s`
   - `DEPLOYMENT_POSTPROCESSING = YES`
   - `STRIP_INSTALLED_PRODUCT = YES`
   - `STRIP_STYLE = all`
   - `SWIFT_COMPILATION_MODE = wholemodule`
5. **`Info.plist`:** add `NSMotionUsageDescription = "Used by the Compass view"`
   so iOS grants `DeviceOrientationEvent` without a permission prompt inside
   the WKWebView.
6. **App icon:** replace the three slots in `Assets.xcassets/AppIcon.appiconset/`
   with the dark compass PNG shipped on this branch.

## Backend handshake (`/api/attest`)

The backend endpoint lives on `stormyx2/web-nexora`. See the sibling PR there.
Body:
```json
{ "license": "IOS-XXXX-XXXX-XXXX-XXXX",
  "hwid":    "<identifierForVendor>",
  "platform":"IOS",
  "app_ver": "1.0" }
```
Response (200):
```json
{ "key": "<base64 32 bytes>", "ttl_seconds": 86400 }
```
Any other response → the app never gets a key, the vault never decrypts,
the panel never loads. There is no local fallback.

## What this stops

- **Casual unzip + read.** Buyer unzips the .ipa → sees only `assets.vault`.
- **Running under a debugger.** `PT_DENY_ATTACH` + `sysctl` check kill lldb / Frida gadget at launch.
- **Frida/Substrate injection.** Dylib walker refuses to boot if any known injection framework is loaded.
- **Jailbroken booting.** Standard path/fork/sandbox-escape checks.
- **Screen recording the panel.** Backgrounding covers the app with a black view so the iOS task-switcher card leaks nothing.
- **Safari Web Inspector attach.** `developerExtrasEnabled = false` + `isInspectable = false` on iOS 16.4+.

## What this does NOT stop

- A determined attacker with Ghidra and time. Every iOS binary is eventually reverse-engineered.
- A jailbroken device that the user has already compromised before launching — the guard refuses to run, that's the mitigation.
- MITM of your Railway endpoint. Pin the cert in Swift if you need that; the `SessionKeyClient` uses URLSession defaults today.

The server is the real wall. Keep license validation strict, bind HWID + IP, revoke fast.
