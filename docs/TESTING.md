# Testing AetherOS: VMs first, then bare metal

Test the ISO in the following order. Each stage catches a different class of bug:

1. Static checks: `./build.sh lint`. Runs on any Linux, with no root.
2. QEMU/KVM, three graphics presets: the GPU, fallback and BIOS paths.
3. VirtualBox and VMware: the SVGA3D path and cursor quirks.
4. Install into a VM and reboot: tests Calamares and the bootloader.
5. Bare metal from USB: drivers, power and suspend.

---

## 0. Static checks (before every build)

```bash
./build.sh lint          # ShellCheck, desktop-file-validate, xmllint, YAML/JSON, node --check,
                         # glslangValidator, inspector unit tests, package-list sanity
AETHER_FIXTURES=~/aether-fixtures python3 tests/test_inspect.py -v   # + real binaries (optional)
```

To run the fixture tests, put real files in `~/aether-fixtures/`:

| Subdirectory | What to put there |
|---|---|
| `apk/` | Any `.apk` |
| `macho/` | Any macOS binary |
| `dmg/out/` | Any extracted `.dmg` |

---

## 1. Build

**On GitHub (no local setup):** push to `main`, or run **Actions → Build ISO → Run workflow**. The
ISO appears under Releases, split into parts below 2 GiB, after about 60–90 minutes.

**Locally:**

```bash
./container-build.sh                 # → out/aetheros-YYYY.MM.DD-x86_64.iso + .sha256
ENABLE_DARLING=1 ./container-build.sh   # optional components; see build.conf
```

| Requirement | Amount |
|---|---|
| Free disk | ~25 GB |
| RAM | 8 GB (16 GB with Darling) |
| Time | 20–60 min |

---

## 2. QEMU/KVM

Host packages:

| Distro | Packages |
|---|---|
| Arch | `qemu-full edk2-ovmf` |
| Debian/Ubuntu | `qemu-system-x86 qemu-utils ovmf` |
| Fedora | `qemu-kvm edk2-ovmf` |

Your user needs access to `/dev/kvm`.

```bash
tests/run-vm.sh out/aetheros-*.iso                          # UEFI + VirGL (default)
tests/run-vm.sh --preset uefi-sw out/aetheros-*.iso         # UEFI, no 3D  → llvmpipe fallback
tests/run-vm.sh --preset bios out/aetheros-*.iso            # SeaBIOS → syslinux path
tests/run-vm.sh --preset uefi-venus out/aetheros-*.iso      # Vulkan in guest (QEMU ≥ 9.2, host virglrenderer w/ Venus)
```

The script prints the exact command it runs. The default preset expands to:

```bash
qemu-system-x86_64 -machine q35 -enable-kvm -cpu host -m 6G -smp 4 \
  -drive if=pflash,format=raw,readonly=on,file=/usr/share/edk2/x64/OVMF_CODE.4m.fd \
  -drive if=pflash,format=raw,file=$HOME/.local/state/aetheros-vm/OVMF_VARS.fd \
  -device virtio-vga-gl -display gtk,gl=on \
  -device qemu-xhci -device usb-tablet \
  -nic user,model=virtio-net-pci,hostfwd=tcp:127.0.0.1:2222-:22 \
  -device virtio-serial -chardev socket,path=$HOME/.local/state/aetheros-vm/qga.sock,server=on,wait=off,id=qga0 \
  -device virtserialport,chardev=qga0,name=org.qemu.guest_agent.0 \
  -audiodev pipewire,id=snd0 -device ich9-intel-hda -device hda-output,audiodev=snd0 \
  -drive file=out/aetheros-….iso,media=cdrom,readonly=on,if=none,id=cd0 -device ide-cd,drive=cd0,bootindex=0
```

**Install test:** add a disk, install, then boot the disk.

```bash
tests/run-vm.sh --disk ~/aether-test.qcow2 out/aetheros-*.iso    # install with "Install AetherOS"
tests/run-vm.sh --disk ~/aether-test.qcow2 --boot-disk           # boot the installed system
```

Repeat the install with `--preset bios` to test the BIOS GRUB path. Run at least one install with
encryption enabled; the installer uses LUKS1 with GRUB.

### What each preset should show

These are checked by `verify-guest.sh`.

| Preset | `Driver:` reported by KWin | Glass tier | Also check |
|---|---|---|---|
| uefi-virgl | `Virgl (virtio-gpu, Qemu/KVM guest)` | frost | Spring open/close is smooth; dock dodges windows |
| uefi-sw | `LLVMpipe` | tint (opaque panels, no blur) | Desktop stays responsive; nothing crashes |
| bios | `Virgl …` | frost | syslinux menu shows all four entries |
| Any + "Safe graphics" entry | QPainter (no `Compositing Type`) | tint | `cat /run/aether/session.env` shows `KWIN_COMPOSE=Q` |

## 3. VirtualBox 7.x

```bash
tests/vbox-create.sh out/aetheros-*.iso      # EFI, VMSVGA + 3D, 6 GB RAM, 4 vCPU, 64 GB VDI, USB tablet
```

| Setting | Expected result |
|---|---|
| 3D on | `Driver: VMware (SVGA3D)`, tier `frost`. `KWIN_FORCE_SW_CURSOR=1` is set automatically. |
| 3D off (`VBoxManage modifyvm AetherOS --accelerate-3d off`) | llvmpipe, tier `tint` |

## 4. VMware Workstation 17.5+ / Fusion (Intel)

Create the VM with these settings:

| Setting | Value |
|---|---|
| Guest OS | "Other Linux 6.x kernel 64-bit" |
| Firmware | UEFI |
| RAM | ≥ 6 GB |
| CPUs | 4 |
| Disk | 64 GB NVMe |
| Display | **Accelerate 3D graphics** on, graphics memory 8 GB |

Equivalent `.vmx` keys:

```
guestOS = "other6xlinux-64"
firmware = "efi"
mks.enable3d = "TRUE"
svga.graphicsMemoryKB = "8388608"
```

Expect the same results as VirtualBox: `VMware (SVGA3D)`, tier `frost`. The installer keeps
`open-vm-tools` and enables `vmtoolsd` only on VMware.

---

## 5. In-guest verification

Copy the script in. With QEMU user networking, the host is `10.0.2.2`.

```bash
# host
python3 -m http.server -d tests 8000
# guest (Konsole)
curl -O http://10.0.2.2:8000/verify-guest.sh && bash verify-guest.sh
```

It prints PASS/WARN/FAIL for each check:
- the Wayland session
- the KWin driver and renderer
- whether the glass plugin was built for the running KWin
- the tier against the expected tier
- AetherSpring loaded
- the tuner service
- **kwin_wayland idle CPU over 10 s** (should be under 3%)
- the GPU and Vulkan devices
- NVIDIA modeset
- Wine, winetricks and umu
- binder (and whether it's the Rust binder driver), Waydroid status
- FUSE, 7-Zip, Flathub
- **MIME default for each file type**
- failed units and the journal error count

Useful manual commands:

```bash
aether-glass-tuner --status                          # tier + reason (gpu/power/profile)
journalctl --user -u aether-glass-tuner -b           # tier changes
qdbus6 org.kde.KWin /KWin org.kde.KWin.supportInformation | less
kscreen-doctor -o                                    # outputs + scale (set 125%/150% in System Settings → Display)
ls ~/.local/state/aether/logs/                       # every double-click has a log
journalctl -b -t aether-exe -t aether-apk -t aether-dmg -t aether-appimage
```

QEMU guest-agent smoke test from the host:

```bash
echo '{"execute":"guest-ping"}' | socat - UNIX-CONNECT:$HOME/.local/state/aetheros-vm/qga.sock
```

### Functional double-click tests

Use files you trust, ideally from open-source projects.

| File | Expected first run | Expected second run |
|---|---|---|
| A Windows installer, e.g. 7-Zip's `7z…-x64.exe` | Progress "Creating the Windows environment…" (about 30 s), then the installer. Its shortcut appears in the app menu. | Starts immediately (prefix reused) |
| A DirectX game demo `.exe` | Proton-GE chosen automatically. Progress "Preparing Proton-GE…" (about 1 GB download). | Starts directly |
| The F-Droid client `.apk` | Prompt to set up Android (password, ~1 GB). Boot progress, then the app opens in its own window. | Installs/launches in seconds while the session is running |
| Any open-source app `.dmg` (e.g. Rectangle) | Dialog explaining it's a Cocoa app; Flathub search offered | Instant (cached extraction) |
| Any `.AppImage` | Ask: Add to Applications / Open once | Remembered choice |

### Race and failure injection

- Run `systemctl stop waydroid-container`, then double-click an `.apk`. The container must start
  automatically, without a password.
- On a fresh user account, double-click **two** `.exe` files at once. Only one
  "Creating the Windows environment" should run; the other waits ("Waiting for another setup
  step…").
- Run `sudo mv /usr/lib/qt6/plugins/kwin/effects/plugins/glass.so{,.off}`, then log out and back
  in. Expect the "Liquid Glass paused" notification and stock blur. Move the file back.
- Run `sudo aether-glass-rebuild --force`. It should rebuild offline and reinstall `aether-glass`;
  the log is in `/var/log/aether-glass-rebuild.log`.
- Pull the network on first boot. `aether-firstboot` should retry Flathub on the next boot, and
  the `.exe` Proton path should say an internet connection is needed instead of hanging.

---

## 6. Bare metal

### Write the USB

```bash
sha256sum -c out/aetheros-*.iso.sha256
lsblk                                   # find the stick, e.g. /dev/sdX — double-check!
sudo dd if=out/aetheros-*.iso of=/dev/sdX bs=4M oflag=direct conv=fsync status=progress
```

Ventoy also works. Use its normal (ISO) mode.

### Firmware

- Boot mode UEFI. CSM/BIOS also works through syslinux.
- **Secure Boot off.** The ISO is unsigned.
- Intel RST/RAID: switch the SATA mode to **AHCI**, or the installer won't see NVMe disks.

### Checklist

| Area | Check |
|---|---|
| Boot | Default entry reaches the desktop. If the screen stays black, try **Safe graphics**. NVIDIA GTX 10xx: use the **nouveau** entry. |
| GPU | Intel/AMD: tier `liquid` on AC. NVIDIA RTX: `cat /sys/module/nvidia_drm/parameters/modeset` → `Y`, `nvidia-smi` works, tier `liquid`. |
| Scaling | Set 125% and 150% on a HiDPI panel. Text is sharp in Qt/GTK/Firefox; XWayland apps are legible. |
| Multi-monitor | Mixed scale factors; hot-plug an external monitor; the dock stays on the primary output. |
| Power | Unplug AC → tier `frost` within seconds (`journalctl --user -u aether-glass-tuner -f`). Battery < 15% → `tint`. `powertop`: idle discharge is close to the same laptop on stock Plasma. |
| Suspend | Lid close/open three times, with external monitor attached and detached. On NVIDIA, check that `nvidia-suspend.service` is enabled. |
| Input | Touchpad gestures (3-finger overview), natural scrolling setting, keyboard backlight. |
| Wi-Fi/Bluetooth | NetworkManager connects; headset pairs; audio switches to it. |
| Android | Binder present. Waydroid boots; one app installed and launched. Check audio inside Android (Rust-binder kernels). |
| Install | Erase-disk with LUKS, then reboot. Dual-boot next to Windows: os-prober adds Windows to GRUB. Back up first. |
| Post-install | `pacman -Qq nvidia-utils` is absent on non-NVIDIA machines; `pacman -Qq calamares` is gone; `sudo pacman -Syu` works with the new keyring. |
| KWin upgrade | After a Plasma update: `/var/log/aether-glass-rebuild.log` shows a rebuild, and glass returns after re-login. |
