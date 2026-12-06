#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
#
# container-build.sh — build AetherOS from ANY Linux distro (or macOS/WSL with a
# Linux VM backend) inside an official Arch Linux container. This is the
# recommended path: the container is synced to the pinned snapshot, so every
# compiled package matches the ISO's libraries exactly.
#
#   ./container-build.sh [all|packages|iso|clean]
#
# Needs podman or docker. --privileged is required because mkarchiso/pacstrap
# create mounts and chroots. Expect ~25 GB free disk and 20–60 min (more with Darling).
set -euo pipefail
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=lib/common.sh
. "$ROOT/lib/common.sh"

ENGINE=${ENGINE:-$(command -v podman || command -v docker || true)}
[[ -n $ENGINE ]] || die "install podman or docker first"
IMAGE=${IMAGE:-docker.io/archlinux/archlinux:base-devel}

# Pass through build.conf overrides that are set in the caller's environment.
envs=(-e AETHER_IN_CONTAINER=1 -e WORK=/work -e OUT=/aetheros/out)
for v in ARCH_SNAPSHOT SOURCE_DATE_EPOCH ISO_NAME ISO_PUBLISHER ENABLE_NVIDIA ENABLE_DARLING \
         ENABLE_SNAP ENABLE_LUTRIS AETHER_GLASS_COMMIT AETHER_REPO_URL; do
    [[ -n ${!v:-} ]] && envs+=(-e "$v=${!v}")
done

step "Building in $IMAGE with $(basename "$ENGINE")"
exec "$ENGINE" run --rm --privileged \
    "${envs[@]}" \
    -v "$ROOT:/aetheros" \
    -v aetheros-work:/work \
    -v aetheros-pacman-cache:/var/cache/pacman/pkg \
    -w /aetheros \
    "$IMAGE" \
    ./build.sh "${1:-all}"
