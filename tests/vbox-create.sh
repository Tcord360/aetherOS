#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
#
# vbox-create.sh — create and start a VirtualBox 7.x VM for an AetherOS ISO.
#   tests/vbox-create.sh path/to/aetheros.iso [VM-name]
#
# Graphics: VMSVGA + 3D acceleration → Mesa "svga" driver → KWin reports
# "VMware (SVGA3D)" → glass tier "frost". KWIN_FORCE_SW_CURSOR=1 is set
# automatically by aether-gfx-detect for VirtualBox (cursor-plane quirks).
# Turn 3D off (--accelerate-3d off) to test the llvmpipe → "lite" fallback.
set -euo pipefail
iso=${1:?usage: vbox-create.sh ISO [name]}
name=${2:-AetherOS}
dir=${VBOX_DIR:-$HOME/VirtualBox VMs/$name}
command -v VBoxManage >/dev/null || { echo "VirtualBox (VBoxManage) not found"; exit 1; }

VBoxManage createvm --name "$name" --ostype ArchLinux_64 --register
VBoxManage modifyvm "$name" \
    --firmware efi --memory 6144 --cpus 4 --pae on --nested-paging on \
    --graphicscontroller vmsvga --vram 256 --accelerate-3d on \
    --mouse usbtablet --usb-xhci on --rtc-use-utc on \
    --audio-driver default --audio-enabled on --audio-out on \
    --nic1 nat --nic-type1 virtio --clipboard-mode bidirectional
mkdir -p "$dir"
VBoxManage createmedium disk --filename "$dir/$name.vdi" --size 65536 --format VDI
VBoxManage storagectl "$name" --name SATA --add sata --controller IntelAhci --portcount 2 --hostiocache on
VBoxManage storageattach "$name" --storagectl SATA --port 0 --device 0 --type hdd \
    --medium "$dir/$name.vdi" --nonrotational on --discard on
VBoxManage storageattach "$name" --storagectl SATA --port 1 --device 0 --type dvddrive --medium "$iso"
VBoxManage startvm "$name" --type gui
echo "After installing: VBoxManage storageattach \"$name\" --storagectl SATA --port 1 --device 0 --medium emptydrive"
