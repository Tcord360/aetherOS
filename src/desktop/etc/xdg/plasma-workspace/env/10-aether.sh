# shellcheck shell=sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Sourced by startplasma before KWin starts (Plasma's env-script hook, system-wide copy).
# Imports the boot-time graphics decisions made by aether-gfx-detect.service:
#   KWIN_COMPOSE=Q            software (QPainter) compositing when booted with aether.safegfx=1
#   KWIN_FORCE_SW_CURSOR=1    VirtualBox/VMware, whose cursor planes are unreliable
if [ -r /run/aether/session.env ]; then
    set -a
    . /run/aether/session.env
    set +a
fi
# Prefer native Wayland for Electron/Chromium apps; they fall back to XWayland on their own.
export ELECTRON_OZONE_PLATFORM_HINT="${ELECTRON_OZONE_PLATFORM_HINT:-auto}"
