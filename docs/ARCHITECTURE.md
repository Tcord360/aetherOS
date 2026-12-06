# AetherOS architecture

AetherOS is an Arch Linux–based distribution built with **archiso**, using **KDE Plasma 6.8
(Wayland-only)** as the desktop, a pinned **KWin glass effect** for real-time refraction, and a
set of **double-click runners** that make `.exe`, `.apk`, `.dmg` and `.AppImage` files do the
right thing.

This document explains *why* each piece was chosen and *how* it works, including where the
open-source stack stops (macOS GUI apps, Android on NVIDIA, anti-cheat games).

---

## 1. Base distribution: Arch Linux + archiso

- **Fresh graphics stack.** Plasma 6.8 (released 14 October 2026) dropped the X11 session and
  ships Wayland-only KWin with commit-timing and other Wayland improvements. Mesa, kernels and the
  NVIDIA 590 open modules reach Arch within days. Fixes for fractional scaling, explicit sync and
  VRR don't wait for a point release.
- **Everything except the installer is in the official repos.** Arch builds `wine`/`wine-staging`
  as pure WoW64, so 32-bit Windows apps run without a 32-bit userland. `umu-launcher` is in
  `[multilib]` and `waydroid` is in `[extra]`. Per the Arch Wiki, the `linux`, `linux-lts` and
  `linux-zen` kernels include binder. Only Calamares (plus optional Darling and Snap) needs the AUR.
- **archiso is small and scriptable.** A profile is a package list, an overlay directory and
  boot-loader configs. archiso is maintained by Arch itself, produces hybrid BIOS+UEFI images and
  honours `SOURCE_DATE_EPOCH`.
- **Reproducible despite rolling.** Three pins make builds reproducible:
  - the Arch Linux Archive snapshot date in `build.conf`
  - AUR git commits in `pkgs/aur.lock`
  - the glass effect commit
  Two builds from the same three pins install the same package set.
- **The installer path is proven.** EndeavourOS, CachyOS and Manjaro use Calamares on an Arch
  base.

**Trade-offs we accept:**
- Rolling updates can break things. Mitigations:
  - a snapshot-pinned ISO
  - an LTS kernel in the boot menu
  - automatic glass rebuilds after KWin upgrades (§3.5)
- We maintain a small set of our own packages.

**Why not Fedora or Debian?** Fedora Kinoite is excellent, but its image-based model makes
compositor plugins and kernel-module work (binder, NVIDIA) harder to ship. Debian stable's KWin and
Mesa are too old for this graphics work.

---

## 2. Stack overview

```mermaid
flowchart TB
  HW["Hardware / VM GPU<br/>Intel · AMD · NVIDIA · virtio-gpu · VMSVGA · Hyper-V"]
  K["Kernel: linux-zen (default) · linux-lts (fallback)<br/>binder/binderfs · DRM/KMS · nvidia-open-dkms (Turing+)"]
  GL["Mesa: radeonsi · iris · NVK/nouveau · virgl · svga · llvmpipe<br/>or NVIDIA 590 open modules"]
  KW["KWin 6.8 (Wayland-only)<br/>fractional scaling (wp-fractional-scale-v1) · explicit sync · XWayland"]
  FX["Effects: Glass (C++, pinned) · AetherSpring (JS) · Magic Lamp · Sliding Popups"]
  SH["Plasma shell: top bar (global menu, tray, clock) + floating dock (fit-to-content, dodge windows)"]
  APPS["Apps: Wayland native · XWayland · Waydroid windows · Wine/Proton via XWayland · Flatpak"]
  T["aether-glass-tuner (user service)<br/>GPU class + UPower + power-profiles → tier"]
  G["aether-gfx-detect (boot)<br/>safe graphics, VM cursor quirks → /run/aether/session.env"]
  HW --> K --> GL --> KW --> FX --> SH --> APPS
  G --> KW
  T -- D-Bus: load/unload/reconfigure --> FX
```

| Layer | Component | Notes |
|---|---|---|
| Login | Plasma Login Manager | Ships in Arch's `plasma` group (6.8). The live ISO autologins `liveuser`. |
| Session env | `/etc/xdg/plasma-workspace/env/10-aether.sh` | Plasma's own env-script hook. It imports `/run/aether/session.env` before KWin starts. |
| Window manager | KWin 6.8 | Wayland only. X11 apps run through XWayland. |
| Window controls | Breeze decoration with buttons on the left (`ButtonsOnLeft=XIA`) | macOS-style close, minimise and maximise placement. |
| Top bar | Kickoff · Global Menu · spacer · System Tray · Clock | Defined in the look-and-feel package's `org.kde.plasma.desktop-layout.js`. |
| Dock | **AetherOS Dock** (`org.aetheros.dock`) in a floating, fit-to-content panel that dodges windows | Pinned + running apps, spring magnification, built-in Trash (§3.7). Latte Dock is unmaintained. |
| Fonts | Inter (UI), JetBrains Mono (fixed) | |
| Animations | AetherSpring (open/close), Magic Lamp (minimise), Sliding Popups | See §3.6. |

---

## 3. Liquid Glass

### 3.1 Where it has to live

On Wayland a client cannot read the pixels behind its own window. Only the compositor can.
Real-time refraction of the backdrop therefore has to be a **KWin effect**, running inside the
compositing pass.

AetherOS packages **kwin-effects-glass** (`aether-glass`), pinned to commit `a589608` from
3 December 2026. It is a maintained fork of KWin's own blur effect, which already contains the
hard parts:
- tracking damage
- copying backdrops
- dual-Kawase blur
- handling the KDE blur protocol

The fork adds:
- Snell's-law refraction with RGB dispersion
- rim specular and edge lighting
- rounded corners
- force-blur rules
- a cheap wallpaper-sampled mode

The fork's build already targets Plasma 6.8. Better Blur DX, which also has refraction, is a
drop-in alternative: swap the source in `pkgs/aether-glass/PKGBUILD`.

### 3.2 Which surfaces get glass

There are two ways a surface opts in:

1. **It asks for blur** via the `org_kde_kwin_blur` Wayland protocol. Plasma panels, menus,
   tooltips, Konsole and Dolphin (with translucent themes) do this.
2. **Force-blur rules** in `[Effect-blurplus]`: `BlurDocks`, `BlurMenus`, and window-class lists.

### 3.3 Per-frame pipeline

The pipeline runs only for regions KWin is repainting anyway.

```mermaid
flowchart LR
  A["damaged region under a glass surface"] --> B["copy composited backdrop<br/>(+ margin for refraction)"]
  B --> C["dual-Kawase blur<br/>N down + N up passes"]
  C --> D["glass composite shader<br/>SDF bevel → normal → refract → disperse → rim → vibrancy → dither"]
  D --> E["window/panel contents drawn on top"]
  F["frost tier: cached blurred wallpaper"] -.replaces B+C.-> D
```

The composite step is reproduced in plain, commented GLSL in
[`glass-reference.frag`](glass-reference.frag). `tests/lint.sh` compiles it, and
`tests/render_glass_preview.py` renders it headless on Mesa llvmpipe. The resulting images are
[`glass-reference-preview.png`](glass-reference-preview.png) and the before/after
[`glass-refraction-compare.png`](glass-refraction-compare.png).

The math, step by step:

| Step | What it computes | Config key (in `kwinrc [Effect-blurplus]`) |
|---|---|---|
| Shape | Signed distance `d(p)` to a rounded rectangle; ~1 px anti-aliased coverage | `TopCornerRadius`, `DockCornerRadius`, `MenuCornerRadius` |
| Lens profile | Inside a bevel band of width `w`, the slope rises towards the rim (flat top in the middle) | `RefractionEdgeSize` × 10 = `w` px |
| Normal | Gradient of `d` by central differences, tilted by the slope: `n = normalize(vec3(∇d·slope, 1))` | `RefractionNormalPow` |
| Refraction | `refract(view, n, 1/IOR)` with `IOR = 1 + RefractionStrength/20`. The in-plane part of the bent ray offsets the backdrop lookup | `RefractionStrength`, `RefractionOffsetStrength` |
| Dispersion | Red and blue are sampled at slightly different offsets along the same direction | `RefractionRGBFringing` |
| Rim light | Highlight where the edge normal faces a virtual light, inside a rim width, plus a Fresnel-like term on steep slopes | `RimSpecular`, `RimSpecularScale`, `RimWidth` |
| Material | Saturation boost ("vibrancy"), optional tint, and noise dither against 8-bit banding | `Saturation`, `TintColor`, `NoiseStrength` |

### 3.4 Quality tiers and VM vs bare metal

`aether-glass-tuner` is a small bash daemon running as a systemd user service. It decides a tier
from two inputs:
- **what KWin is actually rendering with**, read from `supportInformation` (`Driver:`,
  `OpenGL renderer string:`, `Virtual Machine:`)
- **the power state**, from UPower `OnBattery`, the battery percentage, and the power-profiles
  `ActiveProfile`

It then applies the tier live over D-Bus (`org.kde.kwin.Effects.loadEffect` / `unloadEffect` /
`reconfigureEffect`).

| Tier | When | What runs | Relative GPU cost |
|---|---|---|---|
| **liquid** | Real GPU on AC power | Live backdrop + blur (strength 7) + refraction at IOR 1.4, 24 px bevel, dispersion + rim specular | Highest, but only on repaint |
| **frost** | On battery, `power-saver` profile, or VM 3D (`Virgl`, `VMware (SVGA3D)`, `VirtualBox`) | `FakeBlur`: the wallpaper is blurred once and cached. Lighter refraction and rim, no dispersion, animations at 0.8× | Low: no per-frame backdrop copies or blur passes |
| **tint** | llvmpipe/softpipe/SwiftShader, QPainter (`aether.safegfx=1`), battery < 15% | Glass and blur unloaded, panels switched to opaque, animations at 0.5× | ~0 |

- **Pinning a tier.** Run `aether-glass-tuner --set liquid|frost|tint|auto`, or boot with
  `aether.glass=<tier>`. A pinned tier still can't force glass onto a software renderer.
- **Testing the selection.** The tier logic was run against mocked KWin and UPower output for
  eight hardware/power scenarios (see `docs/TESTING.md`).

**Low idle cost** comes from three properties:
1. KWin repaints only damaged regions, so a static desktop runs no glass passes at all.
2. The tuner sleeps in `gdbus monitor` and wakes only on power signals, plus a 10-minute
   safety tick.
3. The `frost` tier removes the per-frame backdrop copy and blur passes, which are the expensive
   part.

The usual idle-power killers are animated wallpapers and constantly updating widgets. Don't ship
them by default. `tests/verify-guest.sh` measures `kwin_wayland` idle CPU.

### 3.5 Failure behaviour: never crash, degrade

| Failure | What happens |
|---|---|
| **KWin upgraded; plugin ABI no longer matches** | KWin refuses to load a mismatched plugin. It does not crash. `aether-glass-tuner` sees `loadEffect glass` fail, enables stock Blur and shows a notification. Meanwhile the pacman hook `90-aether-glass-kwin.hook` sets a flag, `aether-glass-rebuild.path` starts `aether-glass-rebuild`, and the rebuild proceeds like DKMS: it waits for pacman's lock, builds `/usr/src/aether-glass` offline as `nobody` with makepkg, then runs `pacman -U`. A failed build parks the flag so it can't loop. |
| No usable GPU (VM without 3D, broken driver) | KWin falls back to llvmpipe and the tuner picks **tint**. |
| GPU driver hangs at boot | The **Safe graphics** boot entry adds `nomodeset aether.safegfx=1`. That uses simpledrm with KWin's QPainter compositor and no glass. |
| NVIDIA GTX 10xx or older (unsupported by the 590 driver) | The **nouveau** boot entry blacklists `nvidia*` and loads nouveau. |

### 3.6 Spring physics: what's real and what's approximated

- **Window open/close (AetherSpring).** This is a JavaScript KWin effect derived from KWin's Scale
  effect. KWin's scripted-effect API only accepts `QEasingCurve` presets, so a numerical spring
  integrator isn't possible in JS. It uses `OutBack`, which overshoots once and settles, like an
  underdamped spring with damping ratio around 0.7. Scaling goes from 0.92 to 1.0 over 300 ms, so
  the visible overshoot is under 1%. Opacity has its own shorter, non-overshooting curve.
- **Minimise** uses KWin's Magic Lamp. **Popups** use Sliding Popups.
- **Real mass-spring dynamics** exist in KWin's Wobbly Windows. It's off by default, because
  macOS doesn't wobble.
- **Roadmap:** a C++ AetherSpring that integrates `x'' = −k(x−1) − c·x'` per frame inside
  `prePaintWindow`, so that interrupting an animation keeps its velocity.

### 3.7 The magnifying dock

`org.aetheros.dock` is a QML plasmoid built on KDE's own `TaskManager.TasksModel`. It shares the
data model of Plasma's task manager:
- Launchers turn into their running window in place.
- Windows are grouped by application. Clicking a group cycles through its windows, starting with
  the most recently used.
- Window rectangles are published to KWin, so Magic Lamp minimises into the right icon.

- **Magnification** (`contents/ui/magnify.js`, unit-tested in `tests/test_dock_magnify.js`):
  - Each icon's target scale is `1 + (zoom − 1)·exp(−d²/2σ²)`, where `d` is its distance from the
    pointer in icon widths, measured on the *resting* layout so targets can't feed back into
    themselves.
  - The row is laid out so that the point under the pointer stays under the pointer.
  - The ends of the dock are continuous, with no jumps.
- **Physics:** each icon's scale is driven by Qt Quick's `SpringAnimation` (stiffness 4.5,
  damping 0.38). That's a real damped spring: changing direction mid-motion keeps velocity.
  Starting apps bounce.
- **Why icons zoom inside the plate:** a Plasma panel can't draw outside its own window. Hiding
  the panel background so icons can overflow would also switch off KWin's blur for the panel, and
  with it the Liquid Glass. So the dock plate is a little taller than the resting icons, and icons
  grow upward into that headroom.
- **No resize while hovering:** the applet reserves the extra width the row can grow by at full
  magnification (the integral of the falloff), so the panel never resizes during hover.
- **Settings:** right-click → *Dock Settings…*, or the setup wizard:
  - magnification on/off and amount
  - trash
  - bounce
  - click-to-minimise
  - (in the wizard) dock size and auto-hide

### 3.8 First-login setup (*AetherOS Setup*)

`aether-setup` is a PySide6 + QML app, styled by Plasma's own Qt Quick style. It starts once per
user via `/etc/xdg/autostart`, and can be reopened from the menu.

| Step | What it does |
|---|---|
| Welcome | Short introduction |
| Appearance | `plasma-apply-colorscheme BreezeLight/BreezeDark`, `--accent-color` |
| Liquid Glass | Automatic / Always full / Light / Off → `aether-glass-tuner --set …` |
| Dock | Interactive preview that uses the dock's own `magnify.js` and spring. Changes are applied live through `org.kde.PlasmaShell.evaluateScript` (debounced) |
| Apps | Optional pre-setup: `aether-open-exe --prepare` (Wine prefix), the polkit Waydroid helper (`init`), a Flathub user remote |
| All set | Tips, Discover |

On the live ISO the wizard shows only **Try AetherOS / Install AetherOS**.

`tests/test_setup.py` loads the real QML headless in dry-run mode, walks every page, and checks
the exact commands each choice would run.

---

## 4. Double-click runners

All four runners share `aether-runner-lib.sh`:
- **Logging:** a per-run log at `~/.local/state/aether/logs/`, a `latest-<runner>.log` symlink, and
  a journald copy tagged `aether-<runner>`.
- **UI:** kdialog, then zenity, then the TTY.
- **Error dialogs:** every error dialog has a **Show Log** button.
- **Locking:** one-time setup steps run under `flock`.

Binary formats are parsed by `aether-inspect`, which uses only the Python stdlib. It handles PE,
Android binary XML, Mach-O (thin and fat), app bundles, AppImage headers, and pbzx payloads. It is
unit-tested against synthetic binaries and real downloads.

### 4.1 `.exe` / `.msi`: Wine or GE-Proton

```
inspect PE ─► reject DLL / ARM64 / 16-bit NE (pure WoW64 can't run Win16) / DOS (→ DOSBox if installed)
          ─► runner: explicit right-click choice > remembered choice >
                     Proton-GE if the exe imports d3d9/10/11/12 or vulkan-1 (games) > Wine
          ─► prefix ~/.local/share/aether/{wine,proton}/default   (or apps/<slug>-<hash> when isolated)
          ─► [flock] first run: wineboot --init  |  umu-run ""  (downloads GE-Proton + Steam Runtime, ~1 GB)
          ─► offer missing runtimes from the PE import table (vcrun2022, vcrun20xx, d3dx9, xact, vb6run, dxvk)
             via winetricks / `umu-run winetricks` — asked once, never silently downloaded
          ─► launch in the exe's directory; exit ≠ 0 within 15 s → dialog with targeted hints + log tail
```

- Installers that create Start-menu shortcuts appear in the Plasma menu through Wine's own
  menu builder.
- The right-click menu (Dolphin service menu) offers: Run with Wine, Run with Proton-GE, separate
  environment, install runtimes, and winecfg.
- **Lutris** is included as a GUI for people who want to manage many prefixes. The runner doesn't
  depend on it.

### 4.2 `.apk` / `.xapk` / `.apks`: Waydroid

Waydroid's stock handler (`waydroid app install %f`) only logs "WayDroid session is stopped" when
Android isn't running. `aether-open-apk` waits on **real readiness signals** instead:

1. Inspect the package: ID, ABIs, and splits. Warn on ARM-only apps, which need libndk or
   libhoudini (not bundled).
2. Check the kernel has binder (`/proc/filesystems` or `/dev/binderfs`). Log a note if it's the
   Rust binder (Linux ≥ 6.18), which has had Waydroid regressions.
3. `waydroid-container.service` must be active. `pkexec aether-waydroid-root start-container`
   starts it; polkit allows local active wheel users without a password.
4. Not initialised yet? Ask once, then `pkexec … init`. This downloads the images and sets
   `persist.waydroid.multi_windows=true` so each app gets its own window. It also enables
   SwiftShader rendering on NVIDIA or render-node-less systems.
5. `waydroid session start`, detached, waiting for `Session: RUNNING`.
6. Poll `waydroid prop get sys.boot_completed` until it returns `1`.
7. Install. Single APKs use `waydroid app install`; bundles use `adb install-multiple` plus an OBB
   push. Then **verify** with `waydroid app list`.
8. `waydroid app launch <package>`.

Steps 3–6 hold a lock, so two double-clicks can't race the boot.

### 4.3 `.dmg` / `.app`: honest macOS handling

```
7-Zip extracts read-only to ~/.cache/aether/dmg/<hash>/   (HFS+/APFS; zlib/bzip2/LZFSE/XZ; no root, no FUSE)
  · exit 2 caused only by "Dangerous link path was ignored" (the Applications → /Applications alias) = OK
  · xattr noise (file:com.apple.*) excluded; encrypted images → clear message
inspect: every .app → Info.plist + Mach-O load commands → class:
  gui-cocoa (AppKit/SwiftUI/Metal…)  electron  qt  cli ; plus .pkg, fonts, Linux/Windows builds inside
offer: Find on Flathub (Discover search) · Run with Darling (x86_64 CLI only, if installed) ·
       open bundled Linux build · run bundled Windows build · unpack .pkg (pbzx/cpio, scripts never run) ·
       install fonts · show contents · "Why can't this run?" (macOS VM + licence note)
```

The pipeline was tested end-to-end on a real app (Rectangle 0.85): it extracted the DMG,
classified the app as `gui-cocoa` (fat x86_64+arm64, AppKit+Carbon, Sparkle), and offered the
Flathub search.

Darling runs many x86_64 command-line tools and can't run arm64-only binaries. Its GUI support is
experimental. It's built only with `ENABLE_DARLING=1` (~1–2 h compile).

### 4.4 `.AppImage`

The runner:
1. Checks ELF + AppImage magic and the CPU architecture.
2. On first open, asks **Add to Applications** / **Open once** / **Always just open**, and
   remembers the answer per SHA-256.
3. **Add to Applications** moves the file to `~/Applications`, extracts its `.desktop` file and
   icon, and writes a menu entry.
4. Copies the file out of `noexec` mounts.
5. Uses FUSE when available, otherwise `APPIMAGE_EXTRACT_AND_RUN=1`.
6. Retries once with extract-and-run on libfuse errors.
7. Explains glibc and missing-library failures.

### 4.5 Linux package formats

- **pacman** — native packages.
- **Flatpak** — `aether-firstboot` adds Flathub once the network is up, and retries every boot
  until it succeeds. Discover has a Flatpak backend.
- **AppImage** — see above. `fuse2` and `fuse3` are both installed.
- **Snap** — optional (`ENABLE_SNAP=1`): `snapd` from the AUR, `snapd.socket` and
  `snapd.apparmor`, plus the AppArmor LSM on the kernel command line of both the live ISO and the
  installed system.

### 4.6 Security notes

- `.exe` files and AppImages are arbitrary code. The AppImage dialog says so. Wine is **not** a
  sandbox; offer Bottles (Flatpak) to people who want one.
- Privileged steps go through one fixed-verb helper (`aether-waydroid-root`). It runs via pkexec
  and never takes paths or free-form input from the caller.
- DMG extraction relies on 7-Zip's dangerous-link protection. `.pkg` payloads are unpacked for
  inspection only; their install scripts are never executed.

---

## 5. Build and installation flow

```mermaid
flowchart LR
  subgraph build ["./container-build.sh (archlinux:base-devel, --privileged)"]
    S["sync container to snapshot"] --> AUR["makepkg pinned AUR: ckbcomp, calamares (+darling-git, snapd)"]
    AUR --> L["makepkg aether-glass (C++), aether-runners, aether-desktop, aether-calamares-config"]
    L --> R["repo-add work/repo/aether.db"]
    R --> M["mkarchiso → out/aetheros-YYYY.MM.DD-x86_64.iso (+ .sha256)"]
  end
  M --> Live["Live session: aether-live-setup creates liveuser, autologin, installer icon"]
  Live --> Cal["Calamares: partition (btrfs + @, @home, @cache, @log, @waydroid) → unpackfs (pristine squashfs)
  → kernels into /boot → mkinitcpio -P → users → services → post-install cleanup → GRUB (BIOS or UEFI)"]
```

- **What the installed system inherits:**
  - all `aether-*` packages (pacman-tracked)
  - the pacman config with `[multilib]`
  - zram swap
  - the Plasma defaults
- **What it does not inherit** (removed by `post-install.sh`):
  - the live user, autologin, the tmpfs keyring, and the installer
  - NVIDIA drivers when there's no NVIDIA GPU
  - VM guest tools for other hypervisors
- **Updates to `aether-*` packages:** host `work/repo` and set `AETHER_REPO_URL`. That adds
  `[aetheros]` to installed systems.

---

## 6. Limitations, stated plainly

- **macOS GUI apps (Cocoa, SwiftUI, Metal) don't run.** The DMG flow explains why and offers
  alternatives. Apple's licence permits macOS VMs only on Apple hardware.
- **Waydroid** has the following limits:
  - No GPU acceleration on NVIDIA's driver; it falls back to SwiftShader.
  - No Google Play in the default VANILLA image.
  - ARM-only apps need a translation layer that isn't bundled.
  - Linux ≥ 6.18 kernels may use the Rust binder driver, which has had Waydroid regressions.
    `linux-lts` is in the boot menu.
- **Games with kernel-level anti-cheat** don't work under Wine or Proton.
- **Secure Boot:** the ISO is unsigned. Disable Secure Boot, or enrol your own keys with `sbctl`
  after installing.
- **The glass effect depends on KWin's internal effect API.** Every Plasma release needs a rebuild
  (automated, but it needs `base-devel` installed: about 400 MB). A major KWin refactor can
  temporarily break the upstream fork; the tuner then keeps you on stock blur.
- **"Liquid Glass" here is a visual approximation** built from open components. It isn't Apple's
  implementation and uses none of Apple's assets.
