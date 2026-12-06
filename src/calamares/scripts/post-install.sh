#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Calamares shellprocess@postinstall — runs INSIDE the target system (chroot).
# Turns the copied live image into a normal installed system. Every step is
# best-effort and logged; nothing here may leave the system unbootable.
set -uo pipefail
log() { echo "[aether-postinstall] $*"; }
remove_installed() { # remove only packages that are actually installed
    local pkgs
    pkgs=$(pacman -Qq "$@" 2>/dev/null | tr '\n' ' ')
    [[ -n $pkgs ]] || return 0
    log "removing: $pkgs"
    # shellcheck disable=SC2086
    pacman -Rns --noconfirm $pkgs || log "removal failed (non-fatal)"
}

# 1. Live-session-only units and files (they come from the profile's airootfs).
for f in /etc/systemd/system/aether-live-setup.service \
         /etc/systemd/system/multi-user.target.wants/aether-live-setup.service \
         /etc/systemd/system/pacman-init.service \
         /etc/systemd/system/multi-user.target.wants/pacman-init.service \
         /etc/systemd/system/etc-pacman.d-gnupg.mount \
         /etc/plasmalogin.conf.d/50-aether-live.conf \
         /etc/sudoers.d/10-aether-live \
         /usr/local/bin/aether-live-setup \
         /etc/systemd/logind.conf.d/50-aether-live.conf; do
    [[ -e $f || -L $f ]] && { rm -f "$f"; log "removed $f"; }
done

# 2. A real, persistent pacman keyring (the live ISO used a tmpfs one).
pacman-key --init && pacman-key --populate archlinux || log "keyring init failed — run 'pacman-key --init' after boot"

# 3. The installer itself.
remove_installed calamares aether-calamares-config ckbcomp

# 4. Drivers and guest tools this machine doesn't need.
if ! lspci -n 2>/dev/null | grep -qE ' 03[0-9a-f]{2}: 10de:'; then
    remove_installed nvidia-open-dkms nvidia-utils lib32-nvidia-utils nvidia-settings
elif pacman -Qq nvidia-utils >/dev/null 2>&1; then
    # Preserve VRAM across suspend/hibernate (otherwise Wayland sessions can come back corrupted).
    systemctl enable nvidia-suspend.service nvidia-hibernate.service nvidia-resume.service || log "nvidia power units not enabled"
fi
virt=$(systemd-detect-virt 2>/dev/null || echo none)
log "virtualisation: $virt"
[[ $virt == oracle ]] || remove_installed virtualbox-guest-utils
[[ $virt == vmware ]] || remove_installed open-vm-tools
[[ $virt == microsoft ]] || remove_installed hyperv
case $virt in kvm | qemu) ;; *) remove_installed qemu-guest-agent spice-vdagent ;; esac
case $virt in
    oracle) systemctl enable vboxservice.service ;;
    vmware) systemctl enable vmtoolsd.service vmware-vmblock-fuse.service ;;
esac

# Drop enablement symlinks that now point at removed packages' units.
find /etc/systemd/system -xtype l -print -delete 2>/dev/null | sed 's/^/[aether-postinstall] removed dangling /'

# 5. Swap in compressed RAM (zram-generator), like most modern desktops.
if [[ ! -f /etc/systemd/zram-generator.conf ]]; then
    printf '[zram0]\nzram-size = min(ram / 2, 8192)\ncompression-algorithm = zstd\n' >/etc/systemd/zram-generator.conf
fi
log "done"
exit 0
