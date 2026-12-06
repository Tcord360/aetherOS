#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
#
# verify-guest.sh — post-boot verification, run INSIDE AetherOS (live or installed)
# from a terminal in the Plasma session:
#
#     bash verify-guest.sh            (copy it in, or: curl/scp from the host)
#
# Prints PASS / WARN / FAIL per check and exits non-zero if anything FAILs.
# WARN means "works, but not the best path on this hardware" (e.g. glass tier
# 'frost' in a VM is expected; 'tint' on a real GPU is not).
set -uo pipefail
pass=0 warn=0 fail=0
P() { printf '\e[32mPASS\e[0m  %s\n' "$*"; pass=$((pass + 1)); }
W() { printf '\e[33mWARN\e[0m  %s\n' "$*"; warn=$((warn + 1)); }
F() { printf '\e[31mFAIL\e[0m  %s\n' "$*"; fail=$((fail + 1)); }
H() { printf '\n\e[1m== %s\e[0m\n' "$*"; }
have() { command -v "$1" >/dev/null 2>&1; }
Q=$(command -v qdbus6 || command -v qdbus || echo qdbus6)

H "Session & compositor"
[[ ${XDG_SESSION_TYPE:-} == wayland ]] && P "Wayland session" || F "session type is '${XDG_SESSION_TYPE:-unset}' (expected wayland)"
si=$("$Q" org.kde.KWin /KWin org.kde.KWin.supportInformation 2>/dev/null)
if [[ -n $si ]]; then
    ctype=$(sed -n 's/^Compositing Type: //p' <<<"$si")
    driver=$(sed -n 's/^Driver: //p' <<<"$si")
    renderer=$(sed -n 's/^OpenGL renderer string: //p' <<<"$si")
    vm=$(sed -n 's/^Virtual Machine: *//p' <<<"$si")
    echo "      compositing=${ctype:-QPainter/none} driver=${driver:-n/a} vm=${vm:-?}"
    echo "      renderer=${renderer:-n/a}"
    [[ -n $ctype ]] && P "KWin is compositing with OpenGL" || W "KWin uses software (QPainter) compositing — expected only with aether.safegfx=1"
else
    F "KWin not reachable over D-Bus"
fi
if have kscreen-doctor; then
    kscreen-doctor -o 2>/dev/null | sed -n 's/\x1b\[[0-9;]*m//g; /Output:\|Scale\|Modes/{s/^/      /;p}' | head -n 12
    P "kscreen-doctor available (fractional scaling: System Settings → Display, e.g. 125%/150%)"
fi

H "Liquid Glass"
glass=$("$Q" org.kde.KWin /Effects org.kde.kwin.Effects.isEffectLoaded glass 2>/dev/null)
blur=$("$Q" org.kde.KWin /Effects org.kde.kwin.Effects.isEffectLoaded blur 2>/dev/null)
spring=$("$Q" org.kde.KWin /Effects org.kde.kwin.Effects.isEffectLoaded aetherspring 2>/dev/null)
tier=$(cat "${XDG_RUNTIME_DIR:-/tmp}/aether-glass.state" 2>/dev/null || echo unknown)
echo "      tier=$tier glass=$glass blur=$blur aetherspring=$spring"
built=$(cat /usr/share/aether/glass-built-for-kwin 2>/dev/null || echo none)
kwin_v=$(pacman -Q kwin 2>/dev/null | awk '{print $2}')
[[ $built == "$kwin_v" ]] && P "glass plugin built for this KWin ($kwin_v)" || F "glass built for KWin '$built' but KWin is '$kwin_v' → sudo aether-glass-rebuild"
case $tier in
    liquid) [[ $glass == true ]] && P "tier liquid with Glass loaded" || F "tier liquid but Glass not loaded" ;;
    frost) [[ $glass == true ]] && P "tier frost (expected in VMs / on battery)" || W "frost requested but Glass not loaded (fallback blur=$blur)" ;;
    lite) [[ $blur == true ]] && P "tier lite: stock blur (expected with llvmpipe / VM without 3D)" || F "tier lite but KWin blur not loaded" ;;
    tint) [[ $glass != true && $blur != true ]] && W "tier tint: no blur (expected only with safe graphics / no OpenGL)" || F "tint tier but a blur effect is still loaded" ;;
    *) F "aether-glass-tuner has not run (systemctl --user status aether-glass-tuner)" ;;
esac
[[ $spring == true ]] && P "AetherSpring open/close animation loaded" || W "AetherSpring not loaded (tint tier or user changed animations)"
systemctl --user is-active --quiet aether-glass-tuner && P "aether-glass-tuner service running" || F "aether-glass-tuner not running"
have aether-glass-tuner && aether-glass-tuner --status 2>/dev/null | sed 's/^/      /'

H "Idle cost (10 s sample, leave the desktop untouched)"
idle_pct() { # idle_pct <process-name>
    local pid t1 t2
    pid=$(pgrep -u "$UID" -x "$1" | head -n1) || return 1
    t1=$(awk '{print $14 + $15}' "/proc/$pid/stat")
    sleep 10
    t2=$(awk '{print $14 + $15}' "/proc/$pid/stat")
    awk -v d=$((t2 - t1)) -v hz="$(getconf CLK_TCK)" 'BEGIN {printf "%.1f", d / hz / 10 * 100}'
}
k=$(idle_pct kwin_wayland || echo "?")
if [[ $k == "?" ]]; then
    W "kwin_wayland process not found"
elif awk -v v="$k" 'BEGIN {exit !(v < 3.0)}'; then
    P "kwin_wayland idle CPU ${k}% (< 3%)"
else
    W "kwin_wayland idle CPU ${k}% — check for animated wallpapers/widgets or a stuck repaint loop (KWin debug console → effects)"
fi
for f in /sys/class/drm/card*/device/gpu_busy_percent; do
    [[ -r $f ]] && echo "      $(dirname "$f" | xargs dirname | xargs basename): GPU busy $(cat "$f")% (amdgpu)"
done

H "Graphics stack"
lspci -k 2>/dev/null | grep -A3 -E 'VGA|3D|Display' | sed 's/^/      /' | head -n 12
have vulkaninfo && { vulkaninfo --summary 2>/dev/null | grep -E 'deviceName|driverName' | sed 's/^/      /' | head -n 6; }
if [[ -d /sys/module/nvidia_drm ]]; then
    [[ $(cat /sys/module/nvidia_drm/parameters/modeset 2>/dev/null) == Y ]] && P "NVIDIA DRM modeset=Y" || F "nvidia_drm.modeset is not enabled"
fi
cat /run/aether/session.env 2>/dev/null | grep -v '^#' | sed 's/^/      /'

H "Windows (.exe)"
have wine && P "wine $(wine --version 2>/dev/null)" || W "wine not installed yet (downloads on first .exe double-click)"
have winetricks && P "winetricks present" || W "winetricks not installed yet (comes with Windows support)"
have umu-run && P "umu-launcher present (Proton-GE path)" || W "umu-launcher missing (Proton path disabled)"

H "Android (.apk)"
if grep -qw binder /proc/filesystems || [[ -e /dev/binderfs/binder-control ]]; then
    P "kernel provides binder/binderfs ($(uname -r))"
else
    F "no binder in kernel $(uname -r) — Waydroid cannot start"
fi
zgrep -qs '^CONFIG_ANDROID_BINDER_IPC_RUST=y' /proc/config.gz && W "kernel uses the Rust binder driver (Linux ≥ 6.18): watch for Waydroid audio/stability issues"
systemctl is-active --quiet waydroid-container.service && P "waydroid-container.service active" || F "waydroid-container.service not active"
have waydroid && waydroid status 2>&1 | sed 's/^/      /' | head -n 4

H "AppImage / macOS / Flatpak / Snap"
[[ -c /dev/fuse ]] && P "/dev/fuse present" || F "/dev/fuse missing"
have fusermount3 && P "fusermount3 present" || W "fuse3 missing"
[[ -e /usr/lib/libfuse.so.2 ]] && P "libfuse.so.2 present (old AppImage runtime)" || W "fuse2 missing — older AppImages fall back to extract-and-run"
{ have 7zz || have 7z; } && P "7-Zip present (DMG extraction)" || F "7-Zip missing"
have darling && P "Darling present (optional)" || echo "      Darling not installed (ENABLE_DARLING=0 is the default)"
if flatpak remotes --system 2>/dev/null | grep -qw flathub; then P "Flathub remote configured"; else W "Flathub not added yet (needs network; aether-firstboot retries every boot)"; fi
have snap && P "snap present (optional)" || echo "      Snap not installed (ENABLE_SNAP=0 is the default)"

H "Double-click associations"
tmp=$(mktemp -d)
# Non-empty files with realistic magic bytes (empty files sniff as application/x-zerosize).
pad=$(printf '%0256d' 0)
printf 'MZ\220\000%s' "$pad" >"$tmp/t.exe"
printf '\320\317\021\340\241\261\032\341%s' "$pad" >"$tmp/t.msi"
printf 'PK\003\004%s' "$pad" >"$tmp/t.apk"
printf 'PK\003\004%s' "$pad" >"$tmp/t.xapk"
printf 'dmg-test-%s' "$pad" >"$tmp/t.dmg"
printf '\177ELF\002\001\001\000AI\002%s' "$pad" >"$tmp/t.AppImage"
for pair in "t.exe:aether-exe" "t.msi:aether-exe" "t.apk:aether-apk" "t.xapk:aether-apk" "t.dmg:aether-dmg" "t.AppImage:aether-appimage"; do
    f=${pair%%:*} want=${pair#*:}.desktop
    mt=$(xdg-mime query filetype "$tmp/$f" 2>/dev/null)
    got=$(xdg-mime query default "$mt" 2>/dev/null)
    [[ $got == "$want" ]] && P "$f → $mt → $got" || F "$f → $mt → '${got:-none}' (expected $want)"
done
rm -rf "$tmp"
ls /usr/share/kio/servicemenus/aether-*.desktop >/dev/null 2>&1 && P "Dolphin right-click menus installed" || W "service menus missing"

H "System health"
nfailed=$(systemctl --failed --no-legend 2>/dev/null | wc -l)
((nfailed == 0)) && P "no failed system units" || { F "$nfailed failed units:"; systemctl --failed --no-legend | sed 's/^/      /'; }
nuf=$(systemctl --user --failed --no-legend 2>/dev/null | wc -l)
((nuf == 0)) && P "no failed user units" || W "$nuf failed user units (systemctl --user --failed)"
errs=$(journalctl -b -p err --no-pager -q 2>/dev/null | wc -l)
echo "      $errs error-level journal lines this boot (journalctl -b -p err)"

printf '\n\e[1mSummary:\e[0m %d pass, %d warn, %d fail\n' "$pass" "$warn" "$fail"
((fail == 0))
