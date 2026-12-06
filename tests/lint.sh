#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
#
# lint.sh — static checks that run on any Linux machine (no Arch, no root):
#   ShellCheck and bash -n on every shell script, desktop-file-validate, xmllint,
#   YAML/JSON parsing, node --check on KWin/Plasma JavaScript, the inspector
#   unit tests, and package-list sanity. Missing tools are reported as SKIP.
#
#   tests/lint.sh            (also: ./build.sh lint)
set -uo pipefail
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
cd "$ROOT"
rc=0
ok() { printf '  ok    %s\n' "$*"; }
bad() { printf '  FAIL  %s\n' "$*"; rc=1; }
skip() { printf '  skip  %s (tool missing)\n' "$*"; }
have() { command -v "$1" >/dev/null 2>&1; }

mapfile -t SH < <(
    {
        printf '%s\n' build.sh container-build.sh lib/common.sh build.conf tests/*.sh \
            profile/profiledef.sh profile/airootfs/usr/local/bin/aether-live-setup
        find src -type f \( -name '*.sh' -o -path '*/bin/*' -o -path '*/libexec/*' -o -path '*/lib/aether/*' \) \
            ! -name 'aether-inspect' ! -name '*.py' ! -name '*.pyc' ! -path '*/__pycache__/*'
        echo src/glass/aether-glass-rebuild
    } | sort -u
)

echo "== shell syntax (bash -n / sh -n)"
for f in "${SH[@]}"; do
    if head -n1 "$f" | grep -q '^#!/bin/sh'; then sh -n "$f" || bad "$f"; else bash -n "$f" || bad "$f"; fi
done && ok "${#SH[@]} scripts parse"

echo "== shellcheck"
if have shellcheck; then
    # SC1111: typographic quotes inside user-facing dialog strings are intentional.
    shellcheck -x -S warning -e SC1091,SC1111 "${SH[@]}" && ok "shellcheck clean (severity ≥ warning)" || bad "shellcheck findings above"
else skip shellcheck; fi

echo "== PKGBUILDs"
for p in pkgs/*/PKGBUILD src/glass/PKGBUILD.local; do
    # shellcheck source=/dev/null
    bash -n "$p" && (set -e; source "$p"; [[ -n ${pkgname:-} && -n ${pkgver:-} ]]) && ok "$p" || bad "$p"
done

echo "== desktop entries"
if have desktop-file-validate; then
    for f in src/runners/applications/*.desktop src/calamares/aether-install.desktop src/setup/desktop/*.desktop; do
        desktop-file-validate "$f" && ok "$f" || bad "$f"
    done
else skip desktop-file-validate; fi
for f in src/runners/servicemenus/*.desktop; do
    grep -q '^Type=Service' "$f" && grep -q '^Actions=' "$f" && ok "$f (KIO service menu)" || bad "$f"
done

echo "== XML (MIME, polkit, kcfg, SVG)"
if have xmllint; then
    for f in src/runners/mime/*.xml src/runners/polkit/*.policy \
             src/desktop/usr/share/kwin/effects/aetherspring/contents/config/main.xml \
             src/calamares/branding/aetheros/logo.svg; do
        xmllint --noout "$f" && ok "$f" || bad "$f"
    done
else skip xmllint; fi

echo "== YAML / JSON"
python3 - <<'PY' || rc=1
import glob, json, sys
try:
    import yaml
except ImportError:
    print("  skip  YAML (python3-yaml missing)"); yaml = None
bad = 0
if yaml:
    for f in sorted(glob.glob("src/calamares/**/*.conf", recursive=True)) + ["src/calamares/branding/aetheros/branding.desc"]:
        try:
            yaml.safe_load(open(f))
        except Exception as e:
            print(f"  FAIL  {f}: {e}"); bad = 1
    print("  ok    Calamares YAML")
for f in glob.glob("src/**/*.json", recursive=True):
    try:
        json.load(open(f))
    except Exception as e:
        print(f"  FAIL  {f}: {e}"); bad = 1
print("  ok    JSON metadata")
sys.exit(bad)
PY

echo "== JavaScript (KWin effect, Plasma layout, dock math)"
if have node; then
    # magnify.js uses QML's ".pragma library" header; tests/test_dock_magnify.js loads and tests it.
    while IFS= read -r f; do node --check "$f" && ok "$f" || bad "$f"; done < <(find src -name '*.js' ! -name magnify.js)
    node tests/test_dock_magnify.js >/dev/null && ok "dock magnification tests" || bad "dock magnification tests"
else skip node; fi

echo "== QML syntax (dock, setup wizard)"
QMLFMT=$(command -v pyside6-qmlformat || command -v qmlformat6 || command -v qmlformat || true)
if [[ -n $QMLFMT ]]; then
    while IFS= read -r f; do "$QMLFMT" "$f" >/dev/null 2>&1 && ok "$f" || bad "$f"; done < <(find src -name '*.qml')
else skip qmlformat; fi

echo "== GLSL reference shader"
if have glslangValidator; then
    glslangValidator docs/glass-reference.frag >/dev/null && ok "docs/glass-reference.frag compiles" || bad "glass-reference.frag"
else skip glslangValidator; fi

echo "== polkit rules (JS)"
if have node; then
    node -e 'const fs=require("fs");new Function("polkit",fs.readFileSync(process.argv[1],"utf8"))({addRule(){},Result:{}})' \
        src/runners/polkit/49-aetheros-waydroid.rules && ok "rules parse" || bad "rules"
else skip node; fi

echo "== inspector unit tests"
python3 -I tests/test_inspect.py 2>&1 | tail -n 3 | sed 's/^/  /'
python3 -I tests/test_inspect.py >/dev/null 2>&1 || bad "unit tests"

echo "== package list"
dups=$(grep -vE '^\s*(#|$)' profile/packages.x86_64 | sort | uniq -d)
[[ -z $dups ]] && ok "no duplicate packages" || bad "duplicates: $dups"
for p in aether-glass aether-desktop aether-runners aether-setup aether-calamares-config calamares mkinitcpio-archiso syslinux; do
    grep -qx "$p" profile/packages.x86_64 || bad "packages.x86_64 lacks $p"
done
grep -q 'install_dir="aether"' profile/profiledef.sh && grep -q '/run/archiso/bootmnt/aether/x86_64/airootfs.sfs' profile/airootfs/usr/local/bin/aether-live-setup \
    && ok "install_dir matches installer source path" || bad "install_dir / installer source path mismatch"

echo "== setup wizard (headless, dry-run)"
if python3 -c "import PySide6" 2>/dev/null; then
    python3 tests/test_setup.py >/tmp/aether-setup-test.log 2>&1 && ok "wizard loads, all pages render, commands verified" || { bad "setup wizard test"; tail -n 15 /tmp/aether-setup-test.log; }
else skip "PySide6 (pip install pyside6-essentials)"; fi

echo "== repository hygiene"
nlinks=$(find . -path ./work -prune -o -path ./out -prune -o -type l -print | wc -l)
((nlinks == 0)) && ok "no symlinks in the tree (image links live in profile/airootfs-links.txt)" || bad "$nlinks symlinks found"
while read -r link target; do
    [[ -z $link || $link == \#* ]] && continue
    [[ $target == /* && $link != /* ]] || bad "airootfs-links.txt: bad entry '$link $target'"
    case $target in
        */aether-*.service) [[ -e src/desktop$target || -e profile/airootfs$target ]] || bad "link target $target not provided by this repo" ;;
    esac
done <profile/airootfs-links.txt && ok "airootfs-links.txt entries well-formed"

echo
((rc == 0)) && echo "lint: all checks passed" || echo "lint: FAILED"
exit "$rc"
