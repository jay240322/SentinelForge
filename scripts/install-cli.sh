#!/usr/bin/env bash
# ==============================================================================
# SentinelForge CLI installer
#
# Installs the `sentinelforge` launcher and the companion installer/uninstaller
# scripts. It works from a Git checkout (no network) or standalone by downloading
# the released files from the official repository.
#
# Layout:
#   <bin-dir>/sentinelforge              launcher on PATH
#   <data-dir>/scripts/sentinelforge     CLI implementation
#   <data-dir>/scripts/install.sh        installer used by `sentinelforge install`
#   <data-dir>/scripts/uninstall.sh      companion uninstaller
#   <data-dir>/deploy/...                deployment assets for the installer
#
# The launcher only runs the CLI. Installation data, .env files, Docker volumes
# and backups are never installed or removed by this script.
#
# Usage: bash scripts/install-cli.sh [options]
# ==============================================================================

set -Eeuo pipefail
umask 022
set +x

readonly CLI_NAME="sentinelforge"
readonly CLI_VERSION="1.0.0"
readonly DEFAULT_REPO="jay240322/sentinelforge"
readonly DEFAULT_REF="main"
readonly MARKER_FILE=".sentinelforge-cli"

REPO_SLUG="${SENTINELFORGE_REPO:-$DEFAULT_REPO}"
REPO_REF="${SENTINELFORGE_REF:-$DEFAULT_REF}"
BIN_DIR="${SENTINELFORGE_BIN_DIR:-${HOME:-/tmp}/.local/bin}"
DATA_DIR="${SENTINELFORGE_DATA_DIR:-${XDG_DATA_HOME:-${HOME:-/tmp}/.local/share}/sentinelforge}"
ASSUME_YES=false
DRY_RUN=false
UNINSTALL=false
TMP_WORK=""

SCRIPT_SOURCE="${BASH_SOURCE[0]:-}"
SCRIPT_DIR=""
if [[ -n "$SCRIPT_SOURCE" && -f "$SCRIPT_SOURCE" ]]; then
    SCRIPT_DIR=$(cd "$(dirname "$SCRIPT_SOURCE")" && pwd -P)
fi

log_info() { printf '[INFO] %s\n' "$*"; }
log_warn() { printf '[WARN] %s\n' "$*" >&2; }
log_error() { printf '[FAIL] %s\n' "$*" >&2; }
die() { log_error "$*"; exit 1; }
die_usage() { log_error "$*"; printf 'Run "%s --help" for usage.\n' "${0##*/}" >&2; exit 2; }

cleanup() {
    if [[ -n "${TMP_WORK:-}" && -d "$TMP_WORK" ]]; then
        rm -rf "$TMP_WORK"
    fi
}

usage() {
    cat <<'EOF'
SentinelForge CLI installer

Usage:
  install-cli.sh [options]

Options:
  --bin-dir PATH       Directory for the launcher (default: ~/.local/bin)
  --data-dir PATH      Directory for companion files
                       (default: ~/.local/share/sentinelforge)
  --uninstall          Remove the launcher and companion files
  --yes                Skip the uninstall confirmation
  --dry-run            Print actions without changing anything
  --version            Print the installer version
  -h, --help           Show this help

Environment:
  SENTINELFORGE_REPO      GitHub owner/repo to download from
  SENTINELFORGE_REF       Git ref to download (default: main)
  SENTINELFORGE_BIN_DIR   Default for --bin-dir
  SENTINELFORGE_DATA_DIR  Default for --data-dir

The installer never creates, modifies or deletes a SentinelForge deployment.
Use "sentinelforge install" for that. Uninstalling the CLI leaves
~/.sentinelforge, Docker volumes and backups untouched.
EOF
}

normalize_dir() {
    local path="$1" tilde='~'

    case "$path" in
        "$tilde") path="${HOME:-/tmp}" ;;
        "$tilde/"*) path="${HOME:-/tmp}/${path#"$tilde/"}" ;;
    esac
    case "$path" in
        /*) ;;
        *) path="$(pwd -P)/${path}" ;;
    esac
    if [[ "$path" != "/" ]]; then
        path="${path%/}"
    fi
    printf '%s' "$path"
}

validate_dir() {
    local label="$1" path="$2"
    [[ -n "$path" ]] || die_usage "${label} must not be empty"
    case "$path" in
        /|"${HOME:-/nonexistent}"|"${HOME:-/nonexistent}/")
            die_usage "Refusing to use ${path} as ${label}."
            ;;
    esac
}

validate_install_target() {
    local marker="${DATA_DIR}/${MARKER_FILE}"

    [[ -d "$DATA_DIR" ]] || return 0
    [[ -e "$marker" ]] && return 0
    if [[ -n "$(ls -A "$DATA_DIR" 2>/dev/null || true)" ]]; then
        die "Refusing to install into non-empty ${DATA_DIR}: it is not a SentinelForge CLI data directory."
    fi
}

parse_args() {
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --bin-dir)
                [[ $# -ge 2 && -n "$2" ]] || die_usage "--bin-dir requires a path"
                BIN_DIR="$2"
                shift 2
                ;;
            --bin-dir=*)
                BIN_DIR="${1#*=}"
                shift
                ;;
            --data-dir)
                [[ $# -ge 2 && -n "$2" ]] || die_usage "--data-dir requires a path"
                DATA_DIR="$2"
                shift 2
                ;;
            --data-dir=*)
                DATA_DIR="${1#*=}"
                shift
                ;;
            --uninstall) UNINSTALL=true; shift ;;
            --yes|-y) ASSUME_YES=true; shift ;;
            --dry-run) DRY_RUN=true; shift ;;
            --version)
                printf 'sentinelforge CLI installer %s\n' "$CLI_VERSION"
                exit 0
                ;;
            -h|--help)
                usage
                exit 0
                ;;
            *)
                die_usage "Unknown option: $1"
                ;;
        esac
    done

    BIN_DIR=$(normalize_dir "$BIN_DIR")
    DATA_DIR=$(normalize_dir "$DATA_DIR")
    validate_dir "--bin-dir" "$BIN_DIR"
    validate_dir "--data-dir" "$DATA_DIR"
    [[ "$BIN_DIR" != "$DATA_DIR" ]] || die_usage "--bin-dir and --data-dir must differ"
}

confirm() {
    local prompt="$1" answer=""

    if [[ "$ASSUME_YES" == "true" ]]; then
        return 0
    fi
    if [[ ! -t 0 || ! -r /dev/tty ]]; then
        die "Interactive confirmation is required. Re-run with --yes."
    fi
    printf '%s' "$prompt" > /dev/tty
    IFS= read -r answer < /dev/tty || return 1
    [[ "$answer" == "uninstall" ]]
}

install_file() {
    local src="$1" dest="$2" mode="$3" tmp

    [[ -f "$src" ]] || die "Missing source file: ${src}"
    mkdir -p "$(dirname "$dest")" || die "Unable to create $(dirname "$dest")"
    tmp="${dest}.tmp.$$"
    cp "$src" "$tmp" || die "Unable to copy ${src}"
    chmod "$mode" "$tmp" || die "Unable to set mode on ${tmp}"
    mv -f "$tmp" "$dest" || die "Unable to install ${dest}"
}

write_launcher() {
    local launcher="$1" cli_path="$2" tmp

    mkdir -p "$BIN_DIR" || die "Unable to create ${BIN_DIR}"
    tmp="${launcher}.tmp.$$"
    {
        printf '#!/usr/bin/env bash\n'
        printf '# SentinelForge CLI launcher (generated by install-cli.sh)\n'
        printf 'exec %q "$@"\n' "$cli_path"
    } > "$tmp" || die "Unable to write ${tmp}"
    chmod 755 "$tmp" || die "Unable to set mode on ${tmp}"
    mv -f "$tmp" "$launcher" || die "Unable to install ${launcher}"
}

download_file() {
    local url="$1" dest="$2"

    command -v curl >/dev/null 2>&1 \
        || die "curl is required to download the CLI. Run from a Git checkout or install curl."
    mkdir -p "$(dirname "$dest")" || return 1
    if ! curl -fsSL --proto '=https' --tlsv1.2 --connect-timeout 15 --max-time 120 \
        -o "$dest" "$url"; then
        return 1
    fi
}

prepare_sources() {
    local local_root=""

    if [[ -n "$SCRIPT_DIR" && -f "${SCRIPT_DIR}/sentinelforge" && -d "${SCRIPT_DIR}/../deploy" ]]; then
        local_root=$(cd "${SCRIPT_DIR}/.." && pwd -P)
        SOURCE_DIR="$local_root"
        log_info "Using files from ${SOURCE_DIR}"
        return 0
    fi

    TMP_WORK=$(mktemp -d "${TMPDIR:-/tmp}/sentinelforge-cli-install.XXXXXX") \
        || die "Unable to create a temporary directory."
    trap cleanup EXIT

    SOURCE_DIR="$TMP_WORK"
    log_info "Downloading SentinelForge CLI ${CLI_VERSION} from ${REPO_SLUG}@${REPO_REF}..."

    local base="https://raw.githubusercontent.com/${REPO_SLUG}/${REPO_REF}"
    local rel
    for rel in \
        scripts/sentinelforge \
        scripts/install.sh \
        scripts/uninstall.sh \
        deploy/docker-compose.yml \
        deploy/.env.example \
        deploy/config/nginx.conf; do
        download_file "${base}/${rel}" "${SOURCE_DIR}/${rel}" \
            || die "Unable to download ${rel}. Check network access and the repository ref."
    done
}

do_install() {
    local cli_path="${DATA_DIR}/scripts/sentinelforge"
    local launcher="${BIN_DIR}/sentinelforge"

    validate_install_target
    prepare_sources

    if [[ "$DRY_RUN" == "true" ]]; then
        log_info "Dry run: would install ${SOURCE_DIR}/scripts/sentinelforge to ${cli_path}"
        log_info "Dry run: would install ${SOURCE_DIR}/scripts/install.sh to ${DATA_DIR}/scripts/install.sh"
        log_info "Dry run: would install ${SOURCE_DIR}/scripts/uninstall.sh to ${DATA_DIR}/scripts/uninstall.sh"
        log_info "Dry run: would install deployment assets to ${DATA_DIR}/deploy"
        log_info "Dry run: would create launcher ${launcher}"
        log_info "Dry run complete. Nothing was changed."
        return 0
    fi

    install_file "${SOURCE_DIR}/scripts/sentinelforge" "$cli_path" 0755
    install_file "${SOURCE_DIR}/scripts/install.sh" "${DATA_DIR}/scripts/install.sh" 0755
    install_file "${SOURCE_DIR}/scripts/uninstall.sh" "${DATA_DIR}/scripts/uninstall.sh" 0755
    install_file "${SOURCE_DIR}/deploy/docker-compose.yml" "${DATA_DIR}/deploy/docker-compose.yml" 0644
    install_file "${SOURCE_DIR}/deploy/.env.example" "${DATA_DIR}/deploy/.env.example" 0644
    install_file "${SOURCE_DIR}/deploy/config/nginx.conf" "${DATA_DIR}/deploy/config/nginx.conf" 0644

    chmod 700 "$DATA_DIR" 2>/dev/null || true
    printf 'cli_version=%s\ninstalled_utc=%s\n' "$CLI_VERSION" "$(date -u +%Y%m%dT%H%M%SZ)" \
        > "${DATA_DIR}/${MARKER_FILE}" || die "Unable to write ${DATA_DIR}/${MARKER_FILE}"
    chmod 600 "${DATA_DIR}/${MARKER_FILE}" 2>/dev/null || true

    write_launcher "$launcher" "$cli_path"

    log_info "Installed CLI:      ${cli_path}"
    log_info "Installed launcher: ${launcher}"
    log_info "Deployment assets:  ${DATA_DIR}/deploy"

    case ":${PATH:-}:" in
        *":${BIN_DIR}:"*) ;;
        *) log_warn "${BIN_DIR} is not on PATH. Add it to PATH to run '${CLI_NAME}' directly." ;;
    esac

    log_info "Next: ${CLI_NAME} --help"
}

remove_if_present() {
    local path="$1"
    if [[ -e "$path" || -L "$path" ]]; then
        if [[ "$DRY_RUN" == "true" ]]; then
            log_info "Dry run: would remove ${path}"
        else
            rm -f "$path" || die "Unable to remove ${path}"
            log_info "Removed ${path}"
        fi
    fi
}

do_uninstall() {
    local launcher="${BIN_DIR}/sentinelforge"
    local marker="${DATA_DIR}/${MARKER_FILE}"
    local recognized=false

    if [[ -e "$marker" ]]; then
        recognized=true
    fi

    if [[ ! -e "$launcher" && "$recognized" != "true" && ! -e "${DATA_DIR}/scripts/sentinelforge" ]]; then
        log_info "SentinelForge CLI is not installed in ${BIN_DIR} / ${DATA_DIR}."
        return 0
    fi

    if [[ -e "$launcher" ]] && ! grep -q 'SentinelForge CLI launcher' "$launcher" 2>/dev/null; then
        die "Refusing to remove ${launcher}: it does not look like a SentinelForge launcher."
    fi

    log_warn "This removes the CLI launcher and companion files only."
    log_warn "The deployment in ~/.sentinelforge, Docker volumes, .env and backups are preserved."
    if [[ "$DRY_RUN" != "true" ]]; then
        confirm "Type 'uninstall' to remove the SentinelForge CLI: " \
            || { log_info "Cancelled. Nothing was changed."; exit 4; }
    fi

    remove_if_present "$launcher"
    if [[ "$recognized" == "true" ]]; then
        remove_if_present "${DATA_DIR}/scripts/sentinelforge"
        remove_if_present "${DATA_DIR}/scripts/install.sh"
        remove_if_present "${DATA_DIR}/scripts/uninstall.sh"
        remove_if_present "${DATA_DIR}/deploy/docker-compose.yml"
        remove_if_present "${DATA_DIR}/deploy/.env.example"
        remove_if_present "${DATA_DIR}/deploy/config/nginx.conf"
        remove_if_present "$marker"
    else
        log_warn "Leaving ${DATA_DIR} untouched because it has no ${MARKER_FILE} marker."
    fi

    if [[ "$DRY_RUN" == "true" ]]; then
        log_info "Dry run complete. Nothing was changed."
        return 0
    fi

    if [[ "$recognized" == "true" ]]; then
        rmdir "${DATA_DIR}/deploy/config" 2>/dev/null || true
        rmdir "${DATA_DIR}/deploy" 2>/dev/null || true
        rmdir "${DATA_DIR}/scripts" 2>/dev/null || true
        rmdir "$DATA_DIR" 2>/dev/null || true
    fi

    log_info "SentinelForge CLI removed. Deployment data was not touched."
}

main() {
    parse_args "$@"
    trap cleanup EXIT

    if [[ "$UNINSTALL" == "true" ]]; then
        do_uninstall
    else
        do_install
    fi
}

main "$@"
