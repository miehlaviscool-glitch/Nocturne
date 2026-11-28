# Nocturne — Pro Astro & Sky Camera for iPhone

**Nocturne** (`com.nocturne.camera`) is a 100% offline, production-grade manual camera, Metal computational frame stacker, and astronomical sky planner for **iOS 17+**. It is written in **Swift 6, SwiftUI, AVFoundation, Metal, Vision, Accelerate/vImage, Core Image, CoreMotion, and CoreLocation**, generated via **XcodeGen**, and built automatically on **GitHub Actions** into an unsigned `.ipa` ready for sideloading with **AltStore**, **SideStore**, or **Sideloadly**.

---

## iOS Hardware Reality Note (No Fake Exposures)

Apple's iPhone camera hardware caps single still-frame exposures at roughly **1 second** (`activeFormat.maxExposureDuration`, shown live in the HUD). Nocturne never fakes long exposures:
- True multi-second and multi-minute astro/sky/water exposures are produced via **real-time O(1)-VRAM Metal GPU frame stacking** (streaming burst frames directly into floating-point GPU accumulators without holding 60 full-resolution images in RAM).
- When manual ISO, shutter, or focus is engaged, Nocturne automatically selects a **physical rear lens** (ultra-wide, wide, or telephoto) rather than a virtual multi-cam device so hardware controls behave deterministically.
- Thermal pressure (`ProcessInfo.thermalState`) is continuously monitored and automatically scales stack counts down when the device gets hot.

---

## Feature Highlights

### Core Pro Camera Engine
- **Physical & Virtual Lens Discovery:** Exposes only the rear lenses physically present on your iPhone (`0.5×`, `1×`, `TELE`, plus `AUTO` multi-cam).
- **Full Manual Controls with Haptic Dials:** ISO, Shutter Speed (up to hardware max), Manual Focus + one-tap **`∞` Infinity Lock**, White Balance (Kelvin + Tint clamped safely to device gains), Exposure Bias (EV), per-parameter Auto/Manual toggles, and tap / long-press **AE/AF Lock**.
- **Pro Formats & 48 MP Support:** HEIF (10-bit), JPEG, **Bayer RAW (DNG)**, **Apple ProRAW (DNG)** when supported, and **RAW+HEIF**, using `supportedMaxPhotoDimensions` (up to 48 MP on supported models).
- **Capture Tools:** Self-timer (`2s` / `5s` / `10s`), Intervalometer, physical **Volume-Button Shutter**, GPS EXIF embedding (`PHPhotoLibrary` add-only), and an **In-App Capture Session Gallery**.

### Pro Viewfinder Aids & Night Vision
- **Live RGB / Luma Histogram** via hardware-accelerated Accelerate/vImage with highlight & shadow clipping warnings.
- **Metal Focus Peaking** (3×3 Sobel GPU edge detection) and **Diagonal Zebra Stripes** (configurable threshold).
- **4× Punch-In Focus Loupe** magnifier with hairline crosshairs.
- **Digital Horizon Level & Tripod Lock Detector** (CoreMotion stillness analyzer displaying `HANDHELD` / `STEADYING` / `TRIPOD`).
- **Composition Grids:** Rule of Thirds, Golden Ratio (`φ`), and Center Crosshair.
- **Red Night-Vision UI Mode:** Converts the entire interface to deep astronomical red and dims screen brightness to preserve dark-adapted night vision.

### Streaming Metal Computational Pipeline
- **Modes:** Mean, Online Median, **Streaming Welford Sigma-Clipped Mean** (rejects satellites & airplane trails in O(1) GPU memory), **Max / Lighten** (star trails, fireworks, light painting), **Comet Fading Trails**, and **Mertens-style HDR Exposure Fusion**.
- **Frame Alignment:** Vision Translational & Homographic registration plus a **custom offline Star-Centroid Rigid 2D Matcher** (sub-pixel peak detection + Kabsch/Procrustes alignment).
- **Calibration & Selection:** Optional "cover the lens" **Dark Frame Subtraction**, isolated **Hot-Pixel Removal**, and **Laplacian Variance Lucky Imaging** (drops blurry seeing frames automatically).
- **16-bit Output:** Saves 16-bit/10-bit HEIF + optional **16-bit TIFF** (plus **H.264 MP4 Timelapse** on Star Trails), with a live evolving stack preview, progress ring, ETA, and early Finish & Save.

### Offline Sky Planner & AR Sky Overlay
- Zero network calls — complete offline **SunCalc + Meeus** solar, lunar, and **Milky Way Galactic Core (`Sagittarius A*`)** ephemeris.
- **Tonight Dashboard:** Best shooting window, 24-hour darkness & altitude timeline, Moon interference score (`0–100`), Sunrise/Sunset, Golden & Blue Hour, Astronomical Dusk/Dawn, Moonrise/Moonset & phase %, and Galactic Core rise/transit/set.
- **Live AR Sky Overlay:** Projects Sun, Moon, Milky Way Core, their sky arcs, and compass cardinal markers onto the live camera viewfinder using CoreLocation heading + CoreMotion attitude.

---

## All 16 Astro & Sky Presets (+ Custom Preset Editor)

Long-press any preset in the carousel (or tap the edit icon) to tweak parameters and **save custom presets**.

| Preset | Lens | Focus | Tripod | Pipeline & Shooting Tips |
|---|---|---|---|---|
| **Moon** | Max Telephoto | `∞` | Recommended | Low ISO (50), fast shutter (`1/500s`) so the sunlit lunar disk never clips. 36-frame burst → Laplacian lucky imaging (keeps sharpest 35%) → translational align → sigma-clip → crater sharpening. Shows live phase & illumination %. |
| **Stars / Astro** | Wide (`1×`) | `∞` | Required | Max hardware shutter (`~1s`), ISO 3200, 4000 K, 30-frame star-centroid aligned sigma-clipped stack + dark frame + hot-pixel removal. Wait for green `TRIPOD` lock. |
| **Milky Way** | Wide (`1×`) | `∞` | Required | 45-frame star-aligned sigma-clip stack + dark frame + dust-lane dehaze/contrast + 16-bit TIFF. Shows live Galactic Core altitude, azimuth, and rise time. |
| **Star Trails** | Wide (`1×`) | `∞` | Required | 120-frame max/lighten stack (with optional **Comet Fading Trails** toggle) + automatic **MP4 timelapse video** saved to Photos. Tap *Finish & Save* anytime. |
| **Sky / Clouds** | Wide (`1×`) | `∞` | Handheld OK | 3-bracket HDR exposure fusion (`-1.5 / 0 / +1.5 EV`) + polarizer-style contrast and atmospheric dehaze. |
| **Golden Hour** | Wide (`1×`) | `∞` | Handheld OK | Warm 6200 K locked WB + 3-bracket HDR (`-2 / 0 / +1.5 EV`) to protect the sun disc + live golden-hour countdown. |
| **Blue Hour** | Wide (`1×`) | `∞` | Handheld OK | Cool 4200 K WB + 8-frame homographic mean stack for clean twilight noise + live blue-hour countdown. |
| **Night City** | Wide (`1×`) | Auto | Handheld OK | 10-frame homographic sigma-clipped stack at `-0.7 EV` to protect neon signs & streetlights. |
| **Aurora** | Wide (`1×`) | `∞` | Required | Fast 4-frame (~1–4s equiv.) stack at 3600 K WB so rapid green/magenta curtains stay crisp instead of smearing. |
| **Lightning** | Wide (`1×`) | `∞` | Required | Tap Shutter to **ARM** continuous frame-differencing — fires automatically the instant a bolt flashes. Shoot from shelter! |
| **Fireworks** | Wide (`1×`) | `∞` | Required | ISO 80, `0.5s`, 16-frame lighten blend to layer multiple firework bursts; tap *Finish & Save* before smoke builds. |
| **Light Trails** | Wide (`1×`) | `∞` | Required | 45-frame lighten blend with live trail buildup preview; tap *Finish & Save* when traffic ribbons or light painting looks right. |
| **Silky Water** | Wide (`1×`) | Auto | Required | Simulated ND filter mean stack with selectable **ND4 (8f), ND8 (16f), ND16 (32f), ND64 (60f)** stops. |
| **Meteor Shower** | Ultra-Wide (`0.5×`) | `∞` | Required | 90-frame star-aligned lighten composite with automatic localized streak detection; aim 40–60° away from the radiant. |
| **Eclipse** | Max Telephoto | `∞` | Required | **SOLAR FILTER REQUIRED** mandatory safety warning + 5-bracket (`-3 / -1.5 / 0 / +1.5 / +3 EV`) HDR sequence + 16-bit TIFF. Remove filter ONLY during 100% totality! |
| **ISS / Satellite** | Wide (`1×`) | `∞` | Required | 15-frame lighten trail stack with an on-screen dashed pass trajectory alignment reticle. |

---

## Building & Downloading `Nocturne.ipa` (No Mac Needed)

Every push to `main`, pull request, manual `workflow_dispatch`, or `v*` tag triggers [`.github/workflows/build.yml`](.github/workflows/build.yml) on GitHub macOS runners:

1. Open the **Actions** tab → **Build & Test Nocturne (iOS)** → pick the latest green run and download the **`Nocturne-ipa`** artifact (unzip to get `Nocturne.ipa`).
2. Or open the repository's **Releases** page to download `Nocturne.ipa` directly from any tagged release (`v1.0.0`, etc.).
3. **AltStore / SideStore Auto-Update Source:** Each tagged GitHub Release also attaches **`altstore-source.json`**. Copy its direct release asset URL and add it in AltStore/SideStore under **Sources → `+`** for one-tap updates.

---

## Sideloading on iPhone

Nocturne uses **no paid-developer-only entitlements** (no iCloud, App Groups, Push, or HealthKit), so it works with both free and paid Apple IDs.

### SideStore / AltStore (Recommended)
1. Download `Nocturne.ipa` onto your iPhone (or add the release `altstore-source.json` URL as a Source).
2. Open **SideStore** or **AltStore** → **My Apps** → **`+`** → select `Nocturne.ipa`.
3. On iPhone: **Settings → General → VPN & Device Management** → trust your Apple ID developer certificate.

### Sideloadly (Windows / macOS)
1. Connect your iPhone via USB and open **Sideloadly**.
2. Drag `Nocturne.ipa` into Sideloadly, enter your Apple ID, and click **Start**.
3. Trust your certificate in **Settings → General → VPN & Device Management**.

### Free Apple ID 7-Day Signing Limit
- Apple restricts apps signed with a **free Apple ID** to **7 days** (and a maximum of 3 active sideloaded apps per iPhone).
- **SideStore / AltStore** can refresh Nocturne automatically over Wi-Fi / WireGuard before the 7 days expire; **Sideloadly** requires re-signing once a week.
- A paid Apple Developer account (\$99/year) extends signing to 1 year.

---

## Repository Architecture

```text
.
├── .github/workflows/build.yml     # CI: simulator unit tests, unsigned IPA archive, v* Releases + AltStore JSON
├── project.yml                     # XcodeGen project definition (never commit hand-written .pbxproj)
├── scripts/
│   └── generate_altstore_source.py # Builds altstore-source.json with byte size & SHA-256 on tags
├── App/                            # NocturneApp entry point, Info.plist, Assets & 1024px AppIcon
├── Camera/                         # AVFoundation CameraEngine, manual controls, RAW/ProRAW, Photos saver, volume shutter
├── Processing/                     # Metal compute shaders, O(1) GPU stacker, Vision/star alignment, lucky imaging, timelapse
├── Presets/                        # Codable CapturePreset, all 16 built-in sky/astro presets, custom PresetStore
├── Astronomy/                      # Offline JulianDate & SunCalc/Meeus solar, lunar, galactic core ephemeris
├── Features/
│   ├── Viewfinder/                 # ViewfinderView, haptic ProControlDial, ManualControlsDrawer, Aids, Presets, Stack overlay
│   ├── Planner/                    # Tonight SkyPlannerView & live ARSkyOverlayView
│   ├── Gallery/                    # SessionGalleryStore & SessionGalleryView
│   ├── Settings/                   # SettingsView
│   └── Onboarding/                 # 3-screen Astro & Moon field guide + permissions
├── Shared/                         # AppSettings, NocturneTheme, MotionStabilityMonitor, ThermalMonitor, DeviceStatus, Haptics
└── Tests/                          # XCTest suite (astronomy math, stacking math, presets, alignment, settings, gallery)
```
