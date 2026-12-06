# AetherOS

An Arch Linux–based desktop distribution. It's built with archiso and has a graphical installer
(Calamares). It runs in QEMU/KVM, VirtualBox, VMware and on real PCs and laptops.

The main features:
- **macOS-inspired Plasma 6.8 on Wayland.** A top bar with a global menu, a floating
  **magnifying dock** (icons grow under the pointer on real springs) that moves out of the way of
  windows, and spring-style window animations.
- **A friendly first-login setup.** *AetherOS Setup* walks through appearance, Liquid Glass, the
  dock and Windows/Android/Flathub support in six short steps. On the live USB it asks
  **Try** or **Install**.
- **Real-time "Liquid Glass" surfaces.** Refraction, rim highlights and live backdrop blur in the
  compositor. Quality adapts automatically to the GPU, to running in a VM, and to battery state.
- **Double-click compatibility.** `.exe`/`.msi` open with Wine or GE-Proton, `.apk`/`.xapk`
  install into Waydroid, `.dmg` images are opened and explained honestly, and `.AppImage` files
  run or integrate into the app menu. Every failure shows a clear dialog with a log.
- **All Linux formats.** pacman, Flatpak with Flathub, AppImage, and optionally Snap.

> Start with [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md) (design and rationale) and
> [`docs/TESTING.md`](docs/TESTING.md) (VM flags, verification, bare-metal checklist).

## Get the ISO

Prebuilt ISOs are published under **Releases** by the *Build ISO* GitHub Actions workflow
(`.github/workflows/build-iso.yml`). GitHub caps release files at 2 GiB, so each ISO is split into
parts. Download every `.part` file, then:

```bash
cat aetheros-*.iso.part[0-9][0-9] > aetheros.iso
sha256sum -c aetheros-*.iso.sha256
```

To build a fresh one, open **Actions → Build ISO → Run workflow** (pick `live` or an Arch Linux
Archive date). Every push to `main` that touches more than the docs also triggers a build.

## Quick start (build it yourself)

```bash
./build.sh lint                     # static checks; any Linux, no root
./container-build.sh                # full build in an Arch container (podman or docker)
tests/run-vm.sh out/aetheros-*.iso  # boot it in QEMU/KVM (UEFI + VirGL)
```

To build on an Arch host without a container, upgrade the host first so the glass plugin matches
the ISO's KWin: `sudo pacman -Syu && sudo ARCH_SNAPSHOT=live ./build.sh`.

## Repository layout

```
build.sh  container-build.sh  build.conf  lib/common.sh     build pipeline
pkgs/
  aur.lock                    pinned AUR commits (ckbcomp, calamares; optional darling-git, snapd)
  aether-glass/PKGBUILD       ⚙ kwin-effects-glass @ a589608 + DKMS-style rebuilder
  aether-runners/PKGBUILD     double-click handlers
  aether-desktop/PKGBUILD     Plasma layout, magnifying dock, AetherSpring, glass tuner, gfx detection
  aether-setup/PKGBUILD       first-login wizard (PySide6 + QML)
  aether-calamares-config/    installer config (removed after install)
src/
  runners/   bin/aether-open-{exe,apk,dmg,appimage}, libexec/aether-inspect (PE/APK/Mach-O parsers),
             aether-runner-lib.sh, aether-waydroid-root (pkexec helper), .desktop, MIME XML,
             mimeapps.list, Dolphin service menus, polkit policy + rules
  desktop/   /etc/xdg/kwinrc + kdeglobals, look-and-feel layout.js, AetherSpring KWin effect,
             aether-glass-tuner + user unit, aether-gfx-detect, aether-firstboot, Plasma env hook
  dock/      org.aetheros.dock plasmoid: main.qml, DockItem.qml, magnify.js (tested math), settings page
  setup/     aether_setup.py backend + qml/ pages, launcher, menu + autostart entries
  glass/     aether-glass-rebuild, pacman hook, .path/.service, offline rebuild PKGBUILD
  calamares/ settings.conf, modules/*.conf, branding, install-kernels.sh, post-install.sh
profile/     archiso profile: profiledef.sh, packages.x86_64, pacman.conf.in, airootfs-links.txt, efiboot/, syslinux/,
             airootfs/ (live user setup, autologin, mkinitcpio, mirrors, services)
tests/       lint.sh, test_inspect.py, test_dock_magnify.js, test_setup.py, run-vm.sh,
             vbox-create.sh, verify-guest.sh, render_glass_preview.py, render_dock_preview.py
docs/        ARCHITECTURE.md, TESTING.md, glass-reference.frag (+ rendered previews)
```

## What is compiled from source vs. installed prebuilt

| Component | Source | Notes |
|---|---|---|
| Kernel, Mesa, Plasma/KWin, Wine, umu-launcher, Waydroid, 7-Zip, Flatpak, NVIDIA open modules | **Arch repos, prebuilt** (snapshot-pinned) | `nvidia-open-dkms` compiles its kernel module during the ISO build (DKMS) |
| `aether-glass` (kwin-effects-glass) | **⚙ compiled**: C++/Qt6, ~1 min | Rebuilt automatically on installed systems after every KWin upgrade |
| Calamares 3.4.2, ckbcomp | **⚙ compiled from AUR**, pinned commits | ~5–10 min |
| Darling (`ENABLE_DARLING=1`) | **⚙ compiled from AUR** (`darling-git`) | ~1–2 h, ~16 GB RAM. Off by default |
| snapd (`ENABLE_SNAP=1`) | **⚙ compiled from AUR** | Also enables AppArmor on the kernel command line |
| `aether-runners`, `aether-desktop` (incl. dock), `aether-setup`, `aether-calamares-config` | This repo | Shell, Python, QML/JS and config. Nothing to compile |
| GE-Proton, Steam Linux Runtime, Waydroid Android images | **Downloaded on first use** | Asked for, with progress shown. Never silent |

## Configuration (`build.conf`, overridable from the environment)

| Variable | Default | Meaning |
|---|---|---|
| `ARCH_SNAPSHOT` | `2026/12/01` | Arch Linux Archive date, or `live` |
| `ENABLE_NVIDIA` | `1` | `nvidia-open-dkms` (RTX 20 / GTX 16 and newer). Older cards use the nouveau boot entry |
| `ENABLE_DARLING` | `0` | Build Darling (macOS CLI tools) |
| `ENABLE_SNAP` | `0` | snapd + AppArmor |
| `ENABLE_LUTRIS` | `1` | Lutris GUI |
| `AETHER_GLASS_COMMIT` | `a589608…` | kwin-effects-glass revision |
| `AETHER_REPO_URL` | empty | Where you host `work/repo`, for aether-* updates on installed systems |

## Day-to-day commands on an installed system

```bash
aether-glass-tuner --status            # which glass tier and why
aether-glass-tuner --set frost         # pin a tier (liquid | frost | tint | auto)
sudo aether-glass-rebuild --force      # rebuild the glass plugin for the current KWin
aether-open-exe --runner=proton game.exe   # same as right-click → Windows App → Run with Proton-GE
ls ~/.local/state/aether/logs/         # one log per double-click; latest-<runner>.log symlinks
```

Boot-menu switches:

| Switch | Effect |
|---|---|
| `aether.safegfx=1` | Software compositing |
| `aether.gpu=nouveau` | Use nouveau instead of the NVIDIA driver |
| `aether.glass=<tier>` | Pin the glass tier |

## Limitations

- **Native macOS GUI apps don't run.** The `.dmg` handler says so, and offers Flathub
  alternatives, Darling for command-line tools, and notes on macOS VMs.
- **Waydroid has known gaps:**
  - No GPU acceleration on NVIDIA's driver (falls back to software rendering).
  - No Google Play in the default image.
  - ARM-only apps need a translation layer that isn't bundled.
- **No kernel-level anti-cheat** under Wine or Proton.
- **Unsigned ISO:** disable Secure Boot, or sign with `sbctl` after installing.
- The full list is in ARCHITECTURE.md §6.

## Licensing and naming

AetherOS's own code is GPL-3.0-or-later (SPDX headers in each file). Add a `COPYING` file before
publishing. Upstream components keep their licences: kwin-effects-glass is GPL-3.0, and
AetherSpring is derived from KWin's GPL-2.0-or-later Scale effect.

"AetherOS" is a placeholder name; check trademarks before using it publicly. No Apple artwork,
icons or fonts are used. The "glass" look is built entirely from open components.
