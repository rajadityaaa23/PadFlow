#!/usr/bin/env bash
set -euo pipefail

REPO="rajadityaaa23/PadFlow"
API_BASE="https://api.github.com/repos/${REPO}/releases"
INSTALL_DIR="${INSTALL_DIR:-/Applications}"
PADFLOW_VERSION="${PADFLOW_VERSION:-}"

WORK_DIR=""
MOUNT_DIR=""
MOUNTED=false

usage() {
    cat <<'EOF'
Usage: install.sh [options]

Downloads and installs PadFlow for macOS from GitHub Releases.

Options:
  -h, --help       Show this help message and exit.

Environment variables:
  PADFLOW_VERSION  Version to install (e.g. 1.0.2 or v1.0.2). Defaults to latest.
  INSTALL_DIR      Destination directory for PadFlow.app. Defaults to /Applications.

Examples:
  ./install.sh
  PADFLOW_VERSION=1.0.2 ./install.sh
  INSTALL_DIR="$HOME/Applications" ./install.sh
EOF
}

info() {
    printf '%s\n' "$*"
}

warn() {
    printf 'Warning: %s\n' "$*" >&2
}

die() {
    printf 'Error: %s\n' "$*" >&2
    exit 1
}

cleanup() {
    if [[ -n "$MOUNT_DIR" ]]; then
        if [[ "$MOUNTED" == true ]] || mount | grep -Fq " on ${MOUNT_DIR} "; then
            hdiutil detach "$MOUNT_DIR" -quiet 2>/dev/null \
                || hdiutil detach "$MOUNT_DIR" -force -quiet 2>/dev/null \
                || true
        fi
    fi
    if [[ -n "$WORK_DIR" && -d "$WORK_DIR" ]]; then
        rm -rf "$WORK_DIR"
    fi
}
trap cleanup EXIT

parse_args() {
    while [[ $# -gt 0 ]]; do
        case "$1" in
            -h|--help)
                usage
                exit 0
                ;;
            *)
                printf 'Error: Unknown option: %s\n\n' "$1" >&2
                usage >&2
                exit 1
                ;;
        esac
        shift
    done
}

extract_tag_name() {
    printf '%s\n' "$1" \
        | grep -oE '"tag_name"[[:space:]]*:[[:space:]]*"[^"]*"' \
        | head -n 1 \
        | sed -E 's/.*"([^"]*)"$/\1/' \
        || true
}

extract_asset_url() {
    local json="$1"
    local pattern="$2"
    printf '%s\n' "$json" \
        | grep -oE '"browser_download_url"[[:space:]]*:[[:space:]]*"[^"]*"' \
        | sed -E 's/.*"([^"]*)"$/\1/' \
        | grep -E "$pattern" \
        | head -n 1 \
        || true
}

main() {
    parse_args "$@"

    # Platform validation
    local os arch
    os="$(uname -s)"
    if [[ "$os" != "Darwin" ]]; then
        die "PadFlow is a macOS application (detected OS: ${os})."
    fi

    arch="$(uname -m)"
    if [[ "$arch" != "arm64" ]]; then
        warn "Detected architecture '${arch}'. PadFlow release binaries target Apple Silicon (arm64); Intel Macs are untested on hardware."
    fi

    # Normalize INSTALL_DIR (strip trailing slash unless root)
    if [[ "$INSTALL_DIR" != "/" ]]; then
        INSTALL_DIR="${INSTALL_DIR%/}"
    fi
    if [[ -z "$INSTALL_DIR" ]]; then
        INSTALL_DIR="/Applications"
    fi

    # Normalize and validate optional PADFLOW_VERSION
    local api_url
    if [[ -n "$PADFLOW_VERSION" ]]; then
        local normalized_version="${PADFLOW_VERSION#v}"
        if [[ ! "$normalized_version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
            die "Invalid PADFLOW_VERSION '${PADFLOW_VERSION}'. Expected format like 1.0.2 or v1.0.2."
        fi
        api_url="${API_BASE}/tags/v${normalized_version}"
        info "Looking up PadFlow v${normalized_version} release..."
    else
        api_url="${API_BASE}/latest"
        info "Looking up latest PadFlow release..."
    fi

    # Fetch release metadata from GitHub Releases API
    local response http_code body
    response="$(curl -sS -L -H "Accept: application/vnd.github+json" -w $'\n%{http_code}' "$api_url")" \
        || die "Failed to reach GitHub Releases API (${api_url})."

    http_code="$(printf '%s\n' "$response" | tail -n 1)"
    body="$(printf '%s\n' "$response" | sed '$d')"

    if [[ "$http_code" == "403" || "$http_code" == "429" ]]; then
        die "GitHub API rate limit exceeded (HTTP ${http_code}). Wait a bit and retry, or download manually from https://github.com/${REPO}/releases."
    elif [[ "$http_code" == "404" ]]; then
        if [[ -n "$PADFLOW_VERSION" ]]; then
            die "Release v${PADFLOW_VERSION#v} not found at ${api_url}."
        fi
        die "No latest release found at ${api_url}."
    elif [[ ! "$http_code" =~ ^2[0-9][0-9]$ ]]; then
        die "GitHub API request failed with HTTP ${http_code} (${api_url})."
    fi

    local tag version dmg_name dmg_url sha_url
    tag="$(extract_tag_name "$body")"
    if [[ -z "$tag" ]]; then
        die "Could not determine release tag from GitHub API response."
    fi
    version="${tag#v}"
    dmg_name="PadFlow-${version}-arm64.dmg"

    dmg_url="$(extract_asset_url "$body" "/PadFlow-[0-9]+\\.[0-9]+\\.[0-9]+-arm64\\.dmg$")"
    if [[ -z "$dmg_url" ]]; then
        die "Could not find a PadFlow-*-arm64.dmg asset in release ${tag}."
    fi

    # Derive exact asset filename from resolved URL in case tag/filename ever differ
    dmg_name="${dmg_url##*/}"
    local dmg_name_re="${dmg_name//./\\.}"
    sha_url="$(extract_asset_url "$body" "/${dmg_name_re}\\.sha256$")"

    info "Resolved release: ${tag} (${dmg_name})"

    # Prepare temporary workspace
    WORK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/padflow-install.XXXXXX")"
    MOUNT_DIR="${WORK_DIR}/mount"
    mkdir -p "$MOUNT_DIR"

    local dmg_path="${WORK_DIR}/${dmg_name}"
    local sha_path="${WORK_DIR}/${dmg_name}.sha256"

    # Download DMG
    info "Downloading ${dmg_name}..."
    curl -fL --progress-bar "$dmg_url" -o "$dmg_path"

    # Verify SHA-256 checksum when matching .dmg.sha256 asset is available
    if [[ -n "$sha_url" ]]; then
        info "Verifying SHA-256 checksum..."
        curl -fsSL "$sha_url" -o "$sha_path"

        local expected_sha actual_sha
        expected_sha="$(awk '{print $1}' "$sha_path" | head -n 1 | tr '[:upper:]' '[:lower:]')"
        if [[ ! "$expected_sha" =~ ^[0-9a-f]{64}$ ]]; then
            die "Unexpected SHA-256 format in ${dmg_name}.sha256: '${expected_sha}'."
        fi

        actual_sha="$(shasum -a 256 "$dmg_path" | awk '{print $1}' | tr '[:upper:]' '[:lower:]')"
        if [[ "$actual_sha" != "$expected_sha" ]]; then
            die "SHA-256 checksum mismatch for ${dmg_name} (expected ${expected_sha}, got ${actual_sha})."
        fi
        info "SHA-256 verified: ${actual_sha}"
    else
        warn "No ${dmg_name}.sha256 asset found on release ${tag}; skipping checksum verification."
    fi

    # Mount DMG silently
    info "Mounting ${dmg_name}..."
    hdiutil attach "$dmg_path" -mountpoint "$MOUNT_DIR" -nobrowse -readonly -quiet
    MOUNTED=true

    local app_src="${MOUNT_DIR}/PadFlow.app"
    local app_dest="${INSTALL_DIR}/PadFlow.app"
    if [[ ! -d "$app_src" ]]; then
        die "PadFlow.app was not found inside ${dmg_name}."
    fi

    # Quit any running PadFlow process before replacing the bundle
    if pkill -x "PadFlow" 2>/dev/null; then
        info "Quit running PadFlow instance."
    fi

    # Determine whether sudo is needed for INSTALL_DIR
    local use_sudo=false
    if [[ -d "$INSTALL_DIR" ]]; then
        if [[ ! -w "$INSTALL_DIR" ]]; then
            use_sudo=true
        fi
    else
        local parent_dir
        parent_dir="$(dirname "$INSTALL_DIR")"
        if [[ ! -w "$parent_dir" ]]; then
            use_sudo=true
        fi
    fi

    info "Installing PadFlow.app to ${app_dest}..."
    if [[ "$use_sudo" == true ]]; then
        info "Administrator privileges required to write to ${INSTALL_DIR}."
        sudo mkdir -p "$INSTALL_DIR"
        if [[ -d "$app_dest" ]]; then
            sudo rm -rf "$app_dest"
        fi
        sudo ditto "$app_src" "$app_dest"
        sudo xattr -dr com.apple.quarantine "$app_dest" 2>/dev/null || true
    else
        mkdir -p "$INSTALL_DIR"
        if [[ -d "$app_dest" ]]; then
            rm -rf "$app_dest"
        fi
        ditto "$app_src" "$app_dest"
        xattr -dr com.apple.quarantine "$app_dest" 2>/dev/null || true
    fi

    # Detach now before printing success message (trap still guards early exits)
    hdiutil detach "$MOUNT_DIR" -quiet 2>/dev/null \
        || hdiutil detach "$MOUNT_DIR" -force -quiet 2>/dev/null \
        || true
    MOUNTED=false

    printf '\n'
    info "PadFlow ${version} installed successfully to ${app_dest}."
    info ""
    info "Launch:"
    if [[ "$INSTALL_DIR" == "/Applications" ]]; then
        info "  open -a PadFlow"
    else
        info "  open \"${app_dest}\""
    fi
    info ""
    info "Note: When installing or upgrading this self-signed app, grant (or toggle off and back on)"
    info "PadFlow's input permission in System Settings -> Privacy & Security:"
    info "  - macOS 27.0-27.2: Device Control and Data Access (tested on 27.2.1)"
    info "  - macOS 14-26:     Accessibility"
    info "  - macOS 27.3+:     System & App Protection Override"
}

main "$@"
