# Nocturne — Pro Astro & Sky Camera for iPhone

**Nocturne** is an offline-first professional camera and astrophotography app for iOS 17+, built in Swift 6, SwiftUI, AVFoundation, Metal, and Core Image, and packaged as an unsigned `.ipa` via **GitHub Actions** for sideloading with **AltStore**, **SideStore**, or **Sideloadly**.

> **iOS Hardware Reality Note:** Apple limits single still-frame exposures on iPhone camera sensors to roughly 1 second (the exact cap is `activeFormat.maxExposureDuration`, shown live in the HUD). Nocturne does not fake long exposures — true multi-second and multi-minute astro/sky exposures are achieved via real-time Metal multi-frame burst stacking, alignment, sigma-clipping, and dark-frame subtraction.

---

## Current Status — Milestone 1 Complete

- [x] **Milestone 1:** Repo skeleton, XcodeGen (`project.yml`), GitHub Actions CI (`test` + unsigned `.ipa` `build` + tagged `release` with `altstore-source.json`), live AVFoundation viewfinder app, thermal monitoring, and foundational unit tests.
- [ ] **Milestone 2:** Full manual camera controls (ISO, shutter, focus + ∞ lock, Kelvin/tint WB, EV bias), physical lens switching, Bayer RAW / Apple ProRAW / HEIF capture, Photos saving.
- [ ] **Milestone 3:** Live viewfinder aids (Metal RGB/luma histogram, focus peaking, zebras, clipping warnings, digital horizon level, grids, focus loupe) + Red Night-Vision UI mode.
- [ ] **Milestone 4:** Streaming Metal computational stacking pipeline (alignment, mean/median/sigma-clipped/lighten/HDR fusion, dark frame subtraction, hot-pixel removal, lucky imaging).
- [ ] **Milestone 5:** Full 16+ data-driven sky & astrophotography preset catalog + custom preset editor.
- [ ] **Milestone 6:** Offline SunCalc/Meeus Sky Planner + AR sky overlay (Sun, Moon, Milky Way galactic core).
- [ ] **Milestone 7:** Onboarding guide, settings screen, in-app session gallery, polished release + AltStore source feed.

---

## Building & Downloading `Nocturne.ipa` via GitHub Actions

No Mac is required. Every push to `main`, pull request, manual dispatch, or `v*` tag triggers [`.github/workflows/build.yml`](.github/workflows/build.yml) on a GitHub macOS runner:

1. **Push this repository to GitHub** (default branch `main`).
2. Open the **Actions** tab in your GitHub repository and select **Build & Test Nocturne (iOS)**.
   - You can also trigger a build manually via **Run workflow**.
3. Once both **Unit Tests (iOS Simulator)** and **Build Unsigned IPA** pass:
   - Download the **`Nocturne-ipa`** artifact from the workflow run summary and unzip it to get `Nocturne.ipa`.
4. **Creating a tagged Release (with AltStore source JSON):**
   ```bash
   git tag v0.1.0
   git push origin v0.1.0
   ```
   GitHub Actions will automatically publish a **GitHub Release** with both `Nocturne.ipa` and `altstore-source.json` attached.

---

## Sideloading on iPhone

Nocturne uses **no paid-developer-only entitlements** (no iCloud, App Groups, Push Notifications, or HealthKit), so it works with both free and paid Apple IDs.

### Option 1: SideStore / AltStore (Recommended)
1. Install **SideStore** or **AltStore** on your iPhone.
2. Copy `Nocturne.ipa` to your iPhone (Files app / AirDrop / iCloud Drive), open SideStore/AltStore → **My Apps** → **`+`**, and select `Nocturne.ipa`.
   - Or, after publishing a `v*` GitHub Release, add your release's `altstore-source.json` URL as a custom source in AltStore/SideStore for one-tap updates.
3. On your iPhone, go to **Settings → General → VPN & Device Management** and trust your Apple ID certificate.

### Option 2: Sideloadly (Windows / macOS)
1. Connect your iPhone via USB and open **Sideloadly**.
2. Drag `Nocturne.ipa` into Sideloadly, enter your Apple ID, and click **Start**.
3. Trust the developer profile in **Settings → General → VPN & Device Management**.

### Free Apple ID 7-Day Limit
- Apple limits apps signed with a **free Apple ID** to **7 days** (and up to 3 active sideloaded apps per device).
- AltStore and SideStore can refresh the signature automatically over Wi-Fi / WireGuard before the 7 days expire; with Sideloadly, re-sign once per week.
- A paid Apple Developer membership (\$99/year) extends signing to 1 year.

---

## Repository Layout

```text
.
├── .github/workflows/build.yml     # CI: simulator tests, unsigned IPA archive, tagged releases
├── project.yml                     # XcodeGen project specification (no hand-written .pbxproj)
├── scripts/
│   └── generate_altstore_source.py # Emits altstore-source.json on release tags
├── App/                            # App entry point, Info.plist, Assets & AppIcon
├── Camera/                         # AVFoundation session controller, types, preview layer
├── Processing/                     # Computational stacking math & (Milestone 4) Metal kernels
├── Presets/                        # Codable CapturePreset models & built-in presets
├── Astronomy/                      # Offline Julian Date & (Milestone 6) Meeus/SunCalc math
├── Features/Viewfinder/            # SwiftUI live viewfinder & HUD
├── Shared/                         # Thermal monitor, NotificationBag, shared utilities
└── Tests/                          # XCTest pure-logic unit tests
```
