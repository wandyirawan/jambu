#!/usr/bin/env bash
# =============================================================================
# Jambu — Shared OS detection library
# Source this file (`. lib/detect.sh ; detect_os`) to populate:
#   PKG_MANAGER, PKG_UPDATE, SV_MANAGER
# =============================================================================

detect_os() {
    if [ -f /etc/os-release ]; then
        . /etc/os-release
    else
        echo "ERROR: /etc/os-release not found — cannot detect OS."
        exit 1
    fi

    case "$ID" in
        arch)
            PKG_MANAGER="pacman -S --noconfirm"
            PKG_UPDATE="pacman -Sy --noconfirm"
            SV_MANAGER="systemctl"
            ;;
        ubuntu|debian)
            PKG_MANAGER="apt-get install -y"
            PKG_UPDATE="apt-get update"
            SV_MANAGER="systemctl"
            ;;
        fedora)
            PKG_MANAGER="dnf install -y"
            PKG_UPDATE="dnf check-update || true"
            SV_MANAGER="systemctl"
            ;;
        alpine)
            PKG_MANAGER="apk add"
            PKG_UPDATE="apk update"
            SV_MANAGER="rc-service"
            ;;
        *)
            echo "ERROR: Unsupported OS: $ID"
            exit 1
            ;;
    esac
}
