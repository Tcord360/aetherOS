# shellcheck shell=bash
# SPDX-License-Identifier: GPL-3.0-or-later
#
# aether-runner-lib.sh — shared helpers for the AetherOS double-click runners.
# Sourced by aether-open-{exe,apk,dmg,appimage}; never executed directly.
#
# Design rules every runner follows:
#   * Nothing fails silently: every failure path ends in ar_error, which shows
#     a dialog with a "Show log" button and writes to the journal.
#   * Every run gets its own log file under ~/.local/state/aether/logs/ plus a
#     latest-<runner>.log symlink, so "it didn't work" is always debuggable.
#   * Slow one-time work (prefix creation, image downloads) runs under a
#     flock(1) lock so two double-clicks can't initialise the same thing twice.
#   * UI goes through kdialog (Plasma) → zenity → stderr, so the same scripts
#     work in a KDE session, a GTK session, or a terminal.

AR_LIBEXEC=${AR_LIBEXEC:-/usr/lib/aether}
AR_INSPECT=${AR_INSPECT:-$AR_LIBEXEC/aether-inspect}
AR_STATE=${XDG_STATE_HOME:-$HOME/.local/state}/aether
AR_LOGDIR=$AR_STATE/logs
AR_CONF=${XDG_CONFIG_HOME:-$HOME/.config}/aether
AR_DATA=${XDG_DATA_HOME:-$HOME/.local/share}/aether
AR_NAME=${AR_NAME:-runner}
AR_TITLE=${AR_TITLE:-AetherOS}
AR_LOG=${AR_LOG:-/dev/null}
AR_PROGRESS=""      # kdialog D-Bus handle ("service path") while a progress dialog is open
AR_ZFD=""           # zenity progress pipe fd
AR_LOCKFD=""

ar_have() { command -v "$1" >/dev/null 2>&1; }

# ar_init <runner-name> <subject-file> — open a fresh log and install traps.
ar_init() {
    AR_NAME=$1
    mkdir -p "$AR_LOGDIR" "$AR_CONF" "$AR_DATA"
    local base
    base=$(basename -- "${2:-run}")
    base=${base//[^A-Za-z0-9._-]/_}
    AR_LOG="$AR_LOGDIR/$(date +%Y%m%d-%H%M%S)-$AR_NAME-${base:0:60}.log"
    : >"$AR_LOG"
    ln -sfn "$AR_LOG" "$AR_LOGDIR/latest-$AR_NAME.log"
    find "$AR_LOGDIR" -maxdepth 1 -type f -name '*.log' -mtime +14 -delete 2>/dev/null || true
    trap 'ar_progress_close' EXIT
    trap 'ar_log "interrupted"; exit 130' INT TERM
    ar_log "=== $AR_NAME start: $(date -Is) pid=$$ file=${2:-}"
    ar_log "session: XDG_SESSION_TYPE=${XDG_SESSION_TYPE:-?} WAYLAND_DISPLAY=${WAYLAND_DISPLAY:-} DISPLAY=${DISPLAY:-}"
}

# ar_log <message...> — append to the run log and mirror to the journal.
ar_log() {
    printf '%s [%s] %s\n' "$(date +%T)" "$AR_NAME" "$*" >>"$AR_LOG"
    if ar_have systemd-cat; then
        printf '%s\n' "$*" | systemd-cat -t "aether-$AR_NAME" -p info 2>/dev/null || true
    fi
}

# ar_run <cmd...> — run a command with all output captured in the log; returns its status.
ar_run() {
    ar_log "+ $*"
    "$@" >>"$AR_LOG" 2>&1
    local rc=$?
    ((rc == 0)) || ar_log "  -> exit $rc"
    return "$rc"
}

ar_json() { # ar_json <json-string> <jq-filter>
    printf '%s' "$1" | jq -r "$2" 2>/dev/null
}

ar_ui() {
    if [[ -n ${WAYLAND_DISPLAY:-}${DISPLAY:-} ]]; then
        if ar_have kdialog; then echo kdialog; return; fi
        if ar_have zenity; then echo zenity; return; fi
    fi
    echo tty
}

ar_qdbus() {
    local q
    q=$(command -v qdbus6 || command -v qdbus || true)
    [[ -n $q ]] || return 1
    "$q" "$@" 2>/dev/null
}

# ---------------------------------------------------------------- dialogs ---
ar_notify() { # ar_notify <icon> <summary> [body]
    ar_log "notify: $2 ${3:-}"
    ar_have notify-send && notify-send -a "$AR_TITLE" -i "$1" "$2" "${3:-}" 2>/dev/null &
}

# Dialog text may contain \n escapes; expand them once here so every UI backend agrees.
ar_text() { printf '%b' "$1"; }

ar_info() { # ar_info <title> <text>
    local text
    text=$(ar_text "$2")
    ar_progress_close
    case $(ar_ui) in
        kdialog) kdialog --title "$1" --msgbox "$text" ;;
        zenity) zenity --info --title "$1" --text "$text" --width 460 ;;
        *) printf '%s: %s\n' "$1" "$text" >&2 ;;
    esac
}

# ar_error <title> <text> — never returns silently: dialog + journal + log.
ar_error() {
    local title=$1 text
    text=$(ar_text "$2")
    ar_log "ERROR: $title :: $text"
    ar_have systemd-cat && printf '%s: %s\n' "$title" "$text" | systemd-cat -t "aether-$AR_NAME" -p err 2>/dev/null
    ar_progress_close
    local open=1
    case $(ar_ui) in
        kdialog)
            kdialog --title "$title" --warningyesno "$text"$'\n\n'"Log: $AR_LOG" \
                --yes-label "Show Log" --no-label "Close" && open=0 ;;
        zenity)
            [[ $(zenity --error --title "$title" --text "$text" --width 480 \
                --extra-button "Show Log" 2>/dev/null) == "Show Log" ]] && open=0 ;;
        *) printf 'ERROR: %s\n%s\nLog: %s\n' "$title" "$text" "$AR_LOG" >&2 ;;
    esac
    ((open == 0)) && { xdg-open "$AR_LOG" >/dev/null 2>&1 & }
    return 0
}

ar_die() { ar_error "$@"; exit 1; }

# Wine is not on the ISO (size); offer the one-time download the first time it is needed.
# Returns 0 when wine is available afterwards. AR_ASSUME_YES=1 skips the question (setup wizard).
ar_ensure_wine() {
    ar_have wine && return 0
    if [[ ${AR_ASSUME_YES:-0} != 1 ]] && ar_have kdialog; then
        kdialog --title "Windows app support" --yes-label "Download" --no-label "Cancel" --yesno \
            "Running Windows programs needs Wine, a one-time download of about 350 MB.\n\nDownload and install it now?" || return 1
    fi
    ar_notify system-software-install "Installing Windows app support" "Downloading Wine — this can take a few minutes…"
    if pkexec /usr/lib/aether/aether-addon-root windows >>"$AR_LOG" 2>&1; then
        hash -r; ar_have wine
    else
        ar_error "Windows app support could not be installed" "Check your internet connection and try again.\n\n$(ar_tail_log 8)"
        return 1
    fi
}

ar_question() { # ar_question <title> <text> [yes-label] [no-label] → 0 = yes
    local text
    text=$(ar_text "$2")
    ar_progress_close
    case $(ar_ui) in
        kdialog) kdialog --title "$1" --yesno "$text" --yes-label "${3:-Yes}" --no-label "${4:-No}" ;;
        zenity) zenity --question --title "$1" --text "$text" --ok-label "${3:-Yes}" --cancel-label "${4:-No}" --width 460 ;;
        *) local a; read -r -p "$text [y/N] " a; [[ $a == [yY]* ]] ;;
    esac
}

# ar_menu <title> <text> tag1 label1 [tag2 label2 ...] → prints chosen tag; 1 on cancel.
ar_menu() {
    local title=$1 text
    text=$(ar_text "$2")
    shift 2
    ar_progress_close
    case $(ar_ui) in
        kdialog) kdialog --title "$title" --menu "$text" "$@" ;;
        zenity)
            local args=() i
            for ((i = 1; i <= $#; i += 2)); do args+=("${!i}"); local j=$((i + 1)); args+=("${!j}"); done
            zenity --list --title "$title" --text "$text" --column tag --column Action \
                --hide-column=1 --print-column=1 --width 520 --height 360 "${args[@]}" ;;
        *)
            local i n=0 tags=()
            for ((i = 1; i <= $#; i += 2)); do local j=$((i + 1)); n=$((n + 1)); tags+=("${!i}"); printf '%d) %s\n' "$n" "${!j}" >&2; done
            local pick; read -r -p "$text [1-$n] " pick
            [[ $pick =~ ^[0-9]+$ ]] && ((pick >= 1 && pick <= n)) || return 1
            printf '%s\n' "${tags[pick - 1]}" ;;
    esac
}

# --------------------------------------------------------------- progress ---
# ar_progress <title> <label> — open a busy-indicator dialog, or update its label.
ar_progress() {
    local title=$1 label=$2
    ar_log "progress: $label"
    case $(ar_ui) in
        kdialog)
            if [[ -z $AR_PROGRESS ]]; then
                AR_PROGRESS=$(kdialog --title "$title" --progressbar "$label" 0 2>/dev/null) || AR_PROGRESS=""
            else
                # shellcheck disable=SC2086  # handle is "service path", intentionally split
                ar_qdbus $AR_PROGRESS setLabelText "$label" >/dev/null
            fi ;;
        zenity)
            if [[ -z $AR_ZFD ]]; then
                exec {AR_ZFD}> >(zenity --progress --pulsate --auto-close --no-cancel \
                    --title "$title" --text "$label" --width 460 2>/dev/null)
            else
                printf '# %s\n' "$label" 1>&"$AR_ZFD" 2>/dev/null || true
            fi ;;
        *) printf '%s…\n' "$label" >&2 ;;
    esac
}

ar_progress_close() {
    if [[ -n $AR_PROGRESS ]]; then
        # shellcheck disable=SC2086
        ar_qdbus $AR_PROGRESS close >/dev/null || true
        AR_PROGRESS=""
    fi
    if [[ -n $AR_ZFD ]]; then
        printf '100\n' 1>&"$AR_ZFD" 2>/dev/null || true
        exec {AR_ZFD}>&-
        AR_ZFD=""
    fi
}

# ----------------------------------------------------------------- locking ---
# ar_lock <name> [timeout] — serialise one-time setup between concurrent double-clicks.
ar_lock() {
    local name=$1 timeout=${2:-1800}
    local dir=${XDG_RUNTIME_DIR:-/tmp}
    exec {AR_LOCKFD}>"$dir/aether-${name//[^A-Za-z0-9._-]/_}.lock"
    if ! flock -n "$AR_LOCKFD"; then
        ar_log "lock '$name' busy; waiting up to ${timeout}s"
        ar_progress "$AR_TITLE" "Waiting for another setup step to finish…"
        flock -w "$timeout" "$AR_LOCKFD" || return 1
    fi
    ar_log "lock '$name' acquired"
}

ar_unlock() {
    if [[ -n $AR_LOCKFD ]]; then
        exec {AR_LOCKFD}>&-
        AR_LOCKFD=""
    fi
}

# --------------------------------------------------------------- utilities ---
ar_online() {
    if ar_have nm-online; then
        nm-online -q -t 5 && return 0
        return 1
    fi
    getent ahosts github.com >/dev/null 2>&1
}

ar_hash() { printf '%s' "$1" | sha256sum | cut -c1-12; }

ar_slug() {
    local s
    s=$(basename -- "$1")
    s=${s%.*}
    s=${s//[^A-Za-z0-9]/-}
    printf '%s' "${s:0:40}"
}

# ar_pref_get <file> <key> / ar_pref_set <file> <key> <value> — tiny TSV store.
ar_pref_get() {
    [[ -f $1 ]] || return 1
    awk -F'\t' -v k="$2" '$1 == k { v = $2 } END { if (v == "") exit 1; print v }' "$1"
}

ar_pref_set() {
    local f=$1 k=$2 v=$3 tmp
    mkdir -p "$(dirname -- "$f")"
    tmp=$(mktemp "$f.XXXXXX")
    { [[ -f $f ]] && awk -F'\t' -v k="$k" '$1 != k' "$f"; printf '%s\t%s\n' "$k" "$v"; } >"$tmp"
    mv -f -- "$tmp" "$f"
}

# ar_tail_log [n] — last lines of the run log, for embedding in error dialogs.
# Backslashes (Windows paths in Wine logs) are turned into "/" so ar_text cannot mangle them.
ar_tail_log() { tail -n "${1:-12}" "$AR_LOG" 2>/dev/null | cut -c1-160 | tr '\\' '/'; }

# ar_inspect <kind> <path> — run the JSON inspector; status 2 = wrong file type.
ar_inspect() { python3 -I "$AR_INSPECT" "$1" "$2" 2>>"$AR_LOG"; }
