#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
#
# build.sh — reproducible AetherOS ISO build (Arch Linux + archiso).
#
#   ./build.sh            packages + ISO          (root on an Arch host, or via ./container-build.sh)
#   ./build.sh packages   build aether-* and pinned AUR packages into work/repo
#   ./build.sh iso        build the ISO from the existing work/repo
#   ./build.sh lint       static checks only (works on any Linux; see tests/lint.sh)
#   ./build.sh clean      remove work/ and out/
#
# Pipeline
#   1. render pacman configs pinned to the Arch Linux Archive snapshot (build.conf)
#   2. container: sync the build environment to that snapshot, so the glass plugin
#      is compiled against exactly the KWin that goes into the ISO
#   3. compile pinned AUR packages (pkgs/aur.lock) and AetherOS packages (pkgs/*)
#      as an unprivileged "builder" user, collect them in a local pacman repo
#   4. stage profile/ → work/profile (templated pacman.conf, optional packages,
#      kernel parameters) and run mkarchiso
#
# What compiles from source (⚙) vs. comes prebuilt from Arch repos is listed in
# README.md and pkgs/aur.lock.
set -euo pipefail
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=lib/common.sh
. "$ROOT/lib/common.sh"
# shellcheck source=build.conf
. "$ROOT/build.conf"

REPO=$WORK/repo
HOST_CONF=$WORK/pacman.host.conf     # official repos only (builder deps, container sync)
ISO_CONF=$WORK/pacman.iso.conf       # + local [aether] repo (mkarchiso)
BUILDER=${BUILDER:-}
# Snap needs AppArmor as an active LSM on installed systems too (passed into aether-calamares-config).
if flag_on ENABLE_SNAP; then
    export AETHER_KERNEL_PARAMS_EXTRA="lsm=landlock,lockdown,yama,integrity,apparmor,bpf"
fi

# ------------------------------------------------------------------ configs ---
server_lines() { # server_lines <repo>
    if [[ $ARCH_SNAPSHOT == live ]]; then
        printf 'Include = /etc/pacman.d/mirrorlist\n'
    else
        printf 'Server = https://archive.archlinux.org/repos/%s/$repo/os/$arch\n' "$ARCH_SNAPSHOT"
    fi
}

render_pacman_confs() {
    mkdir -p "$WORK" "$REPO"
    local repos="" r
    for r in core extra multilib; do
        repos+=$'\n'"[$r]"$'\n'"$(server_lines "$r")"$'\n'
    done
    local head
    head=$(sed -n '1,/^# --- repositories ---/p' "$ROOT/profile/pacman.conf.in")
    printf '%s\n%s' "$head" "$repos" >"$HOST_CONF"
    printf '%s\n\n[aether]\nSigLevel = Optional TrustAll\nServer = file://%s\n%s' "$head" "$REPO" "$repos" >"$ISO_CONF"
    msg "pacman configs pinned to snapshot: $ARCH_SNAPSHOT"
}

# --------------------------------------------------------------- preflight ---
preflight() {
    [[ -f /etc/arch-release ]] || die "build.sh must run on Arch Linux. On other distros use ./container-build.sh"
    [[ $EUID -eq 0 ]] || die "run as root (mkarchiso and pacstrap need it): sudo ./build.sh"
    render_pacman_confs
    if in_container; then
        step "Syncing the build container to snapshot $ARCH_SNAPSHOT"
        cp "$HOST_CONF" /etc/pacman.conf
        pacman-key --init >/dev/null 2>&1 || true
        pacman-key --populate archlinux >/dev/null 2>&1 || true
        pacman -Syy --noconfirm archlinux-keyring
        pacman -Suu --noconfirm      # 'uu' allows downgrades when the snapshot is older than the image
        pacman -S --needed --noconfirm archiso git sudo base-devel devtools rsync
        id builder >/dev/null 2>&1 || useradd -m builder
        printf 'builder ALL=(root) NOPASSWD: /usr/bin/pacman\n' >/etc/sudoers.d/90-aether-builder
        chmod 440 /etc/sudoers.d/90-aether-builder
        BUILDER=builder
    else
        [[ $ARCH_SNAPSHOT == live ]] || die "On a bare Arch host the glass plugin would be compiled against the host's KWin, not the snapshot's. Use ./container-build.sh, or set ARCH_SNAPSHOT=live after 'pacman -Syu'."
        if pacman -Qu kwin >/dev/null 2>&1; then
            die "kwin has a pending upgrade; run 'pacman -Syu' first so the plugin matches the ISO's KWin"
        fi
        BUILDER=${BUILDER:-${SUDO_USER:-}}
        [[ -n $BUILDER && $BUILDER != root ]] || die "run via sudo from a normal user (makepkg refuses to run as root), or set BUILDER=<user>"
    fi
    need_cmd mkarchiso makepkg repo-add git pacman
    install -d -o "$BUILDER" "$WORK"/{build,sources,aur} "$REPO"
    chown "$BUILDER" "$REPO"
}

as_builder() { sudo -u "$BUILDER" env HOME="$(getent passwd "$BUILDER" | cut -d: -f6)" "$@"; }

makepkg_into_repo() { # makepkg_into_repo <dir> [makepkg args...]
    local dir=$1
    shift
    as_builder env BUILDDIR="$WORK/build" PKGDEST="$REPO" SRCDEST="$WORK/sources" \
        AETHER_GLASS_COMMIT="$AETHER_GLASS_COMMIT" \
        AETHER_KERNEL_PARAMS_EXTRA="${AETHER_KERNEL_PARAMS_EXTRA:-}" \
        bash -c 'cd "$1" && shift && makepkg --cleanbuild --noconfirm --noprogressbar "$@"' _ "$dir" "$@"
}

# ------------------------------------------------------------ AUR packages ---
import_pgp_keys() { # import validpgpkeys of a PKGBUILD so source signatures verify
    local dir=$1 keys
    keys=$(as_builder bash -c 'cd "$1" && makepkg --printsrcinfo' _ "$dir" | awk '$1 == "validpgpkeys" {print $3}')
    [[ -z $keys ]] && return 0
    # shellcheck disable=SC2086
    as_builder gpg --batch --keyserver hkps://keyserver.ubuntu.com --recv-keys $keys ||
        warn "could not fetch PGP keys for $(basename "$dir"); signature check may fail"
}

build_aur() {
    step "Building pinned AUR packages (⚙ compiled from source)"
    local name commit flag _rest dir
    while read -r name commit flag _rest; do
        [[ -z $name || $name == \#* ]] && continue
        [[ $flag == \#* ]] && flag=""
        if [[ -n $flag ]] && ! flag_on "$flag"; then
            msg "skip $name ($flag=0)"
            continue
        fi
        dir=$WORK/aur/$name
        if [[ -f $dir/.built-$commit ]]; then
            msg "$name @ ${commit:0:10} already built"
            continue
        fi
        rm -rf "$dir"
        if ! as_builder git clone -q "https://aur.archlinux.org/$name.git" "$dir" 2>/dev/null; then
            warn "aur.archlinux.org unreachable; using the github.com/archlinux/aur mirror"
            as_builder git clone -q --single-branch -b "$name" https://github.com/archlinux/aur.git "$dir"
        fi
        as_builder git -C "$dir" -c advice.detachedHead=false checkout -q "$commit" || die "$name: commit $commit not found"
        import_pgp_keys "$dir"
        msg "building $name @ ${commit:0:10}"
        makepkg_into_repo "$dir" --syncdeps --needed
        as_builder touch "$dir/.built-$commit"
    done <"$ROOT/pkgs/aur.lock"
}

# -------------------------------------------------------- AetherOS packages ---
build_local() {
    step "Building AetherOS packages"
    msg "aether-glass (⚙ C++/Qt6 KWin effect @ ${AETHER_GLASS_COMMIT:0:10}, against $(pacman -Q kwin 2>/dev/null || echo "the snapshot's kwin"))"
    makepkg_into_repo "$ROOT/pkgs/aether-glass" --syncdeps --needed
    local p
    for p in aether-runners aether-desktop aether-setup aether-calamares-config; do
        msg "$p (scripts/config only)"
        makepkg_into_repo "$ROOT/pkgs/$p" --nodeps
    done
}

update_repo() {
    step "Indexing local repository"
    as_builder bash -c 'cd "$1" && shopt -s nullglob && pkgs=(*.pkg.tar.zst) && ((${#pkgs[@]})) && repo-add -q -n -R aether.db.tar.gz "${pkgs[@]}"' _ "$REPO"
    msg "$(find "$REPO" -name '*.pkg.tar.zst' | wc -l) packages in $REPO"
}

# --------------------------------------------------------------------- ISO ---
stage_profile() {
    step "Staging archiso profile"
    local P=$WORK/profile
    rm -rf "$P"
    cp -a "$ROOT/profile" "$P"
    rm -f "$P/pacman.conf.in" "$P/airootfs-links.txt"
    cp "$ISO_CONF" "$P/pacman.conf"

    # systemd enablement links (kept as a list in git; real symlinks only inside the image)
    local link target
    while read -r link target; do
        [[ -z $link || $link == \#* ]] && continue
        mkdir -p "$P/airootfs/$(dirname "$link")"
        ln -sfn "$target" "$P/airootfs/$link"
    done <"$ROOT/profile/airootfs-links.txt"
    cp /usr/share/archiso/configs/releng/syslinux/splash.png "$P/syslinux/splash.png"

    # optional package sets
    {
        flag_on ENABLE_NVIDIA && printf '%s\n' nvidia-open-dkms nvidia-utils lib32-nvidia-utils nvidia-settings
        flag_on ENABLE_DARLING && printf '%s\n' darling-git
        flag_on ENABLE_SNAP && printf '%s\n' snapd apparmor
        flag_on ENABLE_LUTRIS && printf '%s\n' lutris
    } >>"$P/packages.x86_64"

    # kernel command line for the live ISO
    local params="quiet loglevel=3 rd.udev.log_level=3"
    flag_on ENABLE_SNAP && params+=" lsm=landlock,lockdown,yama,integrity,apparmor,bpf"
    sed -i "s|^kernel_params_x86_64=.*|kernel_params_x86_64=\"$params\"|" "$P/profiledef.sh"
    sed -i "s|^iso_name=.*|iso_name=\"$ISO_NAME\"|; s|^iso_publisher=.*|iso_publisher=\"$ISO_PUBLISHER\"|" "$P/profiledef.sh"

    # installed-system repo for future aether-* updates
    if [[ -n $AETHER_REPO_URL ]]; then
        printf '\n[aetheros]\nServer = %s\n' "$AETHER_REPO_URL" >>"$P/airootfs/etc/pacman.conf"
        msg "installed systems will use [aetheros] at $AETHER_REPO_URL"
    fi
    if flag_on ENABLE_SNAP; then
        mkdir -p "$P/airootfs/etc/systemd/system/sockets.target.wants" "$P/airootfs/etc/systemd/system/multi-user.target.wants"
        ln -sf /usr/lib/systemd/system/snapd.socket "$P/airootfs/etc/systemd/system/sockets.target.wants/snapd.socket"
        ln -sf /usr/lib/systemd/system/snapd.apparmor.service "$P/airootfs/etc/systemd/system/multi-user.target.wants/snapd.apparmor.service"
    fi
}

build_iso() {
    stage_profile
    step "Running mkarchiso (snapshot $ARCH_SNAPSHOT, SOURCE_DATE_EPOCH=$SOURCE_DATE_EPOCH)"
    export SOURCE_DATE_EPOCH
    mkdir -p "$OUT"
    rm -rf "$WORK/iso"
    # size report: largest packages (compressed size ≈ what they add to the squashfs)
    { mkdir -p "$WORK/szdb" && pacman --config "$ISO_CONF" --dbpath "$WORK/szdb" -Sy >/dev/null &&
      grep -hv '^\s*#' "$WORK/profile/packages.x86_64" | grep -v '^\s*$' |
      xargs pacman --config "$ISO_CONF" --dbpath "$WORK/szdb" -Sp --print-format '%s %n' 2>/dev/null |
      sort -rn | head -40 | awk '{printf "  %7.1f MiB  %s\n", $1/1048576, $2}'; } || true
    mkarchiso -v -r -w "$WORK/iso" -o "$OUT" "$WORK/profile"
    local iso
    iso=$(find "$OUT" -maxdepth 1 -name "$ISO_NAME-*.iso" -newer "$WORK/profile/profiledef.sh" | sort | tail -n1)
    [[ -n $iso ]] || die "mkarchiso finished but no ISO was found in $OUT"
    (cd "$OUT" && sha256sum "$(basename "$iso")" >"$(basename "$iso").sha256")
    step "Done: $iso ($(du -h "$iso" | cut -f1))"
    msg "test it: tests/run-vm.sh $iso"
}

# --------------------------------------------------------------------- main ---
cmd=${1:-all}
case $cmd in
    lint) exec "$ROOT/tests/lint.sh" ;;
    clean) rm -rf "$WORK" "$OUT"; msg "cleaned" ;;
    packages) preflight; build_aur; build_local; update_repo ;;
    iso) preflight; [[ -f $REPO/aether.db.tar.gz ]] || die "no local repo; run './build.sh packages' first"; build_iso ;;
    all) preflight; build_aur; build_local; update_repo; build_iso ;;
    *) die "unknown command '$cmd' (all | packages | iso | lint | clean)" ;;
esac
