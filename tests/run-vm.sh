#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
#
# run-vm.sh — boot an AetherOS ISO (or an installed disk) in QEMU/KVM with
# presets that exercise each graphics path of the Liquid Glass tiers.
#
#   tests/run-vm.sh [options] [ISO]
#
#   --preset uefi-virgl   (default) UEFI + virtio-gpu with VirGL 3D  → KWin "Virgl" → glass tier "frost"
#   --preset uefi-venus   UEFI + virtio-gpu Venus (Vulkan) + VirGL; needs QEMU ≥ 9.2 and host virglrenderer with venus
#   --preset uefi-sw      UEFI + virtio-vga without 3D               → llvmpipe → tier "lite" (stock blur fallback)
#   --preset bios         legacy BIOS (SeaBIOS) + VirGL             → tests the syslinux boot path
#   --disk FILE           attach/create a qcow2 install target (64G sparse) as NVMe
#   --boot-disk           boot the installed disk instead of the ISO
#   --mem SIZE            guest RAM (default 6G; Waydroid + Plasma want ≥ 4G)
#   --cpus N              vCPUs (default 4)
#   --serial              also put the guest serial console on this terminal
#
# Host requirements: qemu-full (or qemu-system-x86 + qemu-ui-gtk + virglrenderer),
# edk2-ovmf for UEFI, KVM (/dev/kvm). Secure Boot is not used (the ISO is unsigned).
# QEMU options are comma-separated by design:
# shellcheck disable=SC2054
set -euo pipefail

preset=uefi-virgl disk="" boot_disk=0 mem=6G cpus=4 serial=0 iso=""
while (($#)); do
    case $1 in
        --preset) preset=$2; shift ;;
        --disk) disk=$2; shift ;;
        --boot-disk) boot_disk=1 ;;
        --mem) mem=$2; shift ;;
        --cpus) cpus=$2; shift ;;
        --serial) serial=1 ;;
        -h | --help) sed -n '3,22p' "$0"; exit 0 ;;
        *) iso=$1 ;;
    esac
    shift
done
if [[ -z $iso && $boot_disk -eq 0 ]]; then
    iso=$(find "$(dirname "$0")/../out" -maxdepth 1 -name '*.iso' 2>/dev/null | sort | tail -n1)
fi
((boot_disk)) || [[ -f $iso ]] || { echo "ISO not found (pass a path)"; exit 1; }
command -v qemu-system-x86_64 >/dev/null || { echo "install QEMU (Arch: qemu-full)"; exit 1; }
[[ -w /dev/kvm ]] || echo "warning: /dev/kvm not writable — running without KVM will be very slow" >&2

state=${XDG_STATE_HOME:-$HOME/.local/state}/aetheros-vm
mkdir -p "$state"

args=(-name "AetherOS ($preset)" -machine q35 -m "$mem" -smp "$cpus"
      -device qemu-xhci -device usb-tablet
      -nic user,model=virtio-net-pci,hostfwd=tcp:127.0.0.1:2222-:22
      -device virtio-serial
      -chardev "socket,path=$state/qga.sock,server=on,wait=off,id=qga0"
      -device virtserialport,chardev=qga0,name=org.qemu.guest_agent.0
      -device virtio-rng-pci)
[[ -w /dev/kvm ]] && args+=(-enable-kvm -cpu host)

# Audio through PipeWire when QEMU supports it, else PulseAudio, else none.
if qemu-system-x86_64 -audiodev help 2>/dev/null | grep -qw pipewire; then
    args+=(-audiodev pipewire,id=snd0 -device ich9-intel-hda -device hda-output,audiodev=snd0)
elif qemu-system-x86_64 -audiodev help 2>/dev/null | grep -qw pa; then
    args+=(-audiodev pa,id=snd0 -device ich9-intel-hda -device hda-output,audiodev=snd0)
fi

uefi() {
    local code vars
    for code in /usr/share/edk2/x64/OVMF_CODE.4m.fd /usr/share/edk2/ovmf/OVMF_CODE.fd \
                /usr/share/OVMF/OVMF_CODE_4M.fd /usr/share/OVMF/OVMF_CODE.fd /usr/share/qemu/ovmf-x86_64-code.bin; do
        [[ -f $code ]] && break
    done
    [[ -f $code ]] || { echo "OVMF firmware not found (Arch: edk2-ovmf, Debian/Ubuntu: ovmf, Fedora: edk2-ovmf)"; exit 1; }
    vars=$state/OVMF_VARS.fd
    if [[ ! -f $vars ]]; then
        local tmpl=${code/CODE/VARS}
        [[ -f $tmpl ]] || tmpl=${code/code/vars}
        cp "$tmpl" "$vars"
    fi
    args+=(-drive "if=pflash,format=raw,readonly=on,file=$code" -drive "if=pflash,format=raw,file=$vars")
}

case $preset in
    uefi-virgl) uefi; args+=(-device virtio-vga-gl -display gtk,gl=on,zoom-to-fit=off) ;;
    uefi-venus) uefi; args+=(-device virtio-gpu-gl,hostmem=4G,blob=true,venus=true
                            -object "memory-backend-memfd,id=mem1,size=$mem" -machine memory-backend=mem1
                            -display gtk,gl=on) ;;
    uefi-sw) uefi; args+=(-device virtio-vga -display gtk) ;;
    bios) args+=(-device virtio-vga-gl -display gtk,gl=on) ;;
    *) echo "unknown preset $preset"; exit 64 ;;
esac

if [[ -n $disk ]]; then
    [[ -f $disk ]] || qemu-img create -f qcow2 "$disk" 64G
    args+=(-drive "file=$disk,if=none,id=nvm0,format=qcow2,discard=unmap,cache=none"
           -device nvme,serial=AETHER0001,drive=nvm0)
fi
if ((boot_disk)); then
    [[ -n $disk ]] || { echo "--boot-disk needs --disk FILE"; exit 64; }
    args+=(-boot order=c,menu=on)
else
    args+=(-drive "file=$iso,media=cdrom,readonly=on,if=none,id=cd0" -device ide-cd,drive=cd0,bootindex=0)
fi
((serial)) && args+=(-serial mon:stdio)

echo "guest agent socket: $state/qga.sock   ssh (if sshd enabled in guest): ssh -p 2222 user@127.0.0.1"
printf 'qemu-system-x86_64'; printf ' %q' "${args[@]}"; echo
exec qemu-system-x86_64 "${args[@]}"
