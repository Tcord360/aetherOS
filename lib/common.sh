# shellcheck shell=bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Shared helpers for build.sh and container-build.sh.

if [[ -t 2 ]]; then
    _c_b=$'\e[1m' _c_g=$'\e[32m' _c_y=$'\e[33m' _c_r=$'\e[31m' _c_0=$'\e[0m'
else
    _c_b="" _c_g="" _c_y="" _c_r="" _c_0=""
fi

step() { printf '\n%s==> %s%s\n' "$_c_b$_c_g" "$*" "$_c_0" >&2; }
msg() { printf '  -> %s\n' "$*" >&2; }
warn() { printf '%sWARNING:%s %s\n' "$_c_y" "$_c_0" "$*" >&2; }
die() { printf '%sERROR:%s %s\n' "$_c_r" "$_c_0" "$*" >&2; exit 1; }

need_cmd() {
    local c
    for c in "$@"; do
        command -v "$c" >/dev/null 2>&1 || die "required command '$c' not found"
    done
}

in_container() {
    [[ ${AETHER_IN_CONTAINER:-0} == 1 || -e /.dockerenv || -e /run/.containerenv ]]
}

# flag_on NAME → true if the build.conf variable NAME is "1"
flag_on() { [[ ${!1:-0} == 1 ]]; }
