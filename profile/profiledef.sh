#!/usr/bin/env bash
# shellcheck disable=SC2034
# AetherOS archiso profile. build.sh stages this into work/profile and fills in
# iso_name/iso_publisher/kernel_params_x86_64 from build.conf.

iso_name="aetheros"
iso_label="AETHER_$(date --date="@${SOURCE_DATE_EPOCH:-$(date +%s)}" +%Y%m)"
iso_publisher="AetherOS <https://example.invalid/aetheros>"
iso_application="AetherOS Live / Install"
iso_version="$(date --date="@${SOURCE_DATE_EPOCH:-$(date +%s)}" +%Y.%m.%d)"
install_dir="aether"            # must match unpackfs.conf in src/calamares
buildmodes=('iso')
bootmodes=('bios.syslinux' 'uefi.systemd-boot')
arch="x86_64"
pacman_conf="pacman.conf"
airootfs_image_type="squashfs"
# zstd decompresses ~3x faster than xz: noticeably quicker live boot for a ~10% larger ISO.
airootfs_image_tool_options=('-comp' 'zstd' '-Xcompression-level' '15' '-b' '1M')
kernel_params_x86_64="quiet loglevel=3 rd.udev.log_level=3"
file_permissions=(
  ["/etc/shadow"]="0:0:400"
  ["/usr/local/bin/aether-live-setup"]="0:0:755"
)
