#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Calamares shellprocess@kernel — runs INSIDE the target system (chroot).
# mkarchiso empties /boot inside the squashfs, but Arch kernel packages keep the
# image at /usr/lib/modules/<version>/vmlinuz. Reinstate /boot the same way the
# kernel's own pacman hook (mkinitcpio-install) does; Calamares' initcpio module
# then runs `mkinitcpio -P`.
set -euo pipefail
rm -f /etc/mkinitcpio.conf.d/archiso.conf      # live-ISO-only initramfs hooks
shopt -s nullglob
n=0
for dir in /usr/lib/modules/*/; do
    [[ -f $dir/pkgbase && -f $dir/vmlinuz ]] || continue
    pkgbase=$(<"$dir/pkgbase")
    install -Dm644 "$dir/vmlinuz" "/boot/vmlinuz-$pkgbase"
    if [[ ! -f /etc/mkinitcpio.d/$pkgbase.preset ]]; then
        sed "s|%PKGBASE%|$pkgbase|g" /usr/share/mkinitcpio/hook.preset >"/etc/mkinitcpio.d/$pkgbase.preset"
    fi
    echo "kernel: $pkgbase ($(basename "$dir"))"
    n=$((n + 1))
done
((n > 0)) || { echo "no kernel images found under /usr/lib/modules" >&2; exit 1; }
